import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { buildBatch, parseBatch, toBase64, utf8, type BatchHead } from "@/lib/hr-batch";

const m = vi.hoisted(() => ({
  calls: [] as { fn: string; args: Record<string, unknown> }[],
  reply: {} as Record<string, unknown>,
}));
vi.mock("@/integrations/supabase/client", () => ({
  supabase: {
    rpc: async (fn: string, args: Record<string, unknown>) => {
      m.calls.push({ fn, args });
      const r = m.reply[fn];
      const data: unknown = typeof r === "function" ? r(args) : r;
      return data instanceof Error
        ? { data: null, error: { message: data.message } }
        : { data: data ?? null, error: null };
    },
  },
}));
vi.mock("@/lib/punch-export.functions", () => ({
  exportPunches: async ({ data }: { data: { year: number; month: number } }) => ({
    filename: `punches_${data.year}${String(data.month).padStart(2, "0")}.csv`,
    csv: "\uFEFFrazenia š\r\n",
  }),
}));
vi.mock("@/lib/void-export.functions", () => ({
  exportVoids: async ({ data }: { data: { year: number; month: number } }) => ({
    filename: `voids_${data.year}${String(data.month).padStart(2, "0")}.csv`,
    csv: "\uFEFFzneplatnené\r\n",
  }),
}));
import { HrTransfer } from "./HrTransfer";

const ORG = "0b6f2f0e-5a7e-4b8e-9a43-2c1d5e7a9f01";
const GEN = "5e000000-0000-4000-8000-000000000001";
const ID = "ba7c0000-0000-4000-8000-000000000012";
const head: BatchHead = {
  kind: "BATCH",
  organization_id: ORG,
  stream: "HR1",
  direction: "SRV_HR",
  generation: GEN,
  seq: 12,
  batch_id: ID,
  created_at: "2026-12-01T05:30:00Z",
  last_processed: null,
  sources: [{ device_id: GEN, last_contact: "2026-12-01T05:29:00Z", waiting: null }],
  receipts: [],
};
const stream = {
  stream: "HR1",
  enabled: true,
  from_month: "2026-11",
  restored: false,
  resend_all: false,
  peer_seen_at: null,
  pending_receipts: 0,
  overdue: 0,
};
const sent = {
  stream: "HR1",
  direction: "SRV_HR",
  batch_id: ID,
  seq: 12,
  created_at: "2026-12-01T05:30:00Z",
  state: "SENT",
  sent_at: "2026-12-01T05:31:00Z",
  done_at: null,
  result: null,
  downloadable: true,
  months: [{ month: "2026-11", final: true }],
  code: null,
  overdue: false,
};
const overview = (s: object | null = {}, batches: object[] = []) => ({
  streams: s ? [{ ...stream, ...s }] : [],
  kiosks: [{ id: GEN, label: "Vchod", last_contact: null, waiting: null }],
  batches,
});
const closures = {
  status: "preview",
  version: "2026.12.01.0800",
  closed: 3,
  reopened: 0,
  closures_unchanged: 0,
  outside: 0,
  absences: null,
  unknown_count: 0,
  unknown: [],
};
const show = () =>
  render(
    <QueryClientProvider client={new QueryClient()}>
      <HrTransfer />
    </QueryClientProvider>,
  );
const of = (fn: string) => m.calls.filter((c) => c.fn === fn).map((c) => c.args);
let saved: Blob[] = [];
beforeEach(() => {
  m.calls = [];
  m.reply = { hr_transfer_overview: overview(), client_void_export: [] };
  saved = [];
  URL.createObjectURL = (b) => {
    saved.push(b as Blob);
    return "blob:x";
  };
  URL.revokeObjectURL = () => undefined;
  vi.spyOn(HTMLAnchorElement.prototype, "click").mockImplementation(() => undefined);
});
afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
});
async function pick(files: { name: string; text: string }[], h: Partial<BatchHead> = {}) {
  const raw = await buildBatch(
    { ...head, direction: "HR_SRV", sources: [], ...h },
    files.map((f) => ({ name: f.name, bytes: utf8(f.text) })),
  );
  show();
  const file = new File([raw], "davka.dochs");
  Object.defineProperty(file, "arrayBuffer", { value: async () => raw.buffer });
  fireEvent.change(await screen.findByLabelText("Dávka z HR"), {
    target: { files: [file] },
  });
}
const DATA = [{ name: "dochs_closures.json", text: '\uFEFF{"closures_version":"x"}' }];

