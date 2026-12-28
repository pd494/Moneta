import { and, eq, gt, inArray, isNull, lt, max, type SQL, sql } from "drizzle-orm";
import { DEFAULT_LIST, isLocked, LOCKABLE, type Patch, type RecordBody, type RecordKind, type SessionId, type StoredRecord, type TodoKeyId } from "./protocol";
import { appliedPatches, records } from "./schema";
import type { UserDO } from "./user-durable-object";

const PAGE_SIZE = 100;
const KEY = "todoKey";
const LOCKED_KINDS: RecordKind[] = ["todo", "list"];
const APPLIED_PATCH_RETENTION_MS = 30 * 24 * 60 * 60 * 1000;

type Changes = { seq: number; records: StoredRecord[]; more: boolean };

const plainFields = (kind: RecordKind, body: RecordBody) => Object.entries(body).filter(([name, value]) => LOCKABLE[kind].includes(name) && !isLocked(value));
const lockedFields = (body: RecordBody) => Object.values(body).filter(isLocked);

export class Records {
  constructor(private readonly user: UserDO) {}

  key(): TodoKeyId | null {
    return this.user.storage.kv.get<TodoKeyId>(KEY) ?? null;
  }

  lock(id: TodoKeyId): void {
    if (this.key() === null) this.user.storage.kv.put(KEY, id);
  }

  lockStatus(): { id: TodoKeyId | null; readable: number } {
    const readable = LOCKED_KINDS.flatMap((kind) => this.live(kind).filter(({ body }) => plainFields(kind, body).length > 0));
    return { id: this.key(), readable: readable.length };
  }

  startOver(id: TodoKeyId, now: number, writerSession: SessionId): boolean {
    if (this.key() !== id) return false;
    const before = this.currentSeq();
    this.user.storage.transactionSync(() => {
      this.rewrite(inArray(records.kind, LOCKED_KINDS), () => ({ body: {}, deletedAt: now }));
      this.user.storage.kv.delete(KEY);
    });
    this.broadcastAfter(before, writerSession);
    return true;
  }

  apply(patches: readonly Patch[], now: number, writerSession: SessionId | null, key: TodoKeyId | null): { patchId: string; seq: number }[] | "locked" {
    const accepted = patches.every((patch) => patch.delete || (key === null ? lockedFields(patch.set) : plainFields(patch.kind, patch.set)).length === 0);
    if (key !== this.key() || !accepted) return "locked";
    const before = this.currentSeq();
    const acks = this.user.storage.transactionSync(() => patches.map((patch) => ({ patchId: patch.patchId, seq: this.applyOne(patch, now) })));
    this.broadcastAfter(before, writerSession);
    return acks;
  }

  currentSeq(): number {
    return this.user.db.select({ seq: max(records.seq) }).from(records).get()?.seq ?? 0;
  }

  since(since: number): Changes {
    const page = this.rowsAfter(since).limit(PAGE_SIZE + 1).all();
    const changed = page.slice(0, PAGE_SIZE);
    const last = changed.at(-1);
    if (page.length > PAGE_SIZE && last !== undefined) return { seq: last.seq, records: changed, more: true };
    return { seq: this.currentSeq(), records: changed, more: false };
  }

  live(kind: RecordKind) {
    return this.user.db.select({ id: records.id, body: records.body }).from(records).where(and(eq(records.kind, kind), isNull(records.deletedAt))).all();
  }

  forgetAppliedPatches(now: number): void {
    this.user.db.delete(appliedPatches).where(lt(appliedPatches.appliedAt, now - APPLIED_PATCH_RETENTION_MS)).run();
  }

  private broadcastAfter(before: number, writerSession: SessionId | null): void {
    const changed = this.rowsAfter(before).all();
    if (changed.length > 0) this.user.broadcast({ type: "records", seq: this.currentSeq(), records: changed }, writerSession);
  }

  private rowsAfter(since: number) {
    const after = gt(records.seq, since);
    return this.user.db.select().from(records).where(since === 0 ? and(after, isNull(records.deletedAt)) : after).orderBy(records.seq);
  }

  private applyOne(patch: Patch, now: number): number {
    const { db } = this.user;
    const applied = db.select({ seq: appliedPatches.seq }).from(appliedPatches).where(eq(appliedPatches.patchId, patch.patchId)).get();
    if (applied !== undefined) return applied.seq;
    const existing = db.select({ body: records.body, seq: records.seq, deletedAt: records.deletedAt }).from(records).where(and(eq(records.kind, patch.kind), eq(records.id, patch.id))).get();
    const isDefaultList = patch.kind === "list" && patch.id === DEFAULT_LIST;
    if (existing !== undefined && existing.deletedAt !== null && !isDefaultList) return this.remember(patch.patchId, existing.seq, now);
    let set = patch.set;
    if (!patch.delete && patch.convert) {
      const readable = new Set(plainFields(patch.kind, existing?.body ?? {}).map(([name]) => name));
      set = Object.fromEntries(Object.entries(patch.set).filter(([name]) => readable.has(name)));
      if (Object.keys(set).length === 0) return this.remember(patch.patchId, existing?.seq ?? this.currentSeq(), now);
    }
    if (patch.kind === "list" && patch.delete) this.emptyIntoDefault(patch.id);
    const seq = this.currentSeq() + 1;
    const body = patch.delete ? {} : { ...existing?.body, ...set };
    if (patch.kind === "todo" && !patch.delete) Object.assign(body, { listId: this.liveList(body) });
    const change = { body, seq, deletedAt: patch.delete ? now : null };
    db.insert(records).values({ kind: patch.kind, id: patch.id, ...change }).onConflictDoUpdate({ target: [records.kind, records.id], set: change }).run();
    return this.remember(patch.patchId, seq, now);
  }

  private emptyIntoDefault(list: string): void {
    const held = and(eq(records.kind, "todo"), eq(sql`json_extract(${records.body}, '$.listId')`, list));
    this.rewrite(held, (body) => ({ body: { ...body, listId: DEFAULT_LIST } }));
  }

  private rewrite(held: SQL | undefined, change: (body: RecordBody) => { body: RecordBody; deletedAt?: number }): void {
    const { db } = this.user;
    let seq = this.currentSeq();
    for (const { kind, id, body } of db.select({ kind: records.kind, id: records.id, body: records.body }).from(records).where(and(isNull(records.deletedAt), held)).orderBy(records.seq).all()) {
      seq += 1;
      db.update(records).set({ ...change(body), seq }).where(and(eq(records.kind, kind), eq(records.id, id))).run();
    }
  }

  private liveList(body: RecordBody): string {
    if (!("listId" in body) || body.listId === undefined) return DEFAULT_LIST;
    const list = this.user.db.select({ deletedAt: records.deletedAt }).from(records).where(and(eq(records.kind, "list"), eq(records.id, body.listId))).get();
    return list === undefined || list.deletedAt === null ? body.listId : DEFAULT_LIST;
  }

  private remember(patchId: string, seq: number, now: number): number {
    this.user.db.insert(appliedPatches).values({ patchId, seq, appliedAt: now }).run();
    return seq;
  }
}
