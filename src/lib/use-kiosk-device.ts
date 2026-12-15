// Stav zariadenia kiosku pre stránku /kiosk: kľúč zariadenia, párovanie, lokálna kópia kariet a pravidelná obnova zo servera.
//
// Kiosk nemá účet. Pri štarte načíta uložený kľúč zariadenia a poslednú kópiu zoznamu kariet, takže vie razenia prijímať aj bez
// siete a bez servera. Server sa pýta v pozadí (kiosk_register, potom kiosk_sync): čaká na schválenie správcom (párovací kód),
// obnovuje zoznam kariet a zistí, či ho správca zrušil. Pri chybe spojenia opakuje s rastúcim odstupom; stav „server nedostupný“
// sa preto neodvodzuje od navigator.onLine (sieť v zariadení môže fungovať, kým server za tunelom nebeží).
//
// Beh odosielania fronty razení (kiosk-queue.ts) sa spúšťa tu, jeden na celú stránku.
import { useCallback, useEffect, useRef, useState } from "react";
import { kioskRegister, kioskSync } from "./kiosk-api";
import {
  clearKioskSnapshot,
  getOrCreateKioskDeviceKey,
  loadKioskSnapshot,
  saveKioskSnapshot,
  snapshotFromSync,
  type KioskSnapshot,
} from "./kiosk-device";
import { startKioskSync } from "./kiosk-queue";

export const PAIRING_POLL_MS = 5_000;
export const REFRESH_MS = 5 * 60_000;
export const RETRY_MIN_MS = 3_000;
export const RETRY_MAX_MS = 60_000;

export type KioskPhase = "loading" | "pairing" | "active" | "revoked";

export interface KioskDevice {
  phase: KioskPhase;
  key: string | null;
  pairing: { code: string; expiresAt: string | null } | null;
  snapshot: KioskSnapshot | null;
  /** null = zatiaľ nevieme; false = posledná výmena so serverom zlyhala (kiosk pracuje z uloženej kópie). */
  serverReachable: boolean | null;
  /** Schválený kiosk, ale server nevrátil kľúč organizácie (nemalo by nastať); text pre obrazovku. */
  problem: string | null;
  /** Úložisko prehliadača (IndexedDB) sa nedá použiť: razenia by sa nedali bezpečne uložiť. */
  storageFailed: boolean;
}

const initial: KioskDevice = {
  phase: "loading",
  key: null,
  pairing: null,
  snapshot: null,
  serverReachable: null,
  problem: null,
  storageFailed: false,
};

/** Odstup ďalšieho pokusu po `failures` po sebe idúcich zlyhaniach: 3 s, 6 s, 12 s … najviac 60 s. */
export const retryDelay = (failures: number): number =>
  Math.min(RETRY_MIN_MS * 2 ** Math.max(0, failures - 1), RETRY_MAX_MS);

export function useKioskDevice(): KioskDevice {
  const [state, setState] = useState<KioskDevice>(initial);
  const keyRef = useRef<string | null>(null);
  const failures = useRef(0);
  const timer = useRef<ReturnType<typeof setTimeout> | null>(null);
  const running = useRef(false);
  const stopped = useRef(false);

  const clearTimer = () => {
    if (timer.current) clearTimeout(timer.current);
    timer.current = null;
  };

  // Funkcie sa odvolávajú samy cez ref, aby naplánovaný pokus vždy volal aktuálnu verziu.
  const checkRef = useRef<() => Promise<void>>(async () => undefined);

  const schedule = useCallback((ms: number) => {
    clearTimer();
    if (stopped.current) return;
    timer.current = setTimeout(() => void checkRef.current(), ms);
  }, []);

  const fail = useCallback(() => {
    failures.current += 1;
    setState((s) => ({ ...s, serverReachable: false }));
    schedule(retryDelay(failures.current));
  }, [schedule]);

  const check = useCallback(async () => {
    const key = keyRef.current;
    if (!key || running.current || stopped.current) return;
    running.current = true;
    clearTimer();
    try {
      const reg = await kioskRegister(key, null);
      if (stopped.current) return;
      if (!reg.ok) return fail();
      if (reg.value.status === "pending") {
        failures.current = 0;
        setState((s) => ({
          ...s,
          phase: "pairing",
          pairing: reg.value.pairingCode
            ? { code: reg.value.pairingCode, expiresAt: reg.value.pairingExpiresAt }
            : null,
          serverReachable: true,
          problem: null,
        }));
        return schedule(PAIRING_POLL_MS);
      }
      if (reg.value.status === "revoked") {
        failures.current = 0;
        // Kópiu kariet zrušený kiosk nesmie držať; fronta razení ostáva (nikdy sa tu nemaže).
        await clearKioskSnapshot().catch(() => undefined);
        setState((s) => ({
          ...s,
          phase: "revoked",
          pairing: null,
          snapshot: null,
          serverReachable: true,
          problem: null,
        }));
        return schedule(REFRESH_MS);
      }
      const sync = await kioskSync(key);
      if (stopped.current) return;
      if (!sync.ok) return fail();
      const snapshot = snapshotFromSync(sync.value);
      if (!snapshot) {
        failures.current += 1;
        setState((s) => ({
          ...s,
          serverReachable: true,
          problem: "Server nevrátil kľúč organizácie. Obráťte sa na správcu.",
        }));
        return schedule(retryDelay(failures.current));
      }
      let storageFailed = false;
      try {
        await saveKioskSnapshot(snapshot);
      } catch {
        storageFailed = true;
      }
      failures.current = 0;
      setState((s) => ({
        ...s,
        phase: "active",
        pairing: null,
        snapshot,
        serverReachable: true,
        problem: null,
        storageFailed: s.storageFailed || storageFailed,
      }));
      schedule(REFRESH_MS);
    } finally {
      running.current = false;
    }
  }, [fail, schedule]);

  useEffect(() => {
    checkRef.current = check;
  }, [check]);

  useEffect(() => {
    stopped.current = false;
    void (async () => {
      try {
        const { key } = await getOrCreateKioskDeviceKey();
        const snapshot = await loadKioskSnapshot();
        if (stopped.current) return;
        keyRef.current = key;
        // Uložená kópia znamená, že kiosk už bol schválený: pracuje hneď, aj keď server neodpovedá.
        setState((s) => ({ ...s, key, snapshot, phase: snapshot ? "active" : "loading" }));
      } catch {
        if (!stopped.current) setState((s) => ({ ...s, storageFailed: true }));
        return;
      }
      void checkRef.current();
    })();
    const onOnline = () => {
      failures.current = 0;
      void checkRef.current();
    };
    window.addEventListener("online", onOnline);
    return () => {
      stopped.current = true;
      clearTimer();
      window.removeEventListener("online", onOnline);
    };
  }, []);

  const revoked = state.phase === "revoked";
  useEffect(() => {
    if (!state.key || revoked) return;
    return startKioskSync(() => keyRef.current);
  }, [state.key, revoked]);

  return state;
}
