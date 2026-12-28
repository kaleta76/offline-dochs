import { act, cleanup, fireEvent, renderHook } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { useKioskIdle } from "./use-kiosk-idle";

describe("useKioskIdle", () => {
  beforeEach(() => {
    vi.useFakeTimers();
  });
  afterEach(() => {
    cleanup();
    vi.useRealTimers();
  });

  const show = () => {
    const onExit = vi.fn();
    renderHook(() =>
      useKioskIdle({ onExit, idleMs: 45_000, resultMs: 8_000, busy: false, showingResult: false }),
    );
    return onExit;
  };
  const wait = (ms: number) => act(() => void vi.advanceTimersByTime(ms));

  it("dotyk kdekoľvek na obrazovke začne odpočet odznova", () => {
    const onExit = show();
    wait(40_000);
    fireEvent.pointerDown(document.body);
    wait(40_000);
    expect(onExit).not.toHaveBeenCalled();
    wait(5_000);
    expect(onExit).toHaveBeenCalledTimes(1);
  });

  it("bez dotyku sa obrazovka zavrie po nastavenom čase", () => {
    const onExit = show();
    wait(45_000);
    expect(onExit).toHaveBeenCalledTimes(1);
  });
});
