import { render, screen } from "@testing-library/react";
import { describe, expect, it, vi } from "vitest";
import { MonthTable } from "./MonthTable";
import type { MonthData } from "@/lib/month";

function punch(id: number, hour: number, voided: boolean) {
  return {
    id,
    code: "WORK",
    direction: id % 2 ? "IN" : "OUT",
    time: new Date(2026, 11, 16, hour, 0),
    drift: 0,
    source: "terminal",
    voided,
    voidPending: false,
    verification: "verified",
  };
}

const data = {
  unverifiedCount: 0,
  closedAt: null,
  maxDrift: 5,
  totals: { expected: 450, work: 0, credit: 0, total: 0, balance: 0 },
  days: [
    {
      key: "2026-12-16",
      date: new Date(2026, 11, 16),
      holiday: null,
      weekend: false,
      future: false,
      open: false,
      punches: [punch(1, 7, false), punch(2, 15, false), punch(3, 21, true)],
      workMin: 0,
      creditMin: 0,
      totalMin: 0,
      balanceMin: 0,
    },
  ],
} as unknown as MonthData;

describe("MonthTable: zneplatnené razenia", () => {
  it("v bežnom zobrazení ukáže zneplatnené razenie preškrtnuté a odkaz zneplatniť len pri platných", () => {
    render(<MonthTable data={data} onVoid={vi.fn()} />);
    const voided = screen.getByTitle("Razenie je zneplatnené a nepočíta sa");
    expect(voided.textContent).toContain("21:00");
    expect(voided.className).toContain("line-through");
    expect(screen.getAllByRole("button", { name: /Požiadať o zneplatnenie/ })).toHaveLength(2);
  });

  it("s hideVoided zneplatnené razenie nevykreslí a odkaz zneplatniť sa neukáže", () => {
    render(<MonthTable data={data} compact hideVoided />);
    expect(screen.getByText(/07:00/)).toBeTruthy();
    expect(screen.getByText(/15:00/)).toBeTruthy();
    expect(screen.queryByText(/21:00/)).toBeNull();
    expect(screen.queryByRole("button", { name: /zneplatnenie/i })).toBeNull();
    expect(screen.queryByText("zneplatniť")).toBeNull();
  });

  it("medzi razeniami je medzera, aby sa dlhý riadok zalomil (bez tlačidiel by inak pretekal a pri tlači sa orezal)", () => {
    render(<MonthTable data={data} compact hideVoided />);
    const cell = screen.getByText(/07:00/).closest("td");
    expect(cell?.textContent).toMatch(/07:00 Odchod 15:00/);
  });

  it("s hideVoided ostane aj bez onVoid deň bez razení, ak boli všetky zneplatnené", () => {
    const only = {
      ...data,
      days: [{ ...data.days[0], punches: [punch(3, 21, true)] }],
    } as unknown as MonthData;
    render(<MonthTable data={only} compact hideVoided />);
    expect(screen.getByText(/^St 16\./)).toBeTruthy();
    expect(screen.queryByText(/21:00/)).toBeNull();
  });
});

describe("MonthTable: razenie z klienta", () => {
  it("má značku a nedá sa zneplatniť", () => {
    const withClient = {
      ...data,
      days: [
        {
          ...data.days[0],
          punches: [punch(1, 7, false), { ...punch(2, 15, false), client: true }],
        },
      ],
    } as unknown as MonthData;
    render(<MonthTable data={withClient} onVoid={vi.fn()} />);
    expect(screen.getByText("z klienta")).toBeTruthy();
    expect(screen.getAllByRole("button", { name: /Požiadať o zneplatnenie/ })).toHaveLength(1);
  });
});

describe("MonthTable: dvojitý príchod", () => {
  const text = "dvojitý príchod, počíta sa prvý";
  it("upozorní len v dni, ktorý má druhý príchod", () => {
    const { unmount } = render(<MonthTable data={data} />);
    expect(screen.queryByText(text)).toBeNull();
    unmount();
    const twice = {
      ...data,
      days: [{ ...data.days[0], anomalies: ["DOUBLE_ARRIVAL"] }],
    } as unknown as MonthData;
    render(<MonthTable data={twice} />);
    expect(screen.getByText(text)).toBeTruthy();
  });
});

