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
import { KioskAdmin } from "./KioskAdmin";

const KIOSK_ID = "3f2c1a9e-5b7d-4e21-9a40-0c6d8f1b2a77";
const person = (id: string, sap: string | null): AdminPerson => ({
  id,
  sap_id: sap,
  department: null,
  manager_id: null,
  daily_fund: 7.5,
  organization_id: "org-1",
  roles: ["employee"],
});
const PEOPLE = [person("u1", "9000001"), person("u2", "9000002"), person("u3", null)];

type Reply = { data: unknown; error: { message?: string; code?: string } | null; status?: number };
let tables: Record<string, unknown>;
let readError: { message: string } | null;
/** Odpoveď na zápisy (kiosk_approve, card_assign, …); zoznamy idú cez RPC kiosk_admin_overview. */
let writeReply: Reply;
let writeReject: Error | null;
let overviewMissing: boolean;

const overviewReply = (): Reply => {
  if (overviewMissing)
    return { data: null, error: { code: "PGRST202", message: "Could not find the function" } };
  if (readError) return { data: null, error: readError };
  return {
    data: {
      kiosks: tables["kiosks"],
      cards: tables["employee_cards"],
      // Pole z migrácie 0026; test bez neho napodobňuje databázu len s 0025.
      ...(tables["revoked_cards"] ? { revoked_cards: tables["revoked_cards"] } : {}),
      pin_users: (tables["kiosk_pins"] as Array<{ user_id: string }>).map((p) => p.user_id),
      // Pole z migrácie 0027; bez neho test napodobňuje databázu len s 0026.
      ...(tables["options"] ? { options: tables["options"] } : {}),
    },
    error: null,
  };
};
const writeCalls = () => mocks.rpc.mock.calls.filter(([fn]) => fn !== "kiosk_admin_overview");
const overviewCalls = () =>
  mocks.rpc.mock.calls.filter(([fn]) => fn === "kiosk_admin_overview").length;

const query = (table: string) => {
  const q = {
    select: () => q,
    eq: () => q,
    order: () => q,
    limit: () => q,
    then: (ok: (v: unknown) => unknown, bad: (e: unknown) => unknown) =>
      Promise.resolve({
        data: readError ? null : (tables[table] ?? []),
        error: readError,
      }).then(ok, bad),
  };
  return q;
};

const renderAdmin = (people: AdminPerson[] = PEOPLE) =>
  render(
    <QueryClientProvider
      client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}
    >
      <KioskAdmin people={people} />
    </QueryClientProvider>,
  );

beforeEach(() => {
  resetKioskAdminStateForTests();
  readError = null;
  overviewMissing = false;
  writeReject = null;
  writeReply = { data: null, error: null, status: 200 };
  tables = {
    kiosks: [
      {
        id: KIOSK_ID,
        label: "Vchod A",
        status: "active",
        approved_at: "2026-12-15T10:00:00Z",
        last_seen_at: "2026-12-15T10:05:00Z",
        revoked_at: null,
      },
      {
        id: "old-kiosk",
        label: "Starý",
        status: "revoked",
        approved_at: "2026-12-01T10:00:00Z",
        last_seen_at: null,
        revoked_at: "2026-12-10T10:00:00Z",
      },
    ],
    employee_cards: [{ id: "card-1", user_id: "u1", assigned_at: "2026-12-15T11:00:00Z" }],
    kiosk_pins: [],
  };
  mocks.from.mockReset();
  mocks.from.mockImplementation((table: string) => query(table));
  mocks.rpc.mockReset();
  mocks.rpc.mockImplementation(async (fn: string) => {
    if (fn === "kiosk_admin_overview") return overviewReply();
    if (writeReject) throw writeReject;
    return writeReply;
  });
  window.confirm = vi.fn(() => true);
});

afterEach(() => {
  cleanup();
});

