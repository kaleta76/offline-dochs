import { act, cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("@/integrations/supabase/client", () => ({ supabase: { rpc: vi.fn(), from: vi.fn() } }));

import type { KioskRpc } from "@/lib/kiosk-api";
import { accessVersion, forMonthResponse } from "@/lib/__fixtures__/settings-fixtures";
import { kioskPunchLabeler } from "@/lib/kiosk-month";
import { overtimeCodeOf, parseTerminalConfig, terminalActions } from "@/lib/terminal-actions";
import { KioskMonth } from "./KioskMonth";

// Všetky hodnoty sú vymyslené (osobné číslo z radu 9000001 až 9000099, kľúč zariadenia a odtlačok karty).
const KEY = "ab".repeat(32);
const FP = "11".repeat(32);
const SAP = "9000001";
const NOW = new Date(2026, 10, 4, 14, 0); // streda 4. 11. 2026 14:00

const iso = (d: number, h: number, m: number, month = 10) =>
  new Date(2026, month, d, h, m).toISOString();
const punch = (
  id: number,
  d: number,
  h: number,
  m: number,
  direction: "IN" | "OUT",
  over = {},
) => ({
  id,
  code: "WORK",
  direction,
  client_time: iso(d, h, m),
  drift_minutes: 0,
  source: "terminal",
  voided: false,
  device_verification: "verified",
  ...over,
});

function plan() {
  const dayTypes: string[] = [];
  const expected: number[] = [];
  for (let d = 1; d <= 30; d++) {
    const wd = new Date(2026, 10, d).getDay();
    const holiday = d === 1 || d === 17;
    dayTypes.push(holiday ? (wd === 0 ? "SN" : "SP") : wd === 0 ? "VN" : wd === 6 ? "VV" : "PP");
    expected.push(!holiday && wd !== 0 && wd !== 6 ? 225 : 0);
  }
  return {
    month: "2026-11",
    version_id: accessVersion.id,
    employment_pct: 50,
    fund_id: 1,
    day_types: dayTypes,
    expected_min: expected,
    regime_ids: null,
    window_start_min: null,
    window_end_min: null,
  };
}

const monthResponse = (over: Record<string, unknown> = {}) => ({
  result: "ok",
  month: "2026-11",
  daily_fund: 7.5,
  settings: forMonthResponse("access"),
  plan: plan(),
  punches: [
    punch(1, 2, 8, 0, "IN"),
    punch(2, 2, 11, 45, "OUT"),
    punch(3, 3, 8, 0, "IN"),
    punch(4, 3, 12, 0, "OUT"),
  ],
  pending_voids: [],
  pending_corrections: [],
  ...over,
});

type Reply = { data: unknown; error: { message?: string; code?: string } | null; status?: number };
const reply = (data: unknown): Reply => ({ data, error: null, status: 200 });

/** Server podľa názvu funkcie; všetko, čo test neurčí, je výpadok spojenia. */
function server(
  handlers: Record<string, (args: Record<string, unknown>) => Reply | Promise<Reply>>,
) {
  const rpc = vi.fn(async (fn: string, args: Record<string, unknown>) => {
    const h = handlers[fn];
    if (!h) throw new TypeError("Failed to fetch");
    return h(args);
  });
  return rpc as unknown as KioskRpc & ReturnType<typeof vi.fn>;
}
const callsOf = (rpc: KioskRpc, fn: string) =>
  (rpc as unknown as ReturnType<typeof vi.fn>).mock.calls.filter((c) => c[0] === fn);

function mount(
  rpc: KioskRpc,
  over: {
    onBack?: () => void;
    onExit?: () => void;
    config?: ReturnType<typeof parseTerminalConfig>;
  } = {},
) {
  const onBack = over.onBack ?? vi.fn();
  const onExit = over.onExit ?? vi.fn();
  render(
    <KioskMonth
      deviceKey={KEY}
      identity={{ fp: FP }}
      sapId={SAP}
      onBack={onBack}
      onExit={onExit}
      rpc={rpc}
      now={() => NOW}
      {...(over.config !== undefined
        ? { actions: terminalActions(over.config), labelFor: kioskPunchLabeler(over.config) }
        : {})}
    />,
  );
  return { onBack, onExit };
}

const click = (name: string | RegExp) => fireEvent.click(screen.getByRole("button", { name }));
const key = (digits: string) => {
  for (const d of digits) fireEvent.click(screen.getByRole("button", { name: d }));
};

beforeEach(() => {
  vi.clearAllMocks();
});
afterEach(() => {
  cleanup();
  vi.useRealTimers();
});

describe("KioskMonth: prehľad mesiaca", () => {
  it("po načítaní ukáže fond, odpracované, saldo a koľko zostáva; číta sa aktuálny mesiac", async () => {
    const rpc = server({ kiosk_month: () => reply(monthResponse()) });
    mount(rpc);
    expect(await screen.findByTestId("month-summary")).toBeInTheDocument();
    expect(callsOf(rpc, "kiosk_month")[0]).toEqual([
      "kiosk_month",
      { _key: KEY, _fp: FP, _login_id: null, _month: null },
    ]);
    expect(screen.getByTestId("sum-fund")).toHaveTextContent("75:00");
    expect(screen.getByTestId("sum-worked")).toHaveTextContent("7:45");
    // 2. 11.: 225/225, 3. 11.: 240/225 → +15; dnes (4. 11.) je plný fond bez razenia → −225 (ako v aplikácii)
    expect(screen.getByTestId("sum-balance")).toHaveTextContent("−3:30");
    expect(screen.getByTestId("sum-left")).toHaveTextContent("67:15");
    expect(screen.getByText("Zostáva do konca mesiaca")).toBeInTheDocument();
    expect(screen.getByTestId("month-name")).toHaveTextContent(/november 2026/i);
    // dni s razením a dnešok, najnovší hore
    const rows = within(screen.getByTestId("month-days")).getAllByRole("row");
    expect(rows.map((r) => r.getAttribute("data-day")).filter(Boolean)).toEqual([
      "2026-11-04",
      "2026-11-03",
      "2026-11-02",
    ]);
    // upozornenie, že čísla sú orientačné a že neprítomnosti zadané len v HR sa tu nezobrazia
    expect(screen.getByTestId("month-notes")).toHaveTextContent(/orientačné/);
    expect(screen.getByTestId("month-notes")).toHaveTextContent(/PN/);
    // na kiosku nie je meno ani nič iné než osobné číslo
    expect(screen.getByText(SAP)).toBeInTheDocument();
  });

  it("mesiac bez HR Accessu: na kiosku nie je nič o HR ani o klientovi", async () => {
    mount(
      server({
        kiosk_month: () =>
          reply(monthResponse({ settings: forMonthResponse("terminal"), plan: null })),
      }),
    );
    await screen.findByTestId("month-summary");
    expect(screen.getByTestId("month-notes")).toHaveTextContent("vedúci mesiac uzavrie");
    expect(screen.getByTestId("month-notes")).not.toHaveTextContent(/HR|Access/);
  });

  it("čakajúce žiadosti sú vidieť a razenie, na ktoré čaká zneplatnenie, je označené", async () => {
    const rpc = server({
      kiosk_month: () =>
        reply(
          monthResponse({
            pending_voids: [2],
            pending_corrections: [
              { code: "DOCTOR", direction: "OUT", at_time: iso(3, 9, 0) },
              { code: "WORK", direction: "IN", at_time: iso(3, 10, 30) },
            ],
          }),
        ),
    });
    mount(rpc);
    const pending = await screen.findByTestId("month-pending");
    expect(pending).toHaveTextContent("Lekár 3.11. 09:00");
    expect(pending).toHaveTextContent("Príchod 3.11. 10:30");
    expect(screen.getByTestId("punch-2")).toHaveTextContent("čaká na zneplatnenie");
    // na toto razenie už žiadosť je: druhá sa neponúka
    expect(screen.queryByRole("button", { name: /Zneplatniť: Odchod 11:45/ })).toBeNull();
    expect(screen.getByRole("button", { name: /Zneplatniť: Odchod 12:00/ })).toBeInTheDocument();
  });

  it("minulý mesiac sa pýta explicitne na predchádzajúci mesiac", async () => {
    const october = {
      month: "2026-10",
      settings: { ...forMonthResponse("access"), month: "2026-10" },
      plan: null,
      punches: [],
    };
    const rpc = server({
      kiosk_month: (a) =>
        reply(a["_month"] === "2026-10-01" ? monthResponse(october) : monthResponse()),
    });
    mount(rpc);
    await screen.findByTestId("month-summary");
    click("Minulý mesiac");
    await waitFor(() =>
      expect(screen.getByTestId("month-name")).toHaveTextContent(/október 2026/i),
    );
    expect(callsOf(rpc, "kiosk_month")[1]?.[1]).toMatchObject({ _month: "2026-10-01" });
    expect(screen.getByTestId("month-empty")).toBeInTheDocument();
    expect(screen.getByText("Chýba do fondu")).toBeInTheDocument();
  });

  it("uzavretý mesiac nemá tlačidlá žiadostí a ukáže, že je uzavretý", async () => {
    const closure = {
      closed_at: "2026-12-02T08:00:00Z",
      pinned: true,
      daily_fund: 7.5,
      punches_count: 4,
      last_record_hash: null,
      result: null,
    };
    const rpc = server({
      kiosk_month: () => reply(monthResponse({ settings: forMonthResponse("access", closure) })),
    });
    mount(rpc);
    await screen.findByTestId("month-summary");
    expect(screen.getByTestId("month-notes")).toHaveTextContent("Mesiac je uzavretý");
    expect(screen.queryByRole("button", { name: /Zneplatniť/ })).toBeNull();
    expect(screen.queryByRole("button", { name: /Doplniť prerušenie/ })).toBeNull();
  });
});

describe("KioskMonth: chyby", () => {
  it("server bez migrácie 0031 ukáže, že časť nie je dostupná; razenie sa netýka", async () => {
    const rpc = server({
      kiosk_month: () => ({
        data: null,
        error: { message: "Could not find the function public.kiosk_month", code: "PGRST202" },
        status: 404,
      }),
    });
    mount(rpc);
    expect(await screen.findByTestId("month-error")).toHaveTextContent(/ešte nie je na serveri/);
    expect(screen.queryByTestId("month-summary")).toBeNull();
    expect(screen.getByRole("button", { name: "Skúsiť znova" })).toBeInTheDocument();
  });

  it("výpadok spojenia: hlásenie a „Skúsiť znova“ načíta znova", async () => {
    let up = false;
    const rpc = server({
      kiosk_month: () => {
        if (!up) throw new TypeError("Failed to fetch");
        return reply(monthResponse());
      },
    });
    mount(rpc);
    expect(await screen.findByTestId("month-error")).toHaveTextContent(/Spojenie so serverom/);
    up = true;
    click("Skúsiť znova");
    expect(await screen.findByTestId("month-summary")).toBeInTheDocument();
  });

  it("vypršané prihlásenie (not_valid) a odpoveď, ktorej kiosk nerozumie", async () => {
    mount(server({ kiosk_month: () => reply({ result: "not_valid" }) }));
    expect(await screen.findByTestId("month-error")).toHaveTextContent(/Prihlásenie vypršalo/);
    cleanup();
    mount(server({ kiosk_month: () => reply({ result: "ok", month: "2026-11" }) }));
    expect(await screen.findByTestId("month-error")).toHaveTextContent(/nerozumie/);
  });
});

describe("KioskMonth: zneplatnenie razenia", () => {
  it("dôvod zo zoznamu, potvrdenie a odoslanie: server dostane id razenia a dôvod", async () => {
    const rpc = server({
      kiosk_month: () => reply(monthResponse()),
      kiosk_void_request: () => reply({ result: "ok" }),
    });
    mount(rpc);
    await screen.findByTestId("month-summary");
    click(/Zneplatniť: Odchod 11:45/);
    expect(screen.getByTestId("void-summary")).toHaveTextContent("Odchod, 2.11. o 11:45");
    click("Dvojité razenie");
    expect(screen.getByText("Dôvod: Dvojité razenie")).toBeInTheDocument();
    click("Odoslať žiadosť");
    expect(await screen.findByTestId("void-result")).toHaveTextContent(
      /Zneplatnenie schváli vedúci/,
    );
    expect(callsOf(rpc, "kiosk_void_request")).toEqual([
      [
        "kiosk_void_request",
        { _key: KEY, _fp: FP, _login_id: null, _punch_id: 2, _reason: "Dvojité razenie" },
      ],
    ]);
    // „Môj mesiac“ načíta mesiac znova
    click("Môj mesiac");
    await screen.findByTestId("month-summary");
    expect(callsOf(rpc, "kiosk_month")).toHaveLength(2);
  });

  it("odmietnutie z databázy sa ukáže ako chyba a nič sa neodošle druhýkrát", async () => {
    const rpc = server({
      kiosk_month: () => reply(monthResponse()),
      kiosk_void_request: () => reply({ result: "too_old" }),
    });
    mount(rpc);
    await screen.findByTestId("month-summary");
    click(/Zneplatniť: Odchod 12:00/);
    click("Razil som omylom");
    click("Odoslať žiadosť");
    const res = await screen.findByTestId("void-result");
    expect(res).toHaveTextContent(/staršie ako 14 dní/);
    expect(res).toHaveClass("text-destructive");
    expect(callsOf(rpc, "kiosk_void_request")).toHaveLength(1);
  });

  it("výpadok spojenia pri odoslaní: hlásenie a dá sa to skúsiť znova", async () => {
    let up = false;
    const rpc = server({
      kiosk_month: () => reply(monthResponse()),
      kiosk_void_request: () => {
        if (!up) throw new TypeError("Failed to fetch");
        return reply({ result: "ok" });
      },
    });
    mount(rpc);
    await screen.findByTestId("month-summary");
    click(/Zneplatniť: Odchod 12:00/);
    click("Dvojité razenie");
    click("Odoslať žiadosť");
    expect(await screen.findByTestId("void-notice")).toHaveTextContent(/Spojenie so serverom/);
    up = true;
    click("Odoslať žiadosť");
    expect(await screen.findByTestId("void-result")).toHaveTextContent(/Zneplatnenie schváli/);
  });

  it("„Zrušiť“ vráti na mesiac bez odoslania", async () => {
    const rpc = server({ kiosk_month: () => reply(monthResponse()) });
    mount(rpc);
    await screen.findByTestId("month-summary");
    click(/Zneplatniť: Odchod 12:00/);
    click("Zrušiť");
    expect(await screen.findByTestId("month-summary")).toBeInTheDocument();
    expect(callsOf(rpc, "kiosk_void_request")).toHaveLength(0);
  });
});

describe("KioskMonth: prerušenie od – do", () => {
  async function toReason(rpc: KioskRpc, typeLabel = "Lekár") {
    mount(rpc);
    await screen.findByTestId("month-summary");
    click(/Doplniť prerušenie/);
    click(typeLabel);
    click("Dnes");
  }

  it("typ, deň, čas odchodu a návratu, dôvod: server dostane odchod s kódom a návrat do práce naraz", async () => {
    const rpc = server({
      kiosk_month: () => reply(monthResponse()),
      kiosk_correction_request: () => reply({ result: "ok" }),
    });
    await toReason(rpc);
    key("1000");
    expect(screen.getByTestId("interval-time")).toHaveTextContent("10:00");
    click("OK");
    key("1130");
    click("OK");
    click("Bol som mimo pracoviska");
    expect(screen.getByTestId("interval-summary")).toHaveTextContent(
      "Lekár, dnes od 10:00 do 11:30",
    );
    click("Odoslať žiadosť");
    expect(await screen.findByTestId("interval-result")).toHaveTextContent(/Opravu schváli vedúci/);
    expect(callsOf(rpc, "kiosk_correction_request")).toEqual([
      [
        "kiosk_correction_request",
        {
          _key: KEY,
          _fp: FP,
          _login_id: null,
          _items: [
            {
              code: "DOCTOR",
              direction: "OUT",
              at_time: new Date(2026, 10, 4, 10, 0).toISOString(),
            },
            { code: "WORK", direction: "IN", at_time: new Date(2026, 10, 4, 11, 30).toISOString() },
          ],
          _reason: "Bol som mimo pracoviska",
        },
      ],
    ]);
  });

  it("včera: čas sa vzťahuje na včerajší deň", async () => {
    const rpc = server({
      kiosk_month: () => reply(monthResponse()),
      kiosk_correction_request: () => reply({ result: "ok" }),
    });
    mount(rpc);
    await screen.findByTestId("month-summary");
    click(/Doplniť prerušenie/);
    click("Sprievod");
    click("Včera");
    key("1500");
    click("OK");
    key("1600");
    click("OK");
    click("Dohodnuté s vedúcim");
    click("Odoslať žiadosť");
    await screen.findByTestId("interval-result");
    const items = callsOf(rpc, "kiosk_correction_request")[0]![1]._items as Array<{
      at_time: string;
      code: string;
    }>;
    expect(items.map((i) => [i.code, i.at_time])).toEqual([
      ["FAMILY", new Date(2026, 10, 3, 15, 0).toISOString()],
      ["WORK", new Date(2026, 10, 3, 16, 0).toISOString()],
    ]);
  });

  it("čas v budúcnosti sa odmietne ešte na kiosku", async () => {
    const rpc = server({ kiosk_month: () => reply(monthResponse()) });
    await toReason(rpc);
    key("1500"); // je 14:00
    click("OK");
    expect(screen.getByTestId("interval-notice")).toHaveTextContent(/ešte nenastal/);
    expect(screen.getByTestId("interval").getAttribute("data-state")).toBe("from");
  });

  it("návrat nie je neskôr než odchod: odmietne sa a nič sa neodošle", async () => {
    const rpc = server({ kiosk_month: () => reply(monthResponse()) });
    await toReason(rpc);
    key("1000");
    click("OK");
    key("1000");
    click("OK");
    expect(screen.getByTestId("interval-notice")).toHaveTextContent(/Návrat musí byť neskôr/);
    expect(callsOf(rpc, "kiosk_correction_request")).toHaveLength(0);
  });

  it("neplatný čas (2575) nepustí ďalej", async () => {
    const rpc = server({ kiosk_month: () => reply(monthResponse()) });
    await toReason(rpc);
    key("2575");
    expect(screen.getByRole("button", { name: "OK" })).toBeDisabled();
  });

  it("odmietnutie servera (mesiac uzavretý) sa ukáže a dá sa vrátiť späť", async () => {
    const rpc = server({
      kiosk_month: () => reply(monthResponse()),
      kiosk_correction_request: () => reply({ result: "closed_month" }),
    });
    await toReason(rpc);
    key("1000");
    click("OK");
    key("1130");
    click("OK");
    click("Iný dôvod, vysvetlím vedúcemu");
    click("Odoslať žiadosť");
    const res = await screen.findByTestId("interval-result");
    expect(res).toHaveTextContent(/Mesiac je uzavretý/);
    expect(res).toHaveClass("text-destructive");
    expect(screen.queryByRole("button", { name: "Môj mesiac" })).toBeNull();
    click("Späť");
    expect(screen.getByTestId("interval").getAttribute("data-state")).toBe("confirm");
  });

  it("ponuka prerušení je z tlačidiel kiosku a neobsahuje prácu", async () => {
    const rpc = server({ kiosk_month: () => reply(monthResponse()) });
    mount(rpc);
    await screen.findByTestId("month-summary");
    click(/Doplniť prerušenie/);
    for (const l of ["Lekár", "Sprievod", "Služobná cesta", "Služobné vzdialenie", "Súkromne"])
      expect(screen.getByRole("button", { name: l })).toBeInTheDocument();
    expect(screen.queryByRole("button", { name: "Príchod" })).toBeNull();
    expect(screen.queryByRole("button", { name: "Odchod" })).toBeNull();
  });
});

describe("KioskMonth: samozatvorenie", () => {
  it("bez dotyku sa po minúte vráti na „priložte kartu“ (onExit)", async () => {
    vi.useFakeTimers({ shouldAdvanceTime: true });
    const rpc = server({ kiosk_month: () => reply(monthResponse()) });
    const { onExit } = mount(rpc);
    await screen.findByTestId("month-summary");
    await act(async () => {
      await vi.advanceTimersByTimeAsync(59_000);
    });
    expect(onExit).not.toHaveBeenCalled();
    await act(async () => {
      await vi.advanceTimersByTimeAsync(2_000);
    });
    expect(onExit).toHaveBeenCalledTimes(1);
  });

  it("dotyk odpočet predĺži", async () => {
    vi.useFakeTimers({ shouldAdvanceTime: true });
    const rpc = server({ kiosk_month: () => reply(monthResponse()) });
    const { onExit } = mount(rpc);
    await screen.findByTestId("month-summary");
    await act(async () => {
      await vi.advanceTimersByTimeAsync(50_000);
    });
    click("Minulý mesiac");
    await act(async () => {
      await vi.advanceTimersByTimeAsync(50_000);
    });
    expect(onExit).not.toHaveBeenCalled();
  });

  it("„Hotovo“ a „Späť“ volajú svoje funkcie", async () => {
    const rpc = server({ kiosk_month: () => reply(monthResponse()) });
    const { onExit, onBack } = mount(rpc);
    await screen.findByTestId("month-summary");
    click("Späť");
    expect(onBack).toHaveBeenCalledTimes(1);
    click("Hotovo");
    expect(onExit).toHaveBeenCalledTimes(1);
  });
});

describe("KioskMonth: tlačidlá a názvy z konfigurácie z Accessu (migrácia 0035)", () => {
  // Projekcia, ktorú kiosk dostane zo servera: Lekár a Školenie (kód TRAINING, ktorý aplikácia nepozná), bez Sprievodu a ostatných.
  const config = parseTerminalConfig(
    "2026.12.23.1800",
    {
      interruptions: [
        {
          code: 2,
          name: "Lekár",
          terminal_button: true,
          terminal_label: "Lekár",
          terminal_order: 1,
        },
        {
          code: 9,
          name: "Školenie",
          terminal_button: true,
          terminal_label: "Školenie",
          terminal_order: 2,
        },
        { code: 10, name: "Obed v práci" },
      ],
      terminal_code_map: [
        { code: "DOCTOR", interruption: 2 },
        { code: "TRAINING", interruption: 9 },
        { code: "CANTEEN", interruption: 10 },
      ],
    },
    3,
  );

  it("razenie s kódom z Accessu sa v mesiaci ukáže pod názvom, nie ako „TRAINING OUT“", async () => {
    const rpc = server({
      kiosk_month: () =>
        reply(
          monthResponse({
            punches: [
              punch(1, 2, 8, 0, "IN"),
              punch(2, 2, 10, 0, "OUT", { code: "TRAINING" }),
              punch(3, 2, 11, 0, "IN"),
              punch(4, 2, 12, 0, "OUT", { code: "CANTEEN" }),
            ],
          }),
        ),
    });
    mount(rpc, { config });
    await screen.findByTestId("month-summary");
    expect(screen.getByTestId("punch-2")).toHaveTextContent("Školenie");
    expect(screen.getByTestId("punch-4")).toHaveTextContent("Obed v práci");
    expect(document.body.textContent).not.toContain("TRAINING");
  });

  it("bez konfigurácie ostane doterajší zápis kódu", async () => {
    const rpc = server({
      kiosk_month: () =>
        reply(monthResponse({ punches: [punch(2, 2, 10, 0, "OUT", { code: "TRAINING" })] })),
    });
    mount(rpc);
    await screen.findByTestId("month-summary");
    expect(screen.getByTestId("punch-2")).toHaveTextContent("TRAINING OUT");
  });

  it("doplnenie prerušenia ponúka tlačidlá z konfigurácie a server dostane ich kód", async () => {
    const rpc = server({
      kiosk_month: () => reply(monthResponse()),
      kiosk_correction_request: () => reply({ result: "ok" }),
    });
    mount(rpc, { config });
    await screen.findByTestId("month-summary");
    click(/Doplniť prerušenie/);
    expect(screen.getByRole("button", { name: "Školenie" })).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "Lekár" })).toBeInTheDocument();
    expect(screen.queryByRole("button", { name: "Sprievod" })).toBeNull();
    expect(screen.queryByRole("button", { name: "Súkromne" })).toBeNull();

    click("Školenie");
    click("Dnes");
    key("1000");
    click("OK");
    key("1130");
    click("OK");
    click("Bol som mimo pracoviska");
    expect(screen.getByTestId("interval-summary")).toHaveTextContent(
      "Školenie, dnes od 10:00 do 11:30",
    );
    click("Odoslať žiadosť");
    await screen.findByTestId("interval-result");
    const [, args] = callsOf(rpc, "kiosk_correction_request")[0]!;
    expect((args as { _items: Array<{ code: string }> })._items.map((i) => i.code)).toEqual([
      "TRAINING",
      "WORK",
    ]);
  });

  it("nadčas sa ako prerušenie od – do neponúka, na kiosku tlačidlo ostáva", async () => {
    const withOvertime = parseTerminalConfig(
      "2026.12.28.1800",
      {
        interruptions: [
          { code: 2, name: "Lekár", terminal_button: true, terminal_order: 1 },
          { code: 3, name: "Nadčas", terminal_button: true, terminal_order: 2 },
        ],
        terminal_code_map: [
          { code: "DOCTOR", interruption: 2 },
          { code: "PRER3", interruption: 3 },
        ],
      },
      4,
    );
    expect(terminalActions(withOvertime).map((a) => a.label)).toContain("Nadčas");
    expect(overtimeCodeOf(withOvertime)).toBe("PRER3");
    mount(server({ kiosk_month: () => reply(monthResponse()) }), { config: withOvertime });
    await screen.findByTestId("month-summary");
    click(/Doplniť prerušenie/);
    expect(screen.getByRole("button", { name: "Lekár" })).toBeInTheDocument();
    expect(screen.queryByRole("button", { name: "Nadčas" })).toBeNull();
  });
});
