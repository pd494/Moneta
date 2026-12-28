import { LocalTime, type Due } from "./protocol";

function minute(time: Temporal.PlainDateTime): LocalTime {
  return LocalTime.parse(time.toString({ smallestUnit: "minute" }));
}

export class Zone {
  constructor(readonly id: string) {}

  static isDay(time: LocalTime): boolean {
    return !time.includes("T");
  }

  static plus(time: LocalTime, duration: Temporal.DurationLike): LocalTime {
    const moved = Temporal.PlainDateTime.from(time).add(duration);
    const isMidnight = moved.hour === 0 && moved.minute === 0;
    return Zone.isDay(time) && isMidnight ? LocalTime.parse(moved.toPlainDate().toString()) : minute(moved);
  }

  static between(from: LocalTime, to: LocalTime): Temporal.Duration {
    return Temporal.PlainDateTime.from(from).until(Temporal.PlainDateTime.from(to));
  }

  instant(time: LocalTime): string {
    return this.zoned(time).toInstant().toString();
  }

  local(instant: string | number): LocalTime {
    const exact = typeof instant === "number" ? Temporal.Instant.fromEpochMilliseconds(instant) : Temporal.Instant.from(instant);
    return minute(exact.toZonedDateTimeISO(this.id).toPlainDateTime());
  }

  minutesBetween(from: LocalTime, to: LocalTime): number {
    return this.zoned(from).until(this.zoned(to)).total("minutes");
  }

  due(time: LocalTime): Due {
    return Zone.isDay(time) ? { day: time } : { at: this.zoned(time).epochMilliseconds };
  }

  now(): LocalTime {
    return minute(Temporal.Now.plainDateTimeISO(this.id));
  }

  private zoned(time: LocalTime): Temporal.ZonedDateTime {
    return Temporal.PlainDateTime.from(time).toZonedDateTime(this.id);
  }
}