describe("HrTransfer", () => {
  it("bez migrácie 0047 len vysvetlí, vypnutý prenos ponúkne zapnutie", async () => {
    m.reply["hr_transfer_overview"] = new Error(
      "Could not find the function public.hr_transfer_overview",
    );
    show();
    expect(await screen.findByText(/migráciu 0047/)).toBeInTheDocument();
    cleanup();
    m.reply["hr_transfer_overview"] = overview(null);
    show();
    fireEvent.click(await screen.findByRole("button", { name: "Zapnúť prenos dávok" }));
    await waitFor(() => expect(of("hr_transfer_set")).toHaveLength(1));
    expect(of("hr_transfer_set")[0]).toMatchObject({ _enabled: true });
    expect(of("hr_transfer_set")[0]!["_from"]).toMatch(/^\d{4}-\d{2}-01$/);
  });

  it("dávka pre HR: zostaví mesiace, uloží ich a stiahne presne uložené bajty", async () => {
    m.reply["hr_batch_prepare"] = { ...head, months: ["2026-11", "2026-12"] };
    m.reply["client_void_export"] = [
      {
        organization_id: ORG,
        personnel_number: "9000010",
        at: "2026-12-02 07:00:30",
        code: "WORK",
        direction: "IN",
        voided_at: "2026-12-03T08:00:00Z",
      },
    ];
    m.reply["hr_batch_download"] = () => ({
      stream: "HR1",
      seq: 12,
      batch_id: ID,
      sha256: of("hr_batch_store")[0]!["_sha"],
      content: of("hr_batch_store")[0]!["_content"],
    });
    show();
    fireEvent.click(await screen.findByRole("button", { name: "Vytvoriť a stiahnuť dávku" }));
    await screen.findByText(/davka_HR1_SRV_HR_000012_ba7c0000\.dochs/);
    expect(saved).toHaveLength(1);
    const content = of("hr_batch_store")[0]!["_content"] as string;
    const parsed = await parseBatch(Uint8Array.from(atob(content), (c) => c.charCodeAt(0)));
    expect(parsed.head).toEqual(head);
    expect(parsed.files.map((f) => f.name)).toEqual([
      "punches_202611.csv",
      "voids_202611.csv",
      "punches_202612.csv",
      "voids_202612.csv",
      "client_voids.csv",
    ]);
    expect(toBase64(parsed.files[0]!.bytes)).toBe(toBase64(utf8("\uFEFFrazenia š\r\n")));
    expect(parsed.sha256).toBe(of("hr_batch_store")[0]!["_sha"]);
  });

  it("kiosk, ktorý sa odmlčal, neukazuje starý počet ako dnešný", async () => {
    const at = (min: number) => new Date(Date.now() - min * 60_000).toISOString();
    m.reply["hr_transfer_overview"] = {
      ...overview(),
      kiosks: [
        { id: "1", label: "Živý", last_contact: at(4), waiting: 0 },
        { id: "2", label: "Tichý", last_contact: at(30), waiting: 0 },
      ],
    };
    show();
    expect(await screen.findByText(/Živý/)).toHaveTextContent("neodoslané razenia: 0");
    expect(screen.getByText(/Tichý/)).toHaveTextContent("nevieme (vtedy 0)");
  });

  it("poškodené stiahnutie sa neuloží", async () => {
    m.reply["hr_transfer_overview"] = overview({}, [sent]);
    m.reply["hr_batch_download"] = { ...sent, sha256: "a".repeat(64), content: "YQ==" };
    show();
    fireEvent.click(await screen.findByRole("button", { name: "Stiahnuť znova" }));
    expect(await screen.findByText(/nestiahla celá/)).toBeInTheDocument();
    expect(saved).toHaveLength(0);
  });

  it("kód z HR, upozornenia a stav kiosku", async () => {
    m.reply["hr_transfer_overview"] = overview({ overdue: 1, restored: true }, [
      { ...sent, overdue: true },
      {
        ...sent,
        direction: "HR_SRV",
        batch_id: GEN,
        state: "PROCESSED",
        code: "3BACS-K68TS",
        downloadable: false,
        months: [],
      },
    ]);
    m.reply["hr_batch_confirm"] = "PROCESSED";
    show();
    expect(await screen.findByText(/viac než 3 dni/)).toBeInTheDocument();
    expect(screen.getByText(/obnovený zo zálohy/)).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "Vytvoriť a stiahnuť dávku" })).toBeDisabled();
    expect(screen.getByText(/Vchod/)).toHaveTextContent("nehlási");
    expect(screen.getByText("3BACS-K68TS")).toBeInTheDocument();
    expect(screen.getByText(/11\/2026 \(záverečná\)/)).toBeInTheDocument();
    fireEvent.change(screen.getByLabelText(/Kód potvrdenia z HR/), {
      target: { value: "3bacs k68ts" },
    });
    fireEvent.click(screen.getByRole("button", { name: "Potvrdiť kódom" }));
    expect(await screen.findByText(/č. 12: spracovaná v HR/)).toBeInTheDocument();
    expect(of("hr_batch_confirm")).toEqual([{ _batch: ID, _code: "3bacs k68ts" }]);
  });

  it("dávka z HR: najprv náhľad, potom prijatie a kód", async () => {
    m.reply["hr_batch_accept"] = (a: Record<string, unknown>) =>
      a["_dry_run"]
        ? { status: "preview", closures, config: null }
        : {
            status: "processed",
            closures: { ...closures, status: "imported" },
            config: null,
            receipts: 1,
            code: "ABCDE-12345",
          };
    await pick(DATA);
    await waitFor(() =>
      expect(screen.getByTestId("hr-accept")).toHaveTextContent("nič nezapísalo"),
    );
    expect(screen.getByTestId("hr-accept")).toHaveTextContent("Uzavreté mesiace zamestnancov: 3");
    expect(of("hr_batch_accept")).toHaveLength(1);
    fireEvent.click(screen.getByRole("button", { name: "Prijať dávku" }));
    expect(await screen.findByText("ABCDE-12345")).toBeInTheDocument();
    expect(of("hr_batch_accept").map((a) => a["_dry_run"])).toEqual([true, false]);
    expect(of("hr_batch_accept")[1]).toMatchObject({
      _closures: { closures_version: "x" },
      _config: null,
      _head: { seq: 12, batch_id: ID },
    });
    expect(screen.getByText(/zmažte z počítača/)).toBeInTheDocument();
  });

  it("samostatné potvrdenie a stará dávka sa zapíšu hneď, bez prijímania", async () => {
    m.reply["hr_batch_accept"] = { status: "receipts", receipts: 2 };
    await pick([], {
      kind: "RECEIPT",
      seq: 0,
      receipts: [
        {
          batch_id: ID,
          sha256: "a".repeat(64),
          result: "PROCESSED",
          at: "2026-12-01T05:30:00Z",
          new: 0,
          known: 0,
          waiting: 0,
          failed: 0,
          reason: "-",
        },
      ],
    });
    expect(await screen.findByText(/prišla odpoveď: 2/)).toBeInTheDocument();
    expect(of("hr_batch_accept").map((a) => a["_dry_run"])).toEqual([true, false]);
  });

  it("nová databáza HR sa použije až po potvrdení", async () => {
    m.reply["hr_batch_accept"] = (a: Record<string, unknown>) =>
      a["_new_generation"] ? { status: "preview", closures } : { status: "generation" };
    await pick(DATA);
    fireEvent.click(await screen.findByRole("button", { name: "Áno, je to nová databáza HR" }));
    fireEvent.click(await screen.findByRole("button", { name: "Prijať dávku" }));
    await waitFor(() => expect(of("hr_batch_accept")).toHaveLength(3));
    expect(of("hr_batch_accept").map((a) => [a["_dry_run"], a["_new_generation"]])).toEqual([
      [true, false],
      [true, true],
      [false, true],
    ]);
  });

  it("chybu v obsahu možno odmietnuť, aby o nej HR vedela", async () => {
    m.reply["hr_batch_accept"] = new Error("Súbor z HR nie je úplný");
    m.reply["hr_batch_reject"] = {
      status: "rejected",
      reason: "CONTENT",
      code: "ZZZZZ-ZZZZZ",
    };
    await pick(DATA);
    expect(await screen.findByText("Súbor z HR nie je úplný")).toBeInTheDocument();
    fireEvent.click(screen.getByRole("button", { name: /Odmietnuť dávku/ }));
    expect(await screen.findByText("ZZZZZ-ZZZZZ")).toBeInTheDocument();
    expect(of("hr_batch_reject")[0]).toMatchObject({ _reason: "CONTENT" });
  });

  it("dávku určenú pre HR tu neprijme", async () => {
    await pick(
      [
        { name: "punches_202611.csv", text: "x" },
        { name: "voids_202611.csv", text: "x" },
      ],
      { direction: "SRV_HR" },
    );
    expect(await screen.findByText(/Toto je dávka pre HR/)).toBeInTheDocument();
    expect(of("hr_batch_accept")).toHaveLength(0);
  });
});
