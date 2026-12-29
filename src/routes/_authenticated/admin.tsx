import { personnelLabel, personnelNumberSchema } from "@/lib/personnel";
import { createFileRoute } from "@tanstack/react-router";
import { useEffect, useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { supabase } from "@/integrations/supabase/client";
import { useAuth } from "@/lib/auth";
import { loadAdminOverview, type AdminOverview } from "@/lib/admin-overview";
import { loadMonth, MONTHS } from "@/lib/month";
import { MonthPicker } from "@/components/MonthTable";
import { AccessConfigImport } from "@/components/AccessConfigImport";
import { HrDataImport } from "@/components/HrDataImport";
import { HrTransfer } from "@/components/HrTransfer";
import { OvertimeOrders } from "@/components/OvertimeOrders";
import { SettingsVersions, SETTINGS_QUERY_KEY } from "@/components/SettingsVersions";
import { loadSettingsForMonth } from "@/lib/settings-model";
import { AccessExport } from "@/components/AccessExport";
import { ReportList } from "@/components/ReportList";
import { ConnectionDiagnostics } from "@/components/ConnectionDiagnostics";
import { CardReaderTest } from "@/components/CardReaderTest";
import { isServiceShortcut, serviceVisibility, withServiceParam } from "@/lib/service-visibility";
import { AdminTabs } from "@/components/AdminTabs";
import { ApprovalSettings } from "@/components/ApprovalSettings";
import { EmployeeAccess } from "@/components/EmployeeAccess";
import { KioskAdmin } from "@/components/KioskAdmin";
import { EmployeeActiveDialog } from "@/components/EmployeeActiveDialog";
import { EmployeeDeleteDialog } from "@/components/EmployeeDeleteDialog";
import { formatInactiveSince, loadInactiveList } from "@/lib/employee-active";
import { KioskPunchAdmin } from "@/components/KioskPunchAdmin";
import { IdleTimeoutSetting } from "@/components/IdleTimeoutSetting";
import { TestImport } from "@/components/TestImport";
import { TestOrganization } from "@/components/TestOrganization";
import { OrganizationTransfer } from "@/components/OrganizationTransfer";
import { OrganizationImport } from "@/components/OrganizationImport";
import { LatePunchesImport } from "@/components/LatePunchesImport";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";

export const Route = createFileRoute("/_authenticated/admin")({
  head: () => ({ meta: [{ title: "Správa – Dochádzka" }, { name: "description", content: "Pravidlá, číselníky, zamestnanci a SAP export." }, { property: "og:title", content: "Správa – Dochádzka" }, { property: "og:description", content: "Pravidlá, číselníky, zamestnanci a SAP export." }, { property: "og:type", content: "website" }, { name: "twitter:card", content: "summary" }] }),
  component: Admin,
});

const H = ({ children }: { children: React.ReactNode }) => <h2 className="mb-3 text-sm font-bold uppercase tracking-widest">{children}</h2>;
const box = "rounded-sm border-2 border-foreground bg-card p-4";
const selectInviteCode = (o: AdminOverview) => o.inviteCode;
const selectPeople = (o: AdminOverview) => o.people;
/** Kľúče, ktoré sa od migrácie 0022 ukladajú ako verzie nastavení výpočtu (v organization_settings ostali len kvôli návratu). */
const CALC_KEYS = new Set(["ZAOKRUHLENIE_PRICHOD", "ZAOKRUHLENIE_ODCHOD", "OBED_PAUZA_MIN", "OBED_PO_HODINACH", "DENNY_FOND_HODIN"]);

function Admin() {
  const { roles, session, organization } = useAuth();
  const qc = useQueryClient();
  // Adresu čítame až v prehliadači (na serveri nie je window), preto najprv prázdna a po načítaní skutočná.
  const [search, setSearch] = useState("");
  // Zmazanie účtu bez razení (migrácia 0029): okno s potvrdením osobným číslom.
  const [deleting, setDeleting] = useState<{ id: string; label: string } | null>(null);
  // Deaktivácia a aktivácia účtu (migrácia 0030): okno s potvrdením, nič sa nemaže.
  const [togglingActive, setTogglingActive] = useState<{ id: string; label: string } | null>(null);
  useEffect(() => {
    setSearch(window.location.search);
  }, []);
  // Ctrl+Alt+S odkryje a otvorí kartu Servis aj tam, kde nie je adresný riadok (nainštalovaná aplikácia). Neukladá sa nikam.
  const isAdmin = roles.includes("admin");
  const [openRequest, setOpenRequest] = useState(0);
  useEffect(() => {
    if (!isAdmin) return;
    const onKey = (event: KeyboardEvent) => {
      if (!isServiceShortcut(event)) return;
      event.preventDefault();
      setSearch((current) => withServiceParam(current));
      setOpenRequest((n) => n + 1);
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [isAdmin]);
  const visibility = serviceVisibility({ isTestOrganization: organization?.is_test === true, search });
  // Pravidlá výpočtu, číselník prerušení a sviatky sú len v skrytej karte Servis (majú prísť z Accessu), preto sa bežne ani nenačítavajú.
  // Pravidlá výpočtu a sviatky sú verzie nastavení (karta SettingsVersions, jediné čítanie cez settings-model.ts). Tu ostávajú len
  // nastavenia terminálu mimo výpočtu (organization_settings bez výpočtových kľúčov) a číselník so SAP kódmi pre skúšobný export.
  const settings = useQuery({ queryKey: ["settings", organization?.id, session?.user.id], enabled: roles.includes('admin') && visibility.tools, queryFn: async () => ((await supabase.from("organization_settings").select("*").order("key")).data ?? []).filter((s) => !CALC_KEYS.has(s.key)) });
  const codes = useQuery({ queryKey: ["codes", organization?.id, session?.user.id], enabled: roles.includes('admin') && visibility.tools, queryFn: async () => (await supabase.from("organization_codes").select("*").order("sort")).data ?? [] });
  // Komu patrí aktuálny mesiac: pri Accesse je číselník len na čítanie (názvy prerušení riadi Access). Rovnaký dopyt ako v karte verzií.
  const owner = useQuery({ queryKey: [SETTINGS_QUERY_KEY, "current", organization?.id], enabled: roles.includes('admin') && visibility.tools && !!organization?.id, queryFn: () => loadSettingsForMonth() });
  const codesLocked = owner.data?.ownedByAccess === true;
  // Pozývací kód a zamestnanci prídu jedným POST dopytom (RPC get_admin_overview, pozri src/lib/admin-overview.ts). Oba pohľady majú
  // rovnaký kľúč dopytu, takže sa vykoná jediný dopyt; invalidácia kľúča "people" obnoví oba.
  const overview = { queryKey: ["people", organization?.id, session?.user.id], enabled: roles.includes('admin'), queryFn: () => loadAdminOverview(supabase) };
  const invite = useQuery({ ...overview, select: selectInviteCode });
  const [inviteMessage, setInviteMessage] = useState('');
  const people = useQuery({ ...overview, select: selectPeople });
  // Neaktívni zamestnanci (migrácia 0030): kľúč začína "people", takže ho obnoví rovnaká invalidácia ako zoznam zamestnancov.
  const inactive = useQuery({ queryKey: ["people", "inactive", organization?.id, session?.user.id], enabled: roles.includes('admin'), queryFn: () => loadInactiveList() });
  const now = new Date();
  const [ym, setYm] = useState({ y: now.getFullYear(), m: now.getMonth() + 1 });
  const [exporting, setExporting] = useState(false);

  if (!roles.includes("admin")) return <p>Táto sekcia je iba pre správcu.</p>;

  const run = async (p: PromiseLike<{ error: { message: string } | null }>, key: string) => {
    const { error } = await p;
    if (error) alert(error.message);
    qc.invalidateQueries({ queryKey: [key] });
  };

  async function exportSap() {
    setExporting(true);
    try {
      if ((people.data ?? []).some(p => !personnelNumberSchema.safeParse(p.sap_id).success)) throw new Error("Pred exportom doplňte platné osobné čísla zo SAP všetkým zamestnancom.");
      const ExcelJS = (await import("exceljs")).default;
      const wb = new ExcelJS.Workbook();
      const ws = wb.addWorksheet(`${MONTHS[ym.m - 1]} ${ym.y}`);
      ws.columns = [
        { header: "Osobné číslo SAP", key: "sap", width: 20 }, { header: "Stredisko", key: "dep", width: 16 },
        { header: "Mzdový druh", key: "wt", width: 12 }, { header: "Názov", key: "label", width: 30 }, { header: "Hodiny", key: "h", width: 10 },
        { header: "Uzavreté", key: "closed", width: 10 },
      ];
      ws.getRow(1).font = { bold: true };
      const codeMap = new Map((codes.data ?? []).map((c) => [c.code, c]));
      for (const p of people.data ?? []) {
        const m = await loadMonth(p.id, ym.y, ym.m);
        for (const [code, min] of Object.entries(m.byCode)) {
          const c = codeMap.get(code);
          ws.addRow({ sap: p.sap_id ?? "", dep: p.department ?? "", wt: c?.sap_code ?? code, label: c?.name ?? code, h: Math.round((min / 60) * 100) / 100, closed: m.hrClosed ? "v HR" : m.closedAt ? "áno" : "NIE" });
        }
      }
      const buf = await wb.xlsx.writeBuffer();
      const url = URL.createObjectURL(new Blob([buf], { type: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet" }));
      const a = document.createElement("a");
      a.href = url; a.download = `SAP_export_${ym.y}_${String(ym.m).padStart(2, "0")}.xlsx`; a.click();
      URL.revokeObjectURL(url);
    } catch (error) { alert(error instanceof Error ? error.message : "Export sa nepodaril."); } finally { setExporting(false); }
  }

  return (
    <div className="space-y-8">
      <h1 className="text-2xl font-black uppercase">Správa</h1>
      <AdminTabs
        showService={visibility.tab}
        openService={visibility.openByDefault}
        openRequest={openRequest}
        operation={
          <>
            <HrTransfer />

            <AccessExport />

            <ReportList people={people.data ?? []} loading={people.isPending} failed={!!people.error} />

            <AccessConfigImport />

            <HrDataImport />

            <OvertimeOrders people={people.data ?? []} />

            <EmployeeAccess />

            <KioskAdmin people={people.data ?? []} />

            <KioskPunchAdmin people={people.data ?? []} />
          </>
        }
        service={
          <>
            {visibility.tools && (
              <>
                <section className="space-y-3 border-b-2 border-foreground pb-5">
                  <H>{organization?.name ?? 'Organizácia'}</H>
                  <label className="block text-sm font-semibold" htmlFor="organization-invite">Pozývací kód pre zamestnancov</label>
                  <div className="flex flex-wrap gap-2">
                    <Input id="organization-invite" readOnly value={invite.data ?? ''} className="num min-w-0 flex-1" />
                    <Button variant="outline" disabled={!invite.data} onClick={async () => { try { await navigator.clipboard.writeText(invite.data ?? ''); setInviteMessage('Kód bol skopírovaný.'); } catch { setInviteMessage('Kód označte a skopírujte.'); } }}>Kopírovať</Button>
                    <Button variant="outline" onClick={async () => { if (!window.confirm('Zneplatniť pôvodný pozývací kód?')) return; const { error } = await supabase.rpc('rotate_organization_invite'); setInviteMessage(error ? error.message : 'Pôvodný kód už neplatí.'); qc.invalidateQueries({ queryKey: ['people'] }); }}>Obnoviť kód</Button>
                  </div>
                  {inviteMessage && <p role="status" className="text-sm">{inviteMessage}</p>}
                </section>

                <section className={box}>
                  <H>Zamestnanci</H>
                  {people.error && <p role="alert" className="text-destructive">Zoznam zamestnancov sa nepodarilo načítať.</p>}
                  {inactive.error && <p role="alert" className="text-destructive">Stav aktívny alebo neaktívny sa nepodarilo načítať, zamestnanci sa môžu zobrazovať ako aktívni.</p>}
                  <div className="overflow-x-auto">
                    <table className="w-full text-sm">
                      <thead><tr className="border-b-2 border-foreground text-left text-xs uppercase"><th className="py-1">Zamestnanec</th><th>Stredisko</th><th>Osobné číslo SAP</th><th>Fond h</th><th>Manažér</th><th>Roly</th><th>Účet</th></tr></thead>
                      <tbody>
                        {(people.data ?? []).map((p) => (
                          <tr key={p.id} className={`border-b border-border align-middle${inactive.data?.has(p.id) ? " opacity-60" : ""}`}>
                            <td className="py-1.5 pr-2">
                              <div className="font-semibold">{personnelLabel(p)}</div>
                              {inactive.data?.has(p.id) && <div className="text-xs font-semibold text-destructive">neaktívny od {formatInactiveSince(inactive.data.get(p.id) ?? "")}</div>}
                            </td>
                            <td className="pr-2"><Input defaultValue={p.department ?? ""} onBlur={(e) => run(supabase.from("profiles").update({ department: e.target.value }).eq("id", p.id), "people")} /></td>
                            <td className="pr-2"><Input key={p.sap_id ?? "missing"} aria-label={`Osobné číslo SAP · ${p.id.slice(0, 8)}`} defaultValue={p.sap_id ?? ""} inputMode="numeric" maxLength={8} className="w-28" onBlur={(e) => { if (e.target.value === (p.sap_id ?? "")) return; const result = personnelNumberSchema.safeParse(e.target.value); if (!result.success) { alert("Osobné číslo zo SAP musí mať 7 alebo 8 číslic."); e.target.value = p.sap_id ?? ""; return; } void run(supabase.from("profiles").update({ sap_id: result.data }).eq("id", p.id), "people"); }} /></td>
                            <td className="pr-2"><Input type="number" step="0.25" defaultValue={p.daily_fund} className="w-20" onBlur={(e) => run(supabase.from("profiles").update({ daily_fund: Number(e.target.value) }).eq("id", p.id), "people")} /></td>
                            <td className="pr-2">
                              <select className="h-9 rounded-sm border border-input bg-background px-2" value={p.manager_id ?? ""} onChange={(e) => run(supabase.from("profiles").update({ manager_id: e.target.value || null }).eq("id", p.id), "people")}>
                                <option value="">—</option>
                                {(people.data ?? []).filter((x) => x.id !== p.id).map((x) => <option key={x.id} value={x.id}>{personnelLabel(x)}</option>)}
                              </select>
                            </td>
                            <td className="whitespace-nowrap">
                              {(["manager", "admin"] as const).map((r) => (
                                <label key={r} className="mr-3 inline-flex items-center gap-1 text-xs">
                                  <input type="checkbox" checked={p.roles.includes(r)} onChange={(e) => run(
                                    e.target.checked ? supabase.from("user_roles").insert({ user_id: p.id, role: r }) : supabase.from("user_roles").delete().eq("user_id", p.id).eq("role", r),
                                    "people")} />
                                  {r === "manager" ? "manažér" : "správca"}
                                </label>
                              ))}
                            </td>
                            <td className="whitespace-nowrap">
                              {p.id !== session?.user.id && (
                                <div className="flex gap-2">
                                  <Button variant="outline" size="sm" onClick={() => setTogglingActive({ id: p.id, label: personnelLabel(p) })}>{inactive.data?.has(p.id) ? "Aktivovať…" : "Deaktivovať…"}</Button>
                                  <Button variant="outline" size="sm" onClick={() => setDeleting({ id: p.id, label: personnelLabel(p) })}>Zmazať účet…</Button>
                                </div>
                              )}
                            </td>
                          </tr>
                        ))}
                      </tbody>
                    </table>
                  </div>
                  <EmployeeActiveDialog
                    target={togglingActive}
                    onClose={() => setTogglingActive(null)}
                    onChanged={() => {
                      qc.invalidateQueries({ queryKey: ["people"] });
                      qc.invalidateQueries({ queryKey: ["kiosk-admin"] });
                    }}
                  />
                  <EmployeeDeleteDialog
                    target={deleting}
                    onClose={() => setDeleting(null)}
                    onDeleted={() => {
                      qc.invalidateQueries({ queryKey: ["people"] });
                      qc.invalidateQueries({ queryKey: ["kiosk-admin"] });
                    }}
                  />
                </section>

                <ApprovalSettings people={people.data ?? []} inactive={inactive.data} />

                <div className="grid gap-8 lg:grid-cols-2">
                  <SettingsVersions organizationId={organization?.id} />

                  <div className="space-y-8">
                    <section className={box}>
                      <H>Číselník prerušení</H>
                      {codesLocked && <p className="mb-2 text-xs text-muted-foreground">Aktuálny mesiac patrí Accessu: číselník je len na čítanie.</p>}
                      {(codes.data ?? []).map((c) => (
                        <div key={c.code} className="mb-1.5 grid grid-cols-[70px_80px_1fr] items-center gap-2">
                          <span className="num text-xs font-bold">{c.code}</span>
                          <Input readOnly={codesLocked} defaultValue={c.sap_code} onBlur={(e) => !codesLocked && run(supabase.from("organization_codes").update({ sap_code: e.target.value }).eq("code", c.code), "codes")} aria-label="SAP kód" />
                          <Input readOnly={codesLocked} defaultValue={c.name} onBlur={(e) => !codesLocked && run(supabase.from("organization_codes").update({ name: e.target.value }).eq("code", c.code), "codes")} aria-label="Názov" />
                        </div>
                      ))}
                    </section>

                    <section className={box}>
                      <H>Nastavenia terminálu mimo výpočtu</H>
                      <div className="space-y-2">
                        {(settings.data ?? []).map((s) => (
                          <div key={s.key} className="grid grid-cols-[1fr_110px] items-center gap-2">
                            <div><div className="num text-xs font-bold">{s.key}</div><div className="text-xs text-muted-foreground">{s.description}</div></div>
                            <Input defaultValue={s.value} onBlur={(e) => e.target.value !== s.value && run(supabase.from("organization_settings").update({ value: e.target.value }).eq("key", s.key), "settings")} />
                          </div>
                        ))}
                      </div>
                    </section>
                  </div>
                </div>

                <IdleTimeoutSetting />

                <TestImport />

                <section className={box}>
                  <H>Export pre SAP (len na skúšku)</H>
                  <div className="flex flex-wrap items-center gap-3">
                    <MonthPicker ym={ym} onChange={setYm} />
                    <Button onClick={exportSap} disabled={exporting || people.isPending || !!people.error}>{exporting ? "Pripravujem…" : "Stiahnuť .xlsx"}</Button>
                    <span className="text-xs text-muted-foreground">Hodiny podľa mzdových druhov za každého zamestnanca.</span>
                  </div>
                  <p className="mt-2 text-xs text-muted-foreground">Len na skúšku: formát súboru pre SAP nie je určený a pevný fond v SAP sa nezlučuje s pružnou pracovnou dobou, preto sa do mzdovej účtárne neodovzdáva. Do Accessu idú len razenia (karta Prevádzka).</p>
                </section>
              </>
            )}
            {visibility.diagnostics && <ConnectionDiagnostics />}
            {visibility.tools && <CardReaderTest />}
            {visibility.tools && <OrganizationTransfer />}
            {visibility.tools && <OrganizationImport />}
            {visibility.tools && <LatePunchesImport />}
            {visibility.tools && <TestOrganization />}
          </>
        }
      />
    </div>
  );
}
