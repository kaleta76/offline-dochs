import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { afterEach, describe, expect, it, vi } from "vitest";

const m = vi.hoisted(() => ({
  list: [] as { id: string; from: string; to: string | null }[],
  set: vi.fn(async (..._args: unknown[]) => undefined),
}));
vi.mock("@/lib/no-attendance", async (o) => {
  const { useQuery } = await import("@tanstack/react-query");
  return {
    ...(await o<typeof import("@/lib/no-attendance")>()),
    setNoAttendance: m.set,
    useNoAttendance: () => useQuery({ queryKey: ["x"], queryFn: async () => m.list }),
  };
});
import { NoAttendanceSettings } from "./NoAttendanceSettings";

const show = () =>
  render(
    <QueryClientProvider client={new QueryClient()}>
      <NoAttendanceSettings
        uid="u"
        people={[
          { id: "a", sap_id: "9000001" },
          { id: "b", sap_id: "9000002" },
        ]}
      />
    </QueryClientProvider>,
  );
const now = new Date();
const M0 = `${now.getFullYear()}-${String(now.getMonth() + 1).padStart(2, "0")}-01`;

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
  m.set.mockClear();
  m.list = [];
});

describe("Neevidujú dochádzku", () => {
  it("zapne voľbu až po potvrdení", async () => {
    const confirm = vi.spyOn(window, "confirm").mockReturnValue(false);
    show();
    const button = screen.getByRole("button", { name: "Neevidovať" });
    fireEvent.change(screen.getByLabelText(/nebude evidovať/), { target: { value: "b" } });
    await waitFor(() => expect(button).toBeEnabled());
    fireEvent.click(button);
    expect(m.set).not.toHaveBeenCalled();
    confirm.mockReturnValue(true);
    fireEvent.click(button);
    await waitFor(() => expect(m.set).toHaveBeenCalledWith("b", true, M0));
  });

  it("zapnutý účet sa neponúka znova a dá sa vrátiť", async () => {
    vi.spyOn(window, "confirm").mockReturnValue(true);
    m.list = [{ id: "a", from: M0, to: null }];
    show();
    fireEvent.click(await screen.findByRole("button", { name: "Znova evidovať 9000001" }));
    await waitFor(() => expect(m.set).toHaveBeenCalledWith("a", false, M0));
    expect(screen.queryByRole("option", { name: "9000001" })).toBeNull();
  });
});
