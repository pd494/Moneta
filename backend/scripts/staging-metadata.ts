import { unstable_readConfig } from "wrangler";

const config = unstable_readConfig({ config: "wrangler.jsonc", env: "staging" });

const serviceBindings = (config.services ?? []).map(({ binding, service }) => ({ type: "service", name: binding, service }));
const durableObjectBindings = (config.durable_objects.bindings ?? []).map(({ name, class_name }) => ({
  type: "durable_object_namespace",
  name,
  class_name,
}));

const varBindings = Object.entries(config.vars).map(([name, text]) => {
  if (typeof text !== "string") throw new Error(`var ${name} must be a string`);
  return { type: "plain_text", name, text };
});

const migrations = config.migrations;
const lastMigration = migrations.at(-1);
if (lastMigration === undefined) throw new Error("staging has no migrations");

const metadata = {
  main_module: "worker.js",
  compatibility_date: config.compatibility_date,
  compatibility_flags: config.compatibility_flags,
  observability: { enabled: config.observability?.enabled ?? false },
  keep_bindings: ["secret_text"],
  bindings: [...durableObjectBindings, ...serviceBindings, ...varBindings],
  migrations: {
    new_tag: lastMigration.tag,
    steps: migrations.map(({ new_sqlite_classes }) => ({ new_sqlite_classes })),
  },
};

console.log(JSON.stringify(metadata, null, 2));