describe("KioskAdmin: zoznamy", () => {
  it("zoznamy prídu jedným POST dopytom (RPC), tabuľky sa nečítajú", async () => {
    renderAdmin();
    await screen.findByText("Vchod A");
    expect(overviewCalls()).toBe(1);
    expect(mocks.from).not.toHaveBeenCalled();
  });

  it("databáza bez migrácie 0025: zoznamy sa načítajú zálohou cez tabuľky", async () => {
    overviewMissing = true;
    renderAdmin();
    expect(await screen.findByText("Vchod A")).toBeInTheDocument();
    expect(mocks.from).toHaveBeenCalledWith("kiosks");
    expect(mocks.from).toHaveBeenCalledWith("employee_cards");
  });

  it("ukáže kiosky a aktívne karty s osobným číslom, nič iné o karte", async () => {
    renderAdmin();
    expect(await screen.findByText("Vchod A")).toBeInTheDocument();
    expect(screen.getByText(/Zrušený/)).toBeInTheDocument();
    const cardsTable = screen.getByText("Aktívne karty").parentElement!;
    expect(within(cardsTable).getByText("9000001")).toBeInTheDocument();
    expect(screen.queryByText("Zrušiť PIN", { exact: false })).toBeNull();
  });

  it("zrušený kiosk nemá tlačidlo na zrušenie, aktívny ho má", async () => {
    renderAdmin();
    await screen.findByText("Vchod A");
    expect(screen.getAllByRole("button", { name: "Zrušiť kiosk" })).toHaveLength(1);
  });

  it("pri chybe načítania zoznamov ostanú formuláre použiteľné", async () => {
    readError = { message: "Failed to fetch" };
    renderAdmin();
    expect(await screen.findByText(/nepodarilo načítať/)).toBeInTheDocument();
    fireEvent.change(screen.getByLabelText("Párovací kód kiosku"), { target: { value: "482913" } });
    fireEvent.change(screen.getByLabelText("Názov kiosku"), { target: { value: "Vchod B" } });
    fireEvent.click(screen.getByRole("button", { name: "Schváliť kiosk" }));
    await waitFor(() =>
      expect(mocks.rpc).toHaveBeenCalledWith("kiosk_approve", {
        _code: "482913",
        _label: "Vchod B",
      }),
    );
  });
});

describe("KioskAdmin: zrušené karty (migrácia 0026)", () => {
  const revoked = (id: string, user: string, day: number) => ({
    id,
    user_id: user,
    assigned_at: "2026-12-01T08:00:00Z",
    revoked_at: `2026-12-${String(day).padStart(2, "0")}T09:00:00Z`,
  });

  it("ukáže zrušené karty s osobným číslom a časmi, bez tlačidla na zrušenie, aktívne karty ostanú zvlášť", async () => {
    tables["revoked_cards"] = [revoked("card-9", "u2", 14), revoked("card-8", "u3", 12)];
    renderAdmin();
    await screen.findByText("Vchod A");
    const section = (await screen.findByText("Zrušené karty")).parentElement!;
    expect(within(section).getByText("9000002")).toBeInTheDocument();
    expect(within(section).getByText(/Bez osobného čísla/)).toBeInTheDocument();
    expect(within(section).getAllByRole("row")).toHaveLength(3);
    expect(within(section).queryByRole("button")).toBeNull();
    const active = screen.getByText("Aktívne karty").parentElement!;
    expect(within(active).getByText("9000001")).toBeInTheDocument();
    expect(within(active).queryByText("9000002")).toBeNull();
    expect(screen.getAllByRole("button", { name: /^Zrušiť kartu/ })).toHaveLength(1);
  });

  it("bez zrušených kariet (aj s databázou len s 0025) sekcia nie je", async () => {
    renderAdmin();
    await screen.findByText("Vchod A");
    expect(screen.queryByText("Zrušené karty")).toBeNull();
    cleanup();
    tables["revoked_cards"] = [];
    renderAdmin();
    await screen.findByText("Vchod A");
    expect(screen.queryByText("Zrušené karty")).toBeNull();
  });

  it("pri zálohe cez tabuľky (bez 0025) sekcia nie je a nič iné sa nerozbije", async () => {
    overviewMissing = true;
    tables["revoked_cards"] = [revoked("card-9", "u2", 14)];
    renderAdmin();
    await screen.findByText("Vchod A");
    expect(screen.queryByText("Zrušené karty")).toBeNull();
  });

  it("pri plnom zozname (100) upozorní, že sa ukazuje len posledných 100", async () => {
    tables["revoked_cards"] = Array.from({ length: 100 }, (_, i) => revoked(`card-${i}`, "u2", 14));
    renderAdmin();
    await screen.findByText("Vchod A");
    expect(await screen.findByText(/posledných 100 zrušených kariet/)).toBeInTheDocument();
    cleanup();
    tables["revoked_cards"] = Array.from({ length: 99 }, (_, i) => revoked(`card-${i}`, "u2", 14));
    renderAdmin();
    await screen.findByText("Zrušené karty");
    expect(screen.queryByText(/posledných 100/)).toBeNull();
  });

  it("zrušenie karty obnoví zoznamy (zrušená karta sa objaví v sekcii)", async () => {
    renderAdmin();
    fireEvent.click(await screen.findByRole("button", { name: "Zrušiť kartu 9000001" }));
    await waitFor(() =>
      expect(mocks.rpc).toHaveBeenCalledWith("card_revoke", { _card_id: "card-1" }),
    );
    await waitFor(() => expect(overviewCalls()).toBe(2));
  });
});

