import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { afterEach, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import {
  buildBatch,
  parseBatch,
  sha256Bytes,
  toBase64,
  utf8,
  type BatchHead,
} from "@/lib/hr-batch";
import { buildKeyFile, OAEP, parseKeyFile, PSS, seal, type KeyFile } from "@/lib/hr-envelope";
import { loadServerKeys, publicKeyCore, sealCore, unwrapCore } from "@/lib/hr-envelope.server";

// Celá cesta so skutočným šifrovaním; databázu zastupuje m.reply, serverové funkcie volajú skutočnú logiku.
const m = vi.hoisted(() => ({
  calls: [] as { fn: string; args: Record<string, unknown> }[],
  reply: {} as Record<string, unknown>,
  server: null as unknown,
}));
const rpc = vi.hoisted(() => async (fn: string, args: Record<string, unknown> = {}) => {
  m.calls.push({ fn, args });
  const r = m.reply[fn];
  return typeof r === "function" ? (r(args) as unknown) : (r ?? null);
});
vi.mock("@/integrations/supabase/client", () => ({
  supabase: {
    rpc: async (fn: string, args: Record<string, unknown>) => ({
      data: await rpc(fn, args),
      error: null,
    }),
  },
}));
vi.mock("@/lib/punch-export.functions", () => ({ exportPunches: vi.fn() }));
vi.mock("@/lib/void-export.functions", () => ({ exportVoids: vi.fn() }));
vi.mock("@/lib/hr-envelope.functions", () => ({
  hrServerKey: () => publicKeyCore(rpc, m.server as never),
  hrSealBatch: ({ data }: { data: { batch: string | null } }) =>
    sealCore(rpc, m.server as never, data.batch),
  hrUnwrapKey: ({ data }: { data: { recipients: never[] } }) =>
    unwrapCore(rpc, m.server as never, data.recipients),
}));
import { HrTransfer } from "./HrTransfer";

const ORG = "0b6f2f0e-5a7e-4b8e-9a43-2c1d5e7a9f01";
const GEN = "42000000-0000-4000-8000-000000000001";
const ID = "ba7c0000-0000-4000-8000-000000000012";
const at = "2026-12-01T05:30:00Z";
const RSA = { modulusLength: 3072, publicExponent: new Uint8Array([1, 0, 1]) };
const pkcs8 = async (k: CryptoKey) =>
  toBase64(new Uint8Array(await crypto.subtle.exportKey("pkcs8", k)));
const spki = async (k: CryptoKey) =>
  toBase64(new Uint8Array(await crypto.subtle.exportKey("spki", k)));
const pair = async () => ({
  s: await crypto.subtle.generateKey({ ...PSS, ...RSA }, true, ["sign", "verify"]),
  e: await crypto.subtle.generateKey({ ...OAEP, ...RSA }, true, ["encrypt", "decrypt"]),
});
let hr: KeyFile & { file: Uint8Array<ArrayBuffer>; signKey: CryptoKey };
let stranger: typeof hr;
let server: NonNullable<Awaited<ReturnType<typeof loadServerKeys>>>;
async function person(organization_id = ORG, side: "HR" | "SRV" = "HR") {
  const { s, e } = await pair();
  const k = {
    organization_id,
    side,
    stream: "HR1",
    sign_key: await spki(s.publicKey),
    enc_key: await spki(e.publicKey),
  };
  const file = await buildKeyFile(k, at, s.privateKey);
  return { ...(await parseKeyFile(file)), file, signKey: s.privateKey };
}
const head: BatchHead = {
  kind: "BATCH",
  organization_id: ORG,
  stream: "HR1",
  direction: "HR_SRV",
  generation: GEN,
  seq: 4,
  batch_id: ID,
  created_at: at,
  last_processed: null,
  sources: [],
  receipts: [],
};
const row = (k: KeyFile, revoked: string | null = null) => ({
  sign_id: k.sign_id,
  enc_id: k.enc_id,
  sign_key: k.sign_key,
  enc_key: k.enc_key,
  fingerprint: k.fingerprint,
  added_at: at,
  revoked_at: revoked,
});
const overview = (encrypted: boolean, keys: object[], batches: object[] = []) => ({
  organization_id: ORG,
  streams: [
    {
      stream: "HR1",
      enabled: true,
      from_month: "2026-11",
      restored: false,
      resend_all: false,
      peer_seen_at: null,
      pending_receipts: 0,
      overdue: 0,
      encrypted,
      keys,
    },
  ],
  kiosks: [],
  batches,
});
const show = () =>
  render(
    <QueryClientProvider client={new QueryClient()}>
      <HrTransfer />
    </QueryClientProvider>,
  );
const of = (fn: string) => m.calls.filter((c) => c.fn === fn).map((c) => c.args);
function choose(label: string | RegExp, raw: Uint8Array<ArrayBuffer>, name: string) {
  const file = new File([raw], name);
  Object.defineProperty(file, "arrayBuffer", {
    value: async () => raw.buffer.slice(raw.byteOffset, raw.byteOffset + raw.length),
  });
  fireEvent.change(screen.getByLabelText(label), { target: { files: [file] } });
}
let saved: { name: string; blob: Blob }[] = [];
const alertText = async () => (await screen.findByRole("alert")).textContent;

describe("šifrovanie dávok s HR", () => {
  beforeAll(async () => {
    const { s, e } = await pair();
    [hr, stranger] = await Promise.all([person(), person()]);
    server = (await loadServerKeys(await pkcs8(s.privateKey), await pkcs8(e.privateKey)))!;
  }, 60_000);
  beforeEach(() => {
    m.calls = [];
    m.reply = { hr_transfer_overview: overview(true, [row(hr)]) };
    m.server = server;
    saved = [];
    let last: Blob;
    URL.createObjectURL = (b) => {
      last = b as Blob;
      return "blob:x";
    };
    URL.revokeObjectURL = () => undefined;
    vi.spyOn(HTMLAnchorElement.prototype, "click").mockImplementation(function (
      this: HTMLAnchorElement,
    ) {
      saved.push({ name: this.download, blob: last });
    });
    vi.stubGlobal("confirm", () => true);
  });
  afterEach(() => {
    cleanup();
    vi.restoreAllMocks();
    vi.unstubAllGlobals();
  });
  const fromHr = async (who = hr, h: Partial<BatchHead> = {}, org = ORG) => {
    const plain = await buildBatch({ ...head, ...h }, [
      { name: "dochs_closures.json", bytes: utf8('{"closures_version":"x"}') },
    ]);
    const meta = { organization_id: org, stream: "HR1", direction: "HR_SRV" as const };
    return { plain, sealed: (await seal(plain, meta, who, [server])).bytes };
  };

  it("zašifrovanú dávku z HR otvorí a databáze dá odtlačok pôvodnej dávky", async () => {
    m.reply["hr_batch_accept"] = { status: "already", code: "AAAAA-BBBBB" };
    show();
    await screen.findByText(/Šifrovanie: zapnuté/);
    const { plain, sealed } = await fromHr();
    choose("Dávka z HR", sealed, "prenos_1.dochsx");
    await screen.findByText(/už prijali/);
    expect(of("hr_batch_accept")[0]).toMatchObject({
      _sha: await sha256Bytes(plain),
      _head: { batch_id: ID },
    });
  });
  it("nešifrovaný, podvrhnutý, cudzí a zmenený súbor sa odmietne a databáza sa nevolá", async () => {
    show();
    await screen.findByText(/Šifrovanie: zapnuté/);
    const { plain, sealed } = await fromHr();
    choose("Dávka z HR", plain, "davka.dochs");
    expect(await alertText()).toContain("nešifrovaný súbor sa neprijíma");
    choose("Dávka z HR", (await fromHr(stranger)).sealed, "a.dochsx");
    await waitFor(async () => expect(await alertText()).toContain("nie je pridaný"));
    const changed = sealed.slice();
    changed[changed.length - 1]! ^= 1;
    choose("Dávka z HR", changed, "b.dochsx");
    await waitFor(async () => expect(await alertText()).toContain("Podpis súboru nesedí"));
    // obsah inej organizácie v správne podpísanom obale
    const other = "0b6f2f0e-5a7e-4b8e-9a43-2c1d5e7a9f02";
    choose("Dávka z HR", (await fromHr(hr, { organization_id: other })).sealed, "c.dochsx");
    await waitFor(async () => expect(await alertText()).toContain("nepatrí k obalu"));
    expect(of("hr_batch_accept")).toHaveLength(0);
  });
  it("zrušený kľúč už neplatí", async () => {
    m.reply["hr_transfer_overview"] = overview(true, [row(hr, at), row(stranger)]);
    show();
    await screen.findByText(/Šifrovanie: zapnuté/);
    choose("Dávka z HR", (await fromHr()).sealed, "a.dochsx");
    expect(await alertText()).toContain("zrušený");
  });
  it("dávka pre HR sa stiahne zašifrovaná a nešifrovaný obsah v nej nie je", async () => {
    const plain = await buildBatch({ ...head, direction: "SRV_HR" }, [
      { name: "punches_202611.csv", bytes: utf8("razenia") },
      { name: "voids_202611.csv", bytes: utf8("nic") },
    ]);
    m.reply["hr_batch_download"] = { content: toBase64(plain), sha256: await sha256Bytes(plain) };
    const batch = {
      stream: "HR1",
      direction: "SRV_HR",
      batch_id: ID,
      seq: 4,
      created_at: at,
      state: "SENT",
      sent_at: at,
      done_at: null,
      result: null,
      downloadable: true,
      months: [],
      code: null,
      overdue: false,
    };
    m.reply["hr_transfer_overview"] = overview(true, [row(hr), row(stranger, at)], [batch]);
    show();
    fireEvent.click(await screen.findByRole("button", { name: "Stiahnuť znova" }));
    await waitFor(() => expect(saved).toHaveLength(1));
    expect(saved[0]!.name).toMatch(/^prenos_[0-9a-f]{8}\.dochsx$/);
    expect((await parseBatch(plain)).head.seq).toBe(4);
    const r = await sealCore(rpc, server, ID);
    const text = atob(r.content);
    expect(text).toContain(`recipient=${hr.enc_id};`);
    expect(text).not.toContain(stranger.enc_id);
    expect(text).not.toContain("punches_");
  });
  it("kľúč z HR sa pridá až po potvrdení odtlačku; cudzí kľúč a kľúč aplikácie nie", async () => {
    m.reply["hr_transfer_overview"] = overview(false, []);
    m.reply["hr_key_add"] = hr.fingerprint;
    show();
    await screen.findByText(/Šifrovanie: vypnuté/);
    expect(await screen.findByRole("button", { name: /Zapnúť šifrovanie/ })).toBeDisabled();
    choose(/Pridať kľúč z HR/, (await person(ORG, "SRV")).file, "a.dochsk");
    expect(await alertText()).toContain("kľúč aplikácie");
    choose(/Pridať kľúč z HR/, hr.file, "hr.dochsk");
    const add = await screen.findByRole("button", { name: "Pridať kľúč" });
    expect(screen.getByText(hr.fingerprint)).toBeInTheDocument();
    expect(add).toBeDisabled();
    fireEvent.click(screen.getByRole("checkbox"));
    fireEvent.click(add);
    await screen.findByText("Kľúč je pridaný.");
    expect(of("hr_key_add")).toEqual([
      { _stream: "HR1", _sign_key: hr.sign_key, _enc_key: hr.enc_key },
    ]);
  });
  it("bez kľúčov na serveri to povie a šifrovanie sa nedá zapnúť", async () => {
    m.server = null;
    m.reply["hr_transfer_overview"] = overview(false, [row(hr)]);
    show();
    expect(await screen.findByText(/Server ešte nemá kľúče/)).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "Zapnúť šifrovanie" })).toBeDisabled();
    await expect(sealCore(rpc, null, null)).rejects.toThrow("Server nemá kľúče");
  });
  it("neplatné kľúče v prostredí servera sa nepoužijú a nevypíšu", async () => {
    const log = vi.spyOn(console, "error").mockImplementation(() => undefined);
    expect(await loadServerKeys("tajne", "tajne")).toBeNull();
    expect(await loadServerKeys("", undefined)).toBeNull();
    expect(JSON.stringify(log.mock.calls)).not.toContain("tajne");
  });
});
