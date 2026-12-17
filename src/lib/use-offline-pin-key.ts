// Verejný kľúč pre PIN bez siete na stránke kiosku: načíta uloženú kópiu pri štarte a obnoví ju zo servera vždy, keď kiosk
// práve dokončil úspešnú výmenu so serverom (zmena `refreshToken`), takže po výmene kľúča na serveri sa kópia sama vymení.
import { useEffect, useState } from "react";
import {
  loadOfflinePinKey,
  refreshOfflinePinKey,
  type OfflineKeyFetcher,
  type OfflinePinKeyHandle,
} from "./kiosk-offline-key";

/**
 * @param enabled   Kiosk je aktívny a nastavenie organizácie povoľuje PIN (`snapshot.pinLogin`).
 * @param refreshToken  Mení sa s každou úspešnou výmenou so serverom; null = server teraz nedostupný (obnova sa nespúšťa).
 */
export function useOfflinePinKey(
  enabled: boolean,
  refreshToken: string | null,
  fetchKey?: OfflineKeyFetcher,
): OfflinePinKeyHandle | null {
  const [handle, setHandle] = useState<OfflinePinKeyHandle | null>(null);

  useEffect(() => {
    let cancelled = false;
    void (async () => {
      if (!enabled) {
        setHandle(null);
        return;
      }
      if (refreshToken !== null) await refreshOfflinePinKey(fetchKey);
      const loaded = await loadOfflinePinKey();
      if (!cancelled) setHandle(loaded);
    })();
    return () => {
      cancelled = true;
    };
  }, [enabled, refreshToken, fetchKey]);

  return handle;
}
