import { useMemo, useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { Button } from "@/components/ui/button";
import type { AdminPerson } from "@/lib/admin-overview";
import { isNoAttendance, type NoAttendancePeriod } from "@/lib/no-attendance";
import { useAuth } from "@/lib/auth";
import type { KioskCall } from "@/lib/kiosk-api";
import {
  APP_PUNCH_MANY_MAX,
  describeAdminError,
  enableAppPunchAll,
  inviteKioskPin,
  kioskAdminQueryKey,
  kioskStatusOf,
  loadKioskAdmin,
  resetKioskPin,
  setAppPunch,
  setAppPunchMany,
  setKioskOrgOptions,
  setKioskPhoneLogin,
  type KioskPinInvite,
} from "@/lib/kiosk-admin";
import { personnelLabel } from "@/lib/personnel";

// Bunka tabuľky Zamestnanci na mobile: celý riadok karty, popis z `data-label` pred hodnotou (na PC sa nepoužije).
const CARD_CELL =
  "max-md:col-span-2 max-md:before:text-xs max-md:before:text-muted-foreground max-md:before:content-[attr(data-label)]";

const fmt = (iso: string | null) => {
  if (!iso || Number.isNaN(Date.parse(iso))) return "—";
  return new Date(iso).toLocaleString("sk-SK", { dateStyle: "short", timeStyle: "short" });
};

type Notice = { kind: "ok" | "error"; text: string } | null;

/**
 * Razenie z aplikácie a kiosk PIN po zamestnancoch (karta Prevádzka, migrácia 0027).
 *
 * Správca tu zapína prihlásenie PIN-om na kioskoch, určuje predvolenú hodnotu „razenie z aplikácie“, mení ju zamestnancom (jednotlivo aj
 * hromadne), vydáva jednorazový kód na prvý PIN pre človeka bez karty a zruší PIN. Kód sa ukáže len raz a drží sa len v stave tohto
 * panela (nikdy vo vyrovnávacej pamäti dopytov). Databáza bez migrácie 0027 nevracia `options`, vtedy sa panel nezobrazí.
 */
export function KioskPunchAdmin({
  people,
  noAttendance,
}: {
  people: AdminPerson[];
  noAttendance?: readonly NoAttendancePeriod[] | undefined;
}) {
  const today = new Date();
  const thisMonth = { y: today.getFullYear(), m: today.getMonth() + 1 };
  const { organization, session } = useAuth();
  const qc = useQueryClient();
  const queryKey = kioskAdminQueryKey(organization?.id, session?.user.id);
  const data = useQuery({ queryKey, queryFn: () => loadKioskAdmin() });

  const [busy, setBusy] = useState(false);
  const [notice, setNotice] = useState<Notice>(null);
  const [selected, setSelected] = useState<ReadonlySet<string>>(new Set());
  const [issued, setIssued] = useState<{ userId: string; invite: KioskPinInvite } | null>(null);

  const overview = data.data;
  const options = overview?.options ?? null;

  const withNumber = useMemo(
    () =>
      people.filter((p) => p.sap_id).sort((a, b) => (a.sap_id ?? "").localeCompare(b.sap_id ?? "")),
    [people],
  );
  const rows = useMemo(
    () =>
      overview && overview.options
        ? withNumber.map((p) => ({
            person: p,
            who: personnelLabel(p),
            st: kioskStatusOf(overview, p.id),
          }))
        : [],
    [overview, withNumber],
  );

  if (!overview || !options) return null;

  const noWay = rows.filter((r) => r.st.noWay);
  const selectedRows = rows.filter((r) => selected.has(r.person.id));
  const tooMany = selectedRows.length > APP_PUNCH_MANY_MAX;

  /** Spustí akciu, ukáže jej výsledok a obnoví zoznamy. */
  async function act<T>(
    run: () => Promise<KioskCall<T>>,
    success: (value: T) => Notice,
    onOk?: () => void,
  ) {
    if (busy) return;
    setBusy(true);
    setNotice(null);
    try {
      const res = await run();
      if (res.ok) {
        onOk?.();
        setNotice(success(res.value));
        await qc.invalidateQueries({ queryKey });
      } else {
        setNotice({ kind: "error", text: describeAdminError(res.error) });
      }
    } finally {
      setBusy(false);
    }
  }

  const toggle = (id: string) =>
    setSelected((prev) => {
      const next = new Set(prev);
      if (next.has(id)) next.delete(id);
      else next.add(id);
      return next;
    });

  function changePhoneLogin(on: boolean) {
    void act(
      () => setKioskPhoneLogin(on),
      () => ({
        kind: "ok",
        text: on
          ? "Prihlásenie mobilom je zapnuté. Kiosky ukážu tlačidlo „Prihlásiť mobilom“ do 5 minút."
          : "Prihlásenie mobilom je vypnuté. Razenie kartou sa nemení.",
      }),
    );
  }

  function changePinLogin(on: boolean) {
    void act(
      () => setKioskOrgOptions({ pinLogin: on }),
      () => ({
        kind: "ok",
        text: on
          ? "Prihlásenie PIN-om je zapnuté. Kiosky ukážu tlačidlo „Zabudnutá karta“ do 5 minút."
          : "Prihlásenie PIN-om je vypnuté. Razenie kartou sa nemení.",
      }),
    );
  }

  function changeDefault(on: boolean) {
    if (
      !on &&
      !window.confirm(
        "Vypnúť razenie z aplikácie ako predvolenú hodnotu? Zamestnanci bez vlastnej voľby (aj noví) budú raziť len na kiosku. Skontrolujte, že majú kartu alebo PIN.",
      )
    )
      return;
    void act(
      () => setKioskOrgOptions({ appPunchDefault: on }),
      () => ({
        kind: "ok",
        text: on
          ? "Predvolene sa smie raziť v aplikácii."
          : "Predvolene sa razí len na kiosku. Zamestnanci s vlastnou voľbou sa nemenia.",
      }),
    );
  }

  function changeApp(row: (typeof rows)[number], allowed: boolean) {
    if (
      !allowed &&
      !row.st.ready &&
      !window.confirm(
        `Zamestnanec ${row.who} nebude mať po vypnutí žiadnu možnosť raziť (nemá aktívnu kartu ani použiteľný PIN). Pokračovať?`,
      )
    ) {
      // Bez hlásenia by to vyzeralo ako ticho ignorovaný klik (prehliadač môže okno s potvrdením aj sám zavrieť).
      setNotice({
        kind: "ok",
        text: `Razenie z aplikácie ostalo zapnuté (${row.who}): vypnutie nebolo potvrdené. Zamestnanec nemá aktívnu kartu ani použiteľný PIN, po vypnutí by nemal ako raziť. Najprv mu priraďte kartu alebo vydajte kód na PIN, potom razenie vypnite.`,
      });
      return;
    }
    void act(
      () => setAppPunch(row.person.id, allowed),
      () => ({
        kind: "ok",
        text: allowed
          ? `Razenie z aplikácie je zapnuté (${row.who}).`
          : `Razenie z aplikácie je vypnuté (${row.who}).`,
      }),
    );
  }

  function changeMany(allowed: boolean) {
    const ids = selectedRows.map((r) => r.person.id);
    if (ids.length === 0 || tooMany) return;
    const without = selectedRows.filter((r) => !r.st.ready).length;
    if (
      !allowed &&
      without > 0 &&
      !window.confirm(
        `${without} z vybraných nemá aktívnu kartu ani použiteľný PIN a po vypnutí nebudú môcť raziť. Pokračovať?`,
      )
    ) {
      setNotice({
        kind: "ok",
        text: `Razenie z aplikácie ostalo zapnuté: vypnutie nebolo potvrdené (${without} z vybraných nemá aktívnu kartu ani použiteľný PIN).`,
      });
      return;
    }
    void act(
      () => setAppPunchMany(ids, allowed),
      (n) => ({
        kind: "ok",
        text: allowed
          ? `Razenie z aplikácie je zapnuté (${n}).`
          : `Razenie z aplikácie je vypnuté (${n}).`,
      }),
      () => setSelected(new Set()),
    );
  }

  function emergency() {
    if (
      !window.confirm(
        "Zapnúť razenie z aplikácie všetkým zamestnancom v organizácii a ako predvolenú hodnotu? Použite len pri výpadku kioskov. Zmena sa zapíše do záznamu.",
      )
    )
      return;
    void act(
      () => enableAppPunchAll(),
      (n) => ({ kind: "ok", text: `Razenie z aplikácie je zapnuté všetkým (${n}).` }),
      () => setSelected(new Set()),
    );
  }

  async function issueAndShow(row: (typeof rows)[number]) {
    if (busy) return;
    setBusy(true);
    setNotice(null);
    setIssued(null);
    try {
      const res = await inviteKioskPin(row.person.id);
      if (res.ok) {
        setIssued({ userId: row.person.id, invite: res.value });
        await qc.invalidateQueries({ queryKey });
      } else {
        setNotice({ kind: "error", text: describeAdminError(res.error) });
      }
    } finally {
      setBusy(false);
    }
  }

  function resetPin(row: (typeof rows)[number]) {
    if (!window.confirm(`Zrušiť kiosk PIN zamestnanca ${row.who}?`)) return;
    void act(
      () => resetKioskPin(row.person.id),
      () => ({
        kind: "ok",
        text: "PIN je zrušený. Zamestnanec s kartou si nastaví nový na kiosku po priložení karty, ostatným vydajte kód.",
      }),
    );
  }

  const issuedRow = issued ? rows.find((r) => r.person.id === issued.userId) : undefined;
  const allSelected = rows.length > 0 && rows.every((r) => selected.has(r.person.id));

  return (
    <section className="space-y-5 rounded-sm border-2 border-foreground bg-card p-4">
      <h2 className="text-sm font-bold uppercase tracking-widest">Razenie a kiosk PIN</h2>

      <div className="space-y-2">
        {options.phoneLogin !== null && (
          <label className="flex items-start gap-2 text-sm">
            <input
              type="checkbox"
              className="mt-1"
              checked={options.phoneLogin}
              disabled={busy}
              onChange={(e) => changePhoneLogin(e.target.checked)}
            />
            <span>
              <strong>Prihlásenie mobilom na kioskoch</strong>
              <span className="block text-xs text-muted-foreground">
                Kiosk ukáže kód a zamestnanec ho potvrdí vo svojej aplikácii. Len pre zamestnancov s
                vypnutým razením z aplikácie. Karta ostáva hlavným spôsobom.
              </span>
            </span>
          </label>
        )}
        <label className="flex items-start gap-2 text-sm">
          <input
            type="checkbox"
            className="mt-1"
            checked={options.pinLogin}
            disabled={busy}
            onChange={(e) => changePinLogin(e.target.checked)}
          />
          <span>
            <strong>Prihlásenie PIN-om na kioskoch</strong>
            <span className="block text-xs text-muted-foreground">
              Na kiosku sa ukáže tlačidlo „Zabudnutá karta“ (osobné číslo a PIN). Prihlásiť sa môže
              len zamestnanec s vypnutým razením z aplikácie.
            </span>
          </span>
        </label>
        <label className="flex items-start gap-2 text-sm">
          <input
            type="checkbox"
            className="mt-1"
            checked={options.appPunchDefault}
            disabled={busy}
            onChange={(e) => changeDefault(e.target.checked)}
          />
          <span>
            <strong>Predvolene sa smie raziť v aplikácii</strong>
            <span className="block text-xs text-muted-foreground">
              Platí pre zamestnancov bez vlastnej voľby, aj pre nových. Zamestnancovi s vypnutou
              voľbou aplikácia neukáže tlačidlá razenia a nezačne registrovať jeho zariadenie
              (server razenie z aplikácie zatiaľ neodmieta). Voľba rozhoduje aj o tom, kto sa smie
              na kiosku prihlásiť mobilom alebo PIN-om, a Správa podľa nej upozorňuje.
            </span>
          </span>
        </label>
      </div>

      {notice && (
        <p
          role={notice.kind === "error" ? "alert" : "status"}
          className={`text-sm ${notice.kind === "error" ? "text-destructive" : "font-semibold"}`}
        >
          {notice.text}
        </p>
      )}

      {issued && issuedRow && (
        <div
          role="region"
          aria-label="Kód na prvý PIN"
          className="space-y-2 rounded-sm border-2 border-foreground p-3"
        >
          <p className="text-sm font-bold text-destructive">
            Kód sa zobrazí len teraz a nikde sa neukladá v čitateľnej podobe. Odovzdajte ho
            zamestnancovi osobne.
          </p>
          <p className="text-sm">
            Zamestnanec <span className="num font-bold">{issuedRow.who}</span>: kód{" "}
            <span className="num text-xl font-black tracking-widest">{issued.invite.code}</span>,
            platí do {fmt(issued.invite.expiresAt)}.
          </p>
          <p className="text-xs text-muted-foreground">
            Na kiosku ťukne na „Zabudnutá karta“, potom na „Mám kód od správcu“, zadá osobné číslo,
            tento kód a vymyslí si PIN (6 až 8 číslic).
          </p>
          {!options.pinLogin && (
            <p className="text-sm text-destructive">
              Prihlásenie PIN-om je vypnuté, kód na kiosku zatiaľ nefunguje.
            </p>
          )}
          {issuedRow.st.appPunch && (
            <p className="text-sm text-destructive">
              Zamestnanec má zapnuté razenie z aplikácie: PIN-om sa bude môcť prihlásiť až po jeho
              vypnutí.
            </p>
          )}
          <Button variant="outline" size="sm" onClick={() => setIssued(null)}>
            Skryť kód
          </Button>
        </div>
      )}

      {noWay.length > 0 && (
        <p className="text-sm text-destructive">
          Bez možnosti razenia ({noWay.length}):{" "}
          <span className="num">
            {noWay
              .slice(0, 10)
              .map((r) => r.who)
              .join(", ")}
            {noWay.length > 10 ? "…" : ""}
          </span>
          . Nemajú ani razenie z aplikácie, ani aktívnu kartu, ani použiteľný PIN.
        </p>
      )}

      <div className="space-y-2">
        <h3 className="text-sm font-bold">Zamestnanci</h3>
        {rows.length === 0 ? (
          <p className="text-sm text-muted-foreground">Žiadny zamestnanec s osobným číslom.</p>
        ) : (
          <>
            <div className="flex flex-wrap items-center gap-2">
              <Button
                variant="outline"
                size="sm"
                disabled={busy}
                onClick={() =>
                  setSelected(
                    new Set(
                      rows.filter((r) => r.st.appPunch && r.st.ready).map((r) => r.person.id),
                    ),
                  )
                }
              >
                Vybrať pripravených na kiosk
              </Button>
              <Button
                variant="outline"
                size="sm"
                disabled={busy || selectedRows.length === 0 || tooMany}
                onClick={() => changeMany(false)}
              >
                Vypnúť razenie z aplikácie vybraným ({selectedRows.length})
              </Button>
              <Button
                variant="outline"
                size="sm"
                disabled={busy || selectedRows.length === 0 || tooMany}
                onClick={() => changeMany(true)}
              >
                Zapnúť razenie z aplikácie vybraným ({selectedRows.length})
              </Button>
              {tooMany && (
                <span role="alert" className="text-xs text-destructive">
                  Naraz najviac {APP_PUNCH_MANY_MAX} zamestnancov.
                </span>
              )}
            </div>
            <p className="text-xs text-muted-foreground">
              „Pripravený“ = má aktívnu kartu alebo použiteľný PIN (PIN je zapnutý v organizácii a
              nie je zablokovaný do zrušenia). Razenie z aplikácie vypínajte až pripraveným.
            </p>
            {/* Na mobile (pod md) sa riadok tabuľky zobrazí ako karta, aby tlačidlá neboli odrezané za pravým okrajom. */}
            <div className="overflow-x-auto">
              <table className="block w-full text-sm md:table">
                <thead className="max-md:block">
                  <tr className="border-b-2 border-foreground text-left text-xs uppercase max-md:flex">
                    <th className="py-1 max-md:flex max-md:items-center max-md:gap-2 max-md:after:text-xs max-md:after:font-normal max-md:after:normal-case max-md:after:content-['Vybrať_všetkých']">
                      <input
                        type="checkbox"
                        aria-label="Vybrať všetkých"
                        checked={allSelected}
                        disabled={busy}
                        onChange={(e) =>
                          setSelected(
                            e.target.checked ? new Set(rows.map((r) => r.person.id)) : new Set(),
                          )
                        }
                      />
                    </th>
                    <th className="max-md:hidden">Osobné číslo</th>
                    <th className="max-md:hidden">Razenie z aplikácie</th>
                    <th className="max-md:hidden">Karta</th>
                    <th className="max-md:hidden">Kiosk PIN</th>
                    <th className="max-md:hidden" />
                  </tr>
                </thead>
                <tbody className="max-md:block">
                  {rows.map((r) => (
                    <tr
                      key={r.person.id}
                      className="border-b border-border max-md:grid max-md:grid-cols-[auto_1fr] max-md:items-center max-md:gap-x-2 max-md:gap-y-1 max-md:py-2"
                    >
                      <td className="py-1.5 pr-2">
                        <input
                          type="checkbox"
                          aria-label={`Vybrať ${r.who}`}
                          checked={selected.has(r.person.id)}
                          disabled={busy}
                          onChange={() => toggle(r.person.id)}
                        />
                      </td>
                      <td className="num pr-2 font-semibold">{r.who}</td>
                      <td data-label="Razenie z aplikácie: " className={`pr-2 ${CARD_CELL}`}>
                        {r.st.appPunch ? "Áno" : "Nie"}
                        {!r.st.ownChoice && (
                          <span className="text-xs text-muted-foreground"> (predvolené)</span>
                        )}{" "}
                        <Button
                          variant="outline"
                          size="sm"
                          disabled={busy}
                          aria-label={`${r.st.appPunch ? "Vypnúť" : "Zapnúť"} razenie z aplikácie ${r.who}`}
                          onClick={() => changeApp(r, !r.st.appPunch)}
                        >
                          {r.st.appPunch ? "Vypnúť" : "Zapnúť"}
                        </Button>
                      </td>
                      <td data-label="Karta: " className={`pr-2 ${CARD_CELL}`}>
                        {r.st.hasCard ? "Má aktívnu" : "—"}
                      </td>
                      <td data-label="Kiosk PIN: " className={`pr-2 ${CARD_CELL}`}>
                        {r.st.hasPin
                          ? r.st.pinLock === "reset"
                            ? "Zablokovaný, kým ho nezrušíte"
                            : r.st.pinLock === "temporary"
                              ? "Má PIN (dočasne zamknutý)"
                              : "Má PIN"
                          : r.st.inviteUntil
                            ? `Kód vydaný, platí do ${fmt(r.st.inviteUntil)}`
                            : "Nemá"}
                        {r.st.noWay && !isNoAttendance(noAttendance, r.person.id, thisMonth) && (
                          <span className="block text-xs font-semibold text-destructive">
                            Bez možnosti razenia
                          </span>
                        )}
                      </td>
                      <td className="text-right max-md:col-span-2 max-md:text-left">
                        {r.st.hasPin ? (
                          <Button
                            variant="outline"
                            size="sm"
                            disabled={busy}
                            aria-label={`Zrušiť PIN ${r.who}`}
                            onClick={() => resetPin(r)}
                          >
                            {r.st.pinLock ? "Odblokovať (zrušiť PIN)" : "Zrušiť PIN"}
                          </Button>
                        ) : (
                          <Button
                            variant="outline"
                            size="sm"
                            disabled={busy}
                            aria-label={`Vydať kód na PIN ${r.who}`}
                            onClick={() => void issueAndShow(r)}
                          >
                            {r.st.inviteUntil ? "Nový kód" : "Vydať kód"}
                          </Button>
                        )}
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          </>
        )}
      </div>

      <div className="space-y-1 border-t-2 border-foreground pt-3">
        <h3 className="text-sm font-bold">Núdzovo</h3>
        <p className="text-xs text-muted-foreground">
          Ak kiosky nefungujú, zapnite razenie z aplikácie všetkým naraz. Zapíše sa do záznamu.
        </p>
        <Button variant="outline" size="sm" disabled={busy} onClick={emergency}>
          Núdzovo: zapnúť razenie z aplikácie všetkým
        </Button>
      </div>
    </section>
  );
}
