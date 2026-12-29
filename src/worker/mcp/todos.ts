import { z } from "zod";
import { DEFAULT_LIST, LocalTime, TodoBody, type Due, type Patch } from "../core/protocol";
import type { UserDO } from "../core/user-durable-object";
import { Zone } from "../core/zone";
import { canClose } from "./issues";
import { McpTools, newId, type Tool } from "./mcp-tools";
import { appendedKeys, byOrder, placedKeys } from "./order-keys";

const DEFAULT_BLOCK_MINUTES = 30;
const LONGEST_REPEAT_SEARCH_DAYS = 2922;
const WEEKDAY_CODES = ["MO", "TU", "WE", "TH", "FR", "SA", "SU"];

const Title = z.string().trim().min(1).pipe(TodoBody.shape.title);
const Fields = z
  .object({
    title: Title,
    notes: TodoBody.shape.notes,
    category: z.string().describe("A category id or name."),
    parent: z.string().nullable().describe("The id of the to-do that this one is a sub-to-do of. null makes it a to-do of its own."),
    due: LocalTime.nullable(),
    deadline: LocalTime.nullable(),
    estimateMinutes: TodoBody.shape.estimateMinutes,
    priority: TodoBody.shape.priority,
    repeat: z
      .string()
      .max(1000)
      .regex(/^FREQ=(DAILY|WEEKLY|MONTHLY|YEARLY)/)
      .nullable()
      .describe("An RRULE without the RRULE: prefix, such as FREQ=WEEKLY;BYDAY=MO."),
    timeZone: z.string(),
  })
  .partial();
const Id = z.object({ id: z.string() });

type Todo = z.infer<typeof TodoBody> & { id: string };
type TodoSet = Exclude<Extract<Patch, { kind: "todo" }>, { delete: true }>["set"];
type Block = { account: string; calendar: string; id: string; recurrence?: string[] | undefined };

const setTodo = (id: string, set: TodoSet): Patch => ({ patchId: crypto.randomUUID(), kind: "todo", id, set });
const isDone = (todo: Todo) => typeof todo.completedAt === "number";
function notesWithLink(notes = "", link = ""): string | undefined {
  if (!link || notes.includes(link)) return undefined;
  return notes ? `${notes}\n${link}` : link;
}

const wholeBlock = ({ account, calendar, id, recurrence }: Block) => ({ account, calendar, id, scope: recurrence === undefined ? ("this" as const) : ("all" as const) });

function blockEnd(start: LocalTime, estimateMinutes: Todo["estimateMinutes"]): LocalTime {
  return Zone.isDay(start) ? Zone.plus(start, { days: 1 }) : Zone.plus(start, { minutes: estimateMinutes ?? DEFAULT_BLOCK_MINUTES });
}

function shownDue(due: Due | null | undefined, zone: Zone): LocalTime | null | undefined {
  if (due === null || due === undefined) return due;
  return "day" in due ? LocalTime.parse(due.day) : zone.local(due.at);
}

function cycle(freq: string | null, anchor: Temporal.PlainDate, day: Temporal.PlainDate, byDay: string[] | undefined, monthDay: number): { occurs: boolean; period: number } | null {
  const days = anchor.until(day).days;
  switch (freq) {
    case "DAILY":
      return { occurs: true, period: days };
    case "WEEKLY": {
      const occurs = byDay === undefined ? day.dayOfWeek === anchor.dayOfWeek : byDay.some((code) => WEEKDAY_CODES.indexOf(code) === day.dayOfWeek - 1);
      return { occurs, period: Math.trunc((days + anchor.dayOfWeek - 1) / 7) };
    }
    case "MONTHLY":
      return { occurs: day.day === monthDay, period: (day.year - anchor.year) * 12 + day.month - anchor.month };
    case "YEARLY":
      return { occurs: day.month === anchor.month && day.day === anchor.day, period: day.year - anchor.year };
    default:
      return null;
  }
}

