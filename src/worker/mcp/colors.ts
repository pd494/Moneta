export const COLORS = {
  grape: { eventColor: "3", hex: "#6F63D9" },
  lavender: { eventColor: "1", hex: "#8B9BE8" },
  blueberry: { eventColor: "9", hex: "#5496EE" },
  peacock: { eventColor: "7", hex: "#2E9FC4" },
  sage: { eventColor: "2", hex: "#5FB3A1" },
  basil: { eventColor: "10", hex: "#42B780" },
  banana: { eventColor: "5", hex: "#E8AA25" },
  tangerine: { eventColor: "6", hex: "#E07A2F" },
  tomato: { eventColor: "11", hex: "#D9493C" },
  flamingo: { eventColor: "4", hex: "#D9468A" },
  graphite: { eventColor: "8", hex: "#7C818E" },
} as const;

export type Color = keyof typeof COLORS;
export const COLOR_NAMES = Object.keys(COLORS) as Color[];

export function colorOfHex(hex: string): Color | undefined {
  return COLOR_NAMES.find((name) => COLORS[name].hex === hex.toUpperCase());
}
