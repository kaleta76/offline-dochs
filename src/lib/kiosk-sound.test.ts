import { beforeEach, describe, expect, it, vi } from "vitest";
import {
  DEFAULT_SOUND_LEVEL,
  SOUND_STORAGE_KEY,
  TONES,
  cycleSoundLevel,
  getSoundLevel,
  playSound,
  resetKioskSoundForTests,
  setSoundLevel,
  soundForTransition,
} from "./kiosk-sound";

/** Falošný AudioContext: zaznamená každý tón (frekvencia, začiatok, vrcholová hlasitosť). */
function fakeAudio(state: "running" | "suspended" = "running") {
  const tones: Array<{ f: number; start: number; type: string; peak: number }> = [];
  const resume = vi.fn(async () => undefined);
  const ctx = {
    state,
    currentTime: 10,
    destination: {},
    resume,
    createOscillator: () => {
      const rec = { f: 0, start: 0, type: "", peak: 0 };
      tones.push(rec);
      return {
        set type(v: string) {
          rec.type = v;
        },
        frequency: {
          set value(v: number) {
            rec.f = v;
          },
        },
        connect: vi.fn(),
        start: (t: number) => {
          rec.start = t;
        },
        stop: vi.fn(),
      };
    },
    createGain: () => ({
      gain: {
        setValueAtTime: vi.fn(),
        exponentialRampToValueAtTime: (v: number) => {
          const last = tones[tones.length - 1];
          if (last && v > last.peak) last.peak = v;
        },
      },
      connect: vi.fn(),
    }),
  };
  return { ctx: ctx as unknown as AudioContext, tones, resume };
}

beforeEach(() => {
  localStorage.clear();
  resetKioskSoundForTests();
});

describe("kiosk-sound: nastavenie hlasitosti", () => {
  it("predvolene je stredná hlasitosť a nič sa nezapisuje, kým sa nezmení", () => {
    expect(getSoundLevel()).toBe(DEFAULT_SOUND_LEVEL);
    expect(localStorage.getItem(SOUND_STORAGE_KEY)).toBeNull();
  });

  it("zmena sa uloží na zariadení a po obnovení sa načíta", () => {
    setSoundLevel(3);
    expect(JSON.parse(localStorage.getItem(SOUND_STORAGE_KEY)!)).toEqual({ level: 3 });
    resetKioskSoundForTests();
    expect(getSoundLevel()).toBe(3);
  });

  it("poškodený alebo cudzí záznam dá predvolenú hodnotu", () => {
    for (const raw of ["{", "null", '{"level":7}', '{"level":"2"}', "[]"]) {
      localStorage.setItem(SOUND_STORAGE_KEY, raw);
      resetKioskSoundForTests();
      expect(getSoundLevel()).toBe(DEFAULT_SOUND_LEVEL);
    }
  });

  it("nedostupné úložisko nezlomí nič: nastavenie platí aspoň do obnovenia stránky", () => {
    const spy = vi.spyOn(Storage.prototype, "setItem").mockImplementation(() => {
      throw new Error("quota");
    });
    expect(() => setSoundLevel(1)).not.toThrow();
    expect(getSoundLevel()).toBe(1);
    spy.mockRestore();
  });

  it("tlačidlo prepína potichu, stredne, hlasno, vypnuté a znova potichu", () => {
    setSoundLevel(1);
    expect([cycleSoundLevel(), cycleSoundLevel(), cycleSoundLevel(), cycleSoundLevel()]).toEqual([
      2, 3, 0, 1,
    ]);
  });
});

describe("kiosk-sound: prehrávanie", () => {
  it("odozva razenia sú dva stúpajúce tóny; hlasnosť sa riadi nastavením", () => {
    const a = fakeAudio();
    resetKioskSoundForTests(() => a.ctx);
    playSound("ok", 1);
    playSound("ok", 3);
    const freqs = a.tones.map((t) => t.f);
    expect(freqs).toEqual([660, 990, 660, 990]);
    expect(freqs[1]).toBeGreaterThan(freqs[0]!);
    expect(a.tones[2]!.peak).toBeGreaterThan(a.tones[0]!.peak);
    expect(a.tones[1]!.start).toBeGreaterThan(a.tones[0]!.start);
  });

  it("chyba je nižší tón než ostatné zvuky", () => {
    const lowest = (k: keyof typeof TONES) => Math.min(...TONES[k].map((t) => t.f));
    expect(lowest("error")).toBeLessThan(lowest("tap"));
    expect(lowest("error")).toBeLessThan(lowest("card"));
    expect(lowest("error")).toBeLessThan(lowest("ok"));
  });

  it("pri vypnutom zvuku sa nevytvorí ani zvukový kontext", () => {
    const factory = vi.fn(() => fakeAudio().ctx);
    resetKioskSoundForTests(factory);
    setSoundLevel(0);
    playSound("ok");
    playSound("error");
    expect(factory).not.toHaveBeenCalled();
  });

  it("pozastavený kontext sa po geste obnoví", () => {
    const a = fakeAudio("suspended");
    resetKioskSoundForTests(() => a.ctx);
    playSound("card");
    expect(a.resume).toHaveBeenCalledTimes(1);
  });

  it("chyba zvukovej časti nikdy nevyletí do aplikácie", () => {
    resetKioskSoundForTests(() => {
      throw new Error("bez zvukovej karty");
    });
    expect(() => playSound("ok")).not.toThrow();
    resetKioskSoundForTests(() => null);
    expect(() => playSound("error")).not.toThrow();
  });

  it("rýchle ťuknutia za sebou nezvonia viackrát", () => {
    const a = fakeAudio();
    resetKioskSoundForTests(() => a.ctx);
    playSound("tap");
    playSound("tap");
    expect(a.tones).toHaveLength(1);
  });
});

describe("kiosk-sound: ktorý zvuk patrí k zmene obrazovky", () => {
  it("karta: hneď pri čítaní, nie po odpovedi servera", () => {
    expect(soundForTransition("idle", "checking")).toBe("card");
    expect(soundForTransition("idle", "known")).toBe("card");
    expect(soundForTransition("checking", "known")).toBeNull();
    expect(soundForTransition("known", "known")).toBeNull();
  });

  it("razenie ozve vždy, aj druhé za sebou", () => {
    expect(soundForTransition("known", "done")).toBe("ok");
    expect(soundForTransition("done", "done")).toBe("ok");
    expect(soundForTransition("pin", "done")).toBe("ok");
  });

  it("chyba a neznáma karta sa ozvú raz za zmenu", () => {
    expect(soundForTransition("checking", "unknown")).toBe("error");
    expect(soundForTransition("checking", "unknown-offline")).toBe("error");
    expect(soundForTransition("known", "error")).toBe("error");
    expect(soundForTransition("error", "error")).toBeNull();
  });

  it("návrat na úvodnú obrazovku a ostatné podobrazovky sú tiché", () => {
    for (const k of ["idle", "month", "pin", "forgot", "unverified", "pin-set"]) {
      expect(soundForTransition("done", k)).toBeNull();
    }
    expect(soundForTransition("known", "month")).toBeNull();
    expect(soundForTransition("month", "known")).toBeNull();
  });
});