export class Todos {
  readonly tools: Tool[] = [
    McpTools.tool({
      name: "list_todos",
      title: "List to-dos",
      description: "Lists the categories and the open to-dos, in the order of the app. completed true lists the done ones. A sub-to-do has a parent.",
      input: z.object({
        category: Fields.shape.category,
        completed: z.boolean().default(false),
        query: z.string().optional().describe("Text to find in the title or the notes."),
        timeZone: z.string().optional(),
      }),
      annotations: { readOnlyHint: true },
      run: (input) => this.list(input),
    }),
    McpTools.tool({
      name: "add_todo",
      title: "Add to-do",
      description: "Adds a to-do at the top of a category. Default category: Inbox, or the one of the parent.",
      input: Fields.extend({
        title: Title.optional().describe("Needed unless there is an issue, which gives its title."),
        issue: z.string().optional().describe("The ref of an issue from list_issues, such as owner/repository#12 or ENG-12. An issue is added once."),
        steps: z.array(Title).max(50).default([]).describe("The titles of its sub-to-dos, in order."),
      }),
      annotations: { destructiveHint: false },
      run: (input) => this.add(input),
    }),
    McpTools.tool({
      name: "update_todo",
      title: "Update to-do",
      description: "Changes only the given fields of a to-do. null clears a field. A new category moves it and its sub-to-dos to the top of that category.",
      input: Fields.extend(Id.shape),
      annotations: { destructiveHint: true },
      run: (input) => this.update(input),
    }),
    McpTools.tool({
      name: "complete_todo",
      title: "Complete to-do",
      description: "Marks a to-do done, or open again with completed false. A repeating to-do moves to its next due date instead. A linked GitHub or Linear issue closes or opens with it. A pull request does not change.",
      input: Id.extend({ completed: z.boolean().default(true), timeZone: z.string().optional() }),
      annotations: { destructiveHint: true },
      run: (input) => this.complete(input),
    }),
    McpTools.tool({
      name: "delete_todo",
      title: "Delete to-do",
      description: "Deletes a to-do, its sub-to-dos and their time blocks.",
      input: Id,
      annotations: { destructiveHint: true },
      run: (input) => this.delete(input),
    }),
    McpTools.tool({
      name: "reorder_todo",
      title: "Reorder to-do",
      description: "Moves a to-do up or down among the to-dos of its category, or a sub-to-do among those of its parent.",
      input: Id.extend({ before: z.string().nullable().describe("The id of the to-do that comes right after it. null puts it last.") }),
      annotations: { destructiveHint: false },
      run: (input) => this.reorder(input),
    }),
    McpTools.tool({
      name: "duplicate_todo",
      title: "Duplicate to-do",
      description: "Copies a to-do and its sub-to-dos as open to-dos, without the time block and the linked issue.",
      input: Id.extend({ timeZone: z.string().optional() }),
      annotations: { destructiveHint: false },
      run: (input) => this.duplicate(input),
    }),
    McpTools.tool({
      name: "schedule_todo",
      title: "Schedule to-do",
      description: "Puts a to-do on the calendar as a time block, or moves its block. A day start makes an all-day block.",
      input: Id.extend({ start: LocalTime, timeZone: z.string().optional() }),
      annotations: { destructiveHint: false },
      run: (input) => this.schedule(input),
    }),
    McpTools.tool({
      name: "unschedule_todo",
      title: "Unschedule to-do",
      description: "Takes a to-do off the calendar: deletes its time block and keeps the to-do.",
      input: Id,
      annotations: { destructiveHint: true },
      run: (input) => this.unschedule(input),
    }),
  ];

  constructor(private readonly user: UserDO) {}

  private async list(input: { category?: string | undefined; completed: boolean; query?: string | undefined; timeZone?: string | undefined }) {
    const zone = await this.user.calendar.zone(input.timeZone);
    const category = input.category === undefined ? undefined : this.user.categories.id(input.category);
    const query = input.query?.toLowerCase();
    const todos = this.inAppOrder(this.all())
      .filter((todo) => isDone(todo) === input.completed && (category === undefined || todo.listId === category))
      .filter((todo) => query === undefined || `${todo.title}\n${todo.notes ?? ""}`.toLowerCase().includes(query))
      .map((todo) => this.shown(todo, zone));
    return { timeZone: zone.id, categories: this.user.categories.shown(), todos };
  }

