import type { Patch, RecordKind, StoredRecord } from "../core/protocol";
import type { UserDO } from "../core/user-durable-object";

const PAGE_SIZE = 100;
const APPLIED_PATCH_RETENTION_MS = 30 * 24 * 60 * 60 * 1000;

type Row = { kind: RecordKind; id: string; body: string; seq: number; deleted_at: number | null };
export type Changes = { seq: number; records: StoredRecord[]; more: boolean };

export class Records {
  constructor(private readonly user: UserDO) {}

  apply(patches: readonly Patch[], now: number, writerSession: string): { patchId: string; seq: number }[] {
    const before = this.currentSeq();
    const acks = this.user.storage.transactionSync(() => patches.map((patch) => ({ patchId: patch.patchId, seq: this.applyOne(patch, now) })));
    const records = this.rowsAfter(before);
    if (records.length > 0) this.user.broadcast({ type: "records", seq: this.currentSeq(), records }, writerSession);
    return acks;
  }

  currentSeq(): number {
    return this.user.sql.exec<{ seq: number }>("SELECT COALESCE(MAX(seq), 0) AS seq FROM records").one().seq;
  }

  since(since: number): Changes {
    const page = this.rowsAfter(since, PAGE_SIZE + 1);
    const records = page.slice(0, PAGE_SIZE);
    const last = records.at(-1);
    if (page.length > PAGE_SIZE && last !== undefined) return { seq: last.seq, records, more: true };
    return { seq: this.currentSeq(), records, more: false };
  }

  forgetAppliedPatches(now: number): void {
    this.user.sql.exec("DELETE FROM applied_patches WHERE applied_at < ?", now - APPLIED_PATCH_RETENTION_MS);
  }

  private rowsAfter(since: number, limit = -1): StoredRecord[] {
    const live = since === 0 ? "AND deleted_at IS NULL" : "";
    const rows = this.user.sql.exec<Row>(`SELECT kind, id, body, seq, deleted_at FROM records WHERE seq > ? ${live} ORDER BY seq LIMIT ?`, since, limit).toArray();
    return rows.map((row) => ({ kind: row.kind, id: row.id, body: JSON.parse(row.body), seq: row.seq, deletedAt: row.deleted_at }));
  }

  private applyOne(patch: Patch, now: number): number {
    const { sql } = this.user;
    const applied = sql.exec<{ seq: number }>("SELECT seq FROM applied_patches WHERE patch_id = ?", patch.patchId).toArray()[0];
    if (applied !== undefined) return applied.seq;
    const existing = sql.exec<Row>("SELECT body, seq, deleted_at FROM records WHERE kind = ? AND id = ?", patch.kind, patch.id).toArray()[0];
    if (existing !== undefined && existing.deleted_at !== null) return this.remember(patch.patchId, existing.seq, now);
    const seq = this.currentSeq() + 1;
    const body = patch.delete ? {} : { ...(existing === undefined ? {} : JSON.parse(existing.body)), ...patch.set };
    sql.exec(
      `INSERT INTO records (kind, id, body, seq, deleted_at) VALUES (?, ?, ?, ?, ?)
       ON CONFLICT (kind, id) DO UPDATE SET body = excluded.body, seq = excluded.seq, deleted_at = excluded.deleted_at`,
      patch.kind, patch.id, JSON.stringify(body), seq, patch.delete ? now : null,
    );
    return this.remember(patch.patchId, seq, now);
  }

  private remember(patchId: string, seq: number, now: number): number {
    this.user.sql.exec("INSERT INTO applied_patches (patch_id, seq, applied_at) VALUES (?, ?, ?)", patchId, seq, now);
    return seq;
  }
}
