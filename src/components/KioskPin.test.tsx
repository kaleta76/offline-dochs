import { act, cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("@/integrations/supabase/client", () => ({ supabase: { rpc: vi.fn() } }));

import type { KioskRpc } from "@/lib/kiosk-api";
import type { OfflinePinKeyHandle } from "@/lib/kiosk-offline-key";
import { KioskPinFlow, PIN_IDLE_MS, PIN_RESULT_MS, type PinFlowKind } from "./KioskPin";

// Všetky hodnoty sú vymyslené (osobné čísla v rade 9000001 až 9000099, PIN-y a kódy len pre tento test).
const KEY = "ab".repeat(32);
const FP = "cd".repeat(32);
const SAP = "9000003";
const PIN = "264913";
const CODE = "48291657";
const LOGIN_ID = "00000000-0000-4000-8000-0000000000bb";

type Reply = { data: unknown; error: { message: string } | null; status?: number };
const reply = (data: unknown): Reply => ({ data, error: null, status: 200 });

function rpcReturning(...replies: Array<Reply | Error>) {
  const queue = [...replies];
  const fn = vi.fn(async () => {
    const r = queue.length > 1 ? queue.shift()! : queue[0]!;
    if (r instanceof Error) throw r;
    return r;
  });
  return fn as unknown as KioskRpc & ReturnType<typeof vi.fn>;
}

const press = (digits: string) => {
  for (const d of digits) fireEvent.click(screen.getByRole("button", { name: d }));
};
const ok = () => fireEvent.click(screen.getByRole("button", { name: "OK" }));
const okButton = () => screen.getByRole("button", { name: "OK" });
const display = () => screen.getByTestId("pin-display").textContent?.replace(/\s/g, "") ?? "";

function setup(
  kind: PinFlowKind,
  rpc: KioskRpc,
  extra: Partial<Parameters<typeof KioskPinFlow>[0]> = {},
) {
  const onLoggedIn = vi.fn();
  const onSwitch = vi.fn();
  const onExit = vi.fn();
  render(
    <KioskPinFlow
      kind={kind}
      deviceKey={KEY}
      onLoggedIn={onLoggedIn}
      onSwitch={onSwitch}
      onExit={onExit}
      rpc={rpc}
      {...extra}
    />,
  );
  return { onLoggedIn, onSwitch, onExit };
}

afterEach(() => {
  cleanup();
  vi.useRealTimers();
});

describe("KioskPinFlow: prihlásenie", () => {
  it("číslo, potom PIN: zavolá server a pri úspechu odovzdá vstupenku", async () => {
    const rpc = rpcReturning(
      reply({
        result: "ok",
        login_id: LOGIN_ID,
        sap_id: SAP,
        last_punch: { direction: "IN", code: "WORK", client_time: "2026-12-16T07:00:00Z" },
        expires_at: "2026-12-16T07:01:30Z",
      }),
    );
    const { onLoggedIn } = setup("login", rpc);

    expect(screen.getByText("Zadajte osobné číslo")).toBeInTheDocument();
    press(SAP);
    expect(display()).toBe(SAP);
    ok();
    expect(screen.getByText("Zadajte PIN")).toBeInTheDocument();
    press(PIN);
    ok();

    await waitFor(() => expect(onLoggedIn).toHaveBeenCalledTimes(1));
    expect(onLoggedIn).toHaveBeenCalledWith({
      loginId: LOGIN_ID,
      sapId: SAP,
      lastPunch: { direction: "IN", code: "WORK", clientTime: "2026-12-16T07:00:00Z" },
    });
    expect(rpc).toHaveBeenCalledTimes(1);
    expect(rpc).toHaveBeenCalledWith("kiosk_pin_login", { _key: KEY, _sap: SAP, _pin: PIN });
  });

  it("OK je vypnuté, kým číslo nemá 7 až 8 číslic a PIN 6 až 8; viac než 8 číslic sa nezadá", () => {
    setup("login", rpcReturning(reply({ result: "bad_login" })));
    press("123456");
    expect(okButton()).toBeDisabled();
    press("7");
    expect(okButton()).toBeEnabled();
    press("89999");
    expect(display()).toBe("12345678");
    fireEvent.click(screen.getByRole("button", { name: "Zmazať poslednú číslicu" }));
    expect(display()).toBe("1234567");

    ok();
    press("12345");
    expect(okButton()).toBeDisabled();
    press("6");
    expect(okButton()).toBeEnabled();
  });

  it("PIN je skrytý bodkami a dá sa na chvíľu ukázať; číslo je vždy vidieť", () => {
    setup("login", rpcReturning(reply({ result: "bad_login" })));
    press(SAP);
    expect(display()).toBe(SAP);
    expect(screen.queryByRole("button", { name: "Ukázať číslice" })).toBeNull();
    ok();
    press("2649");
    expect(display()).toBe("••••");
    fireEvent.click(screen.getByRole("button", { name: "Ukázať číslice" }));
    expect(display()).toBe("2649");
    fireEvent.click(screen.getByRole("button", { name: "Skryť číslice" }));
    expect(display()).toBe("••••");
  });

  it("zlé číslo alebo PIN: tá istá správa, obrazovka začne od čísla a nič nezostane v pamäti", async () => {
    const rpc = rpcReturning(reply({ result: "bad_login" }));
    const { onLoggedIn } = setup("login", rpc);
    press(SAP);
    ok();
    press(PIN);
    ok();

    expect(await screen.findByTestId("pin-notice")).toHaveTextContent(
      "Číslo alebo PIN nesedí, alebo je prihlásenie dočasne zablokované.",
    );
    expect(screen.getByText("Zadajte osobné číslo")).toBeInTheDocument();
    expect(display()).toBe("");
    expect(onLoggedIn).not.toHaveBeenCalled();
    // Po návrate na PIN je pole prázdne (starý PIN sa nezachoval).
    press(SAP);
    ok();
    expect(display()).toBe("");
  });

  it("vypnuté prihlásenie PIN-om: povie, že treba kartu", async () => {
    setup("login", rpcReturning(reply({ result: "disabled" })));
    press(SAP);
    ok();
    press(PIN);
    ok();
    expect(await screen.findByTestId("pin-notice")).toHaveTextContent(/nie je zapnuté/);
  });

  it("výpadok spojenia: povie to a nepredstiera, že PIN nesedí", async () => {
    setup("login", rpcReturning(new TypeError("Failed to fetch")));
    press(SAP);
    ok();
    press(PIN);
    ok();
    const notice = await screen.findByTestId("pin-notice");
    expect(notice).toHaveTextContent(/Server je nedostupný/);
    expect(notice).not.toHaveTextContent(/PIN nesedí/);
  });

  it("odpoveď po zatvorení obrazovky (priložená karta) nič neurobí", async () => {
    let resolve!: (r: Reply) => void;
    const rpc = vi.fn(
      () =>
        new Promise<Reply>((r) => {
          resolve = r;
        }),
    ) as unknown as KioskRpc;
    const { onLoggedIn } = setup("login", rpc);
    press(SAP);
    ok();
    press(PIN);
    ok();
    cleanup();
    await act(async () => {
      resolve(reply({ result: "ok", login_id: LOGIN_ID, sap_id: SAP, last_punch: null }));
    });
    expect(onLoggedIn).not.toHaveBeenCalled();
  });

  it("„Mám kód od správcu“ a „Zrušiť“ vedú tam, kam majú", () => {
    const { onSwitch, onExit } = setup("login", rpcReturning(reply({ result: "bad_login" })));
    fireEvent.click(screen.getByRole("button", { name: "Mám kód od správcu" }));
    expect(onSwitch).toHaveBeenCalledWith("enroll");
    fireEvent.click(screen.getByRole("button", { name: "Zrušiť" }));
    expect(onExit).toHaveBeenCalledTimes(1);
  });
});

describe("KioskPinFlow: prvý PIN podľa kódu od správcu", () => {
  function fillEnroll(pin2 = PIN) {
    press(SAP);
    ok();
    press(CODE);
    ok();
    press(PIN);
    ok();
    press(pin2);
    ok();
  }

  it("číslo, kód, PIN, PIN znova: pošle ich serveru a ponúkne prihlásenie", async () => {
    const rpc = rpcReturning(reply({ result: "ok" }));
    const { onSwitch } = setup("enroll", rpc);
    expect(screen.getByText(/Kód vám vydal správca/)).toBeInTheDocument();
    fillEnroll();

    expect(await screen.findByTestId("pin-success")).toHaveTextContent("PIN je nastavený.");
    expect(rpc).toHaveBeenCalledWith("kiosk_pin_enroll", {
      _key: KEY,
      _sap: SAP,
      _code: CODE,
      _pin: PIN,
    });
    fireEvent.click(screen.getByRole("button", { name: "Prihlásiť sa" }));
    expect(onSwitch).toHaveBeenCalledWith("login");
  });

  it("kód má presne 8 číslic a po úspechu v pamäti nič nezostane", async () => {
    const rpc = rpcReturning(reply({ result: "ok" }));
    setup("enroll", rpc);
    press(SAP);
    ok();
    press("4829165");
    expect(okButton()).toBeDisabled();
    press("7");
    expect(okButton()).toBeEnabled();
    ok();
    press(PIN);
    ok();
    press(PIN);
    ok();
    await screen.findByTestId("pin-success");
    expect(screen.queryByTestId("pin-display")).toBeNull();
    expect(document.body.textContent).not.toContain(PIN);
    expect(document.body.textContent).not.toContain(CODE);
  });

  it("dva rôzne PIN-y sa na server nepošlú", async () => {
    const rpc = rpcReturning(reply({ result: "ok" }));
    setup("enroll", rpc);
    fillEnroll("264914");
    expect(await screen.findByTestId("pin-notice")).toHaveTextContent(/PIN-y sa nezhodujú/);
    expect(rpc).not.toHaveBeenCalled();
    expect(screen.getByText("Vymyslite si nový PIN (6 až 8 číslic)")).toBeInTheDocument();
    expect(display()).toBe("");
  });

  it("príliš jednoduchý PIN: server ho odmietne, kód ostáva a človek zadáva len PIN znova", async () => {
    const rpc = rpcReturning(reply({ result: "bad_pin" }));
    setup("enroll", rpc);
    fillEnroll();
    expect(await screen.findByTestId("pin-notice")).toHaveTextContent(/príliš jednoduchý/);
    expect(screen.getByText("Vymyslite si nový PIN (6 až 8 číslic)")).toBeInTheDocument();
  });

  it("zlý alebo vypršaný kód: jedna správa, začiatok od čísla", async () => {
    const rpc = rpcReturning(reply({ result: "bad_login" }));
    setup("enroll", rpc);
    fillEnroll();
    expect(await screen.findByTestId("pin-notice")).toHaveTextContent(
      "Číslo alebo kód nesedí, alebo kód už neplatí. Požiadajte správcu o nový kód.",
    );
    expect(screen.getByText("Zadajte osobné číslo")).toBeInTheDocument();
  });

  it("po úspechu sa obrazovka sama zatvorí po vyčítaní hlásenia", async () => {
    vi.useFakeTimers();
    const rpc = rpcReturning(reply({ result: "ok" }));
    const { onExit } = setup("enroll", rpc);
    fillEnroll();
    await act(async () => {
      await vi.advanceTimersByTimeAsync(0);
    });
    expect(screen.getByTestId("pin-success")).toBeInTheDocument();
    act(() => {
      vi.advanceTimersByTime(PIN_RESULT_MS - 1);
    });
    expect(onExit).not.toHaveBeenCalled();
    act(() => {
      vi.advanceTimersByTime(2);
    });
    expect(onExit).toHaveBeenCalledTimes(1);
  });
});

describe("KioskPinFlow: nastavenie PIN-u držiteľom karty", () => {
  function fillSet(pin2 = PIN) {
    press(PIN);
    ok();
    press(pin2);
    ok();
  }

  it("PIN dvakrát: zavolá kiosk_pin_set s odtlačkom karty a ukáže osobné číslo", async () => {
    const rpc = rpcReturning(reply({ result: "ok" }));
    setup("set", rpc, { fp: FP, sapId: SAP });
    expect(screen.getByText(SAP)).toBeInTheDocument();
    fillSet();
    expect(await screen.findByTestId("pin-success")).toHaveTextContent("PIN je nastavený.");
    expect(rpc).toHaveBeenCalledWith("kiosk_pin_set", { _key: KEY, _fp: FP, _pin: PIN });
    // Číslo karty (UID) sem nikdy nechodí, len odtlačok.
    expect(JSON.stringify(rpc.mock.calls)).not.toMatch(/uid/i);
  });

  it("PIN už existuje: povie, že ho zruší správca", async () => {
    setup("set", rpcReturning(reply({ result: "already_set" })), { fp: FP, sapId: SAP });
    fillSet();
    expect(await screen.findByTestId("pin-success")).toHaveTextContent(/požiadajte správcu/);
  });

  it("príliš jednoduchý PIN a nerozpoznaná karta", async () => {
    setup("set", rpcReturning(reply({ result: "bad_pin" })), { fp: FP, sapId: SAP });
    fillSet();
    expect(await screen.findByTestId("pin-notice")).toHaveTextContent(/príliš jednoduchý/);
    cleanup();

    setup("set", rpcReturning(reply({ result: "unknown_card" })), { fp: FP, sapId: SAP });
    fillSet();
    expect(await screen.findByTestId("pin-notice")).toHaveTextContent(/Priložte kartu znova/);
  });
});

describe("KioskPinFlow: nečinnosť", () => {
  beforeEach(() => {
    vi.useFakeTimers();
  });

  it("po 30 s bez dotyku sa obrazovka zatvorí; každý dotyk čas obnoví", () => {
    const { onExit } = setup("login", rpcReturning(reply({ result: "bad_login" })));
    act(() => {
      vi.advanceTimersByTime(PIN_IDLE_MS - 1_000);
    });
    press("9");
    act(() => {
      vi.advanceTimersByTime(PIN_IDLE_MS - 1_000);
    });
    expect(onExit).not.toHaveBeenCalled();
    act(() => {
      vi.advanceTimersByTime(1_500);
    });
    expect(onExit).toHaveBeenCalledTimes(1);
  });
});

describe("KioskPinFlow: PIN bez siete (migrácia 0028)", () => {
  // Skutočný verejný kľúč nie je potrebný: zapečatenie ide cez WebCrypto, ktoré sa tu nahradí; testuje sa tok obrazovky
  // (čo sa pošle serveru, čo sa odovzdá, čo ostane v pamäti). Skutočné zapečatenie a rozpečatenie je v KioskScreenOfflinePin.test.tsx.
  let handle: OfflinePinKeyHandle;
  beforeEach(async () => {
    const pair = await crypto.subtle.generateKey(
      {
        name: "RSA-OAEP",
        modulusLength: 2048,
        publicExponent: new Uint8Array([1, 0, 1]),
        hash: "SHA-256",
      },
      true,
      ["encrypt", "decrypt"],
    );
    handle = { publicKey: pair.publicKey, keyId: "0123456789abcdef" };
  });

  function typeLogin() {
    press(SAP);
    ok();
    press(PIN);
    ok();
  }

  it("bez servera (`offline`) sa PIN rovno zapečatí a server sa nevolá; čitateľný PIN sa nikde neodovzdá", async () => {
    const rpc = rpcReturning(reply({ result: "bad_login" }));
    const onSealed = vi.fn();
    setup("login", rpc, { offlineKey: handle, offline: true, onSealed });
    expect(screen.getByTestId("pin-offline-hint")).toBeInTheDocument();
    expect(screen.queryByRole("button", { name: /Mám kód od správcu/ })).toBeNull();
    typeLogin();
    await waitFor(() => expect(onSealed).toHaveBeenCalledTimes(1));
    expect(rpc).not.toHaveBeenCalled();
    const arg = onSealed.mock.calls[0]![0];
    expect(arg.sapId).toBe(SAP);
    expect(arg.clientUuid).toMatch(/^[0-9a-f-]{36}$/);
    expect(arg.sealed).toHaveLength(344);
    expect(JSON.stringify(arg)).not.toContain(PIN);
  });

  it("keď server odpovie, PIN ide serveru; až po chybe spojenia sa zapečatí", async () => {
    const rpc = rpcReturning(new TypeError("Failed to fetch"));
    const onSealed = vi.fn();
    setup("login", rpc, { offlineKey: handle, onSealed });
    expect(screen.queryByTestId("pin-offline-hint")).toBeNull();
    expect(screen.getByRole("button", { name: /Mám kód od správcu/ })).toBeInTheDocument();
    typeLogin();
    await waitFor(() => expect(onSealed).toHaveBeenCalledTimes(1));
    expect(rpc).toHaveBeenCalledTimes(1);
    expect(screen.queryByTestId("pin-notice")).toBeNull();
  });

  it("zlý PIN podľa servera sa nezapečatí (server odpovedal, nie je dôvod odkladať)", async () => {
    const rpc = rpcReturning(reply({ result: "bad_login" }));
    const onSealed = vi.fn();
    setup("login", rpc, { offlineKey: handle, onSealed });
    typeLogin();
    expect(await screen.findByTestId("pin-notice")).toHaveTextContent(/Číslo alebo PIN nesedí/);
    expect(onSealed).not.toHaveBeenCalled();
  });

  it("bez verejného kľúča ostáva chyba spojenia chybou", async () => {
    const rpc = rpcReturning(new TypeError("Failed to fetch"));
    const onSealed = vi.fn();
    setup("login", rpc, { offlineKey: null, onSealed });
    typeLogin();
    expect(await screen.findByTestId("pin-notice")).toHaveTextContent(/Server je nedostupný/);
    expect(onSealed).not.toHaveBeenCalled();
  });

  it("nepodarené zapečatenie: hlásenie, nič sa neodovzdá a človek začne od čísla", async () => {
    const rpc = rpcReturning(reply({ result: "bad_login" }));
    const onSealed = vi.fn();
    const broken = { ...handle, publicKey: {} as CryptoKey };
    setup("login", rpc, { offlineKey: broken, offline: true, onSealed });
    typeLogin();
    expect(await screen.findByTestId("pin-notice")).toHaveTextContent(/Priložte kartu/);
    expect(onSealed).not.toHaveBeenCalled();
    expect(screen.getByText("Zadajte osobné číslo")).toBeInTheDocument();
    expect(display()).toBe("");
  });

  it("ostatné toky (kód od správcu, nastavenie PIN-u) sa nikdy nezapečatia", async () => {
    const rpc = rpcReturning(new TypeError("Failed to fetch"));
    const onSealed = vi.fn();
    setup("set", rpc, { offlineKey: handle, offline: true, onSealed, fp: FP, sapId: SAP });
    press(PIN);
    ok();
    press(PIN);
    ok();
    expect(await screen.findByTestId("pin-notice")).toHaveTextContent(/Server je nedostupný/);
    expect(onSealed).not.toHaveBeenCalled();
  });
});