  private async add(input: z.output<typeof Fields> & { issue?: string | undefined; steps: string[] }) {
    const zone = await this.user.calendar.zone(input.timeZone);
    const source = input.issue === undefined ? undefined : await this.user.issues.find(input.issue);
    const all = this.all();
    const existing = source && all.find((todo) => todo.source?.ref === source.ref);
    if (existing) return this.shown(existing, zone);
    const title = input.title ?? source?.title;
    if (title === undefined) throw new Error("a to-do needs a title or an issue");
    const id = newId();
    const { listId, parentId } = this.placeOf(input);
    const set = this.fieldsOf(input, zone);
    const repeated = input.repeat && { due: this.nextDue(input.repeat, set.due, zone, true) };
    const steps = input.steps.map((title) => ({ id: newId(), title }));
    const keys = appendedKeys([id, ...steps.map((step) => step.id)], all);
    this.user.records.write([
      setTodo(id, { ...set, title, ...(source && { source }), ...repeated, listId, ...(parentId && { parentId }) }),
      ...steps.map((step) => setTodo(step.id, { title: step.title, listId, parentId: id })),
      ...this.keyPatches(keys),
    ]);
    return this.shown(this.find(id), zone);
  }

  private async update(input: z.output<typeof Fields> & { id: string }) {
    const zone = await this.user.calendar.zone(input.timeZone);
    const all = this.all();
    const old = this.find(input.id, all);
    const family = [old.id, ...this.subtodos(old.id, all).map((child) => child.id)];
    if (input.parent && family.includes(input.parent)) throw new Error("a to-do cannot be under itself or its sub-to-dos");
    const { listId, parentId } = this.placeOf(input, old);
    const moves = listId === old.listId ? [] : [...family.map((id) => setTodo(id, { listId })), ...this.keyPatches(appendedKeys(family, all))];
    const fields = { ...this.fieldsOf(input, zone), ...(parentId !== (old.parentId ?? null) && { parentId }) };
    if (input.repeat) this.nextDue(input.repeat, fields.due ?? old.due, zone, true);
    const retitled = input.title !== undefined && input.title !== old.title;
    const resized = input.estimateMinutes !== undefined && input.estimateMinutes !== old.estimateMinutes;
    if (retitled || resized) {
      for (const block of await this.user.calendar.blocks(old.id)) {
        const end = resized && !Zone.isDay(block.start) ? blockEnd(block.start, input.estimateMinutes) : undefined;
        await this.user.calendar.update({ ...wholeBlock(block), title: input.title, end });
      }
    }
    this.user.records.write([...(Object.keys(fields).length > 0 ? [setTodo(old.id, fields)] : []), ...moves]);
    return this.shown(this.find(old.id), zone);
  }

  private async reorder(input: { id: string; before: string | null }) {
    const all = this.all();
    const todo = this.find(input.id, all);
    const next = input.before === null ? null : this.find(input.before, all);
    const isSibling = (other: Todo) => other.listId === todo.listId && (other.parentId ?? null) === (todo.parentId ?? null);
    if (next !== null && (next.id === todo.id || !isSibling(next))) throw new Error("the to-dos must be different ones of the same category and the same parent");
    const others = all.filter((other) => other.id !== todo.id).sort(byOrder);
    const isStep = todo.parentId !== undefined && todo.parentId !== null;
    const target = next ?? (isStep ? undefined : others.find(isSibling));
    const place = target === undefined ? others.length : others.indexOf(target);
    const previous = isStep || next === null ? others[place - 1] : next;
    this.user.records.write(this.keyPatches(placedKeys([todo.id], previous?.id ?? null, all)));
    return { order: this.inAppOrder(this.all()).filter((other) => isSibling(other) && isDone(other) === isDone(todo)).map(({ id, title }) => ({ id, title })) };
  }

