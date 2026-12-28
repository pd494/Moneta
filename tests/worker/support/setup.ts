import { afterEach, expect, vi } from "vitest";
import { answerProviderCall, resetProviders } from "./providers";

vi.spyOn(globalThis, "fetch").mockImplementation(answerProviderCall);

afterEach(() => {
  expect(resetProviders(), "unexpected provider calls").toEqual([]);
});
