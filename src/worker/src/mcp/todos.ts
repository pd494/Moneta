import { z } from "zod";
import { ListBody, LocalTime, Patches, TodoBody, type Due, type Patch } from "../core/protocol";
import type { UserDO } from "../core/user-durable-object";
import { Zone } from "../core/zone";
import { McpTools, type Tool } from "./mcp-tools";

const GAP = 1n << 32n;
const FIRST_KEY = 1n << 62n;
const DEFAULT_BLOCK_MINUTES = 30;
const LONGEST_REPEAT_SEARCH_DAYS = 2922;
const WEEKDAY_CODES = ["MO", "TU", "WE", "TH", "FR", "SA", "SU"];

const Fields = z
  .object({
    title: z.string().trim().min(1).pipe(TodoBody.shape.title),
    notes: TodoBody.shape.notes,
    list: z.string().describe("A list id or name."),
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
const codePoints = (a: string, b: string) => (a < b ? -1 : a > b ? 1 : 0);
const byOrder = (a: { orderKey: string; id: string }, b: { orderKey: string; id: string }) => codePoints(a.orderKey, b.orderKey) || codePoints(a.id, b.id);
const wholeBlock = ({ account, calendar, id, recurrence }: Block) => ({ account, calendar, id, scope: recurrence === undefined ? ("this" as const) : ("all" as const) });
const formatKey = (key: bigint) => key.toString().padStart(19, "0");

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
      description: "Lists the lists and the open to-dos, in order. completed true lists the done ones.",
      input: z.object({ list: z.string().optional(), completed: z.boolean().default(false), timeZone: z.string().optional() }),
      annotations: { readOnlyHint: true },
      run: (input) => this.list(input),
    }),
    McpTools.tool({
      name: "add_todo",
      title: "Add to-do",
      description: "Adds a to-do at the end of a list. Default list: Inbox.",
      input: Fields.required({ title: true }).extend({ list: Fields.shape.list.unwrap().default("inbox") }),
      annotations: { destructiveHint: false },
      run: (input) => this.add(input),
    }),
    McpTools.tool({
      name: "update_todo",
      title: "Update to-do",
      description: "Changes only the given fields of a to-do. null clears a field. A new list moves it and its sub-to-dos to the end of that list.",
      input: Fields.extend(Id.shape),
      annotations: { destructiveHint: true },
      run: (input) => this.update(input),
    }),
    McpTools.tool({
      name: "complete_todo",
      title: "Complete to-do",
      description: "Marks a to-do done, or open again with completed false. A repeating to-do moves to its next due date instead. A linked GitHub or Linear issue does not change.",
      input: Id.extend({ completed: z.boolean().default(true), timeZone: z.string().optional() }),
      annotations: { destructiveHint: false },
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
      name: "schedule_todo",
      title: "Schedule to-do",
      description: "Puts a to-do on the calendar as a time block, or moves its block. A day start makes an all-day block.",
      input: Id.extend({ start: LocalTime, timeZone: z.string().optional() }),
      annotations: { destructiveHint: false },
      run: (input) => this.schedule(input),
    }),
  ];

  constructor(private readonly user: UserDO) {}

  private async list(input: { list?: string | undefined; completed: boolean; timeZone?: string | undefined }) {
    const zone = await this.user.calendar.zone(input.timeZone);
    const listId = input.list === undefined ? undefined : this.listId(input.list);
    const todos = this.all()
      .filter((todo) => isDone(todo) === input.completed && (listId === undefined || todo.listId === listId))
      .sort(byOrder)
      .map((todo) => this.shown(todo, zone));
    return { timeZone: zone.id, lists: this.lists(), todos };
  }

  private async add(input: z.output<typeof Fields> & { title: string; list: string }) {
    const zone = await this.user.calendar.zone(input.timeZone);
    const id = crypto.randomUUID().replaceAll("-", "").slice(0, 12);
    const listId = this.listId(input.list);
    const set = this.fieldsOf(input, zone);
    const repeated = input.repeat && { due: this.nextDue(input.repeat, set.due, zone, true) };
    this.write([setTodo(id, { ...set, ...repeated, listId }), ...this.keyPatches(this.appendedKeys([id], listId, this.all()))]);
    return this.shown(this.find(id), zone);
  }

  private async update(input: z.output<typeof Fields> & { id: string }) {
    const zone = await this.user.calendar.zone(input.timeZone);
    const old = this.find(input.id);
    const listId = input.list === undefined ? old.listId : this.listId(input.list);
    const all = this.all();
    const family = [old.id, ...this.subtodos(old.id, all).map((child) => child.id)];
    const moves = listId === old.listId ? [] : [...family.map((id) => setTodo(id, { listId })), ...this.keyPatches(this.appendedKeys(family, listId, all))];
    const fields = this.fieldsOf(input, zone);
    const patches = [...(Object.keys(fields).length > 0 ? [setTodo(old.id, fields)] : []), ...moves];
    if (input.repeat) this.nextDue(input.repeat, fields.due ?? old.due, zone, true);
    const retitled = input.title !== undefined && input.title !== old.title;
    const resized = input.estimateMinutes !== undefined && input.estimateMinutes !== old.estimateMinutes;
    if (retitled || resized) {
      for (const block of await this.user.calendar.blocks(old.id)) {
        const end = resized && !Zone.isDay(block.start) ? blockEnd(block.start, input.estimateMinutes) : undefined;
        await this.user.calendar.update({ ...wholeBlock(block), title: input.title, end });
      }
    }
    if (patches.length > 0) this.write(patches);
    return this.shown(this.find(old.id), zone);
  }

  private async complete(input: { id: string; completed: boolean; timeZone?: string | undefined }) {
    const zone = await this.user.calendar.zone(input.timeZone);
    const todo = this.find(input.id);
    const repeat = input.completed ? todo.repeat : null;
    const change = repeat ? { due: this.nextDue(repeat.rule, todo.due, zone, false) } : { completedAt: input.completed ? Date.now() : null };
    for (const block of await this.user.calendar.blocks(todo.id)) {
      if (block.done !== input.completed) await this.user.calendar.update(wholeBlock(block), { monetaDone: input.completed ? "true" : null });
    }
    const reopened = repeat ? this.subtodos(todo.id, this.all()).filter(isDone) : [];
    this.write([setTodo(todo.id, change), ...reopened.map((child) => setTodo(child.id, { completedAt: null }))]);
    return this.shown(this.find(todo.id), zone);
  }

  private async delete(input: { id: string }) {
    const family = [this.find(input.id), ...this.subtodos(input.id, this.all())];
    for (const todo of family) {
      for (const block of await this.user.calendar.blocks(todo.id)) await this.user.calendar.delete(wholeBlock(block));
    }
    this.write(family.map((todo): Patch => ({ patchId: crypto.randomUUID(), kind: "todo", id: todo.id, delete: true })));
    return { deleted: family.map((todo) => todo.id) };
  }

  private async schedule(input: { id: string; start: LocalTime; timeZone?: string | undefined }) {
    const todo = this.find(input.id);
    const [existing] = await this.user.calendar.blocks(todo.id);
    const properties = { monetaTodo: todo.id, monetaBlock: "1" };
    const done = isDone(todo);
    const block = { title: todo.title, start: input.start, timeZone: input.timeZone };
    if (existing === undefined) return this.user.calendar.create({ ...block, calendar: "primary", end: blockEnd(input.start, todo.estimateMinutes) }, { ...properties, ...(done && { monetaDone: "true" }) });
    const end = Zone.isDay(input.start) || Zone.isDay(existing.start) ? blockEnd(input.start, todo.estimateMinutes) : undefined;
    return this.user.calendar.update({ ...wholeBlock(existing), ...block, end }, { ...properties, monetaDone: done ? "true" : null });
  }

  private all(): Todo[] {
    return this.user.records.live("todo").map(({ id, body }) => ({ id, ...TodoBody.parse(body) }));
  }

  private find(id: string): Todo {
    const todo = this.all().find((candidate) => candidate.id === id);
    if (todo === undefined) throw new Error(`no to-do has the id ${id}`);
    return todo;
  }

  private lists(): { id: string; name: string }[] {
    const lists = this.user.records
      .live("list")
      .map(({ id, body }) => ({ id, ...ListBody.parse(body) }))
      .sort(byOrder)
      .map(({ id, name }) => ({ id, name }));
    return lists.some((list) => list.id === "inbox") ? lists : [{ id: "inbox", name: "Inbox" }, ...lists];
  }

  private listId(nameOrId: string): string {
    const list = this.lists().find((candidate) => candidate.id === nameOrId || candidate.name.toLowerCase() === nameOrId.toLowerCase());
    if (list === undefined) throw new Error(`no list named ${nameOrId}`);
    return list.id;
  }

  private subtodos(id: string, all: Todo[]): Todo[] {
    return all.filter((todo) => todo.parentId === id).flatMap((child) => [child, ...this.subtodos(child.id, all)]);
  }

  private appendedKeys(ids: string[], listId: string, all: Todo[]): Map<string, string> {
    const siblings = all.filter((todo) => todo.listId === listId && !ids.includes(todo.id)).sort(byOrder);
    const last = siblings.at(-1);
    if (last === undefined) return new Map(ids.map((id, index) => [id, formatKey(FIRST_KEY + BigInt(index) * GAP)]));
    if (/^\d+$/.test(last.orderKey)) return new Map(ids.map((id, index) => [id, formatKey(BigInt(last.orderKey) + BigInt(index + 1) * GAP)]));
    return new Map([...siblings.map((todo) => todo.id), ...ids].map((id, index) => [id, formatKey(FIRST_KEY + BigInt(index) * GAP)]));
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

  private write(patches: Patch[]): void {
    const acks = this.user.records.apply(Patches.parse({ patches }).patches, Date.now(), null);
    if (acks === "storageFull") throw new Error("Moneta's storage is full");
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
    return { ...todo, due: shownDue(todo.due, zone), deadline: shownDue(todo.deadline, zone), completed: isDone(todo) };
  }
}