  private async duplicate(input: { id: string; timeZone?: string | undefined }) {
    const zone = await this.user.calendar.zone(input.timeZone);
    const all = this.all();
    const original = this.find(input.id, all);
    const family = [original, ...this.subtodos(original.id, all).sort(byOrder)];
    const copies = new Map(family.map((todo) => [todo.id, newId()]));
    const last = [...family].sort(byOrder).at(-1);
    const patches = family.map(({ id, completedAt: _done, source: _issue, ...todo }) => {
      const parentId = todo.parentId && (copies.get(todo.parentId) ?? todo.parentId);
      return setTodo(copies.get(id) ?? newId(), { ...todo, ...(parentId && { parentId }) });
    });
    this.user.records.write([...patches, ...this.keyPatches(placedKeys([...copies.values()], last?.id ?? null, all))]);
    return this.shown(this.find(copies.get(original.id) ?? original.id), zone);
  }

  private async complete(input: { id: string; completed: boolean; timeZone?: string | undefined }) {
    const zone = await this.user.calendar.zone(input.timeZone);
    const todo = this.find(input.id);
    const repeat = input.completed ? todo.repeat : null;
    const linked = !repeat && todo.source && isDone(todo) !== input.completed && canClose(todo.source) ? todo.source : undefined;
    const due = repeat && this.nextDue(repeat.rule, todo.due, zone, false);
    for (const block of await this.user.calendar.blocks(todo.id)) {
      if (block.done !== input.completed) await this.user.calendar.update(wholeBlock(block), { monetaDone: input.completed ? "true" : null });
    }
    const source = linked && (await this.user.issues.follow(linked, !input.completed));
    const change = due ? { due } : { completedAt: input.completed ? Date.now() : null, ...(source && { source }) };
    const reopened = repeat ? this.subtodos(todo.id, this.all()).filter(isDone) : [];
    this.user.records.write([setTodo(todo.id, change), ...reopened.map((child) => setTodo(child.id, { completedAt: null }))]);
    return this.shown(this.find(todo.id), zone);
  }

  private async delete(input: { id: string }) {
    const all = this.all();
    const family = [this.find(input.id, all), ...this.subtodos(input.id, all)];
    const blocks = await this.user.calendar.blocks(...family.map((todo) => todo.id));
    for (const block of blocks) await this.user.calendar.delete(wholeBlock(block));
    this.user.records.write(family.map((todo): Patch => ({ patchId: crypto.randomUUID(), kind: "todo", id: todo.id, delete: true })));
    return { deleted: family.map((todo) => todo.id) };
  }

  private async schedule(input: { id: string; start: LocalTime; timeZone?: string | undefined }) {
    const todo = this.find(input.id);
    const [existing] = await this.user.calendar.blocks(todo.id);
    const properties = { monetaTodo: todo.id, monetaBlock: "1" };
    const done = isDone(todo);
    const description = notesWithLink(existing?.description, todo.source?.url);
    const block = { title: todo.title, start: input.start, timeZone: input.timeZone, ...(description && { description }) };
    if (existing === undefined) return this.user.calendar.create({ ...block, calendar: "primary", end: blockEnd(input.start, todo.estimateMinutes) }, { ...properties, ...(done && { monetaDone: "true" }) });
    const end = Zone.isDay(input.start) || Zone.isDay(existing.start) ? blockEnd(input.start, todo.estimateMinutes) : undefined;
    return this.user.calendar.update({ ...wholeBlock(existing), ...block, end }, { ...properties, monetaDone: done ? "true" : null });
  }

  private async unschedule(input: { id: string }) {
    const blocks = await this.user.calendar.blocks(this.find(input.id).id);
    for (const block of blocks) await this.user.calendar.delete(wholeBlock(block));
    return { deleted: blocks.map((block) => block.id) };
  }

  private all(): Todo[] {
    return this.user.records.live("todo").map(({ id, body }) => ({ id, ...TodoBody.parse(body) }));
  }

  private find(id: string, all = this.all()): Todo {
    const todo = all.find((candidate) => candidate.id === id);
    if (todo === undefined) throw new Error(`no to-do has the id ${id}`);
    return todo;
  }

