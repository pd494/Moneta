import { and, eq, gt, isNull, lt, max } from "drizzle-orm";
import type { Patch, SessionId, StoredRecord } from "../core/protocol";
import { appliedPatches, records } from "../core/schema";
import type { UserDO } from "../core/user-durable-object";

const PAGE_SIZE = 100;
const APPLIED_PATCH_RETENTION_MS = 30 * 24 * 60 * 60 * 1000;

export type Changes = { seq: number; records: StoredRecord[]; more: boolean };

export class Records {
  constructor(private readonly user: UserDO) {}

  apply(patches: readonly Patch[], now: number, writerSession: SessionId): { patchId: string; seq: number }[] {
    const before = this.currentSeq();
    const acks = this.user.storage.transactionSync(() => patches.map((patch) => ({ patchId: patch.patchId, seq: this.applyOne(patch, now) })));
    const changed = this.rowsAfter(before);
    if (changed.length > 0) this.user.broadcast({ type: "records", seq: this.currentSeq(), records: changed }, writerSession);
    return acks;
  }

  currentSeq(): number {
    return this.user.db.select({ seq: max(records.seq) }).from(records).get()?.seq ?? 0;
  }

  since(since: number): Changes {
    const page = this.rowsAfter(since, PAGE_SIZE + 1);
    const changed = page.slice(0, PAGE_SIZE);
    const last = changed.at(-1);
    if (page.length > PAGE_SIZE && last !== undefined) return { seq: last.seq, records: changed, more: true };
    return { seq: this.currentSeq(), records: changed, more: false };
  }

  forgetAppliedPatches(now: number): void {
    this.user.db.delete(appliedPatches).where(lt(appliedPatches.appliedAt, now - APPLIED_PATCH_RETENTION_MS)).run();
  }

  private rowsAfter(since: number, limit?: number): StoredRecord[] {
    const after = gt(records.seq, since);
    const query = this.user.db.select().from(records).where(since === 0 ? and(after, isNull(records.deletedAt)) : after).orderBy(records.seq);
    return limit === undefined ? query.all() : query.limit(limit).all();
  }

  private applyOne(patch: Patch, now: number): number {
    const { db } = this.user;
    const applied = db.select({ seq: appliedPatches.seq }).from(appliedPatches).where(eq(appliedPatches.patchId, patch.patchId)).get();
    if (applied !== undefined) return applied.seq;
    const existing = db.select({ body: records.body, seq: records.seq, deletedAt: records.deletedAt }).from(records).where(and(eq(records.kind, patch.kind), eq(records.id, patch.id))).get();
    if (existing !== undefined && existing.deletedAt !== null) return this.remember(patch.patchId, existing.seq, now);
    const seq = this.currentSeq() + 1;
    const body = patch.delete ? {} : { ...existing?.body, ...patch.set };
    const change = { body, seq, deletedAt: patch.delete ? now : null };
    db.insert(records).values({ kind: patch.kind, id: patch.id, ...change }).onConflictDoUpdate({ target: [records.kind, records.id], set: change }).run();
    return this.remember(patch.patchId, seq, now);
  }

  private remember(patchId: string, seq: number, now: number): number {
    this.user.db.insert(appliedPatches).values({ patchId, seq, appliedAt: now }).run();
    return seq;
  }
}
