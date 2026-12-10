import { env, exports } from "cloudflare:workers";
import { runInDurableObject } from "cloudflare:test";
import { describe, expect, it } from "vitest";
import { MIGRATIONS, runMigrations, type Migration } from "../src/user-do";

function appliedVersions(storage: DurableObjectStorage): number[] {
  return storage.sql.exec<{ version: number }>("SELECT version FROM schema_migrations ORDER BY version").toArray().map((row) => row.version);
}

describe("migration runner", () => {
  it("has applied every migration once a user has signed in", async () => {
    const response = await exports.default.fetch("https://moneta.test/v1/dev/session", { method: "POST", body: JSON.stringify({ identity: "dev:migrations-fresh" }) });
    const { session } = (await response.json()) as { session: string };
    const stub = env.USER.getByName((session.split(".")[0] ?? "").slice("mt_".length));
    const versions = await runInDurableObject(stub, (_instance, state) => appliedVersions(state.storage));
    expect(versions).toEqual(MIGRATIONS.map((migration) => migration.version));
  });

  it("creates no tables for an object nobody signed in to", async () => {
    const stub = env.USER.getByName("migrations-nobody");
    const tables = await runInDurableObject(stub, (_instance, state) => state.storage.sql.exec("SELECT name FROM sqlite_master WHERE name = 'user'").toArray());
    expect(tables).toEqual([]);
  });

  it("has dropped the issue links table", async () => {
    const stub = env.USER.getByName("migrations-issue-links");
    const tables = await runInDurableObject(stub, (_instance, state) => state.storage.sql.exec("SELECT name FROM sqlite_master WHERE name = 'issue_links'").toArray());
    expect(tables).toEqual([]);
  });

  it("applies nothing on a second run", async () => {
    const stub = env.USER.getByName("migrations-twice");
    const runs = await runInDurableObject(stub, (_instance, state) => [runMigrations(state.storage), runMigrations(state.storage)]);
    expect(runs[1]).toEqual([]);
  });

  it("applies a newly added migration exactly once", async () => {
    const stub = env.USER.getByName("migrations-added");
    const added: Migration = { version: 1000, statements: ["CREATE TABLE extra (id INTEGER PRIMARY KEY)"] };
    const result = await runInDurableObject(stub, (_instance, state) => {
      runMigrations(state.storage);
      const migrations = [...MIGRATIONS, added];
      return {
        first: runMigrations(state.storage, migrations),
        second: runMigrations(state.storage, migrations),
        versions: appliedVersions(state.storage),
      };
    });
    expect(result.first).toEqual([1000]);
    expect(result.second).toEqual([]);
    expect(result.versions).toEqual([...MIGRATIONS.map((migration) => migration.version), 1000]);
  });

  it("leaves no trace of a migration that fails halfway", async () => {
    const stub = env.USER.getByName("migrations-failing");
    const broken: Migration = { version: 2000, statements: ["CREATE TABLE half (id INTEGER)", "THIS IS NOT SQL"] };
    const result = await runInDurableObject(stub, (_instance, state) => {
      runMigrations(state.storage);
      expect(() => runMigrations(state.storage, [...MIGRATIONS, broken])).toThrow();
      const tables = state.storage.sql.exec<{ name: string }>("SELECT name FROM sqlite_master WHERE name = 'half'").toArray();
      return { tables, versions: appliedVersions(state.storage) };
    });
    expect(result.tables).toEqual([]);
    expect(result.versions).not.toContain(2000);
  });
});
