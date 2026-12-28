import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const mocks = vi.hoisted(() => ({ from: vi.fn(), rpc: vi.fn() }));
vi.mock("@/integrations/supabase/client", () => ({
  supabase: { from: mocks.from, rpc: mocks.rpc },
}));
vi.mock("@/lib/auth", () => ({
  useAuth: () => ({ organization: { id: "org-1" }, session: { user: { id: "admin-1" } } }),
}));

import type { AdminPerson } from "@/lib/admin-overview";
import { resetKioskAdminStateForTests } from "@/lib/kiosk-admin";
import { KioskPunchAdmin } from "./KioskPunchAdmin";

const person = (id: string, sap: string | null): AdminPerson => ({
  id,
  sap_id: sap,
  department: null,
  manager_id: null,
  daily_fund: 7.5,
  organization_id: "org-1",
  roles: ["employee"],
});
// Vymyslené osobné čísla (rad 9000001 a ďalej), žiadne skutočné.
const PEOPLE = [
  person("u1", "9000001"), // aktívna karta
  person("u2", "9000002"), // PIN
  person("u3", "9000003"), // nič: bez možnosti razenia, keď má vypnuté razenie z aplikácie
  person("u4", "9000004"), // PIN zablokovaný do zrušenia
  person("u5", "9000005"), // kód na PIN vydaný
  person("u6", null), // bez osobného čísla, v zozname nie je
];

type Reply = { data: unknown; error: { message?: string; code?: string } | null; status?: number };
let overview: Record<string, unknown>;
let overviewMissing: boolean;
let writeReply: Reply;
let invite: Reply;
let client: QueryClient;

const baseOverview = () => ({
  kiosks: [],
  cards: [{ id: "card-1", user_id: "u1", assigned_at: "2026-12-15T11:00:00Z" }],
  revoked_cards: [],
  pin_users: ["u2", "u4"],
  options: { app_punch_default: false, pin_login: true },
  punch_options: [{ user_id: "u2", app_punch: true, changed_at: "2026-12-16T20:00:00Z" }],
  pin_locked: [{ user_id: "u4", until_reset: true }],
  pin_invites: [{ user_id: "u5", expires_at: "2026-12-17T20:00:00Z" }],
});

const writeCalls = () => mocks.rpc.mock.calls.filter(([fn]) => fn !== "kiosk_admin_overview");
const overviewCalls = () =>
  mocks.rpc.mock.calls.filter(([fn]) => fn === "kiosk_admin_overview").length;

const renderPanel = (people: AdminPerson[] = PEOPLE) => {
  client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return render(
    <QueryClientProvider client={client}>
      <KioskPunchAdmin people={people} />
    </QueryClientProvider>,
  );
};

/** Riadok tabuľky podľa osobného čísla. */
const rowOf = (sap: string) => {
  const cell = screen.getByText(sap, { selector: "td" });
  return within(cell.closest("tr") as HTMLElement);
};

beforeEach(() => {
  resetKioskAdminStateForTests();
  overview = baseOverview();
  overviewMissing = false;
  writeReply = { data: null, error: null, status: 200 };
  invite = { data: { code: "04817392", expires_at: "2026-12-17T21:00:00Z" }, error: null };
  mocks.from.mockReset();
  mocks.rpc.mockReset();
  mocks.rpc.mockImplementation(async (fn: string) => {
    if (fn === "kiosk_admin_overview") {
      if (overviewMissing)
        return { data: null, error: { code: "PGRST202", message: "Could not find the function" } };
      return { data: overview, error: null };
    }
    if (fn === "kiosk_pin_invite") return invite;
    return writeReply;
  });
  window.confirm = vi.fn(() => true);
});

afterEach(() => {
  cleanup();
});

