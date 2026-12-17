import { useEffect, useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { pollInterval, useRefetchOnResume, useUserActive } from "./activity-polling";
import {
  appPunchState,
  loadAppPunch,
  readAppPunchCache,
  writeAppPunchCache,
  type AppPunchState,
} from "./app-punch";

/** Voľba sa mení zriedka (správca ju prepína ručne), preto sa pri práci s terminálom pýta len raz za 5 minút, pri otvorení a po návrate z nečinnosti. */
const APP_PUNCH_POLL_MS = 5 * 60_000;

/**
 * Smie zamestnancovi platiť razenie z aplikácie? Hodnota zo servera sa ukladá do zariadenia podľa účtu, aby terminál vedel odpoveď aj bez
 * spojenia. `pending` je true, len kým online dopyt beží a zatiaľ nie je ani uložená hodnota (terminál vtedy ešte nič neregistruje, ale
 * tlačidlá razenia nezamyká: razenie sa nikdy nezdržiava). Chyba dopytu nikdy nezakáže razenie: ostáva posledná známa hodnota alebo `unknown`.
 */
export function useAppPunch(
  userId: string | undefined,
  online: boolean,
): { state: AppPunchState; pending: boolean } {
  const [cached, setCached] = useState<{ userId: string; value: boolean | null } | null>(null);
  useEffect(() => {
    if (!userId) {
      setCached(null);
      return;
    }
    try {
      setCached({ userId, value: readAppPunchCache(localStorage, userId) });
    } catch {
      setCached({ userId, value: null });
    }
  }, [userId]);
  const active = useUserActive();
  const query = useQuery({
    queryKey: ["app-punch", userId],
    enabled: !!userId && online,
    retry: false,
    refetchInterval: pollInterval(APP_PUNCH_POLL_MS, online && active),
    queryFn: async () => {
      const allowed = await loadAppPunch();
      if (userId) writeAppPunchCache(localStorage, userId, allowed);
      return allowed;
    },
  });
  useRefetchOnResume({
    active,
    enabled: !!userId && online,
    updatedAt: query.dataUpdatedAt,
    baseMs: APP_PUNCH_POLL_MS,
    refetch: query.refetch,
  });
  // Hodnota z uloženej pamäte patrí vždy len tomu účtu, ktorý je práve prihlásený.
  const stored = cached !== null && cached.userId === userId ? cached.value : null;
  const value = query.data !== undefined ? query.data : stored;
  const waiting = !!userId && (cached === null || cached.userId !== userId);
  const pending = value === null && (waiting || (online && query.isPending));
  return { state: appPunchState(value), pending };
}