describe("KioskAdmin: schválenie kiosku", () => {
  it("tlačidlo sa odomkne až pri šesťčíselnom kóde a názve", async () => {
    renderAdmin();
    const button = await screen.findByRole("button", { name: "Schváliť kiosk" });
    expect(button).toBeDisabled();
    fireEvent.change(screen.getByLabelText("Párovací kód kiosku"), { target: { value: "48291" } });
    fireEvent.change(screen.getByLabelText("Názov kiosku"), { target: { value: "Vchod B" } });
    expect(button).toBeDisabled();
    fireEvent.change(screen.getByLabelText("Párovací kód kiosku"), {
      target: { value: "482 913" },
    });
    expect(button).toBeEnabled();
  });

  it("úspech: pošle kód bez medzier, vyčistí polia a obnoví zoznamy", async () => {
    writeReply = { data: KIOSK_ID, error: null, status: 200 };
    renderAdmin();
    await screen.findByText("Vchod A");
    const before = overviewCalls();
    fireEvent.change(screen.getByLabelText("Párovací kód kiosku"), {
      target: { value: "482 913" },
    });
    fireEvent.change(screen.getByLabelText("Názov kiosku"), { target: { value: " Vchod B " } });
    fireEvent.click(screen.getByRole("button", { name: "Schváliť kiosk" }));

    expect(await screen.findByText(/Kiosk je schválený/)).toBeInTheDocument();
    expect(mocks.rpc).toHaveBeenCalledWith("kiosk_approve", { _code: "482913", _label: "Vchod B" });
    expect(screen.getByLabelText("Párovací kód kiosku")).toHaveValue("");
    expect(screen.getByLabelText("Názov kiosku")).toHaveValue("");
    await waitFor(() => expect(overviewCalls()).toBeGreaterThan(before));
  });

  it("neplatný alebo vypršaný kód (NULL) sa ukáže ako chyba a polia ostanú", async () => {
    renderAdmin();
    await screen.findByText("Vchod A");
    fireEvent.change(screen.getByLabelText("Párovací kód kiosku"), { target: { value: "111111" } });
    fireEvent.change(screen.getByLabelText("Názov kiosku"), { target: { value: "Vchod B" } });
    fireEvent.click(screen.getByRole("button", { name: "Schváliť kiosk" }));
    expect(await screen.findByRole("alert")).toHaveTextContent(/Kód neplatí alebo vypršal/);
    expect(screen.getByLabelText("Párovací kód kiosku")).toHaveValue("111111");
  });

  it("hlásenie databázy (limit pokusov) sa ukáže správcovi", async () => {
    writeReply = {
      data: null,
      error: { message: "Príliš veľa neúspešných pokusov. Skúste to o hodinu.", code: "P0001" },
      status: 400,
    };
    renderAdmin();
    await screen.findByText("Vchod A");
    fireEvent.change(screen.getByLabelText("Párovací kód kiosku"), { target: { value: "111111" } });
    fireEvent.change(screen.getByLabelText("Názov kiosku"), { target: { value: "Vchod B" } });
    fireEvent.click(screen.getByRole("button", { name: "Schváliť kiosk" }));
    expect(await screen.findByText(/Príliš veľa neúspešných pokusov/)).toBeInTheDocument();
  });
});

