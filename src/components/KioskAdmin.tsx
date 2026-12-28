import { useMemo, useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import type { AdminPerson } from "@/lib/admin-overview";
import { useAuth } from "@/lib/auth";
import type { KioskCall } from "@/lib/kiosk-api";
import {
  CODE_RE,
  KIOSK_LABEL_MAX,
  REVOKED_CARDS_SHOWN_MAX,
  approveKiosk,
  assignCard,
  describeAdminError,
  kioskAdminQueryKey,
  loadKioskAdmin,
  normalizeCode,
  resetKioskPin,
  revokeCard,
  revokeKiosk,
} from "@/lib/kiosk-admin";
import { personnelLabel } from "@/lib/personnel";

const fmt = (iso: string | null) => {
  if (!iso || Number.isNaN(Date.parse(iso))) return "—";
  return new Date(iso).toLocaleString("sk-SK", { dateStyle: "short", timeStyle: "short" });
};

type Notice = { kind: "ok" | "error"; text: string } | null;

/**
 * Správa kioskov a kariet (karta Prevádzka): schválenie kiosku podľa kódu z jeho obrazovky, priradenie karty podľa kódu,
 * ktorý kiosk ukázal po priložení neznámej karty, zrušenie kiosku a karty, zrušenie kiosk PIN-u a prehľad zrušených kariet. Číslo karty
 * ani jej odtlačok sa tu nikdy neukazujú: správca vidí len osobné číslo a časy priradenia a zrušenia.
 */
export function KioskAdmin({ people }: { people: AdminPerson[] }) {
  const { organization, session } = useAuth();
  const qc = useQueryClient();
  const queryKey = kioskAdminQueryKey(organization?.id, session?.user.id);
  const data = useQuery({ queryKey, queryFn: () => loadKioskAdmin() });

  const [pairCode, setPairCode] = useState("");
  const [pairLabel, setPairLabel] = useState("");
  const [claimCode, setClaimCode] = useState("");
  const [claimUser, setClaimUser] = useState("");
  const [busy, setBusy] = useState(false);
  const [pairNotice, setPairNotice] = useState<Notice>(null);
  const [claimNotice, setClaimNotice] = useState<Notice>(null);
  const [listNotice, setListNotice] = useState<Notice>(null);

  const byId = useMemo(() => new Map(people.map((p) => [p.id, p])), [people]);
  const withNumber = useMemo(
    () =>
      people.filter((p) => p.sap_id).sort((a, b) => (a.sap_id ?? "").localeCompare(b.sap_id ?? "")),
    [people],
  );
  const cardsOf = useMemo(() => {
    const map = new Map<string, number>();
    for (const c of data.data?.cards ?? []) map.set(c.userId, (map.get(c.userId) ?? 0) + 1);
    return map;
  }, [data.data]);

  const pairCodeOk = CODE_RE.test(normalizeCode(pairCode));
  const pairLabelOk = pairLabel.trim().length > 0 && pairLabel.trim().length <= KIOSK_LABEL_MAX;
  const claimCodeOk = CODE_RE.test(normalizeCode(claimCode));

  const refresh = () => qc.invalidateQueries({ queryKey });

  /** Spustí akciu, ukáže jej výsledok a obnoví zoznamy. */
  async function act<T>(
    run: () => Promise<KioskCall<T>>,
    show: (n: Notice) => void,
    success: (value: T) => Notice,
  ) {
    if (busy) return;
    setBusy(true);
    show(null);
    try {
      const res = await run();
      if (res.ok) {
        show(success(res.value));
        await refresh();
      } else {
        show({ kind: "error", text: describeAdminError(res.error) });
      }
    } finally {
      setBusy(false);
    }
  }

  const approve = () =>
    act(
      () => approveKiosk(normalizeCode(pairCode), pairLabel.trim()),
      setPairNotice,
      ({ id }) => {
        if (id === null)
          return {
            kind: "error",
            text: "Kód neplatí alebo vypršal. Skontrolujte kód na obrazovke kiosku (platí 10 minút) a skúste znova.",
          };
        setPairCode("");
        setPairLabel("");
        return {
          kind: "ok",
          text: "Kiosk je schválený. Do pár sekúnd sa na ňom ukáže „Priložte kartu“.",
        };
      },
    );

  const claim = () =>
    act(
      () => assignCard(normalizeCode(claimCode), claimUser),
      setClaimNotice,
      () => {
        const who = personnelLabel(byId.get(claimUser));
        setClaimCode("");
        setClaimUser("");
        return {
          kind: "ok",
          text: `Karta je priradená zamestnancovi ${who}. Nech ju priloží na kiosku znova.`,
        };
      },
    );

  const kiosks = data.data?.kiosks ?? [];
  const cards = data.data?.cards ?? [];
  const revokedCards = data.data?.revokedCards ?? [];
  // Od migrácie 0027 spravuje PIN panel „Razenie a kiosk PIN“ (KioskPunchAdmin); tento zoznam ostáva len pre databázu bez nej.
  const pinUsers = data.data?.options ? [] : (data.data?.pinUsers ?? []);

  return (
    <section className="space-y-6 rounded-sm border-2 border-foreground bg-card p-4">
      <h2 className="text-sm font-bold uppercase tracking-widest">Kiosky a karty</h2>

      <div className="space-y-2">
        <h3 className="text-sm font-bold">Schváliť kiosk</h3>
        <p className="text-xs text-muted-foreground">
          Nový kiosk ukáže na obrazovke šesťmiestny kód (platí 10 minút). Zadajte ho sem a kiosk
          pomenujte, napr. „Vchod A“.
        </p>
        <div className="flex flex-wrap items-end gap-2">
          <label className="text-xs font-semibold">
            Kód z kiosku
            <Input
              value={pairCode}
              onChange={(e) => setPairCode(e.target.value)}
              inputMode="numeric"
              autoComplete="off"
              maxLength={8}
              className="num mt-1 w-32"
              aria-label="Párovací kód kiosku"
            />
          </label>
          <label className="text-xs font-semibold">
            Názov kiosku
            <Input
              value={pairLabel}
              onChange={(e) => setPairLabel(e.target.value)}
              maxLength={KIOSK_LABEL_MAX}
              className="mt-1 w-56"
              aria-label="Názov kiosku"
            />
          </label>
          <Button onClick={approve} disabled={busy || !pairCodeOk || !pairLabelOk}>
            Schváliť kiosk
          </Button>
        </div>
        {pairNotice && <NoticeLine notice={pairNotice} />}
      </div>

      <div className="space-y-2">
        <h3 className="text-sm font-bold">Priradiť kartu zamestnancovi</h3>
        <p className="text-xs text-muted-foreground">
          Zamestnanec priloží novú kartu na kiosku, ktorý ukáže „Karta nie je priradená“ a
          šesťmiestny kód (platí 15 minút). Kód zadajte sem a vyberte zamestnanca. Robte to pri
          zamestnancovi: z kódu nevidíte, čia karta to je.
        </p>
        <div className="flex flex-wrap items-end gap-2">
          <label className="text-xs font-semibold">
            Kód z kiosku
            <Input
              value={claimCode}
              onChange={(e) => setClaimCode(e.target.value)}
              inputMode="numeric"
              autoComplete="off"
              maxLength={8}
              className="num mt-1 w-32"
              aria-label="Kód na priradenie karty"
            />
          </label>
          <label className="text-xs font-semibold">
            Zamestnanec (osobné číslo)
            <select
              value={claimUser}
              onChange={(e) => setClaimUser(e.target.value)}
              aria-label="Zamestnanec"
              className="mt-1 block h-9 w-56 rounded-sm border border-input bg-background px-2"
            >
              <option value="">Vyberte…</option>
              {withNumber.map((p) => (
                <option key={p.id} value={p.id}>
                  {personnelLabel(p)}
                  {cardsOf.get(p.id) ? ` (karty: ${cardsOf.get(p.id)})` : ""}
                </option>
              ))}
            </select>
          </label>
          <Button onClick={claim} disabled={busy || !claimCodeOk || !claimUser}>
            Priradiť kartu
          </Button>
        </div>
        {claimNotice && <NoticeLine notice={claimNotice} />}
      </div>

      {data.error && (
        <p role="alert" className="text-sm text-destructive">
          Zoznam kioskov a kariet sa nepodarilo načítať. Schválenie a priradenie vyššie fungujú aj
          tak.{" "}
          <Button variant="outline" size="sm" onClick={() => void data.refetch()}>
            Skúsiť znova
          </Button>
        </p>
      )}
      {listNotice && <NoticeLine notice={listNotice} />}

      {!data.error && (
        <>
          <div className="space-y-2">
            <h3 className="text-sm font-bold">Kiosky</h3>
            {data.isPending ? (
              <p className="text-sm text-muted-foreground">Načítavam…</p>
            ) : kiosks.length === 0 ? (
              <p className="text-sm text-muted-foreground">Zatiaľ nie je schválený žiadny kiosk.</p>
            ) : (
              <div className="overflow-x-auto">
                <table className="w-full text-sm">
                  <thead>
                    <tr className="border-b-2 border-foreground text-left text-xs uppercase">
                      <th className="py-1">Názov</th>
                      <th>Stav</th>
                      <th>Schválený</th>
                      <th>Naposledy videný</th>
                      <th />
                    </tr>
                  </thead>
                  <tbody>
                    {kiosks.map((k) => (
                      <tr key={k.id} className="border-b border-border">
                        <td className="py-1.5 pr-2 font-semibold">{k.label ?? "Bez názvu"}</td>
                        <td className="pr-2">
                          {k.status === "active" ? "Aktívny" : `Zrušený ${fmt(k.revokedAt)}`}
                        </td>
                        <td className="pr-2">{fmt(k.approvedAt)}</td>
                        <td className="pr-2">{fmt(k.lastSeenAt)}</td>
                        <td className="text-right">
                          {k.status === "active" && (
                            <Button
                              variant="outline"
                              size="sm"
                              disabled={busy}
                              onClick={() => {
                                if (
                                  !window.confirm(
                                    `Zrušiť kiosk „${k.label ?? "Bez názvu"}“? Prestane prijímať razenia, uložené razenia sa nestratia.`,
                                  )
                                )
                                  return;
                                void act(
                                  () => revokeKiosk(k.id),
                                  setListNotice,
                                  () => ({
                                    kind: "ok",
                                    text: "Kiosk je zrušený.",
                                  }),
                                );
                              }}
                            >
                              Zrušiť kiosk
                            </Button>
                          )}
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
          </div>

          <div className="space-y-2">
            <h3 className="text-sm font-bold">Aktívne karty</h3>
            {data.isPending ? null : cards.length === 0 ? (
              <p className="text-sm text-muted-foreground">Zatiaľ nie je priradená žiadna karta.</p>
            ) : (
              <div className="overflow-x-auto">
                <table className="w-full text-sm">
                  <thead>
                    <tr className="border-b-2 border-foreground text-left text-xs uppercase">
                      <th className="py-1">Osobné číslo</th>
                      <th>Priradená</th>
                      <th />
                    </tr>
                  </thead>
                  <tbody>
                    {cards.map((c) => {
                      const who = personnelLabel(
                        byId.get(c.userId) ?? { id: c.userId, sap_id: null },
                      );
                      return (
                        <tr key={c.id} className="border-b border-border">
                          <td className="num py-1.5 pr-2 font-semibold">{who}</td>
                          <td className="pr-2">{fmt(c.assignedAt)}</td>
                          <td className="text-right">
                            <Button
                              variant="outline"
                              size="sm"
                              disabled={busy}
                              aria-label={`Zrušiť kartu ${who}`}
                              onClick={() => {
                                if (
                                  !window.confirm(
                                    `Zrušiť kartu zamestnanca ${who}? Staré razenia ostanú, nové s touto kartou sa neprijmú. Zruší sa aj jeho kiosk PIN; nový si nastaví ďalšou kartou alebo kódom od správcu.`,
                                  )
                                )
                                  return;
                                void act(
                                  () => revokeCard(c.id),
                                  setListNotice,
                                  () => ({
                                    kind: "ok",
                                    text: "Karta je zrušená. Kiosk ju odstráni zo zoznamu pri najbližšej obnove (do 5 minút).",
                                  }),
                                );
                              }}
                            >
                              Zrušiť kartu
                            </Button>
                          </td>
                        </tr>
                      );
                    })}
                  </tbody>
                </table>
              </div>
            )}
          </div>

          {revokedCards.length > 0 && (
            <div className="space-y-2">
              <h3 className="text-sm font-bold">Zrušené karty</h3>
              <p className="text-xs text-muted-foreground">
                Len prehľad, zrušená karta sa už nedá obnoviť. Zamestnanec dostane novú kartu (alebo
                tú istú znova) priložením na kiosku a priradením kódom.
                {revokedCards.length >= REVOKED_CARDS_SHOWN_MAX
                  ? ` Zobrazuje sa posledných ${REVOKED_CARDS_SHOWN_MAX} zrušených kariet.`
                  : ""}
              </p>
              <div className="overflow-x-auto">
                <table className="w-full text-sm">
                  <thead>
                    <tr className="border-b-2 border-foreground text-left text-xs uppercase">
                      <th className="py-1">Osobné číslo</th>
                      <th>Priradená</th>
                      <th>Zrušená</th>
                    </tr>
                  </thead>
                  <tbody>
                    {revokedCards.map((c) => (
                      <tr key={c.id} className="border-b border-border">
                        <td className="num py-1.5 pr-2 font-semibold">
                          {personnelLabel(byId.get(c.userId) ?? { id: c.userId, sap_id: null })}
                        </td>
                        <td className="pr-2">{fmt(c.assignedAt)}</td>
                        <td className="pr-2">{fmt(c.revokedAt)}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            </div>
          )}

          {pinUsers.length > 0 && (
            <div className="space-y-2">
              <h3 className="text-sm font-bold">Kiosk PIN</h3>
              <p className="text-xs text-muted-foreground">
                Zabudnutý PIN sa zruší a zamestnanec si na kiosku nastaví nový.
              </p>
              <ul className="space-y-1 text-sm">
                {pinUsers.map((id) => {
                  const who = personnelLabel(byId.get(id) ?? { id, sap_id: null });
                  return (
                    <li key={id} className="flex items-center gap-3">
                      <span className="num font-semibold">{who}</span>
                      <Button
                        variant="outline"
                        size="sm"
                        disabled={busy}
                        aria-label={`Zrušiť PIN ${who}`}
                        onClick={() => {
                          if (!window.confirm(`Zrušiť kiosk PIN zamestnanca ${who}?`)) return;
                          void act(
                            () => resetKioskPin(id),
                            setListNotice,
                            () => ({
                              kind: "ok",
                              text: "PIN je zrušený. Zamestnanec si nastaví nový na kiosku.",
                            }),
                          );
                        }}
                      >
                        Zrušiť PIN
                      </Button>
                    </li>
                  );
                })}
              </ul>
            </div>
          )}
        </>
      )}
    </section>
  );
}

function NoticeLine({ notice }: { notice: NonNullable<Notice> }) {
  return (
    <p
      role={notice.kind === "error" ? "alert" : "status"}
      className={`text-sm ${notice.kind === "error" ? "text-destructive" : "font-semibold"}`}
    >
      {notice.text}
    </p>
  );
}
