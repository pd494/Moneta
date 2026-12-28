import { z } from "zod";
import { DesignValue, type DesignChanges, type Patch } from "./protocol";
import type { UserDO } from "./user-durable-object";

const PREFIX = "design.";
const Saved = z.object({ value: DesignValue });

export class LiveDesign {
  constructor(private readonly user: UserDO) {}

  change(changes: DesignChanges): void {
    const at = Date.now();
    this.user.records.write(
      Object.entries(changes).map(([name, value]): Patch => ({ patchId: crypto.randomUUID(), kind: "setting", id: PREFIX + name, set: { value: JSON.stringify({ value, at }) } })),
    );
  }

  values(): DesignChanges {
    const saved = this.user.records.live("setting").flatMap(({ id, body }) => {
      if (!id.startsWith(PREFIX) || !("value" in body) || body.value === undefined) return [];
      const { value } = Saved.parse(JSON.parse(body.value));
      return value === null ? [] : [[id.slice(PREFIX.length), value] as const];
    });
    return Object.fromEntries(saved);
  }
}
