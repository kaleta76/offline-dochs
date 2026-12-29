// Stav zariadenia kiosku pre stránku /kiosk: kľúč zariadenia, párovanie, lokálna kópia kariet a pravidelná obnova zo servera.
//
// Kiosk nemá účet. Pri štarte načíta uložený kľúč zariadenia a poslednú kópiu zoznamu kariet, takže vie razenia prijímať aj bez
// siete a bez servera. Server sa pýta v pozadí (kiosk_register, potom kiosk_sync): čaká na schválenie správcom (párovací kód),
// obnovuje zoznam kariet a zistí, či ho správca zrušil. Pri chybe spojenia opakuje s rastúcim odstupom; stav „server nedostupný“
// sa preto neodvodzuje od navigator.onLine (sieť v zariadení môže fungovať, kým server za tunelom nebeží).
//
// Beh odosielania fronty razení (kiosk-queue.ts) sa spúšťa tu, jeden na celú stránku.
import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { kioskRegister, kioskSync, kioskTerminalConfig } from "./kiosk-api";
import {
  clearKioskSnapshot,
  clearKioskTerminalConfig,
  getOrCreateKioskDeviceKey,
  loadKioskSnapshot,
  loadKioskTerminalConfig,
  replaceKioskDeviceKey,
  saveKioskSnapshot,
  saveKioskTerminalConfig,
  snapshotFromSync,
  type KioskSnapshot,
} from "./kiosk-device";
import { markServerTime } from "./kiosk-clock";
import { reportKioskQueue, startKioskSync } from "./kiosk-queue";
import { newestTerminalConfig, parseTerminalConfig, type TerminalConfig } from "./terminal-actions";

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
  /**
   * Tlačidlá a názvy kódov z konfigurácie z Accessu (migrácia 0035), z poslednej úspešnej výmeny alebo z lokálnej kópie.
   * null = server konfiguráciu nedal alebo ešte nedal: kiosk ukazuje pevné menu (Príchod, Odchod, Lekár, …).
   */
  terminalConfig: TerminalConfig | null;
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
  terminalConfig: null,
  serverReachable: null,
  problem: null,
  storageFailed: false,
};

export interface KioskDeviceControls extends KioskDevice {
  /**
   * Znovu-spárovanie zrušeného kiosku: vymení kľúč zariadenia za nový (server zrušený kľúč nikdy nepovolí) a požiada
   * o nový párovací kód. Funguje len vo fáze „revoked“. Fronta razení ostáva. Vráti false, ak sa kľúč nepodarilo vymeniť.
   */
  repair: () => Promise<boolean>;
  /** Server povedal, že karta neplatí: zoznam kariet sa stiahne hneď, nie až o REFRESH_MS. */
  refreshCards: () => void;
}

/** Odstup ďalšieho pokusu po `failures` po sebe idúcich zlyhaniach: 3 s, 6 s, 12 s … najviac 60 s. */
export const retryDelay = (failures: number): number =>
  Math.min(RETRY_MIN_MS * 2 ** Math.max(0, failures - 1), RETRY_MAX_MS);

