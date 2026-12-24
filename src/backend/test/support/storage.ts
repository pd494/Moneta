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
