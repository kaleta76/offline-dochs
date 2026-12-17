import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const mocks = vi.hoisted(() => ({ rpc: vi.fn(), provision: vi.fn() }));
vi.mock("@/integrations/supabase/client", () => ({ supabase: { rpc: mocks.rpc } }));
vi.mock("@/lib/accounts.functions", () => ({ provisionEmployees: mocks.provision }));
vi.mock("@/lib/auth", () => ({
  useAuth: () => ({
    organization: { id: "12345678-aaaa-bbbb-cccc-1234567890ab" },
    session: { user: { id: "admin-1" } },
  }),
}));

import { EmployeeAccess } from "./EmployeeAccess";

// Vymyslené osobné čísla a kódy, žiadne skutočné.
const ROWS = [
  {
    number: "9000001",
    status: "created",
    pin: "AAAA-BBBB-CCCC",
    expiresAt: 1_800_000_000_000,
    userId: "u1",
  },
  {
    number: "9000002",
    status: "created",
    pin: "DDDD-EEEE-FFFF",
    expiresAt: 1_800_000_000_000,
    userId: "u2",
  },
  { number: "9000003", status: "exists", userId: undefined },
  {
    number: "9000004",
    status: "reissued",
    pin: "GGGG-HHHH-JJJJ",
    expiresAt: 1_800_000_000_000,
    userId: "u4",
  },
];
// Režim „len kiosk“: server nevráti PIN do aplikácie.
const KIOSK_ROWS = [
  { number: "9000001", status: "created", userId: "u1" },
  { number: "9000002", status: "created", userId: "u2" },
  { number: "9000003", status: "exists", userId: undefined },
];

type Reply = { data: unknown; error: { message?: string; code?: string } | null };
let invites: Record<string, Reply>;
let appPunchReply: Reply;

beforeEach(() => {
  mocks.rpc.mockReset();
  mocks.provision.mockReset();
  mocks.provision.mockResolvedValue({ ok: true, rows: ROWS, organizationCode: "X" });
  invites = {
    u1: { data: { code: "04817392", expires_at: "2026-12-18T10:00:00Z" }, error: null },
    u2: { data: { code: "55501234", expires_at: "2026-12-18T10:00:00Z" }, error: null },
  };
  appPunchReply = { data: 2, error: null };
  mocks.rpc.mockImplementation(async (fn: string, args: { _user?: string }) => {
    if (fn === "kiosk_pin_invite") return invites[args._user ?? ""] ?? { data: null, error: null };
    if (fn === "app_punch_set_many") return appPunchReply;
    return { data: null, error: null };
  });
});

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
});

let client: QueryClient;
const renderAccess = () => {
  client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return render(
    <QueryClientProvider client={client}>
      <EmployeeAccess />
    </QueryClientProvider>,
  );
};

const fill = (numbers = "9000001\n9000002\n9000003\n9000004") => {
  fireEvent.change(screen.getByLabelText("Osobné čísla zamestnancov"), {
    target: { value: numbers },
  });
};
const chooseMode = (name: RegExp) => fireEvent.click(screen.getByRole("radio", { name }));
const issueButton = (name: RegExp) => screen.getByRole("button", { name });

// jsdom nepozná Blob.text().
const readBlob = (b: Blob) =>
  new Promise<string>((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () => resolve(String(reader.result));
    reader.onerror = () => reject(reader.error);
    reader.readAsText(b);
  });
const readBytes = (b: Blob) =>
  new Promise<ArrayBuffer>((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () => resolve(reader.result as ArrayBuffer);
    reader.onerror = () => reject(reader.error);
    reader.readAsArrayBuffer(b);
  });
const callsOf = (name: string) => mocks.rpc.mock.calls.filter(([fn]) => fn === name);
const captureCsv = () => {
  const blobs: Blob[] = [];
  URL.createObjectURL = vi.fn((b: Blob) => {
    blobs.push(b);
    return "blob:x";
  });
  URL.revokeObjectURL = vi.fn();
  vi.spyOn(HTMLAnchorElement.prototype, "click").mockImplementation(() => {});
  return blobs;
};

