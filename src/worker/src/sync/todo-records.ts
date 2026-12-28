import { and, eq, gt, isNull, lt, max, sql } from "drizzle-orm";
import { DEFAULT_LIST, type Patch, type RecordBody, type RecordKind, type SessionId, type StoredRecord } from "../core/protocol";
import { appliedPatches, records } from "../core/schema";
import type { UserDO } from "../core/user-durable-object";

const PAGE_SIZE = 100;
const APPLIED_PATCH_RETENTION_MS = 30 * 24 * 60 * 60 * 1000;

type Changes = { seq: number; records: StoredRecord[]; more: boolean };

export class Records {
  constructor(private readonly user: UserDO) {}

  apply(patches: readonly Patch[], now: number, writerSession: SessionId | null): { patchId: string; seq: number }[] {
    const before = this.currentSeq();
    const acks = this.user.storage.transactionSync(() => patches.map((patch) => ({ patchId: patch.patchId, seq: this.applyOne(patch, now) })));
    const changed = this.rowsAfter(before).all();
    if (changed.length > 0) this.user.broadcast({ type: "records", seq: this.currentSeq(), records: changed }, writerSession);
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

  private rowsAfter(since: number) {
    const after = gt(records.seq, since);
    return this.user.db.select().from(records).where(since === 0 ? and(after, isNull(records.deletedAt)) : after).orderBy(records.seq);
  }

  private applyOne(patch: Patch, now: number): number {
    const { db } = this.user;
    const applied = db.select({ seq: appliedPatches.seq }).from(appliedPatches).where(eq(appliedPatches.patchId, patch.patchId)).get();
    if (applied !== undefined) return applied.seq;
    const existing = db.select({ body: records.body, seq: records.seq, deletedAt: records.deletedAt }).from(records).where(and(eq(records.kind, patch.kind), eq(records.id, patch.id))).get();
    if (existing !== undefined && existing.deletedAt !== null) return this.remember(patch.patchId, existing.seq, now);
    if (patch.kind === "list" && patch.delete) this.emptyIntoDefault(patch.id);
    const seq = this.currentSeq() + 1;
    const body = patch.delete ? {} : { ...existing?.body, ...patch.set };
    if (patch.kind === "todo" && !patch.delete) Object.assign(body, { listId: this.liveList(body) });
    const change = { body, seq, deletedAt: patch.delete ? now : null };
    db.insert(records).values({ kind: patch.kind, id: patch.id, ...change }).onConflictDoUpdate({ target: [records.kind, records.id], set: change }).run();
    return this.remember(patch.patchId, seq, now);
  }

  private emptyIntoDefault(list: string): void {
    const { db } = this.user;
    const held = and(eq(records.kind, "todo"), isNull(records.deletedAt), eq(sql`json_extract(${records.body}, '$.listId')`, list));
    let seq = this.currentSeq();
    for (const { id, body } of db.select({ id: records.id, body: records.body }).from(records).where(held).orderBy(records.seq).all()) {
      seq += 1;
      db.update(records).set({ body: { ...body, listId: DEFAULT_LIST }, seq }).where(and(eq(records.kind, "todo"), eq(records.id, id))).run();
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
