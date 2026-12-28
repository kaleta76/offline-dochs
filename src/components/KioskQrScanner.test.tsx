import { act, cleanup, render, screen, waitFor } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const qr = vi.hoisted(() => ({ read: vi.fn() }));
vi.mock("jsqr", () => ({ default: qr.read }));

import { KioskQrScanner } from "./KioskQrScanner";

const stopTrack = vi.fn();
const stream = { getTracks: () => [{ stop: stopTrack }] } as unknown as MediaStream;
const camera = (getUserMedia: unknown) =>
  Object.defineProperty(navigator, "mediaDevices", {
    configurable: true,
    value: getUserMedia ? { getUserMedia } : undefined,
  });

describe("KioskQrScanner", () => {
  beforeEach(() => {
    stopTrack.mockReset();
    qr.read.mockReset();
    vi.spyOn(HTMLMediaElement.prototype, "play").mockResolvedValue(undefined);
    vi.spyOn(HTMLVideoElement.prototype, "videoWidth", "get").mockReturnValue(1280);
    vi.spyOn(HTMLVideoElement.prototype, "videoHeight", "get").mockReturnValue(720);
    vi.spyOn(HTMLCanvasElement.prototype, "getContext").mockReturnValue({
      drawImage: vi.fn(),
      getImageData: () => ({ data: new Uint8ClampedArray(4) }),
    } as unknown as never);
  });
  afterEach(() => {
    cleanup();
    vi.restoreAllMocks();
    camera(undefined);
  });

  it("cudzí QR odmietne, náš kód odovzdá raz a fotoaparát vypne", async () => {
    camera(vi.fn(async () => stream));
    qr.read
      .mockReturnValueOnce({ data: "https://example.test" })
      .mockReturnValue({ data: "DOCHADZKA-KIOSK:012345" });
    const onCode = vi.fn();
    render(<KioskQrScanner onCode={onCode} />);
    expect(await screen.findByText(/nie je kód z kiosku/)).toBeInTheDocument();
    await waitFor(() => expect(onCode).toHaveBeenCalledWith("012345"));
    await new Promise((r) => setTimeout(r, 400));
    expect(onCode).toHaveBeenCalledTimes(1);
    expect(stopTrack).toHaveBeenCalledTimes(1);
    expect(screen.getByRole("button", { name: "Zapnúť fotoaparát" })).toBeInTheDocument();
  });

  it("nepovolený a chýbajúci fotoaparát: vysvetlenie, ostávajú číslice", async () => {
    camera(vi.fn().mockRejectedValue(new DOMException("x", "NotAllowedError")));
    render(<KioskQrScanner onCode={vi.fn()} />);
    expect(await screen.findByText(/nie je povolený/)).toBeInTheDocument();
    cleanup();
    camera(undefined);
    render(<KioskQrScanner onCode={vi.fn()} />);
    expect(await screen.findByText(/nedá použiť/)).toBeInTheDocument();
  });

  it("odchod zo stránky vypne fotoaparát, aj keď povolenie príde až potom", async () => {
    let allow: (s: MediaStream) => void = () => undefined;
    camera(vi.fn(() => new Promise<MediaStream>((r) => (allow = r))));
    const view = render(<KioskQrScanner onCode={vi.fn()} />);
    view.unmount();
    await act(async () => allow(stream));
    expect(stopTrack).toHaveBeenCalledTimes(1);
  });
});
