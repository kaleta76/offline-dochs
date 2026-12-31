import { describe, expect, it } from "vitest";
import { isServiceShortcut, serviceVisibility, withServiceParam } from "./service-visibility";

describe("serviceVisibility", () => {
  it("ostrá organizácia bez parametra: karta Servis sa neukáže vôbec", () => {
    for (const search of [
      "",
      "?mesiac=11",
      "?servis=0",
      "?servis=",
      "?servis",
      "?Servis=1",
      "?servis=true",
    ]) {
      expect(serviceVisibility({ isTestOrganization: false, search })).toEqual({
        tab: false,
        tools: false,
        diagnostics: false,
        openByDefault: false,
      });
    }
  });

  it("?servis=1 odkryje kartu so všetkými nástrojmi aj diagnostikou a otvorí ju", () => {
    for (const search of ["?servis=1", "servis=1", "?mesiac=11&servis=1"]) {
      expect(serviceVisibility({ isTestOrganization: false, search })).toEqual({
        tab: true,
        tools: true,
        diagnostics: true,
        openByDefault: true,
      });
    }
  });

  it("staršie ?diagnostika=1 odkryje kartu len s diagnostikou, bez servisných nástrojov", () => {
    expect(serviceVisibility({ isTestOrganization: false, search: "?diagnostika=1" })).toEqual({
      tab: true,
      tools: false,
      diagnostics: true,
      openByDefault: true,
    });
    expect(serviceVisibility({ isTestOrganization: false, search: "?diagnostika=0" }).tab).toBe(
      false,
    );
  });

  it("testovacia organizácia má kartu vždy, ale neotvára ju sama", () => {
    expect(serviceVisibility({ isTestOrganization: true, search: "" })).toEqual({
      tab: true,
      tools: true,
      diagnostics: true,
      openByDefault: false,
    });
    expect(serviceVisibility({ isTestOrganization: true, search: "?servis=0" }).tools).toBe(true);
  });
});

describe("isServiceShortcut (Ctrl+Alt+S)", () => {
  const ev = (over: Record<string, unknown> = {}) => ({
    ctrlKey: true,
    altKey: true,
    shiftKey: false,
    metaKey: false,
    code: "KeyS",
    ...over,
  });

  it("platí len Ctrl+Alt+S podľa fyzického klávesu, nezávisle od znaku a rozloženia", () => {
    expect(isServiceShortcut(ev())).toBe(true);
    expect(isServiceShortcut(ev({ key: "ß" }))).toBe(true);
  });

  it("slovenská klávesnica: prehliadač namiesto Ctrl a Alt hlási AltGraph", () => {
    const altGraph = (over: Record<string, unknown> = {}) =>
      ev({
        ctrlKey: false,
        altKey: false,
        getModifierState: (k: string) => k === "AltGraph",
        ...over,
      });
    expect(isServiceShortcut(altGraph({ key: "đ" }))).toBe(true);
    expect(isServiceShortcut(altGraph({ code: "KeyD" }))).toBe(false);
    expect(isServiceShortcut(altGraph({ target: { tagName: "INPUT" } }))).toBe(false);
    expect(isServiceShortcut(altGraph({ getModifierState: () => false }))).toBe(false);
  });

  it("iné kombinácie neplatia", () => {
    expect(isServiceShortcut(ev({ code: "KeyD" }))).toBe(false);
    expect(isServiceShortcut(ev({ ctrlKey: false }))).toBe(false);
    expect(isServiceShortcut(ev({ altKey: false }))).toBe(false);
    expect(isServiceShortcut(ev({ shiftKey: true }))).toBe(false);
    expect(isServiceShortcut(ev({ metaKey: true }))).toBe(false);
    expect(isServiceShortcut(ev({ repeat: true }))).toBe(false);
    expect(isServiceShortcut(ev({ isComposing: true }))).toBe(false);
  });

  it("v poliach na písanie sa ignoruje (AltGr+S tam môže písať znak)", () => {
    for (const tagName of ["INPUT", "TEXTAREA", "SELECT"]) {
      expect(isServiceShortcut(ev({ target: { tagName } }))).toBe(false);
    }
    expect(isServiceShortcut(ev({ target: { tagName: "DIV", isContentEditable: true } }))).toBe(
      false,
    );
    expect(isServiceShortcut(ev({ target: { tagName: "DIV" } }))).toBe(true);
    expect(isServiceShortcut(ev({ target: { tagName: "BUTTON" } }))).toBe(true);
    expect(isServiceShortcut(ev({ target: null }))).toBe(true);
  });
});

describe("withServiceParam", () => {
  it("pridá servis=1 a ostatné parametre zachová", () => {
    expect(withServiceParam("")).toBe("?servis=1");
    expect(withServiceParam("?mesiac=11")).toBe("?mesiac=11&servis=1");
    expect(withServiceParam("?servis=0&mesiac=11")).toBe("?servis=1&mesiac=11");
    expect(withServiceParam("?servis=1")).toBe("?servis=1");
  });

  it("výsledok odkryje a otvorí kartu aj v ostrej organizácii", () => {
    expect(
      serviceVisibility({ isTestOrganization: false, search: withServiceParam("?diagnostika=1") }),
    ).toEqual({ tab: true, tools: true, diagnostics: true, openByDefault: true });
  });
});
