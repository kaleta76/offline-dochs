import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const mocks = vi.hoisted(() => ({ rpc: vi.fn(), provision: vi.fn() }));
vi.mock("@/integrations/supabase/client", () => ({ supabase: { rpc: mocks.rpc } }));
vi.mock("@/lib/accounts.functions", () => ({ provisionEmployees: mocks.provision }));
vi.mock("@/lib/auth", () => ({
  useAuth: () => ({ organization: { id: "12345678-aaaa-bbbb-cccc-1234567890ab" } }),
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

let invites: Record<string, { data: unknown; error: { message?: string; code?: string } | null }>;

beforeEach(() => {
  mocks.rpc.mockReset();
  mocks.provision.mockReset();
  mocks.provision.mockResolvedValue({ ok: true, rows: ROWS, organizationCode: "X" });
  invites = {
    u1: { data: { code: "04817392", expires_at: "2026-12-18T10:00:00Z" }, error: null },
    u2: { data: { code: "55501234", expires_at: "2026-12-18T10:00:00Z" }, error: null },
  };
  mocks.rpc.mockImplementation(async (fn: string, args: { _user?: string }) => {
    if (fn === "kiosk_pin_invite") return invites[args._user ?? ""] ?? { data: null, error: null };
    return { data: null, error: null };
  });
});

afterEach(() => {
  cleanup();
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

const fill = () => {
  fireEvent.change(screen.getByLabelText("Osobné čísla zamestnancov"), {
    target: { value: "9000001\n9000002\n9000003\n9000004" },
  });
};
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
const inviteCalls = () => mocks.rpc.mock.calls.filter(([fn]) => fn === "kiosk_pin_invite");

describe("EmployeeAccess: kód na kiosk PIN", () => {
  it("bez zaškrtnutia sa kód na kiosk nevydáva a stĺpec sa neukáže", async () => {
    renderAccess();
    fill();
    fireEvent.click(screen.getByRole("button", { name: /Vydať PIN/ }));
    expect(await screen.findByText("AAAA-BBBB-CCCC")).toBeInTheDocument();
    expect(inviteCalls()).toHaveLength(0);
    expect(screen.queryByText("Kód na kiosk")).not.toBeInTheDocument();
  });

  it("po zaškrtnutí dostanú kód len nové účty, existujúci sa preskočí", async () => {
    renderAccess();
    fill();
    fireEvent.click(screen.getByLabelText(/Vydať aj kód na kiosk PIN/));
    fireEvent.click(screen.getByRole("button", { name: /Vydať PIN/ }));
    expect(await screen.findByText("04817392")).toBeInTheDocument();
    expect(screen.getByText("55501234")).toBeInTheDocument();
    expect(screen.getByText("Kód na kiosk")).toBeInTheDocument();
    expect(inviteCalls().map(([, args]) => (args as { _user: string })._user)).toEqual([
      "u1",
      "u2",
    ]);
  });

  it("chyba jedného kódu nezastaví ostatné a ukáže sa pri riadku", async () => {
    invites["u1"] = {
      data: null,
      error: { code: "P0001", message: "Zamestnanec už má kiosk PIN. Najprv ho zrušte." },
    };
    renderAccess();
    fill();
    fireEvent.click(screen.getByLabelText(/Vydať aj kód na kiosk PIN/));
    fireEvent.click(screen.getByRole("button", { name: /Vydať PIN/ }));
    expect(await screen.findByText("55501234")).toBeInTheDocument();
    expect(screen.getByText(/už má kiosk PIN/)).toBeInTheDocument();
    expect(screen.getByText("AAAA-BBBB-CCCC")).toBeInTheDocument();
  });

  it("CSV má stĺpec kod_kiosk len keď sa kódy pýtali a „Skryť“ kódy zahodí", async () => {
    const blobs: Blob[] = [];
    URL.createObjectURL = vi.fn((b: Blob) => {
      blobs.push(b);
      return "blob:x";
    });
    URL.revokeObjectURL = vi.fn();
    vi.spyOn(HTMLAnchorElement.prototype, "click").mockImplementation(() => {});

    renderAccess();
    fill();
    fireEvent.click(screen.getByLabelText(/Vydať aj kód na kiosk PIN/));
    fireEvent.click(screen.getByRole("button", { name: /Vydať PIN/ }));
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

  it("CSV bez kódov na kiosk má pôvodné tri stĺpce", async () => {
    const blobs: Blob[] = [];
    URL.createObjectURL = vi.fn((b: Blob) => {
      blobs.push(b);
      return "blob:x";
    });
    URL.revokeObjectURL = vi.fn();
    vi.spyOn(HTMLAnchorElement.prototype, "click").mockImplementation(() => {});

    renderAccess();
    fill();
    fireEvent.click(screen.getByRole("button", { name: /Vydať PIN/ }));
    await screen.findByText("AAAA-BBBB-CCCC");
    fireEvent.click(screen.getByRole("button", { name: /Stiahnuť CSV/ }));
    const text = await readBlob(blobs[0]!);
    // FileReader pri čítaní textu BOM odreže, preto sa nad bajtmi kontroluje zvlášť (Excel podľa neho pozná UTF-8).
    const bytes = new Uint8Array(await readBytes(blobs[0]!));
    expect([...bytes.slice(0, 3)]).toEqual([0xef, 0xbb, 0xbf]);
    expect(text.split("\r\n")[0]).toBe("osobne_cislo;pin;platne_do");
    expect(text).not.toContain("kod_kiosk");
  });

  it("po vydaní účtov sa obnoví zoznam zamestnancov (kľúč people)", async () => {
    const spy = vi.spyOn(QueryClient.prototype, "invalidateQueries");
    renderAccess();
    fill();
    fireEvent.click(screen.getByRole("button", { name: /Vydať PIN/ }));
    await screen.findByText("AAAA-BBBB-CCCC");
    await waitFor(() =>
      expect(spy).toHaveBeenCalledWith(expect.objectContaining({ queryKey: ["people"] })),
    );
    spy.mockRestore();
  });
});