describe("KioskAdmin: priradenie karty", () => {
  it("ponúka len zamestnancov s osobným číslom a pri úspechu povie komu", async () => {
    writeReply = { data: KIOSK_ID, error: null, status: 200 };
    renderAdmin();
    await screen.findByText("Vchod A");
    const select = screen.getByLabelText("Zamestnanec") as HTMLSelectElement;
    const labels = Array.from(select.options).map((o) => o.textContent);
    expect(labels.some((l) => l?.startsWith("9000001"))).toBe(true);
    expect(labels.some((l) => l?.startsWith("9000002"))).toBe(true);
    expect(labels.some((l) => l?.includes("Bez osobného čísla"))).toBe(false);

    const button = screen.getByRole("button", { name: "Priradiť kartu" });
    expect(button).toBeDisabled();
    fireEvent.change(screen.getByLabelText("Kód na priradenie karty"), {
      target: { value: "734 018" },
    });
    fireEvent.change(select, { target: { value: "u2" } });
    expect(button).toBeEnabled();
    fireEvent.click(button);

    expect(await screen.findByText(/Karta je priradená zamestnancovi 9000002/)).toBeInTheDocument();
    expect(mocks.rpc).toHaveBeenCalledWith("card_assign", { _code: "734018", _user: "u2" });
    expect(screen.getByLabelText("Kód na priradenie karty")).toHaveValue("");
  });

  it("databáza odmietne (dve aktívne karty): text sa ukáže a polia ostanú", async () => {
    writeReply = {
      data: null,
      error: {
        message: "Zamestnanec má už dve aktívne karty. Najprv jednu zrušte.",
        code: "P0001",
      },
      status: 400,
    };
    renderAdmin();
    await screen.findByText("Vchod A");
    fireEvent.change(screen.getByLabelText("Kód na priradenie karty"), {
      target: { value: "734018" },
    });
    fireEvent.change(screen.getByLabelText("Zamestnanec"), { target: { value: "u1" } });
    fireEvent.click(screen.getByRole("button", { name: "Priradiť kartu" }));
    expect(await screen.findByText(/už dve aktívne karty/)).toBeInTheDocument();
    expect(screen.getByLabelText("Kód na priradenie karty")).toHaveValue("734018");
  });

  it("pri výpadku spojenia ukáže zrozumiteľnú vetu, nie technický výpis", async () => {
    writeReject = new TypeError("Failed to fetch");
    renderAdmin();
    await screen.findByText("Vchod A");
    fireEvent.change(screen.getByLabelText("Kód na priradenie karty"), {
      target: { value: "734018" },
    });
    fireEvent.change(screen.getByLabelText("Zamestnanec"), { target: { value: "u1" } });
    fireEvent.click(screen.getByRole("button", { name: "Priradiť kartu" }));
    const alert = await screen.findByRole("alert");
    expect(alert).toHaveTextContent("Spojenie so serverom zlyhalo");
    expect(alert).not.toHaveTextContent("Failed to fetch");
  });
});

describe("KioskAdmin: zrušenia", () => {
  it("zrušenie karty vyžaduje potvrdenie", async () => {
    renderAdmin();
    await screen.findByText("Vchod A");
    window.confirm = vi.fn(() => false);
    fireEvent.click(screen.getByRole("button", { name: "Zrušiť kartu 9000001" }));
    expect(writeCalls()).toHaveLength(0);

    window.confirm = vi.fn(() => true);
    fireEvent.click(screen.getByRole("button", { name: "Zrušiť kartu 9000001" }));
    await waitFor(() =>
      expect(mocks.rpc).toHaveBeenCalledWith("card_revoke", { _card_id: "card-1" }),
    );
    expect(await screen.findByText(/Karta je zrušená/)).toBeInTheDocument();
  });

  it("zrušenie kiosku vyžaduje potvrdenie a volá kiosk_revoke", async () => {
    renderAdmin();
    await screen.findByText("Vchod A");
    window.confirm = vi.fn(() => false);
    fireEvent.click(screen.getByRole("button", { name: "Zrušiť kiosk" }));
    expect(writeCalls()).toHaveLength(0);

    window.confirm = vi.fn(() => true);
    fireEvent.click(screen.getByRole("button", { name: "Zrušiť kiosk" }));
    await waitFor(() =>
      expect(mocks.rpc).toHaveBeenCalledWith("kiosk_revoke", { _id: KIOSK_ID, _reason: null }),
    );
    expect(await screen.findByText("Kiosk je zrušený.")).toBeInTheDocument();
  });

  it("zrušenie PIN-u sa ponúka len zamestnancovi, ktorý ho má", async () => {
    tables["kiosk_pins"] = [{ user_id: "u2" }];
    renderAdmin();
    const button = await screen.findByRole("button", { name: "Zrušiť PIN 9000002" });
    fireEvent.click(button);
    await waitFor(() => expect(mocks.rpc).toHaveBeenCalledWith("kiosk_pin_reset", { _user: "u2" }));
    expect(screen.queryByRole("button", { name: "Zrušiť PIN 9000001" })).toBeNull();
  });

  it("po migrácii 0027 PIN-y spravuje panel „Razenie a kiosk PIN“, starý zoznam sa neukáže", async () => {
    tables["kiosk_pins"] = [{ user_id: "u2" }];
    tables["options"] = { app_punch_default: true, pin_login: false };
    renderAdmin();
    await screen.findByText("Vchod A");
    expect(screen.queryByRole("button", { name: "Zrušiť PIN 9000002" })).toBeNull();
    expect(screen.queryByText("Kiosk PIN")).toBeNull();
  });
});