  private placeOf(input: { category?: string | undefined; parent?: string | null | undefined }, old?: Todo): { listId: string; parentId: string | null } {
    const wanted = input.category === undefined ? undefined : this.user.categories.id(input.category);
    if (input.parent) {
      const parent = this.find(input.parent);
      if (wanted !== undefined && wanted !== parent.listId) throw new Error("a sub-to-do is always in the category of its parent");
      return { listId: parent.listId, parentId: parent.id };
    }
    const listId = wanted ?? old?.listId ?? DEFAULT_LIST;
    const staysUnder = input.parent === undefined && listId === old?.listId ? old.parentId : undefined;
    return { listId, parentId: staysUnder ?? null };
  }

  private inAppOrder(todos: Todo[]): Todo[] {
    const ordered = [...todos].sort(byOrder);
    const ids = new Set(ordered.map((todo) => todo.id));
    const isStep = (todo: Todo) => typeof todo.parentId === "string" && ids.has(todo.parentId);
    return ordered
      .filter((todo) => !isStep(todo))
      .reverse()
      .flatMap((todo) => [todo, ...this.subtodos(todo.id, ordered)]);
  }

  private subtodos(id: string, all: Todo[]): Todo[] {
    return all.filter((todo) => todo.parentId === id).flatMap((child) => [child, ...this.subtodos(child.id, all)]);
  }

  private keyPatches(keys: Map<string, string>): Patch[] {
    return [...keys].map(([id, orderKey]) => setTodo(id, { orderKey }));
  }

  private nextDue(rule: string, due: Due | null | undefined, zone: Zone, inclusive: boolean): Due {
    const fields = new URLSearchParams(rule.replaceAll(";", "&"));
    const now = zone.now();
    const anchorTime = shownDue(due, zone) ?? now;
    const anchor = Temporal.PlainDate.from(anchorTime);
    const today = Temporal.PlainDate.from(now);
    const byDay = fields.get("BYDAY")?.split(",");
    const monthDay = Number(fields.get("BYMONTHDAY") ?? anchor.day);
    const interval = Math.max(1, Number(fields.get("INTERVAL") ?? 1));
    const overdue = Temporal.PlainDate.compare(anchor, today) < 0;
    const start = overdue || anchorTime < now ? today : anchor;
    for (let offset = inclusive || overdue ? 0 : 1; offset <= LONGEST_REPEAT_SEARCH_DAYS; offset++) {
      const day = start.add({ days: offset });
      const step = cycle(fields.get("FREQ"), anchor, day, byDay, monthDay);
      if (step === null || !step.occurs || !(inclusive || step.period % interval === 0)) continue;
      const next = LocalTime.parse(`${day.toString()}${due ? anchorTime.slice(10) : ""}`);
      if (overdue && next <= now) continue;
      return zone.due(next);
    }
    throw new Error(`the repeat rule ${rule} has no next day`);
  }

  private fieldsOf(input: z.output<typeof Fields>, zone: Zone): TodoSet {
    const dueOf = (time: LocalTime | null) => (time === null ? null : zone.due(time));
    return {
      ...(input.title !== undefined && { title: input.title }),
      ...(input.notes !== undefined && { notes: input.notes }),
      ...(input.due !== undefined && { due: dueOf(input.due) }),
      ...(input.deadline !== undefined && { deadline: dueOf(input.deadline) }),
      ...(input.estimateMinutes !== undefined && { estimateMinutes: input.estimateMinutes }),
      ...(input.priority !== undefined && { priority: input.priority }),
      ...(input.repeat !== undefined && { repeat: input.repeat === null ? null : { kind: "schedule", rule: input.repeat } }),
    };
  }

  private shown(todo: Todo, zone: Zone) {
    return {
      id: todo.id,
      title: todo.title,
      notes: todo.notes,
      category: todo.listId,
      parent: todo.parentId,
      due: shownDue(todo.due, zone),
      deadline: shownDue(todo.deadline, zone),
      estimateMinutes: todo.estimateMinutes,
      priority: todo.priority,
      repeat: todo.repeat?.rule,
      issue: todo.source,
      completed: isDone(todo),
    };
  }
}
