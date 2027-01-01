import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { buildBatch, utf8, type BatchHead } from "@/lib/hr-batch";
import { runFolder, type Folder } from "@/lib/hr-folder";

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
  exportPunches: async () => ({ filename: "punches_202612.csv", csv: "a\r\n" }),
}));
vi.mock("@/lib/void-export.functions", () => ({
  exportVoids: async () => ({ filename: "voids_202612.csv", csv: "b\r\n" }),
}));
vi.mock("@/lib/hr-envelope.functions", () => ({
  hrServerKey: async () => null,
  hrSealBatch: vi.fn(),
  hrUnwrapKey: vi.fn(),
}));
vi.mock("@/lib/hr-folder", async (original) => ({
  ...(await original<typeof import("@/lib/hr-folder")>()),
  folderSupported: () => true,
  loadFolder: async () => box.folder,
  saveFolder: async () => undefined,
  forgetFolder: async () => undefined,
}));
import { HrTransfer } from "./HrTransfer";

const ORG = "0b6f2f0e-5a7e-4b8e-9a43-2c1d5e7a9f01";
const GEN = "5e000000-0000-4000-8000-000000000001";
const id = (n: number) => `ba7c0000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const box: { folder: FakeDir | null } = { folder: null };

class FakeDir {
  kind = "directory" as const;
  dirs = new Map<string, FakeDir>();
  files = new Map<string, { bytes: Uint8Array<ArrayBuffer>; at: number }>();
  constructor(public name: string) {}
  async *values() {
    for (const d of this.dirs.values()) yield d as unknown as Folder;
    for (const n of this.files.keys()) yield this.handle(n);
  }
  handle(name: string) {
    return {
      kind: "file" as const,
      name,
      getFile: async () => {
        const f = this.files.get(name)!;
        const file = new File([f.bytes], name, { lastModified: f.at });
        Object.defineProperty(file, "arrayBuffer", {
          value: async () =>
            f.bytes.buffer.slice(f.bytes.byteOffset, f.bytes.byteOffset + f.bytes.byteLength),
        });
        return file;
      },
      createWritable: async () => {
        let data = new Uint8Array(0);
        return {
          write: async (b: Uint8Array<ArrayBuffer>) => void (data = b),
          close: async () => void this.files.set(name, { bytes: data, at: 99 }),
        };
      },
    };
  }
  async getDirectoryHandle(name: string, o?: { create?: boolean }) {
    if (!this.dirs.has(name)) {
      if (!o?.create) throw new DOMException("x", "NotFoundError");
      this.dirs.set(name, new FakeDir(name));
    }
    return this.dirs.get(name) as unknown as Folder;
  }
  async getFileHandle(name: string) {
    return this.handle(name);
  }
  async removeEntry(name: string) {
    this.files.delete(name);
  }
}
function folder() {
  const f = new FakeDir("Aplikacia");
  f.dirs.set("prijate", new FakeDir("prijate"));
  f.dirs.set("odoslat", new FakeDir("odoslat"));
  return f;
}
const IN = () => box.folder!.dirs.get("prijate")!;
const OUT = () => box.folder!.dirs.get("odoslat")!;
const head = (seq: number, h: Partial<BatchHead> = {}): BatchHead => ({
  kind: "BATCH",
  organization_id: ORG,
  stream: "HR1",
  direction: "HR_SRV",
  generation: GEN,
  seq,
  batch_id: id(seq),
  created_at: "2026-12-01T05:30:00Z",
  last_processed: null,
  sources: [],
  receipts: [],
  ...h,
});
async function put(seq: number, at: number) {
  const bytes = await buildBatch(head(seq), [
    { name: "dochs_closures.json", bytes: utf8('\uFEFF{"closures_version":"x"}') },
  ]);
  IN().files.set(`davka_HR1_HR_SRV_${seq}.dochs`, { bytes, at });
}
const of = (fn: string) => m.calls.filter((c) => c.fn === fn).map((c) => c.args);
const overview = (s: object = {}) => ({
  organization_id: ORG,
  streams: [
    {
      stream: "HR1",
      enabled: true,
      from_month: "2026-12",
      restored: false,
      resend_all: false,
      peer_seen_at: null,
      pending_receipts: 0,
      overdue: 0,
      ...s,
    },
  ],
  kiosks: [],
  batches: [],
});
async function click() {
  render(
    <QueryClientProvider client={new QueryClient()}>
      <HrTransfer />
    </QueryClientProvider>,
  );
  fireEvent.click(await screen.findByRole("button", { name: "Vybaviť prenos s HR" }));
}

beforeEach(() => {
  m.calls = [];
  box.folder = folder();
  m.reply = {
    hr_transfer_overview: overview(),
    client_void_export: [],
    hr_batch_accept: (a: Record<string, unknown>) =>
      a["_dry_run"]
        ? { status: "preview" }
        : { status: "processed", result: { result: "PROCESSED", new: 4, failed: 1 } },
    hr_batch_prepare: {
      ...head(7, { direction: "SRV_HR" }),
      sources: [{ device_id: GEN, last_contact: null, waiting: null }],
      months: ["2026-12"],
    },
    hr_batch_download: () => ({
      stream: "HR1",
      seq: 7,
      batch_id: id(7),
      sha256: of("hr_batch_store")[0]!["_sha"],
      content: of("hr_batch_store")[0]!["_content"],
    }),
  };
});
afterEach(cleanup);

describe("prenos na jedno stlačenie", () => {
  it("prijme všetko od najstaršieho, súbory zmaže a uloží jednu dávku pre HR", async () => {
    await put(2, 20);
    await put(1, 10);
    IN().files.set("poznamka.txt", { bytes: utf8("x"), at: 1 });
    await click();
    expect(await screen.findByText(/uložená v priečinku odoslat/)).toBeInTheDocument();
    expect(
      of("hr_batch_accept").map((a) => [(a["_head"] as BatchHead).seq, a["_dry_run"]]),
    ).toEqual([
      [1, true],
      [1, false],
      [2, true],
      [2, false],
    ]);
    expect([...IN().files.keys()]).toEqual(["poznamka.txt"]);
    expect([...OUT().files.keys()]).toEqual(["davka_HR1_SRV_HR_000007_ba7c0000.dochs"]);
    // dávka pre HR vznikla až po prijatí, aby niesla potvrdenia
    const order = m.calls.map((c) => c.fn);
    expect(order.lastIndexOf("hr_batch_accept")).toBeLessThan(order.indexOf("hr_batch_prepare"));
  });

  it("nastavenia výpočtu z HR sa samy neprijmú, súbor sa otvorí na rozhodnutie", async () => {
    await put(1, 10);
    await put(2, 20);
    m.reply["hr_batch_accept"] = () => ({
      status: "preview",
      config: { status: "preview", config_version: "v2" },
    });
    await click();
    expect(await screen.findByText(/treba vaše rozhodnutie/)).toBeInTheDocument();
    expect(await screen.findByText(/Rozumiem, že od/)).toBeInTheDocument();
    expect(of("hr_batch_accept").every((a) => a["_dry_run"])).toBe(true);
    expect(IN().files.size).toBe(2);
    expect(of("hr_batch_prepare")).toHaveLength(0);
  });

  it("nová databáza HR sa sama neprijme", async () => {
    await put(1, 10);
    m.reply["hr_batch_accept"] = { status: "generation" };
    await click();
    expect(
      await screen.findByRole("button", { name: "Áno, je to nová databáza HR" }),
    ).toBeInTheDocument();
    expect(of("hr_batch_accept").every((a) => a["_dry_run"])).toBe(true);
    expect(IN().files.size).toBe(1);
  });

  it("chyba prenos zastaví, súbor ostane a dá sa odložiť", async () => {
    IN().files.set("zle.dochs", { bytes: utf8("nezmysel"), at: 1 });
    await put(1, 10);
    await click();
    fireEvent.click(await screen.findByRole("button", { name: /Odložiť súbor/ }));
    await waitFor(() => expect(IN().files.has("zle.dochs")).toBe(false));
    expect(IN().dirs.get("nepouzite")!.files.has("zle.dochs")).toBe(true);
    expect(of("hr_batch_accept")).toHaveLength(0);
    expect(of("hr_batch_prepare")).toHaveLength(0);
  });

  it("výpadok servera pri zápise súbor nezmaže", async () => {
    await put(1, 10);
    m.reply["hr_batch_accept"] = (a: Record<string, unknown>) =>
      a["_dry_run"] ? { status: "preview" } : new Error("Failed to fetch");
    await click();
    expect(await screen.findByText(/Failed to fetch/)).toBeInTheDocument();
    expect(IN().files.size).toBe(1);
  });

  it("odmietnutá dávka sa odloží, nemaže sa", async () => {
    await put(1, 10);
    m.reply["hr_batch_accept"] = { status: "rejected", reason: "DUPLICATE_SEQ" };
    await click();
    expect(await screen.findByText(/odmietnutá/)).toBeInTheDocument();
    expect(IN().files.size).toBe(0);
    expect(IN().dirs.get("nepouzite")!.files.size).toBe(1);
  });

  it("keď predošlá dávka ešte čaká v odoslat, ďalšia nevznikne", async () => {
    OUT().files.set("davka_stara.dochs", { bytes: utf8("x"), at: 1 });
    await click();
    expect(await screen.findByText(/ešte čaká predošlá dávka/)).toBeInTheDocument();
    expect(of("hr_batch_prepare")).toHaveLength(0);
  });

  it("server obnovený zo zálohy novú dávku nevytvorí", async () => {
    await put(1, 10);
    let restored = false;
    m.reply["hr_transfer_overview"] = () => overview({ restored });
    const accept = m.reply["hr_batch_accept"] as (a: Record<string, unknown>) => unknown;
    m.reply["hr_batch_accept"] = (a: Record<string, unknown>) => {
      restored = !a["_dry_run"];
      return accept(a);
    };
    await click();
    expect(await screen.findByText(/Dávka pre HR sa nevytvorila/)).toBeInTheDocument();
    expect(of("hr_batch_prepare")).toHaveLength(0);
  });

  it("priečinok bez podpriečinkov vysvetlí, čo chýba", async () => {
    await expect(
      runFolder(new FakeDir("Plocha") as unknown as Folder, {
        accept: async () => "decide",
        create: async () => null,
        onProgress: () => undefined,
      }),
    ).rejects.toThrow(/chýba podpriečinok „prijate“/);
  });
});