export function useKioskDevice(): KioskDeviceControls {
  const [state, setState] = useState<KioskDevice>(initial);
  const keyRef = useRef<string | null>(null);
  /** Aktuálna konfigurácia tlačidiel; ref, aby sa novšia verzia dala určiť hneď, nie až pri vykreslení. */
  const configRef = useRef<TerminalConfig | null>(null);
  const failures = useRef(0);
  const timer = useRef<ReturnType<typeof setTimeout> | null>(null);
  const running = useRef(false);
  const stopped = useRef(false);
  /** Počas bežiaceho overenia server odmietol kartu: po jeho skončení sa zoznam kariet stiahne ešte raz. */
  const cardsStale = useRef(false);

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

  /**
   * Stiahne tlačidlá a názvy kódov z konfigurácie z Accessu. Je to doplnok k synchronizácii: chyba spojenia, server bez migrácie 0035
   * aj neplatná odpoveď nechajú doterajšiu kópiu (alebo pevné menu) a nikdy neovplyvnia stav kiosku ani razenie. Server bez platnej
   * verzie nastavení (doc = null) kópiu zruší. Novšia kópia nahradí staršiu len ak nie je staršia (ako v aplikácii).
   */
  const refreshConfig = useCallback(async (key: string) => {
    try {
      const res = await kioskTerminalConfig(key);
      if (stopped.current || keyRef.current !== key || !res.ok) return;
      const { doc, configVersion, ord } = res.value;
      if (doc === null) {
        configRef.current = null;
        await clearKioskTerminalConfig();
        if (!stopped.current && keyRef.current === key)
          setState((s) => ({ ...s, terminalConfig: null }));
        return;
      }
      const parsed = parseTerminalConfig(configVersion, doc, ord);
      if (!parsed) return;
      const current = configRef.current;
      const next = newestTerminalConfig(current, parsed);
      if (next === current) return;
      configRef.current = next;
      setState((s) => ({ ...s, terminalConfig: next }));
      await saveKioskTerminalConfig(next);
    } catch {
      /* konfigurácia je doplnok; úložisko alebo odpoveď sa nepodarili: ostáva doterajšia kópia */
    }
  }, []);

  const check = useCallback(async () => {
    const key = keyRef.current;
    if (!key || running.current || stopped.current) return;
    running.current = true;
    clearTimer();
    try {
      const reg = await kioskRegister(key, null);
      if (stopped.current) return;
      // Počas dopytu sa vymenil kľúč (znovu-spárovanie): odpoveď patrí starému kľúču, nový sa overí hneď po skončení.
      if (keyRef.current !== key) return schedule(0);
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
        configRef.current = null;
        if (keyRef.current !== key) return schedule(0);
        setState((s) => ({
          ...s,
          phase: "revoked",
          pairing: null,
          snapshot: null,
          terminalConfig: null,
          serverReachable: true,
          problem: null,
        }));
        return schedule(REFRESH_MS);
      }
      const sync = await kioskSync(key);
      if (stopped.current) return;
      if (keyRef.current !== key) return schedule(0);
      if (!sync.ok) return fail();
      markServerTime(sync.value.serverTime);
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
      void refreshConfig(key);
      void reportKioskQueue(key, true);
    } finally {
      running.current = false;
      if (cardsStale.current) {
        cardsStale.current = false;
        schedule(0);
      }
    }
  }, [fail, refreshConfig, schedule]);

  useEffect(() => {
    checkRef.current = check;
  }, [check]);

  useEffect(() => {
    stopped.current = false;
    void (async () => {
      try {
        const { key } = await getOrCreateKioskDeviceKey();
        const snapshot = await loadKioskSnapshot();
        const terminalConfig = snapshot ? await loadKioskTerminalConfig().catch(() => null) : null;
        if (stopped.current) return;
        keyRef.current = key;
        configRef.current = terminalConfig;
        // Uložená kópia znamená, že kiosk už bol schválený: pracuje hneď, aj keď server neodpovedá.
        setState((s) => ({
          ...s,
          key,
          snapshot,
          terminalConfig,
          phase: snapshot ? "active" : "loading",
        }));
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

  const repairing = useRef(false);
  const phaseRef = useRef<KioskPhase>(state.phase);
  useEffect(() => {
    phaseRef.current = state.phase;
  }, [state.phase]);

  const repair = useCallback(async (): Promise<boolean> => {
    if (phaseRef.current !== "revoked" || repairing.current || stopped.current) return false;
    repairing.current = true;
    try {
      // Kópia kariet sa maže v replaceKioskDeviceKey skôr než sa vymení kľúč; fronta razení sa nedotkne.
      const key = await replaceKioskDeviceKey();
      if (stopped.current) return false;
      keyRef.current = key;
      configRef.current = null;
      failures.current = 0;
      clearTimer();
      setState((s) => ({
        ...s,
        key,
        phase: "loading",
        pairing: null,
        snapshot: null,
        terminalConfig: null,
        serverReachable: null,
        problem: null,
      }));
      void checkRef.current();
      return true;
    } catch {
      return false;
    } finally {
      repairing.current = false;
    }
  }, []);

  // Server odmietol kartu (pri priložení alebo pri razení): zoznam kariet sa obnoví hneď, nie až o REFRESH_MS.
  const refreshCards = useCallback(() => {
    if (running.current) cardsStale.current = true;
    else void checkRef.current();
  }, []);

  const revoked = state.phase === "revoked";
  useEffect(() => {
    if (!state.key || revoked) return;
    return startKioskSync(() => keyRef.current, {
      onCardRejected: refreshCards,
      onSent: () => {
        const key = keyRef.current;
        if (key) void reportKioskQueue(key, false);
      },
    });
  }, [state.key, revoked, refreshCards]);

  return useMemo(() => ({ ...state, repair, refreshCards }), [state, repair, refreshCards]);
}
