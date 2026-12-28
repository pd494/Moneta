type Ordered = { id: string; orderKey: string };

const GAP = 1n << 32n;
const FIRST_KEY = 1n << 62n;

const codePoints = (a: string, b: string) => (a < b ? -1 : a > b ? 1 : 0);
export const byOrder = (a: Ordered, b: Ordered) => codePoints(a.orderKey, b.orderKey) || codePoints(a.id, b.id);

const formatKey = (key: bigint) => key.toString().padStart(19, "0");
const isSpaced = (item: Ordered | undefined) => item === undefined || /^\d{19}$/.test(item.orderKey);

function firstAndStep(lower: bigint | undefined, upper: bigint | undefined, count: bigint): { first: bigint; step: bigint } {
  if (lower !== undefined && upper !== undefined) return { first: lower, step: (upper - lower) / (count + 1n) };
  if (lower !== undefined) return { first: lower, step: GAP };
  if (upper !== undefined) return { first: upper - (count + 1n) * GAP, step: GAP };
  return { first: FIRST_KEY - GAP, step: GAP };
}

export function placedKeys(ids: string[], after: string | null, all: Ordered[]): Map<string, string> {
  const others = all.filter(({ id }) => !ids.includes(id)).sort(byOrder);
  const index = after === null ? 0 : others.findIndex(({ id }) => id === after) + 1;
  const [below, above] = [others[index - 1], others[index]];
  if (isSpaced(below) && isSpaced(above)) {
    const { first, step } = firstAndStep(below && BigInt(below.orderKey), above && BigInt(above.orderKey), BigInt(ids.length));
    if (step > 0n && first >= 0n) return new Map(ids.map((id, place) => [id, formatKey(first + BigInt(place + 1) * step)]));
  }
  const renumbered = [...others.slice(0, index).map(({ id }) => id), ...ids, ...others.slice(index).map(({ id }) => id)];
  return new Map(renumbered.map((id, place) => [id, formatKey(FIRST_KEY + BigInt(place) * GAP)]));
}

export function appendedKeys(ids: string[], all: Ordered[]): Map<string, string> {
  const last = all.filter(({ id }) => !ids.includes(id)).sort(byOrder).at(-1);
  return placedKeys(ids, last?.id ?? null, all);
}
