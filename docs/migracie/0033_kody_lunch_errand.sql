-- 0033: kódy LUNCH (Obed) a ERRAND (Služobné vzdialenie) do číselníkov absence_codes a organization_codes.
--
-- Prečo: razenie (punches.code) a oprava (corrections.code) majú cudzí kľúč na absence_codes(code) a funkcie kiosku vracajú „bad_code“, ak kód v nej nie je.
-- Základné dáta (0000) majú len WORK, TRIP, DOCTOR, FAMILY, LEAVE, SICK a PRIV. Kód ERRAND ponúka kiosk vždy (pevné tlačidlo Služobné vzdialenie, Zabudnuté razenie,
-- Prerušenie od–do) a LUNCH je tlačidlo Obed. Import z Accessu kódy do číselníkov nezakladá (zapíše len konfiguráciu a plán mesiaca), preto sa chyba ukázala až pri razení:
-- kiosk už zobrazil „Zaevidované“ a server razenie potom odmietol. Na databáze dev-linux sa LUNCH doplnil 4. 12. ručným SQL a ERRAND 23. 12. skúšobným SQL; na vlastnom serveri a
-- v Lovable Cloud to treba overiť (docs/migracie/0033_kontrola_pred.sql).
--
-- Čo sa mení (len pridávanie údajov, žiadna štruktúra, funkcia ani politika):
--   * absence_codes: pribudne LUNCH (SAP 0510, REAL, nezapočíta sa; ako 4. 12.) a ERRAND (SAP kód ZÁSTUPNÝ „ERRAND“ do rozhodnutia HR, REAL_DOPOCET, započíta sa; ako TRIP).
--   * organization_codes: obe organizácie ich dostanú všetky (každá organizácia, ktorá ich ešte nemá). Nové organizácie ich dostanú kopírovaním z absence_codes (handle_new_user).
--
-- Čo sa NEMENÍ: existujúce riadky (INSERT … ON CONFLICT DO NOTHING; ručne doplnený alebo upravený kód, napr. SAP kód, ostane tak, ako je), razenia, opravy, nastavenia,
-- kiosk, Access, hash reťaz. Opakovateľná: druhé spustenie nič nezmení.
-- Pozor: SAP kód ERRAND je zástupný. Ide len do exportu do SAP (admin.tsx, exportSap), výpočet ho nepoužíva. Správne číslo určí HR; potom sa upraví v organization_codes
-- (v organizácii riadenej Accessom sa v rozhraní upravovať nedá, preto ručným SQL alebo ďalšou migráciou).
-- Prenos organizácie: absence_codes sa neprenáša (spoločná tabuľka), import na cieli kontroluje, že kódy razení existujú. Po 0033 na oboch serveroch tam kódy sú, takže
-- prenos organizácie s razeniami ERRAND a LUNCH prejde.
-- Predpoklady: základ (0000, 0002). Počas prebiehajúceho prenosu organizácie (export) sa migrácia odmietne, aby sa nezmenili údaje organizácie medzi exportom a importom.
-- PRED SPUSTENÍM: záloha (docs/ZALOHA-DATABAZY.md). Návrat: docs/migracie/0033_spat_zachranny.sql (zmaže len kódy, ktoré nepoužilo žiadne razenie ani oprava).
-- Spúšťa sa v SQL editore alebo cez psql, nikdy nie na Lovable Cloud bez súhlasu vlastníka.
DO $predpoklady$
BEGIN
  IF to_regclass('public.absence_codes') IS NULL OR to_regclass('public.organization_codes') IS NULL OR to_regclass('public.organizations') IS NULL THEN
    RAISE EXCEPTION 'Migrácia 0033 potrebuje základ a migráciu 0002 (organizácie a ich číselníky). Nič sa nezmenilo.';
  END IF;
  IF to_regclass('org_transfer.transfers') IS NOT NULL AND EXISTS (SELECT 1 FROM org_transfer.transfers t WHERE t.state IN ('ready', 'exported')) THEN
    RAISE EXCEPTION 'Prebieha prenos organizácie (export). Dokončite alebo zrušte ho a migráciu 0033 spustite znova. Nič sa nezmenilo.';
  END IF;
END
$predpoklady$;

-- Všetko v jednom príkaze DO: ak čokoľvek zlyhá, nezmení sa nič.
DO $kody$
DECLARE
  pridane_spolocne int;
  pridane_org int;
BEGIN
  INSERT INTO public.absence_codes (code, sap_code, name, calc_type, counts, limit_days, sort) VALUES
    ('LUNCH',  '0510',   'Obed',                'REAL',         false, NULL, 8),
    ('ERRAND', 'ERRAND', 'Služobné vzdialenie', 'REAL_DOPOCET', true,  NULL, 9)
  ON CONFLICT (code) DO NOTHING;
  GET DIAGNOSTICS pridane_spolocne = ROW_COUNT;

  -- Každá organizácia dostane kód z absence_codes (aj taký, ktorý tam už bol ručne doplnený), ak ho ešte nemá. Hodnoty sa neprepisujú.
  INSERT INTO public.organization_codes (organization_id, code, sap_code, name, calc_type, counts, limit_days, sort)
  SELECT o.id, a.code, a.sap_code, a.name, a.calc_type, a.counts, a.limit_days, a.sort
    FROM public.organizations o CROSS JOIN public.absence_codes a
   WHERE a.code IN ('LUNCH', 'ERRAND')
  ON CONFLICT (organization_id, code) DO NOTHING;
  GET DIAGNOSTICS pridane_org = ROW_COUNT;

  RAISE NOTICE 'Migrácia 0033: do absence_codes pribudlo % riadkov, do organization_codes % riadkov.', pridane_spolocne, pridane_org;
END
$kody$;

NOTIFY pgrst, 'reload schema';
