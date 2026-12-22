import { useSyncExternalStore } from "react";

/**
 * Zvukové odozvy kiosku (22. 12. 2026): krátke tóny z Web Audio, žiadne zvukové súbory. Zvuk je len pomôcka: nikdy nesmie
 * zdržať ani pokaziť razenie (každá chyba sa potichu zahodí) a nenesie nič osobné. Nastavenie hlasitosti je len na tomto
 * zariadení (localStorage), nič sa neposiela na server.
 */
export type KioskSoundKind = "tap" | "card" | "ok" | "error";

/** 0 = vypnuté, 1 = potichu, 2 = stredne, 3 = hlasno. */
export type SoundLevel = 0 | 1 | 2 | 3;

export const SOUND_STORAGE_KEY = "kiosk-sound-v1";
export const DEFAULT_SOUND_LEVEL: SoundLevel = 2;
export const SOUND_LABELS: Record<SoundLevel, string> = {
  0: "vypnuté",
  1: "potichu",
  2: "stredne",
  3: "hlasno",
};

const PEAK_GAIN: Record<Exclude<SoundLevel, 0>, number> = { 1: 0.06, 2: 0.16, 3: 0.4 };

type Tone = { f: number; at: number; dur: number; type?: OscillatorType };
export const TONES: Record<KioskSoundKind, Tone[]> = {
  tap: [{ f: 1400, at: 0, dur: 0.03 }],
  card: [{ f: 880, at: 0, dur: 0.1 }],
  ok: [
    { f: 660, at: 0, dur: 0.1 },
    { f: 990, at: 0.12, dur: 0.18 },
  ],
  error: [
    { f: 220, at: 0, dur: 0.18, type: "triangle" },
    { f: 175, at: 0.2, dur: 0.28, type: "triangle" },
  ],
};

function parseLevel(raw: string | null): SoundLevel {
  if (raw === null) return DEFAULT_SOUND_LEVEL;
  try {
    const v = (JSON.parse(raw) as { level?: unknown } | null)?.level;
    if (v === 0 || v === 1 || v === 2 || v === 3) return v;
  } catch {
    // poškodený záznam: predvolená hodnota
  }
  return DEFAULT_SOUND_LEVEL;
}

let cached: SoundLevel | null = null;
const listeners = new Set<() => void>();

export function getSoundLevel(): SoundLevel {
  if (cached !== null) return cached;
  let raw: string | null = null;
  try {
    raw = localStorage.getItem(SOUND_STORAGE_KEY);
  } catch {
    // úložisko nie je dostupné: predvolená hodnota
  }
  cached = parseLevel(raw);
  return cached;
}

export function setSoundLevel(level: SoundLevel): void {
  cached = level;
  try {
    localStorage.setItem(SOUND_STORAGE_KEY, JSON.stringify({ level }));
  } catch {
    // úložisko plné alebo zakázané: nastavenie platí len do obnovenia stránky
  }
  for (const l of listeners) l();
}

/** Prepne hlasitosť: potichu, stredne, hlasno, vypnuté, a znova potichu. Vráti novú hodnotu. */
export function cycleSoundLevel(): SoundLevel {
  const cur = getSoundLevel();
  const next: SoundLevel = cur === 3 ? 0 : cur === 0 ? 1 : ((cur + 1) as SoundLevel);
  setSoundLevel(next);
  return next;
}

export function useSoundLevel(): SoundLevel {
  return useSyncExternalStore(
    (cb) => {
      listeners.add(cb);
      return () => listeners.delete(cb);
    },
    getSoundLevel,
    () => DEFAULT_SOUND_LEVEL,
  );
}

let ctx: AudioContext | null = null;
let factory: (() => AudioContext | null) | null = null;

function getContext(): AudioContext | null {
  if (ctx) return ctx;
  if (factory) {
    ctx = factory();
    return ctx;
  }
  const w = window as unknown as {
    AudioContext?: typeof AudioContext;
    webkitAudioContext?: typeof AudioContext;
  };
  const Ctor = w.AudioContext ?? w.webkitAudioContext;
  if (!Ctor) return null;
  ctx = new Ctor();
  return ctx;
}

let lastTapAt = -Infinity;

/** Prehrá odozvu podľa nastavenej hlasitosti; nikdy nevyhodí chybu. */
export function playSound(kind: KioskSoundKind, level: SoundLevel = getSoundLevel()): void {
  if (level === 0) return;
  try {
    if (kind === "tap") {
      const t = Date.now();
      if (t - lastTapAt < 50) return;
      lastTapAt = t;
    }
    const c = getContext();
    if (!c) return;
    if (c.state === "suspended") void c.resume().catch(() => undefined);
    const t0 = c.currentTime;
    const peak = PEAK_GAIN[level];
    for (const tone of TONES[kind]) {
      const osc = c.createOscillator();
      const gain = c.createGain();
      osc.type = tone.type ?? "sine";
      osc.frequency.value = tone.f;
      const s = t0 + tone.at;
      gain.gain.setValueAtTime(0.0001, s);
      gain.gain.exponentialRampToValueAtTime(peak, s + 0.008);
      gain.gain.exponentialRampToValueAtTime(0.0001, s + tone.dur);
      osc.connect(gain);
      gain.connect(c.destination);
      osc.start(s);
      osc.stop(s + tone.dur + 0.02);
    }
  } catch {
    // zvuk nikdy nesmie pokaziť razenie
  }
}

/**
 * Ktorý zvuk patrí k zmene obrazovky kiosku: priložená karta (hneď ako sa číta), zapísané razenie, chyba alebo neznáma karta.
 * Nové objekty obrazovky s rovnakým druhom (napr. doplnené posledné razenie) ticho; „done“ a „error“ s novým objektom ozve vždy.
 */
export function soundForTransition(prev: string, next: string): KioskSoundKind | null {
  if (next === "done") return "ok";
  if (next === "error" || next === "unknown" || next === "unknown-offline") {
    return prev === next ? null : "error";
  }
  if (next === "checking" && prev !== "checking") return "card";
  if (next === "known" && prev === "idle") return "card";
  return null;
}

export function resetKioskSoundForTests(
  audioFactory: (() => AudioContext | null) | null = null,
): void {
  cached = null;
  ctx = null;
  factory = audioFactory;
  lastTapAt = -Infinity;
  listeners.clear();
}
