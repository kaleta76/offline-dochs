import { act, renderHook } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { useAutoRetry } from "./auto-retry";

function advance(ms: number) {
  act(() => {
    vi.advanceTimersByTime(ms);
  });
}

describe("useAutoRetry", () => {
  beforeEach(() => vi.useFakeTimers());
  afterEach(() => vi.useRealTimers());

  it("does nothing while inactive", () => {
    const run = vi.fn();
    renderHook(() => useAutoRetry(false, 0, run));
    advance(120_000);
    expect(run).not.toHaveBeenCalled();
  });

  it("retries after the minimum delay and then with a doubling delay up to the maximum", () => {
    const run = vi.fn();
    const { rerender } = renderHook(({ attempt }) => useAutoRetry(true, attempt, run, 1000, 4000), {
      initialProps: { attempt: 1 },
    });
    advance(999);
    expect(run).not.toHaveBeenCalled();
    advance(1);
    expect(run).toHaveBeenCalledTimes(1);
    // the attempt fails: the attempt counter changes, the next delay is 2000 ms
    rerender({ attempt: 2 });
    advance(1999);
    expect(run).toHaveBeenCalledTimes(1);
    advance(1);
    expect(run).toHaveBeenCalledTimes(2);
    // next 4000 ms, then it stays at the maximum 4000 ms
    rerender({ attempt: 3 });
    advance(4000);
    expect(run).toHaveBeenCalledTimes(3);
    rerender({ attempt: 4 });
    advance(4000);
    expect(run).toHaveBeenCalledTimes(4);
  });

  it("does not start a second attempt before the running one has failed", () => {
    const run = vi.fn();
    renderHook(() => useAutoRetry(true, 1, run, 1000, 4000));
    advance(1000);
    expect(run).toHaveBeenCalledTimes(1);
    // no new failure, so no new attempt is scheduled
    advance(60_000);
    expect(run).toHaveBeenCalledTimes(1);
  });

  it("stops when the cause is gone and starts from the minimum delay when it returns", () => {
    const run = vi.fn();
    const { rerender } = renderHook(
      ({ active, attempt }) => useAutoRetry(active, attempt, run, 1000, 4000),
      {
        initialProps: { active: true, attempt: 1 },
      },
    );
    advance(1000);
    expect(run).toHaveBeenCalledTimes(1);
    rerender({ active: false, attempt: 1 });
    advance(60_000);
    expect(run).toHaveBeenCalledTimes(1);
    rerender({ active: true, attempt: 2 });
    advance(999);
    expect(run).toHaveBeenCalledTimes(1);
    advance(1);
    expect(run).toHaveBeenCalledTimes(2);
  });

  it("calls the latest run function", () => {
    const first = vi.fn();
    const second = vi.fn();
    const { rerender } = renderHook(({ run }) => useAutoRetry(true, 1, run, 1000, 4000), {
      initialProps: { run: first },
    });
    rerender({ run: second });
    advance(1000);
    expect(first).not.toHaveBeenCalled();
    expect(second).toHaveBeenCalledTimes(1);
  });
});
