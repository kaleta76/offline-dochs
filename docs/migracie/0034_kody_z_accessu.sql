-- 0034: kódy tlačidiel z Accessu sa zakladajú pri prijatí konfigurácie (postup B po 0033).
--
-- Prečo: import konfigurácie z Accessu (Náhľad a Prijať) kódy tlačidiel (`terminal_code_map`) len skontroluje a uloží do verzie nastavení; do číselníkov absence_codes a
-- organization_codes nezapíše nič. Razenie a oprava ich overujú cudzím kľúčom na absence_codes, takže nový kód, ktorý HR pridá v Accesse (napr. „Školenie“), sa v termináli
-- zamestnanca objaví, ale razenie s ním server odmietne. Migrácia 0033 doplnila LUNCH a ERRAND; táto migrácia robí to isté pre každý ďalší kód sama.
--
-- Čo sa mení (jeden spúšťač a jedna funkcia, žiadna tabuľka, stĺpec ani politika):
--   * settings_versions_access_codes(): spúšťač AFTER INSERT na settings_versions, len pre riadky s origin = 'access' (verzia z Accessu, ktorú zapisuje Prijať).
--     Pre každý kód z terminal_code_map (tvar a veľkosť ako pri importe: veľké písmená, číslice, podčiarkovník, 1 až 20 znakov):
--       - ak kód nie je v spoločnom číselníku absence_codes, založí sa tam LEN AKO IDENTIFIKÁTOR (sap_code = kód, name = kód, REAL, nezapočíta sa);
--         spoločný číselník je zdieľaný všetkými organizáciami, preto v ňom nie je názov ani nastavenie z Accessu jednej organizácie;
--       - organizácii, ktorej verzia prišla, sa doplní riadok v organization_codes, ak ho ešte nemá: názov a započítanie podľa prerušenia z JEJ verzie
--         (interruptions[].name a calc; COUNTED a WORK sa započítajú; bez prerušenia sa použijú hodnoty zo spoločného číselníka), sap_code a limit zo spoločného
--         číselníka (pri novo založenom kóde je sap_code = kód, teda viditeľne ešte nenamapovaný; číslo určí HR a upraví sa v organization_codes).
--     Existujúce riadky sa NIKDY neprepisujú. Iným organizáciám sa nič nedoplní. Zápis do audit_log: akcia „codes.created_from_access“, len identifikátory kódov
--     a verzia konfigurácie (nikdy mená, osobné čísla ani obsah verzie).
--   * Strop: spoločný číselník smie mať najviac 300 kódov; pri prekročení spúšťač zlyhá a Prijať sa vráti celé (nič sa nezapíše).
--
-- Čo sa NEMENÍ: súkromná funkcia importu (spúšťač beží až po vložení verzie), settings_versions (nemennosť ostáva: spúšťač je AFTER INSERT), existujúce verzie (spätne sa
-- nespracujú: kódy sa doplnia pri najbližšom Prijať), kiosk (jeho menu tlačidiel je pevné, nález D1), razenia, hash reťaz, export, contract/, access/, handle_new_user
-- (nová organizácia dostane kópiu celého spoločného číselníka, teda aj identifikátory kódov iných organizácií, bez ich názvov).
-- Prenos organizácie: pri importe prenosu sa spúšťače na tabuľkách prenosu (aj na settings_versions) dočasne vypínajú (org_transfer.suspend_triggers), takže spúšťač
-- prenos neovplyvní.
-- Predpoklady: 0022 (settings_versions). Odporúčané: 0033 (základné kódy). Opakovateľná. Odmietne sa, ak spúšťač s týmto názvom patrí inej funkcii.
-- PRED SPUSTENÍM: záloha (docs/ZALOHA-DATABAZY.md). Návrat: docs/migracie/0034_spat_zachranny.sql (zruší spúšťač a funkciu; už založené kódy ostanú).
-- Spúšťa sa v SQL editore alebo cez psql, nikdy nie na Lovable Cloud bez súhlasu vlastníka.
DO $predpoklady$
BEGIN
  IF to_regclass('public.settings_versions') IS NULL OR to_regprocedure('public.settings_versions_immutable()') IS NULL THEN
    RAISE EXCEPTION 'Migrácia 0034 potrebuje migráciu 0022 (verzie nastavení). Nič sa nezmenilo.';
  END IF;
  IF to_regclass('public.absence_codes') IS NULL OR to_regclass('public.organization_codes') IS NULL OR to_regclass('public.audit_log') IS NULL THEN
    RAISE EXCEPTION 'Migrácia 0034 potrebuje základ (číselníky kódov a audit). Nič sa nezmenilo.';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_trigger t WHERE t.tgrelid = 'public.settings_versions'::regclass AND t.tgname = 'settings_versions_access_codes'
               AND t.tgfoid::oid <> COALESCE(to_regproc('public.settings_versions_access_codes')::oid, 0::oid)) THEN
    RAISE EXCEPTION 'Migrácia 0034: spúšťač settings_versions_access_codes patrí inej funkcii. Nič sa nezmenilo.';
  END IF;
