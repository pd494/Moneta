import { env } from "cloudflare:workers";
import { runDurableObjectAlarm, runInDurableObject } from "cloudflare:test";
import { userKeyOf } from "./http";

export function userObject(session: string) {
  return env.USER.getByName(userKeyOf(session));
}

export function execIn(session: string, query: string, ...values: SqlStorageValue[]): Promise<void> {
  return runInDurableObject(userObject(session), (_instance, state) => void state.storage.sql.exec(query, ...values));
}

export function rowsIn<Row extends Record<string, SqlStorageValue>>(session: string, query: string, ...values: SqlStorageValue[]): Promise<Row[]> {
  return runInDurableObject(userObject(session), (_instance, state) => state.storage.sql.exec<Row>(query, ...values).toArray());
}

export function makeJobsDue(session: string, kind: string): Promise<void> {
  return execIn(session, "UPDATE jobs SET run_at = 1 WHERE kind = ?", kind);
}

export async function runDueJobs(session: string): Promise<void> {
  await runDurableObjectAlarm(userObject(session));
}

export const NOTHING_STORED = { tables: [], alarm: null };

export function storedIn(userKey: string): Promise<{ tables: string[]; alarm: number | null }> {
  return runInDurableObject(env.USER.getByName(userKey), async (_instance, state) => ({
    tables: state.storage.sql.exec<{ name: string }>("SELECT name FROM sqlite_master WHERE name NOT LIKE 'sqlite_%' AND name NOT LIKE '_cf_%'").toArray().map((row) => row.name),
    alarm: await state.storage.getAlarm(),
  }));
}