describe("MonthTable: nadčas", () => {
  it("pri dni s nadčasom ukáže text o príkaze", () => {
    const { unmount } = render(<MonthTable data={data} />);
    expect(screen.queryByText(/chýba príkaz/)).toBeNull();
    unmount();
    const withOvertime = {
      ...data,
      days: [{ ...data.days[0], overtimeNote: "chýba príkaz na nadčas" }],
    } as unknown as MonthData;
    render(<MonthTable data={withOvertime} />);
    expect(screen.getByText(/chýba príkaz/)).toBeTruthy();
  });
});

describe("MonthTable: okno práce", () => {
  const text = "práca sa počíta od 6:30 do 17:00";
  const withNote = (future: boolean) =>
    ({
      ...data,
      days: [{ ...data.days[0], windowNote: text, future }],
    }) as unknown as MonthData;
  it("ukáže poznámku v dni, kde okno orezalo prácu, nie v budúcom dni", () => {
    const { unmount } = render(<MonthTable data={withNote(false)} />);
    expect(screen.getByText(text)).toBeTruthy();
    unmount();
    render(<MonthTable data={withNote(true)} />);
    expect(screen.queryByText(text)).toBeNull();
  });
});

describe("MonthTable: fond a názvy kódov", () => {
  const withDays = (future: boolean) =>
    ({
      ...data,
      days: [{ ...data.days[0], future }],
    }) as unknown as MonthData;

  it("pri dokončenom mesiaci je pod tabuľkou „fond“ celého mesiaca, pri prebiehajúcom „fond do dnes“", () => {
    const { unmount } = render(<MonthTable data={withDays(false)} />);
    expect(screen.getByText(/^Spolu \(fond 7:30\)$/)).toBeTruthy();
    unmount();
    render(<MonthTable data={withDays(true)} />);
    expect(screen.getByText(/^Spolu \(fond do dnes 7:30\)$/)).toBeTruthy();
  });

  it("razenie s kódom z Accessu ukáže pod názvom, ak ho dodá labelFor, inak surový kód", () => {
    const skolenie = {
      ...data,
      days: [
        {
          ...data.days[0],
          punches: [{ ...punch(2, 10, false), code: "SKOLENIE", direction: "OUT" }],
        },
      ],
    } as unknown as MonthData;
    const { unmount } = render(<MonthTable data={skolenie} />);
    expect(screen.getByText(/SKOLENIE OUT/)).toBeTruthy();
    unmount();
    render(
      <MonthTable data={skolenie} labelFor={(code) => (code === "SKOLENIE" ? "Školenie" : code)} />,
    );
    expect(screen.queryByText(/SKOLENIE OUT/)).toBeNull();
    expect(screen.getByText(/Školenie/)).toBeTruthy();
  });
});

describe("MonthTable: razenie z klienta a deň upravený v HR", () => {
  const base = data.days[0]!;
  const client = (over = {}) => ({ ...punch(-1, 7, false), client: true, clientAt: "AT", ...over });
  const view = (punches: object[], day = {}) =>
    ({ ...data, days: [{ ...base, ...day, punches }] }) as unknown as MonthData;
  const button = () => screen.queryAllByRole("button", { name: /Požiadať o zneplatnenie/ });

  it("žiadosť nesie čas, kód a smer; bez podpory servera alebo po schválení sa neponúkne", () => {
    const onVoid = vi.fn();
    const { rerender } = render(<MonthTable data={view([client()])} onVoid={onVoid} />);
    button()[0]!.click();
    expect(onVoid.mock.calls[0]![0].client).toEqual({ at: "AT", code: "WORK", direction: "IN" });
    rerender(<MonthTable data={view([client({ clientAt: undefined })])} onVoid={onVoid} />);
    expect(button()).toHaveLength(0);
    rerender(<MonthTable data={view([client({ voidApproved: true })])} onVoid={onVoid} />);
    expect(button()).toHaveLength(0);
    expect(screen.getByText(/schválené, čaká na HR/)).toBeTruthy();
  });

  it("deň upravený v HR má označenie a neponúka žiadosti", () => {
    const punches = [
      { ...punch(-2, 8, false), hr: true, label: "Lekár" },
      { ...punch(1, 9, false), waiting: true },
    ];
    render(<MonthTable data={view(punches, { hrEdited: true })} onVoid={vi.fn()} />);
    expect(screen.getByTestId("hr-edited")).toBeTruthy();
    expect(screen.getByText(/Lekár/)).toBeTruthy();
    expect(screen.getByText(/HR ešte nezapočítalo/)).toBeTruthy();
    expect(button()).toHaveLength(0);
  });
});