describe("KioskPunchAdmin: zobrazenie", () => {
  it("databáza bez migrácie 0027 (bez poľa options): panel sa nezobrazí", async () => {
    const { options: _options, ...old } = baseOverview();
    void _options;
    overview = old;
    renderPanel();
    await waitFor(() => expect(overviewCalls()).toBe(1));
    expect(screen.queryByText("Razenie a kiosk PIN")).not.toBeInTheDocument();
  });

  it("chýbajúca funkcia prehľadu (0025): panel sa nezobrazí", async () => {
    overviewMissing = true;
    renderPanel();
    await waitFor(() => expect(mocks.from).toHaveBeenCalled());
    expect(screen.queryByText("Razenie a kiosk PIN")).not.toBeInTheDocument();
  });

  it("ukáže voľby organizácie a len zamestnancov s osobným číslom", async () => {
    renderPanel();
    expect(await screen.findByText("Razenie a kiosk PIN")).toBeInTheDocument();
    expect(screen.getByLabelText(/Prihlásenie PIN-om na kioskoch/)).toBeChecked();
    expect(screen.getByLabelText(/Predvolene sa smie raziť v aplikácii/)).not.toBeChecked();
    for (const sap of ["9000001", "9000002", "9000003", "9000004", "9000005"])
      expect(screen.getByText(sap, { selector: "td" })).toBeInTheDocument();
    expect(screen.queryByText(/Bez osobného čísla/)).not.toBeInTheDocument();
  });

  it("riadky ukážu voľbu (vlastná a predvolená), kartu, PIN, zámok a otvorený kód", async () => {
    renderPanel();
    await screen.findByText("Razenie a kiosk PIN");
    // u1: predvolené Nie, aktívna karta
    expect(rowOf("9000001").getByText("Nie")).toBeInTheDocument();
    expect(rowOf("9000001").getByText("(predvolené)")).toBeInTheDocument();
    expect(rowOf("9000001").getByText("Má aktívnu")).toBeInTheDocument();
    // u2: vlastná voľba Áno, má PIN
    expect(rowOf("9000002").getByText("Áno")).toBeInTheDocument();
    expect(rowOf("9000002").queryByText("(predvolené)")).not.toBeInTheDocument();
    expect(rowOf("9000002").getByText("Má PIN")).toBeInTheDocument();
    // u3: nič, bez možnosti razenia
    expect(rowOf("9000003").getByText("Nemá")).toBeInTheDocument();
    expect(rowOf("9000003").getByText("Bez možnosti razenia")).toBeInTheDocument();
    // u4: PIN zablokovaný do zrušenia
    expect(rowOf("9000004").getByText(/Zablokovaný, kým ho nezrušíte/)).toBeInTheDocument();
    expect(rowOf("9000004").getByRole("button", { name: /Zrušiť PIN 9000004/ })).toHaveTextContent(
      "Odblokovať (zrušiť PIN)",
    );
    // u5: kód vydaný
    expect(rowOf("9000005").getByText(/Kód vydaný, platí do/)).toBeInTheDocument();
    expect(
      rowOf("9000005").getByRole("button", { name: /Vydať kód na PIN 9000005/ }),
    ).toHaveTextContent("Nový kód");
  });

  it("upozornenie vymenuje zamestnancov bez možnosti razenia", async () => {
    renderPanel();
    await screen.findByText("Razenie a kiosk PIN");
    const warning = screen.getByText(/Bez možnosti razenia \(/);
    // u3 nemá nič, u4 má PIN zablokovaný do zrušenia a u5 len kód (ešte nemá PIN)
    expect(warning).toHaveTextContent("Bez možnosti razenia (3)");
    expect(warning).toHaveTextContent("9000003, 9000004, 9000005");
  });

  it("PIN zamestnanca, keď je prihlásenie PIN-om v organizácii vypnuté, sa nepočíta ako možnosť", async () => {
    overview = {
      ...baseOverview(),
      options: { app_punch_default: false, pin_login: false },
      punch_options: [],
    };
    renderPanel();
    await screen.findByText("Razenie a kiosk PIN");
    expect(rowOf("9000002").getByText("Bez možnosti razenia")).toBeInTheDocument();
  });
});

describe("KioskPunchAdmin: voľby organizácie", () => {
  it("zapnutie prihlásenia PIN-om volá kiosk_org_options_set a obnoví zoznamy", async () => {
    overview = { ...baseOverview(), options: { app_punch_default: false, pin_login: false } };
    renderPanel();
    const box = await screen.findByLabelText(/Prihlásenie PIN-om na kioskoch/);
    expect(box).not.toBeChecked();
    overview = { ...baseOverview(), options: { app_punch_default: false, pin_login: true } };
    fireEvent.click(box);
    expect(await screen.findByRole("status")).toHaveTextContent(/Prihlásenie PIN-om je zapnuté/);
    expect(writeCalls()).toEqual([
      ["kiosk_org_options_set", { _app_punch_default: null, _pin_login: true }],
    ]);
    await waitFor(() =>
      expect(screen.getByLabelText(/Prihlásenie PIN-om na kioskoch/)).toBeChecked(),
    );
    expect(overviewCalls()).toBe(2);
  });

  it("vypnutie predvolenej hodnoty pýta potvrdenie; pri zrušení sa nič nezapíše", async () => {
    overview = { ...baseOverview(), options: { app_punch_default: true, pin_login: true } };
    window.confirm = vi.fn(() => false);
    renderPanel();
    fireEvent.click(await screen.findByLabelText(/Predvolene sa smie raziť v aplikácii/));
    expect(window.confirm).toHaveBeenCalledTimes(1);
    expect(writeCalls()).toHaveLength(0);

    window.confirm = vi.fn(() => true);
    fireEvent.click(screen.getByLabelText(/Predvolene sa smie raziť v aplikácii/));
    await waitFor(() => expect(writeCalls()).toHaveLength(1));
    expect(writeCalls()[0]).toEqual([
      "kiosk_org_options_set",
      { _app_punch_default: false, _pin_login: null },
    ]);
  });

  it("zapnutie predvolenej hodnoty sa nepýta", async () => {
    renderPanel();
    fireEvent.click(await screen.findByLabelText(/Predvolene sa smie raziť v aplikácii/));
    await waitFor(() => expect(writeCalls()).toHaveLength(1));
    expect(window.confirm).not.toHaveBeenCalled();
    expect(writeCalls()[0]).toEqual([
      "kiosk_org_options_set",
      { _app_punch_default: true, _pin_login: null },
    ]);
  });

  it("chyba databázy sa ukáže správcovi a nič iné sa nezmení", async () => {
    writeReply = { data: null, error: { code: "42501", message: "permission denied" } };
    renderPanel();
    fireEvent.click(await screen.findByLabelText(/Prihlásenie PIN-om na kioskoch/));
    expect(await screen.findByRole("alert")).toHaveTextContent(/nemáte oprávnenie/);
    expect(overviewCalls()).toBe(1);
  });

  it("chýbajúca funkcia pri zápise (0027 nie je v databáze) dá zrozumiteľný text", async () => {
    writeReply = {
      data: null,
      error: { code: "PGRST202", message: "Could not find the function" },
    };
    renderPanel();
    fireEvent.click(await screen.findByLabelText(/Prihlásenie PIN-om na kioskoch/));
    expect(await screen.findByRole("alert")).toHaveTextContent(/migrácia 0027/);
  });
});

describe("KioskPunchAdmin: razenie z aplikácie po zamestnancoch", () => {
  it("zapnutie jednému volá app_punch_set s true", async () => {
    renderPanel();
    await screen.findByText("Razenie a kiosk PIN");
    fireEvent.click(
      rowOf("9000001").getByRole("button", { name: /Zapnúť razenie z aplikácie 9000001/ }),
    );
    await waitFor(() => expect(writeCalls()).toHaveLength(1));
    expect(writeCalls()[0]).toEqual(["app_punch_set", { _user: "u1", _allowed: true }]);
    expect(window.confirm).not.toHaveBeenCalled();
  });

  it("vypnutie pripravenému sa nepýta, vypnutie bez karty a PIN-u pýta potvrdenie", async () => {
    renderPanel();
    await screen.findByText("Razenie a kiosk PIN");
    // u2 má vlastné Áno a PIN
    fireEvent.click(
      rowOf("9000002").getByRole("button", { name: /Vypnúť razenie z aplikácie 9000002/ }),
    );
    await waitFor(() => expect(writeCalls()).toHaveLength(1));
    expect(window.confirm).not.toHaveBeenCalled();
    expect(writeCalls()[0]).toEqual(["app_punch_set", { _user: "u2", _allowed: false }]);
  });

  it("vypnutie bez možnosti raziť: pri odmietnutí potvrdenia sa nič nezapíše", async () => {
    overview = {
      ...baseOverview(),
      punch_options: [{ user_id: "u3", app_punch: true, changed_at: "2026-12-16T20:00:00Z" }],
    };
    window.confirm = vi.fn(() => false);
    renderPanel();
    await screen.findByText("Razenie a kiosk PIN");
    fireEvent.click(
      rowOf("9000003").getByRole("button", { name: /Vypnúť razenie z aplikácie 9000003/ }),
    );
    expect(window.confirm).toHaveBeenCalledTimes(1);
    expect((window.confirm as ReturnType<typeof vi.fn>).mock.calls[0]?.[0]).toMatch(
      /žiadnu možnosť raziť/,
    );
    expect(writeCalls()).toHaveLength(0);
    // nezostane to ticho: správca dostane vysvetlenie, prečo sa nič nezmenilo (aj keď prehliadač okno sám zavrie)
    expect(screen.getByRole("status")).toHaveTextContent(
      /ostalo zapnuté \(9000003\).*nemá aktívnu kartu ani použiteľný PIN/,
    );
  });
});

describe("KioskPunchAdmin: hromadné zmeny", () => {
  beforeEach(() => {
    // u1 karta (predvolené Nie), u2 PIN (vlastné Áno), u3 nič, u7 karta s vlastným Áno
    overview = {
      ...baseOverview(),
      options: { app_punch_default: true, pin_login: true },
      cards: [
        { id: "card-1", user_id: "u1", assigned_at: "2026-12-15T11:00:00Z" },
        { id: "card-7", user_id: "u7", assigned_at: "2026-12-15T12:00:00Z" },
      ],
      punch_options: [{ user_id: "u1", app_punch: false, changed_at: "2026-12-16T20:00:00Z" }],
      pin_locked: [],
      pin_users: ["u2"],
      pin_invites: [],
    };
  });
  const people = [...PEOPLE.slice(0, 5), person("u7", "9000007")];

  it("„Vybrať pripravených“ vyberie len tých, ktorí majú razenie z aplikácie zapnuté a kartu alebo PIN", async () => {
    renderPanel(people);
    await screen.findByText("Razenie a kiosk PIN");
    fireEvent.click(screen.getByRole("button", { name: "Vybrať pripravených na kiosk" }));
    // u1 už má vypnuté, u3, u4 a u5 nie sú pripravení; vyberú sa u2 a u7
    expect(screen.getByLabelText("Vybrať 9000002")).toBeChecked();
    expect(screen.getByLabelText("Vybrať 9000007")).toBeChecked();
    for (const sap of ["9000001", "9000003", "9000004", "9000005"])
      expect(screen.getByLabelText(`Vybrať ${sap}`)).not.toBeChecked();
    expect(
      screen.getByRole("button", { name: /Vypnúť razenie z aplikácie vybraným \(2\)/ }),
    ).toBeEnabled();
  });

  it("vypnutie vybraným volá app_punch_set_many s ich identifikátormi a výber po úspechu zmizne", async () => {
    writeReply = { data: 2, error: null, status: 200 };
    renderPanel(people);
    await screen.findByText("Razenie a kiosk PIN");
    fireEvent.click(screen.getByRole("button", { name: "Vybrať pripravených na kiosk" }));
    fireEvent.click(screen.getByRole("button", { name: /Vypnúť razenie z aplikácie vybraným/ }));
    expect(await screen.findByRole("status")).toHaveTextContent(
      "Razenie z aplikácie je vypnuté (2).",
    );
    expect(writeCalls()).toEqual([
      ["app_punch_set_many", { _users: ["u2", "u7"], _allowed: false }],
    ]);
    expect(window.confirm).not.toHaveBeenCalled();
    expect(screen.getByLabelText("Vybrať 9000002")).not.toBeChecked();
  });

  it("vypnutie aj nepripravenému pýta potvrdenie s počtom", async () => {
    window.confirm = vi.fn(() => false);
    renderPanel(people);
    await screen.findByText("Razenie a kiosk PIN");
    fireEvent.click(screen.getByLabelText("Vybrať 9000002"));
    fireEvent.click(screen.getByLabelText("Vybrať 9000003"));
    fireEvent.click(
      screen.getByRole("button", { name: /Vypnúť razenie z aplikácie vybraným \(2\)/ }),
    );
    expect(window.confirm).toHaveBeenCalledTimes(1);
    expect((window.confirm as ReturnType<typeof vi.fn>).mock.calls[0]?.[0]).toMatch(
      /^1 z vybraných/,
    );
    expect(writeCalls()).toHaveLength(0);
    expect(screen.getByRole("status")).toHaveTextContent(
      /ostalo zapnuté.*1 z vybraných nemá aktívnu kartu/,
    );
  });

  it("zapnutie vybraným sa nepýta a volá app_punch_set_many s true", async () => {
    writeReply = { data: 1, error: null, status: 200 };
    renderPanel(people);
    await screen.findByText("Razenie a kiosk PIN");
    fireEvent.click(screen.getByLabelText("Vybrať 9000001"));
    fireEvent.click(
      screen.getByRole("button", { name: /Zapnúť razenie z aplikácie vybraným \(1\)/ }),
    );
    await waitFor(() => expect(writeCalls()).toHaveLength(1));
    expect(writeCalls()[0]).toEqual(["app_punch_set_many", { _users: ["u1"], _allowed: true }]);
    expect(window.confirm).not.toHaveBeenCalled();
  });

  it("bez výberu sú hromadné tlačidlá vypnuté", async () => {
    renderPanel(people);
    await screen.findByText("Razenie a kiosk PIN");
    expect(
      screen.getByRole("button", { name: /Vypnúť razenie z aplikácie vybraným \(0\)/ }),
    ).toBeDisabled();
    expect(
      screen.getByRole("button", { name: /Zapnúť razenie z aplikácie vybraným \(0\)/ }),
    ).toBeDisabled();
  });

  it("viac ako 500 vybraných: tlačidlá sú vypnuté a ukáže sa dôvod", async () => {
    const many = Array.from({ length: 501 }, (_, i) => person(`m${i}`, String(9100000 + i)));
    overview = { ...baseOverview(), pin_locked: [], pin_invites: [] };
    renderPanel(many);
    await screen.findByText("Razenie a kiosk PIN");
    fireEvent.click(screen.getByLabelText("Vybrať všetkých"));
    expect(screen.getByRole("alert")).toHaveTextContent("najviac 500");
    expect(
      screen.getByRole("button", { name: /Vypnúť razenie z aplikácie vybraným \(501\)/ }),
    ).toBeDisabled();
    expect(writeCalls()).toHaveLength(0);
    // 501 riadkov sa vykresľuje ~4 až 5 s, čo je na hranici predvoleného limitu 5 s (v CI občas vyprší); dlhší limit len pre tento test
  }, 30_000);
});

describe("KioskPunchAdmin: kód na prvý PIN", () => {
  it("vydanie ukáže kód a platnosť v samostatnom okne, volá kiosk_pin_invite a „Skryť kód“ ho zmaže", async () => {
    renderPanel();
    await screen.findByText("Razenie a kiosk PIN");
    fireEvent.click(rowOf("9000003").getByRole("button", { name: /Vydať kód na PIN 9000003/ }));
    const box = await screen.findByRole("region", { name: "Kód na prvý PIN" });
    expect(box).toHaveTextContent("04817392");
    expect(box).toHaveTextContent("9000003");
    expect(box).toHaveTextContent(/Mám kód od správcu/);
    expect(mocks.rpc).toHaveBeenCalledWith("kiosk_pin_invite", { _user: "u3" });
    fireEvent.click(within(box).getByRole("button", { name: "Skryť kód" }));
    expect(screen.queryByText("04817392")).not.toBeInTheDocument();
    expect(screen.queryByRole("region", { name: "Kód na prvý PIN" })).not.toBeInTheDocument();
  });

  it("kód sa nedostane do vyrovnávacej pamäte dopytov ani do ďalšieho načítania", async () => {
    renderPanel();
    await screen.findByText("Razenie a kiosk PIN");
    fireEvent.click(rowOf("9000003").getByRole("button", { name: /Vydať kód na PIN 9000003/ }));
    await screen.findByRole("region", { name: "Kód na prvý PIN" });
    await waitFor(() => expect(overviewCalls()).toBe(2));
    const cached = JSON.stringify(
      client
        .getQueryCache()
        .getAll()
        .map((q) => q.state.data),
    );
    expect(cached).not.toContain("04817392");
  });

  it("nový kód nahradí starý a varovania sa ukážu, keď je PIN vypnutý v organizácii a zamestnanec razí v aplikácii", async () => {
    overview = {
      ...baseOverview(),
      options: { app_punch_default: true, pin_login: false },
      punch_options: [],
      pin_locked: [],
    };
    renderPanel();
    await screen.findByText("Razenie a kiosk PIN");
    fireEvent.click(rowOf("9000003").getByRole("button", { name: /Vydať kód na PIN 9000003/ }));
    const box = await screen.findByRole("region", { name: "Kód na prvý PIN" });
    expect(box).toHaveTextContent(/Prihlásenie PIN-om je vypnuté, kód na kiosku zatiaľ nefunguje/);
    expect(box).toHaveTextContent(/zapnuté razenie z aplikácie/);

    invite = { data: { code: "55501234", expires_at: "2026-12-17T22:00:00Z" }, error: null };
    fireEvent.click(rowOf("9000005").getByRole("button", { name: /Vydať kód na PIN 9000005/ }));
    await waitFor(() =>
      expect(screen.getByRole("region", { name: "Kód na prvý PIN" })).toHaveTextContent("55501234"),
    );
    expect(screen.queryByText("04817392")).not.toBeInTheDocument();
  });

  it("chyba pri vydaní (zamestnanec už má PIN) ukáže hlásenie databázy a žiadny kód", async () => {
    invite = {
      data: null,
      error: { code: "P0001", message: "Zamestnanec už má kiosk PIN. Najprv ho zrušte." },
    };
    renderPanel();
    await screen.findByText("Razenie a kiosk PIN");
    fireEvent.click(rowOf("9000003").getByRole("button", { name: /Vydať kód na PIN 9000003/ }));
    expect(await screen.findByRole("alert")).toHaveTextContent("Zamestnanec už má kiosk PIN");
    expect(screen.queryByRole("region", { name: "Kód na prvý PIN" })).not.toBeInTheDocument();
  });

  it("odpoveď s neplatným kódom sa nezobrazí", async () => {
    invite = { data: { code: "123", expires_at: "2026-12-17T21:00:00Z" }, error: null };
    renderPanel();
    await screen.findByText("Razenie a kiosk PIN");
    fireEvent.click(rowOf("9000003").getByRole("button", { name: /Vydať kód na PIN 9000003/ }));
    expect(await screen.findByRole("alert")).toBeInTheDocument();
    expect(screen.queryByRole("region", { name: "Kód na prvý PIN" })).not.toBeInTheDocument();
  });
});

describe("KioskPunchAdmin: zrušenie PIN-u a núdzové zapnutie", () => {
  it("zrušenie PIN-u pýta potvrdenie a volá kiosk_pin_reset", async () => {
    renderPanel();
    await screen.findByText("Razenie a kiosk PIN");
    window.confirm = vi.fn(() => false);
    fireEvent.click(rowOf("9000002").getByRole("button", { name: /Zrušiť PIN 9000002/ }));
    expect(writeCalls()).toHaveLength(0);
    window.confirm = vi.fn(() => true);
    fireEvent.click(rowOf("9000002").getByRole("button", { name: /Zrušiť PIN 9000002/ }));
    await waitFor(() => expect(writeCalls()).toHaveLength(1));
    expect(writeCalls()[0]).toEqual(["kiosk_pin_reset", { _user: "u2" }]);
    expect(await screen.findByRole("status")).toHaveTextContent(/PIN je zrušený/);
  });

  it("odblokovanie zablokovaného PIN-u je zrušenie PIN-u", async () => {
    renderPanel();
    await screen.findByText("Razenie a kiosk PIN");
    fireEvent.click(rowOf("9000004").getByRole("button", { name: /Zrušiť PIN 9000004/ }));
    await waitFor(() => expect(writeCalls()).toHaveLength(1));
    expect(writeCalls()[0]).toEqual(["kiosk_pin_reset", { _user: "u4" }]);
  });

  it("núdzové zapnutie pýta potvrdenie, volá app_punch_enable_all a ukáže počet", async () => {
    writeReply = { data: 5, error: null, status: 200 };
    renderPanel();
    await screen.findByText("Razenie a kiosk PIN");
    window.confirm = vi.fn(() => false);
    fireEvent.click(
      screen.getByRole("button", { name: /Núdzovo: zapnúť razenie z aplikácie všetkým/ }),
    );
    expect(writeCalls()).toHaveLength(0);
    window.confirm = vi.fn(() => true);
    fireEvent.click(
      screen.getByRole("button", { name: /Núdzovo: zapnúť razenie z aplikácie všetkým/ }),
    );
    expect(await screen.findByRole("status")).toHaveTextContent("zapnuté všetkým (5)");
    expect(writeCalls()).toEqual([["app_punch_enable_all", {}]]);
  });
});

describe("KioskPunchAdmin: prihlásenie mobilom (migrácia 0038)", () => {
  const withPhone = (on: boolean) => ({
    ...baseOverview(),
    options: { app_punch_default: false, pin_login: true, phone_login: on },
  });

  it("databáza bez 0038 voľbu neukáže", async () => {
    renderPanel();
    await screen.findByText("Razenie a kiosk PIN");
    expect(screen.queryByLabelText(/Prihlásenie mobilom na kioskoch/)).toBeNull();
  });

  it("zapnutie volá kiosk_phone_login_set", async () => {
    overview = withPhone(false);
    renderPanel();
    const box = await screen.findByLabelText(/Prihlásenie mobilom na kioskoch/);
    expect(box).not.toBeChecked();
    overview = withPhone(true);
    fireEvent.click(box);
    expect(await screen.findByRole("status")).toHaveTextContent(/Prihlásenie mobilom je zapnuté/);
    expect(writeCalls()).toEqual([["kiosk_phone_login_set", { _on: true }]]);
    await waitFor(() =>
      expect(screen.getByLabelText(/Prihlásenie mobilom na kioskoch/)).toBeChecked(),
    );
  });
});
