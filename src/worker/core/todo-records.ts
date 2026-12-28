import { and, eq, gt, isNull, like, lt, max } from "drizzle-orm";
import { DEFAULT_LIST, MAX_PATCHES, Patches, type Patch, type RecordBody, type RecordKind, type SessionId, type StoredRecord } from "./protocol";
import { RecordSeal } from "./record-seal";
import { appliedPatches, records } from "./schema";
import type { UserDO } from "./user-durable-object";

const PAGE_SIZE = 100;
const APPLIED_PATCH_RETENTION_MS = 30 * 24 * 60 * 60 * 1000;

type Changes = { seq: number; records: StoredRecord[]; more: boolean };

export class Records {
  private heldSeal: RecordSeal | undefined;

  constructor(private readonly user: UserDO) {}

  apply(patches: readonly Patch[], now: number, writerSession: SessionId | null): { patchId: string; seq: number }[] {
    const before = this.currentSeq();
    const acks = this.user.storage.transactionSync(() => patches.map((patch) => ({ patchId: patch.patchId, seq: this.applyOne(patch, now) })));
    const changed = this.opened(this.rowsAfter(before).all());
    if (changed.length > 0) this.user.broadcast({ type: "records", seq: this.currentSeq(), records: changed }, writerSession);
    return acks;
  }

  write(patches: readonly Patch[]): void {
    const batches = Array.from({ length: Math.ceil(patches.length / MAX_PATCHES) }, (_, index) => patches.slice(index * MAX_PATCHES, (index + 1) * MAX_PATCHES));
    this.apply(batches.flatMap((batch) => Patches.parse({ patches: batch }).patches), Date.now(), null);
  }

  currentSeq(): number {
    return this.user.db.select({ seq: max(records.seq) }).from(records).get()?.seq ?? 0;
  }

  since(since: number): Changes {
    const page = this.rowsAfter(since).limit(PAGE_SIZE + 1).all();
    const changed = this.opened(page.slice(0, PAGE_SIZE));
    const last = changed.at(-1);
    if (page.length > PAGE_SIZE && last !== undefined) return { seq: last.seq, records: changed, more: true };
    return { seq: this.currentSeq(), records: changed, more: false };
  }

  live(kind: RecordKind) {
    return this.opened(this.user.db.select().from(records).where(and(eq(records.kind, kind), isNull(records.deletedAt))).orderBy(records.seq).all());
  }

  forgetAppliedPatches(now: number): void {
    this.user.db.delete(appliedPatches).where(lt(appliedPatches.appliedAt, now - APPLIED_PATCH_RETENTION_MS)).run();
  }

  sealReadable(): void {
    const { db } = this.user;
    this.user.storage.transactionSync(() => {
      for (const record of this.opened(db.select().from(records).where(like(records.body, "{%")).all())) this.rewrite(record, record.body, record.seq);
    });
  }

  private get seal(): RecordSeal {
    return (this.heldSeal ??= new RecordSeal({ vaultKey: this.user.env.VAULT_KEY, userKey: this.user.userKey() }));
  }

  private opened(rows: (typeof records.$inferSelect)[]) {
    return rows.map((row) => ({ ...row, body: this.seal.open(row, row.body) }));
  }

  private rewrite(record: { kind: RecordKind; id: string }, body: RecordBody, seq: number): void {
    this.user.db.update(records).set({ body: this.seal.seal(record, body), seq }).where(and(eq(records.kind, record.kind), eq(records.id, record.id))).run();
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
    const body = patch.delete ? {} : { ...(existing && this.seal.open(patch, existing.body)), ...patch.set };
    if (patch.kind === "todo" && !patch.delete) Object.assign(body, { listId: this.liveList(body) });
    const change = { body: this.seal.seal(patch, body), seq, deletedAt: patch.delete ? now : null };
    db.insert(records).values({ kind: patch.kind, id: patch.id, ...change }).onConflictDoUpdate({ target: [records.kind, records.id], set: change }).run();
    return this.remember(patch.patchId, seq, now);
  }

  private emptyIntoDefault(list: string): void {
    let seq = this.currentSeq();
    for (const todo of this.live("todo")) {
      if (!("listId" in todo.body) || todo.body.listId !== list) continue;
      seq += 1;
      this.rewrite(todo, { ...todo.body, listId: DEFAULT_LIST }, seq);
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
