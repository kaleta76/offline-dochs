import { cleanup, fireEvent, render, screen } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { Route } from "./kiosk-telefon";

const mocks = vi.hoisted(() => ({
  rpc: vi.fn(),
  online: true,
  offered: true,
  claim: [] as unknown[],
}));
vi.mock("@tanstack/react-router", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@tanstack/react-router")>()),
  Link: ({ children }: { children?: React.ReactNode }) => <a href="/terminal">{children}</a>,
}));
vi.mock("@/integrations/supabase/client", () => ({ supabase: { rpc: mocks.rpc } }));
vi.mock("@/lib/auth", () => ({ useAuth: () => ({ session: { user: { id: "u1" } } }) }));
vi.mock("@/lib/offline-queue", () => ({ useQueue: () => ({ items: [], online: mocks.online }) }));

const claimCalls = () => mocks.rpc.mock.calls.filter(([fn]) => fn === "phone_login_claim");

function mount() {
  const Component = Route.options.component;
  if (!Component) throw new Error("Page component missing");
  return render(
    <QueryClientProvider client={new QueryClient()}>
      <Component />
    </QueryClientProvider>,
  );
}
vi.mock("@/components/KioskQrScanner", () => ({
  KioskQrScanner: ({ onCode }: { onCode: (code: string) => void }) => (
    <button onClick={() => onCode("654321")}>skenuj</button>
  ),
}));
const enter = (code: string) => {
  fireEvent.change(screen.getByLabelText(/kód z kiosku/i), { target: { value: code } });
  fireEvent.click(screen.getByRole("button", { name: "Pokračovať" }));
};

describe("stránka Prihlásenie na kiosku", () => {
  beforeEach(() => {
    mocks.online = true;
    mocks.offered = true;
    mocks.claim = [];
    mocks.rpc.mockReset();
    mocks.rpc.mockImplementation(async (fn: string) =>
      fn === "my_kiosk_phone_login"
        ? { data: mocks.offered, error: null }
        : { data: mocks.claim.shift(), error: null },
    );
  });
  afterEach(() => cleanup());

  it("najprv ukáže názov kiosku a potvrdí až po súhlase", async () => {
    mocks.claim = [
      { result: "preview", kiosk: "Vchod A" },
      { result: "ok", kiosk: "Vchod A" },
    ];
    mount();
    enter("12 34-56");
    expect(await screen.findByText("Prihlásiť sa na kiosku „Vchod A“?")).toBeInTheDocument();
    expect(claimCalls()).toEqual([["phone_login_claim", { _code: "123456", _confirm: false }]]);

    fireEvent.click(screen.getByRole("button", { name: "Áno, prihlásiť" }));
    expect(await screen.findByText(/Kód je odoslaný/)).toBeInTheDocument();
    expect(claimCalls()[1]).toEqual(["phone_login_claim", { _code: "123456", _confirm: true }]);
    expect(mocks.rpc.mock.calls.some(([fn]) => /punch/.test(String(fn)))).toBe(false);
  });

  it("kód načítaný fotoaparátom ide cez rovnaký náhľad, sám nič nepotvrdí", async () => {
    mocks.claim = [{ result: "preview", kiosk: "Vchod A" }];
    mount();
    fireEvent.click(await screen.findByRole("button", { name: "skenuj" }));
    expect(await screen.findByText("Prihlásiť sa na kiosku „Vchod A“?")).toBeInTheDocument();
    expect(claimCalls()).toEqual([["phone_login_claim", { _code: "654321", _confirm: false }]]);
  });

  it("neplatný kód a priveľa pokusov majú vlastnú správu, neúplný kód sa neposiela", async () => {
    mocks.claim = [{ result: "invalid" }, { result: "too_many" }];
    mount();
    fireEvent.change(screen.getByLabelText(/kód z kiosku/i), { target: { value: "123" } });
    expect(screen.getByRole("button", { name: "Pokračovať" })).toBeDisabled();

    enter("111111");
    expect(await screen.findByRole("alert")).toHaveTextContent(/Kód neplatí alebo vypršal/);
    enter("222222");
    expect(await screen.findByText(/Priveľa chybných pokusov/)).toBeInTheDocument();
  });

  it("komu sa neponúka, dostane vysvetlenie namiesto poľa na kód", async () => {
    mocks.offered = false;
    mount();
    expect(await screen.findByText(/nie je pre váš účet dostupné/)).toBeInTheDocument();
    expect(screen.queryByLabelText(/kód z kiosku/i)).toBeNull();
    expect(screen.queryByRole("button", { name: "skenuj" })).toBeNull();
  });

  it("bez spojenia sa nedá potvrdiť", () => {
    mocks.online = false;
    mount();
    expect(screen.getByRole("status")).toHaveTextContent(/Bez spojenia/);
    expect(screen.queryByLabelText(/kód z kiosku/i)).toBeNull();
  });
});
