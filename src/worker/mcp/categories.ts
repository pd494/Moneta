import { z } from "zod";
import { DEFAULT_LIST, ListBody, type Patch } from "../core/protocol";
import type { UserDO } from "../core/user-durable-object";
import { COLOR_NAMES, colorOfHex, COLORS } from "./colors";
import { McpTools, type Tool } from "./mcp-tools";
import { appendedKeys, byOrder, placedKeys } from "./order-keys";

const BUILT_IN_NAMES = ["all", "completed", "inbox", "github", "linear"];
const INBOX: Category = { id: DEFAULT_LIST, name: "Inbox", orderKey: "0" };

const Name = z.string().trim().min(1).pipe(ListBody.shape.name);
const Style = z.object({
  color: z.enum(COLOR_NAMES).optional(),
  emoji: z.string().trim().min(1).max(32).optional().describe("One emoji, shown as the category's icon. Default: the app picks one from the name."),
});
const OneCategory = z.object({ category: z.string().describe("A category id or name.") });

type Category = z.infer<typeof ListBody> & { id: string };
type Look = NonNullable<Category["look"]>;
type Placed = { before?: string | null | undefined };

function usualTone(id: string, index: number): string {
  const name = id === DEFAULT_LIST ? undefined : COLOR_NAMES[index % COLOR_NAMES.length];
  return COLORS[name ?? "grape"].hex;
}

export class Categories {
  readonly tools: Tool[] = [
    McpTools.tool({
      name: "list_categories",
      title: "List categories",
      description: "Lists the to-do categories in the order of the app's tabs. Every to-do is in one category. Inbox is built in.",
      input: z.object({}),
      annotations: { readOnlyHint: true },
      run: async () => this.shown(),
    }),
    McpTools.tool({
      name: "create_category",
      title: "Create category",
      description: "Creates a to-do category, as the last tab.",
      input: Style.extend({ name: Name }),
      annotations: { destructiveHint: false },
      run: async (input) => this.create(input),
    }),
    McpTools.tool({
      name: "update_category",
      title: "Update category",
      description: "Renames, recolors or moves a category. Changes only the given fields.",
      input: Style.extend(OneCategory.shape).extend({
        name: Name.optional(),
        before: z.string().nullable().optional().describe("The id or name of the category that comes right after this one. null makes this one the last tab."),
      }),
      annotations: { destructiveHint: true },
      run: async (input) => this.update(input),
    }),
    McpTools.tool({
      name: "delete_category",
      title: "Delete category",
      description: "Deletes a category. Its to-dos move to Inbox. Inbox cannot be deleted.",
      input: OneCategory,
      annotations: { destructiveHint: true },
      run: async (input) => this.delete(input),
    }),
  ];

  constructor(private readonly user: UserDO) {}

  id(nameOrId: string): string {
    return this.find(nameOrId).id;
  }

  shown() {
    return this.all().map(({ id, name, look }, index) => {
      const tone = look?.tone ?? usualTone(id, index);
      return { id, name, color: colorOfHex(tone) ?? tone, emoji: look?.emoji };
    });
  }

  private create({ name, color, emoji }: z.output<typeof Style> & { name: string }) {
    const all = this.all();
    this.checkName(name);
    const id = crypto.randomUUID().replaceAll("-", "").slice(0, 12);
    const look = { tone: color ? COLORS[color].hex : usualTone(id, all.length), ...(emoji && { emoji }) };
    const keys = appendedKeys([id], all);
    this.save([...all, { id, name, orderKey: "", look }], keys, id);
    return this.shownOne(id);
  }

  private update(input: z.output<typeof Style> & z.output<typeof OneCategory> & Placed & { name?: string | undefined }) {
    const all = this.all();
    const old = this.find(input.category);
    if (input.name !== undefined && input.name !== old.name) this.checkName(input.name, old.id);
    const before = input.before === undefined || input.before === null ? input.before : this.id(input.before);
    if (before === old.id) throw new Error("a category cannot come before itself");
    const look = this.restyled(old, all.indexOf(old), input);
    const changed = { ...old, name: input.name ?? old.name, ...(look && { look }) };
    const categories = all.map((category) => (category.id === old.id ? changed : category));
    this.save(categories, before === undefined ? new Map() : this.keysBefore(old.id, before, all), old.id);
    return this.shownOne(old.id);
  }

  private delete(input: z.output<typeof OneCategory>) {
    const { id } = this.find(input.category);
    if (id === DEFAULT_LIST) throw new Error("Inbox cannot be deleted");
    this.user.records.write([{ patchId: crypto.randomUUID(), kind: "list", id, delete: true }]);
    return { deleted: id };
  }

  private restyled(old: Category, index: number, { color, emoji }: z.output<typeof Style>): Look | undefined {
    if (color === undefined && emoji === undefined) return old.look;
    const icon = emoji ?? old.look?.emoji;
    return { tone: color ? COLORS[color].hex : (old.look?.tone ?? usualTone(old.id, index)), ...(icon && { emoji: icon }) };
  }

  private keysBefore(id: string, before: string | null, all: Category[]): Map<string, string> {
    const others = all.filter((category) => category.id !== id);
    const index = before === null ? others.length : others.findIndex((category) => category.id === before);
    return placedKeys([id], others[index - 1]?.id ?? null, all);
  }

  private save(categories: Category[], keys: Map<string, string>, changed: string): void {
    const patches = categories
      .filter(({ id }) => id === changed || keys.has(id))
      .map(({ id, ...body }): Patch => ({ patchId: crypto.randomUUID(), kind: "list", id, set: { ...body, orderKey: keys.get(id) ?? body.orderKey } }));
    this.user.records.write(patches);
  }

  private checkName(name: string, own?: string): void {
    const wanted = name.toLowerCase();
    const taken = this.all().some((category) => category.id !== own && category.name.toLowerCase() === wanted);
    if (taken || (BUILT_IN_NAMES.includes(wanted) && wanted !== own)) throw new Error(`there is already a category named ${name}`);
  }

  private all(): Category[] {
    const saved = this.user.records.live("list").map(({ id, body }) => ({ id, ...ListBody.parse(body) }));
    return (saved.some(({ id }) => id === DEFAULT_LIST) ? saved : [INBOX, ...saved]).sort(byOrder);
  }

  private find(nameOrId: string): Category {
    const all = this.all();
    const category = all.find(({ id }) => id === nameOrId) ?? all.find(({ name }) => name.toLowerCase() === nameOrId.trim().toLowerCase());
    if (category === undefined) throw new Error(`no category named ${nameOrId}`);
    return category;
  }

  private shownOne(id: string) {
    return this.shown().find((category) => category.id === id);
  }
}
