type Slot = { epoch: number; isDay: boolean };

const MS_PER_SECOND = 1000;
const compact = (iso: string) => iso.replace(/[-:]|\.\d+/g, "");

function field(rule: string, name: string): string | undefined {
  return rule.match(new RegExp(`[:;]${name}=([^;]+)`))?.[1];
}

function withField(rule: string, name: string, value?: string | number): string {
  const [prefix = "", fields = ""] = rule.split(":");
  const kept = fields.split(";").filter((part) => !part.startsWith(`${name}=`));
  return `${prefix}:${[...kept, ...(value === undefined ? [] : [`${name}=${value}`])].join(";")}`;
}

function epochOf(value: string, zone: string): number {
  if (value.endsWith("Z")) return Temporal.Instant.from(value).epochMilliseconds;
  return Temporal.PlainDateTime.from(value).toZonedDateTime(zone).epochMilliseconds;
}

function stamp({ epoch, isDay }: Slot, zone: string): string {
  const instant = Temporal.Instant.fromEpochMilliseconds(epoch);
  return compact(isDay ? instant.toZonedDateTimeISO(zone).toPlainDate().toString() : instant.toString());
}

function datesIn(line: string, zone: string): { name: string; epochs: number[] } | null {
  const [, name, parameters = "", values = ""] = line.match(/^(EXDATE|RDATE)((?:;[^:]*)?):(.*)$/) ?? [];
  if (name === undefined || parameters.includes("PERIOD")) return null;
  const lineZone = parameters.match(/TZID=([^;]+)/)?.[1] ?? zone;
  return { name, epochs: values.split(",").map((value) => epochOf(value, lineZone)) };
}

export class RepeatRules {
  constructor(
    private readonly lines: string[],
    readonly zone: string,
    private readonly isDay: boolean,
  ) {}

  get counts(): boolean {
    return this.lines.some((line) => field(line, "COUNT") !== undefined);
  }

  excluded(): number[] {
    return this.lines.flatMap((line) => {
      const dates = datesIn(line, this.zone);
      return dates?.name === "EXDATE" ? dates.epochs : [];
    });
  }

  before(slot: number): string[] {
    const last = this.isDay ? this.dayBefore(slot) : slot - MS_PER_SECOND;
    const until = stamp({ epoch: last, isDay: this.isDay }, this.zone);
    return this.lines.flatMap((line) => {
      if (line.startsWith("RRULE")) return [withField(withField(withField(line, "COUNT"), "UNTIL"), "UNTIL", until)];
      return this.dates(line, (epoch) => epoch < slot, (epoch) => epoch);
    });
  }

  from(slot: number, { skipped, cancelled, moved }: { skipped: number; cancelled: number[]; moved: (epoch: number) => number }): string[] {
    const lines = this.lines.flatMap((line) => {
      if (!line.startsWith("RRULE")) return this.dates(line, (epoch) => epoch >= slot, moved);
      const count = field(line, "COUNT");
      return [count === undefined ? line : withField(line, "COUNT", Math.max(1, Number(count) - skipped))];
    });
    return [...lines, ...this.dateLine("EXDATE", cancelled.map(moved))];
  }

  untilEndOfDay(): string[] {
    return this.lines.map((line) => {
      const until = line.startsWith("RRULE") ? field(line, "UNTIL") : undefined;
      if (until === undefined || !until.includes("T")) return line;
      const day = Temporal.Instant.fromEpochMilliseconds(epochOf(until, this.zone)).toZonedDateTimeISO(this.zone).startOfDay();
      return withField(line, "UNTIL", stamp({ epoch: day.add({ days: 1 }).epochMilliseconds - MS_PER_SECOND, isDay: false }, this.zone));
    });
  }

  private dates(line: string, keeps: (epoch: number) => boolean, moved: (epoch: number) => number): string[] {
    const dates = datesIn(line, this.zone);
    return dates === null ? [line] : this.dateLine(dates.name, dates.epochs.filter(keeps).map(moved));
  }

  private dateLine(name: string, epochs: number[]): string[] {
    if (epochs.length === 0) return [];
    const values = epochs.map((epoch) => stamp({ epoch, isDay: this.isDay }, this.zone)).join(",");
    return [`${name}${this.isDay ? ";VALUE=DATE" : ""}:${values}`];
  }

  private dayBefore(epoch: number): number {
    return Temporal.Instant.fromEpochMilliseconds(epoch).toZonedDateTimeISO(this.zone).subtract({ days: 1 }).epochMilliseconds;
  }
}