describe("EmployeeAccess: ako bude zamestnanec raziť", () => {
  it("predvolene len aplikácia: kód na kiosk sa nevydáva a stĺpec sa neukáže", async () => {
    renderAccess();
    expect(screen.getByRole("radio", { name: /Len v aplikácii/ })).toBeChecked();
    fill();
    fireEvent.click(issueButton(/Vydať PIN \(/));
    expect(await screen.findByText("AAAA-BBBB-CCCC")).toBeInTheDocument();
    expect(callsOf("kiosk_pin_invite")).toHaveLength(0);
    expect(callsOf("app_punch_set_many")).toHaveLength(0);
    expect(screen.queryByText("Kód na kiosk")).not.toBeInTheDocument();
    expect(mocks.provision).toHaveBeenCalledWith({
      data: { numbers: ["9000001", "9000002", "9000003", "9000004"], reset: false },
    });
  });

  it("aplikácia aj kiosk: kód dostanú len nové účty, razenie z aplikácie ostáva", async () => {
    renderAccess();
    fill();
    chooseMode(/V aplikácii aj na kiosku/);
    fireEvent.click(issueButton(/Vydať PIN a kód na kiosk \(/));
    expect(await screen.findByText("04817392")).toBeInTheDocument();
    expect(screen.getByText("55501234")).toBeInTheDocument();
    expect(screen.getByText("AAAA-BBBB-CCCC")).toBeInTheDocument();
    expect(screen.getByText("Kód na kiosk")).toBeInTheDocument();
    // „reissued“ (9000004) ani „exists“ (9000003) kód nedostanú.
    expect(callsOf("kiosk_pin_invite").map(([, a]) => (a as { _user: string })._user)).toEqual([
      "u1",
      "u2",
    ]);
    expect(callsOf("app_punch_set_many")).toHaveLength(0);
  });

  it("chyba jedného kódu nezastaví ostatné a ukáže sa pri riadku", async () => {
    invites["u1"] = {
      data: null,
      error: { code: "P0001", message: "Zamestnanec už má kiosk PIN. Najprv ho zrušte." },
    };
    renderAccess();
    fill();
    chooseMode(/V aplikácii aj na kiosku/);
    fireEvent.click(issueButton(/Vydať PIN a kód na kiosk \(/));
    expect(await screen.findByText("55501234")).toBeInTheDocument();
    expect(screen.getByText(/už má kiosk PIN/)).toBeInTheDocument();
    expect(screen.getByText("AAAA-BBBB-CCCC")).toBeInTheDocument();
  });

  it("len kiosk: server dostane kioskOnly a bez obnovy hesiel, PIN do aplikácie sa neukáže, razenie z aplikácie sa vypne", async () => {
    mocks.provision.mockResolvedValue({ ok: true, rows: KIOSK_ROWS, organizationCode: "X" });
    renderAccess();
    fill("9000001\n9000002\n9000003");
    fireEvent.click(screen.getByLabelText(/Obnoviť aj účty/));
    chooseMode(/Len na kiosku/);
    expect(screen.getByLabelText(/Obnoviť aj účty/)).toBeDisabled();
    fireEvent.click(issueButton(/Vydať kód na kiosk \(/));
    expect(await screen.findByText("04817392")).toBeInTheDocument();
    expect(screen.getByText("55501234")).toBeInTheDocument();
    expect(mocks.provision).toHaveBeenCalledWith({
      data: { numbers: ["9000001", "9000002", "9000003"], reset: false, kioskOnly: true },
    });
    expect(screen.queryByRole("columnheader", { name: "PIN" })).not.toBeInTheDocument();
    expect(screen.getByRole("columnheader", { name: "Kód na kiosk" })).toBeInTheDocument();
    await waitFor(() => expect(callsOf("app_punch_set_many")).toHaveLength(1));
    expect(callsOf("app_punch_set_many")[0]![1]).toEqual({
      _users: ["u1", "u2"],
      _allowed: false,
    });
    expect(screen.queryByText(/nepodarilo vypnúť/)).not.toBeInTheDocument();
  });

  it("len kiosk: ak sa razenie z aplikácie nepodarilo vypnúť, ukáže sa to pri novom účte", async () => {
    mocks.provision.mockResolvedValue({ ok: true, rows: KIOSK_ROWS, organizationCode: "X" });
    appPunchReply = {
      data: null,
      error: { code: "P0001", message: "Niektorý zamestnanec neexistuje v tejto organizácii." },
    };
    renderAccess();
    fill("9000001\n9000002\n9000003");
    chooseMode(/Len na kiosku/);
    fireEvent.click(issueButton(/Vydať kód na kiosk \(/));
    expect(await screen.findByText("04817392")).toBeInTheDocument();
    expect(await screen.findAllByText(/Razenie z aplikácie sa nepodarilo vypnúť/)).toHaveLength(2);
  });

  it("CSV pri aplikácii aj kiosku má stĺpec kod_kiosk a „Skryť“ kódy zahodí", async () => {
    const blobs = captureCsv();
    renderAccess();
    fill();
    chooseMode(/V aplikácii aj na kiosku/);
    fireEvent.click(issueButton(/Vydať PIN a kód na kiosk \(/));
    await screen.findByText("04817392");
    fireEvent.click(screen.getByRole("button", { name: /Stiahnuť CSV/ }));
    const text = await readBlob(blobs[0]!);
    expect(text).toContain("osobne_cislo;pin;platne_do;kod_kiosk");
    expect(text).toMatch(/9000001;AAAA-BBBB-CCCC;[^;]*;04817392/);
    expect(text).toMatch(/9000002;DDDD-EEEE-FFFF;[^;]*;55501234/);
    expect(text).toMatch(/9000004;GGGG-HHHH-JJJJ;[^;]*;\r\n/);
    expect(text).not.toContain("9000003");

    fireEvent.click(screen.getByRole("button", { name: /Skryť PIN-y/ }));
    await waitFor(() => expect(screen.queryByText("04817392")).not.toBeInTheDocument());
    expect(screen.queryByText("AAAA-BBBB-CCCC")).not.toBeInTheDocument();
  });

  it("CSV len pre kiosk má stĺpce osobne_cislo;kod_kiosk;platne_do a žiadny PIN", async () => {
    mocks.provision.mockResolvedValue({ ok: true, rows: KIOSK_ROWS, organizationCode: "X" });
    const blobs = captureCsv();
    renderAccess();
    fill("9000001\n9000002\n9000003");
    chooseMode(/Len na kiosku/);
    fireEvent.click(issueButton(/Vydať kód na kiosk \(/));
    await screen.findByText("04817392");
    fireEvent.click(screen.getByRole("button", { name: /Stiahnuť CSV s kódmi na kiosk/ }));
    const text = await readBlob(blobs[0]!);
    const lines = text.split("\r\n");
    expect(lines[0]).toBe("osobne_cislo;kod_kiosk;platne_do");
    expect(lines[1]).toMatch(/^9000001;04817392;.+$/);
    expect(lines[2]).toMatch(/^9000002;55501234;.+$/);
    expect(text).not.toContain("9000003");
  });

  it("CSV pri režime len aplikácia má pôvodné tri stĺpce a BOM", async () => {
    const blobs = captureCsv();
    renderAccess();
    fill();
    fireEvent.click(issueButton(/Vydať PIN \(/));
    await screen.findByText("AAAA-BBBB-CCCC");
    fireEvent.click(screen.getByRole("button", { name: /Stiahnuť CSV/ }));
    const text = await readBlob(blobs[0]!);
    // FileReader pri čítaní textu BOM odreže, preto sa nad bajtmi kontroluje zvlášť (Excel podľa neho pozná UTF-8).
    const bytes = new Uint8Array(await readBytes(blobs[0]!));
    expect([...bytes.slice(0, 3)]).toEqual([0xef, 0xbb, 0xbf]);
    expect(text.split("\r\n")[0]).toBe("osobne_cislo;pin;platne_do");
    expect(text).not.toContain("kod_kiosk");
  });

  it("po vydaní účtov sa obnoví zoznam zamestnancov aj prehľad kioskov", async () => {
    const spy = vi.spyOn(QueryClient.prototype, "invalidateQueries");
    renderAccess();
    fill();
    fireEvent.click(issueButton(/Vydať PIN \(/));
    await screen.findByText("AAAA-BBBB-CCCC");
    await waitFor(() => {
      expect(spy).toHaveBeenCalledWith(expect.objectContaining({ queryKey: ["people"] }));
      expect(spy).toHaveBeenCalledWith(
        expect.objectContaining({
          queryKey: ["kiosk-admin", "12345678-aaaa-bbbb-cccc-1234567890ab", "admin-1"],
        }),
      );
    });
  });
});
