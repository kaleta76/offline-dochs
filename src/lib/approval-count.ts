// Počet žiadostí, ktoré čakajú na prihláseného vedúceho alebo zástupcu (migrácia 0043): číslo pri „Môj tím“.
//
// Počíta len databáza (`my_approval_count`), rovnaké pravidlá ako pri rozhodovaní. Jeden malý POST dopyt bez osobných údajov.
import { useQuery } from "@tanstack/react-query";
import { supabase } from "@/integrations/supabase/client";
import { needsRefreshOnResume, pollInterval, useUserActive } from "./activity-polling";
import { isMissingFunction } from "./rpc-helpers";

interface CountClient {
  /** Neutrálny tvar klienta: funkcia z migrácie 0043 zatiaľ nie je v generovanom `types.ts`. */
  rpc(fn: string): PromiseLike<{
    data: unknown;
    error: { code?: string | null; message?: string | null } | null;
  }>;
}
const defaultClient = supabase as unknown as CountClient;

/** Bez migrácie 0043 alebo pri nečakanej odpovedi null: značka sa neukáže. */
export async function loadApprovalCount(
  client: CountClient = defaultClient,
): Promise<number | null> {
  const res = await client.rpc("my_approval_count");
  if (res.error) {
    if (isMissingFunction(res.error)) return null;
    throw new Error(res.error.message ?? "Nepodarilo sa spojiť so serverom.");
  }
  return typeof res.data === "number" && Number.isInteger(res.data) && res.data >= 0
    ? res.data
    : null;
}

/** Text pre čítačku obrazovky a bublinu. */
export const approvalCountText = (n: number) =>
  n === 1
    ? "1 žiadosť čaká na vás"
    : n < 5
      ? `${n} žiadosti čakajú na vás`
      : `${n} žiadostí čaká na vás`;

export const APPROVAL_COUNT_QUERY_KEY = "approval-count";
const POLL_MS = 5 * 60_000;
const FRESH_MS = 60_000;

/**
 * Načíta sa po otvorení aplikácie, po návrate do okna a každých 5 minút, kým sa s ňou pracuje (databáza sa inak môže uspať).
 * Rozhodnutie v Môj tím obnoví všetky dopyty, teda aj tento.
 */
export function useApprovalCount(userId: string | undefined, enabled: boolean): number {
  const active = useUserActive();
  const query = useQuery({
    queryKey: [APPROVAL_COUNT_QUERY_KEY, userId],
    enabled: !!userId && enabled,
    queryFn: () => loadApprovalCount(),
    retry: false,
    staleTime: FRESH_MS,
    refetchInterval: pollInterval(POLL_MS, active),
    refetchOnWindowFocus: (q) => needsRefreshOnResume(Date.now(), q.state.dataUpdatedAt, FRESH_MS),
  });
  return query.isError ? 0 : (query.data ?? 0);
}