END
$predpoklady$;

CREATE OR REPLACE FUNCTION public.settings_versions_access_codes() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  m jsonb := NEW.config -> 'terminal_code_map';
  ints jsonb := NEW.config -> 'interruptions';
  r record;
  intr jsonb;
  v_name text;
  v_calc_type text;
  v_counts boolean;
  rc int;
  n_all int;
  nove_spolocne text[] := '{}';
  nove_org text[] := '{}';
BEGIN
  IF NEW.origin <> 'access' OR m IS NULL OR jsonb_typeof(m) <> 'array' THEN RETURN NULL; END IF;
  IF jsonb_typeof(ints) IS DISTINCT FROM 'array' THEN ints := '[]'::jsonb; END IF;

  FOR r IN
    SELECT DISTINCT ON (x.value ->> 'code') x.value ->> 'code' AS code,
           CASE WHEN jsonb_typeof(x.value -> 'interruption') = 'number' AND (x.value ->> 'interruption') ~ '^[0-9]{1,4}$' THEN x.value ->> 'interruption' END AS inter
      FROM jsonb_array_elements(m) AS x(value)
     WHERE jsonb_typeof(x.value) = 'object' AND jsonb_typeof(x.value -> 'code') = 'string' AND (x.value ->> 'code') ~ '^[A-Z][A-Z0-9_]{0,19}$'
     ORDER BY x.value ->> 'code'
  LOOP
    -- prerušenie z tej istej verzie (názov a výpočet pre riadok organizácie)
    intr := NULL;
    IF r.inter IS NOT NULL THEN
      SELECT e.value INTO intr FROM jsonb_array_elements(ints) AS e(value) WHERE jsonb_typeof(e.value) = 'object' AND (e.value ->> 'code') = r.inter LIMIT 1;
    END IF;
    v_name := NULL; v_calc_type := NULL; v_counts := NULL;
    IF intr IS NOT NULL THEN
      v_name := left(NULLIF(btrim(regexp_replace(COALESCE(intr ->> 'name', ''), '[[:cntrl:]]', ' ', 'g')), ''), 120);
      v_calc_type := CASE WHEN intr ->> 'calc' = 'COUNTED' THEN 'REAL_DOPOCET' ELSE 'REAL' END;
      v_counts := COALESCE(intr ->> 'calc' IN ('COUNTED', 'WORK'), false);
    END IF;

    IF NOT EXISTS (SELECT 1 FROM public.absence_codes a WHERE a.code = r.code) THEN
      SELECT count(*) INTO n_all FROM public.absence_codes;
      IF n_all >= 300 THEN
        RAISE EXCEPTION 'Spoločný číselník kódov má už % kódov, nový kód % sa nezaloží. Prijatie konfigurácie sa vrátilo.', n_all, r.code;
      END IF;
      INSERT INTO public.absence_codes (code, sap_code, name, calc_type, counts, limit_days, sort)
      VALUES (r.code, r.code, r.code, 'REAL', false, NULL, (SELECT COALESCE(max(a.sort), 0) + 1 FROM public.absence_codes a))
      ON CONFLICT (code) DO NOTHING;
      GET DIAGNOSTICS rc = ROW_COUNT;
      IF rc = 1 THEN nove_spolocne := nove_spolocne || r.code; END IF;
    END IF;

    -- Riadok organizácie: názov a výpočet z prerušenia v JEJ verzii (ak v nej je), inak hodnoty spoločného číselníka; SAP kód a limit zo spoločného číselníka.
    -- Spoločný riadok je len identifikátor, preto sa názov inej organizácie nikdy neprenáša.
    INSERT INTO public.organization_codes (organization_id, code, sap_code, name, calc_type, counts, limit_days, sort)
    SELECT NEW.organization_id, a.code, a.sap_code, COALESCE(v_name, a.name), COALESCE(v_calc_type, a.calc_type), COALESCE(v_counts, a.counts), a.limit_days, a.sort
      FROM public.absence_codes a WHERE a.code = r.code
    ON CONFLICT (organization_id, code) DO NOTHING;
    GET DIAGNOSTICS rc = ROW_COUNT;
    IF rc = 1 THEN nove_org := nove_org || r.code; END IF;
  END LOOP;

  IF cardinality(nove_spolocne) + cardinality(nove_org) > 0 THEN
    INSERT INTO public.audit_log (actor, action, target, details)
    VALUES (NEW.created_by, 'codes.created_from_access', NEW.organization_id::text,
            jsonb_build_object('config_version', NEW.config_version, 'common', to_jsonb(nove_spolocne), 'organization', to_jsonb(nove_org)));
  END IF;
  RETURN NULL;
END $$;
REVOKE ALL ON FUNCTION public.settings_versions_access_codes() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS settings_versions_access_codes ON public.settings_versions;
CREATE TRIGGER settings_versions_access_codes AFTER INSERT ON public.settings_versions
  FOR EACH ROW WHEN (NEW.origin = 'access') EXECUTE FUNCTION public.settings_versions_access_codes();

NOTIFY pgrst, 'reload schema';
