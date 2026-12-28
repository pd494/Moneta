import { describe, expect, it } from "vitest";
import { RepeatRules } from "../../../src/worker/mcp/repeat-rules";

const ZONE = "America/New_York";
const at = (time: string) => Temporal.PlainDateTime.from(time).toZonedDateTime(ZONE).epochMilliseconds;
const SLOT = at("2027-01-18T10:00");
const unmoved = { skipped: 0, cancelled: [], moved: (epoch: number) => epoch };

describe("splitting a repeat in two", () => {
  it("ends the first part one second before the split, and keeps the end of the second", () => {
    const rules = new RepeatRules(["RRULE:FREQ=WEEKLY;UNTIL=20270301T145959Z;BYDAY=MO"], ZONE, false);
    expect(rules.before(SLOT)).toEqual(["RRULE:FREQ=WEEKLY;BYDAY=MO;UNTIL=20270118T145959Z"]);
    expect(rules.from(SLOT, unmoved)).toEqual(["RRULE:FREQ=WEEKLY;BYDAY=MO;UNTIL=20270301T145959Z"]);
  });

  it("gives the second part the rest of the count", () => {
    const rules = new RepeatRules(["RRULE:FREQ=WEEKLY;COUNT=10"], ZONE, false);
    expect(rules.before(SLOT)).toEqual(["RRULE:FREQ=WEEKLY;UNTIL=20270118T145959Z"]);
    expect(rules.from(SLOT, { ...unmoved, skipped: 2 })).toEqual(["RRULE:FREQ=WEEKLY;COUNT=8"]);
  });

  it("sorts the left-out dates into both parts, and moves the later ones along", () => {
    const rules = new RepeatRules(["RRULE:FREQ=WEEKLY", "EXDATE;TZID=America/New_York:20270111T100000,20270125T100000"], ZONE, false);
    expect(rules.before(SLOT)).toEqual(["RRULE:FREQ=WEEKLY;UNTIL=20270118T145959Z", "EXDATE:20270111T150000Z"]);
    const moved = rules.from(SLOT, { skipped: 0, cancelled: [at("2027-02-01T10:00")], moved: (epoch) => epoch + 3_600_000 });
    expect(moved).toEqual(["RRULE:FREQ=WEEKLY", "EXDATE:20270125T160000Z", "EXDATE:20270201T160000Z"]);
  });

  it("ends an all-day repeat on the day before", () => {
    const rules = new RepeatRules(["RRULE:FREQ=DAILY", "EXDATE;VALUE=DATE:20270120"], "UTC", true);
    const slot = Temporal.Instant.from("2027-01-18T00:00:00Z").epochMilliseconds;
    expect(rules.before(slot)).toEqual(["RRULE:FREQ=DAILY;UNTIL=20270117"]);
    expect(rules.from(slot, unmoved)).toEqual(["RRULE:FREQ=DAILY", "EXDATE;VALUE=DATE:20270120"]);
  });
});

describe("moving a repeat that ends", () => {
  it("moves the end along, so that it keeps its last occurrence and gets no new one", () => {
    const rules = new RepeatRules(["RRULE:FREQ=WEEKLY;UNTIL=20270301T150000Z", "EXDATE:20270125T150000Z"], ZONE, false);
    expect(rules.moved((epoch) => epoch + 24 * 3_600_000)).toEqual(["RRULE:FREQ=WEEKLY;UNTIL=20270302T150000Z", "EXDATE:20270126T150000Z"]);
  });
});
