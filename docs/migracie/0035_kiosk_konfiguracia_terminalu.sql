-- 0035: kiosk dostane tlačidlá a názvy kódov z konfigurácie z Accessu (nález D1 zo skúšky 23. 12. 2026).
--
-- Prečo: menu razenia na kiosku je pevné v kóde (Príchod, Odchod, Lekár, Sprievod, Služobná cesta, Súkromne). Tlačidlo, ktoré HR doplní v Accesse (napr. Školenie), sa objaví
-- v aplikácii zamestnanca, ale na kiosku nie. Kiosk nemá účet a nesmie čítať tabuľky, preto na to potrebuje vlastnú funkciu s kľúčom zariadenia.
--
-- Čo sa mení (jedna nová funkcia, žiadna tabuľka, stĺpec ani politika):
--   * public.kiosk_terminal_config(_key text) RETURNS jsonb: pre kiosk s platným kľúčom vráti projekciu konfigurácie PLATNEJ pre aktuálny mesiac jeho organizácie (tá istá verzia,
--     z ktorej tlačidlá odvodzuje aplikácia zamestnanca: settings_version_for(organizácia, settings_month_now())). Projekcia má pevné kľúče a nič iné:
--       {"config_version": text, "ord": int, "doc": {"rules": {"correction_deadline_day"}, "interruptions": [...], "terminal_code_map": [{"code", "interruption"}]}}
--     kde prerušenie nesie len code, name, terminal_button, terminal_label, terminal_order, terminal_icon, terminal_request, needs_approval a full_day_only. Najviac 100 prerušení a 200
--     riadkov mapy. Bez platnej verzie nastavení je odpoveď {"config_version": null, "ord": null, "doc": null} (kiosk ostane pri pevnom menu). Model nastavení nenesie osobné údaje
--     (kontrakt, migrácia 0022); funkcia nevracia plány zamestnancov, osobné čísla ani iné kľúče konfigurácie.
--     Tvar tlačidiel z projekcie vyhodnocuje klient tou istou funkciou ako aplikácia (parseTerminalConfig), takže pravidlá (jedno mapovanie kódu, najviac 12 tlačidiel, texty do 24
--     znakov) sú na jednom mieste; neplatná projekcia sa na kiosku zahodí a ostane pevné menu.
--   * Práva ako pri kiosk_sync: EXECUTE pre anon a authenticated (kiosk môže bežať aj v prehliadači s prihlásením), nikdy PUBLIC. Kľúč zariadenia overuje kiosk_by_key (neznámy,
--     nepárovaný alebo zrušený kiosk dostane rovnakú chybu 28000 ako pri ostatných kioskových funkciách).
--
-- Čo sa NEMENÍ: kiosk_sync (zoznam kariet a PIN pre offline razenie), kiosk_punch (server už prijíma každý kód z absence_codes, od 0034 aj nový kód z Accessu), kiosk_tap,
-- kiosk_forgot_request, tabuľky razení a ich hash reťaz, export, contract/, access/, RLS politiky. Žiadny zápis do tabuliek a do audit_log (funkcia len číta).
-- Prenos organizácie: funkcia nie je tabuľka, preto sa prenosu netýka.
--
-- Poradie nasadenia: najprv táto migrácia, potom klient kiosku. Starý klient funkciu nevolá (menu ostáva pevné). Nový klient pri chýbajúcej funkcii (migrácia ešte nie je
-- nasadená) ostáva pri pevnom menu. Žiadna zmena sa neprejaví, kým HR neprijme v Accesse novú konfiguráciu s iným zoznamom tlačidiel.
-- Predpoklady: 0022 (settings_versions, settings_version_for, settings_month_now), 0024 (kiosks, kiosk_by_key). Opakovateľná.
-- PRED SPUSTENÍM: záloha (docs/ZALOHA-DATABAZY.md). Návrat: docs/migracie/0035_spat_zachranny.sql (zruší funkciu; kiosk sa vráti k pevnému menu).
-- Spúšťa sa v SQL editore alebo cez psql, nikdy nie na Lovable Cloud bez súhlasu vlastníka.
DO $predpoklady$
BEGIN
  IF to_regclass('public.settings_versions') IS NULL OR to_regprocedure('public.settings_version_for(uuid,date)') IS NULL OR to_regprocedure('public.settings_month_now()') IS NULL THEN
    RAISE EXCEPTION 'Migrácia 0035 potrebuje migráciu 0022 (verzie nastavení). Nič sa nezmenilo.';
  END IF;
  IF to_regclass('public.kiosks') IS NULL OR to_regprocedure('public.kiosk_by_key(text)') IS NULL THEN
    RAISE EXCEPTION 'Migrácia 0035 potrebuje migráciu 0024 (model kiosku). Nič sa nezmenilo.';
  END IF;
END
$predpoklady$;

CREATE OR REPLACE FUNCTION public.kiosk_terminal_config(_key text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  k public.kiosks;
  vid uuid;
  v public.settings_versions;
  ints jsonb;
  map jsonb;
BEGIN
  k := public.kiosk_by_key(_key);
  vid := public.settings_version_for(k.organization_id, public.settings_month_now());
  IF vid IS NOT NULL THEN
    SELECT * INTO v FROM public.settings_versions x WHERE x.id = vid AND x.organization_id = k.organization_id;
  END IF;
  IF v.id IS NULL THEN
    RETURN jsonb_build_object('config_version', NULL, 'ord', NULL, 'doc', NULL);
  END IF;

  -- Prerušenia: len pevné kľúče (ostatné kľúče verzie sa na kiosk nedostanú); hodnoty sa neprevádzajú, ich tvar overí klient.
  SELECT COALESCE(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
           'code', e.value -> 'code', 'name', e.value -> 'name', 'terminal_button', e.value -> 'terminal_button',
           'terminal_label', e.value -> 'terminal_label', 'terminal_order', e.value -> 'terminal_order',
           'terminal_icon', e.value -> 'terminal_icon', 'terminal_request', e.value -> 'terminal_request',
           'needs_approval', e.value -> 'needs_approval', 'full_day_only', e.value -> 'full_day_only')) ORDER BY e.n), '[]'::jsonb)
    INTO ints
    FROM (SELECT x.value, x.n FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v.config -> 'interruptions') = 'array' THEN v.config -> 'interruptions' ELSE '[]'::jsonb END)
                                  WITH ORDINALITY AS x(value, n)
           WHERE jsonb_typeof(x.value) = 'object' ORDER BY x.n LIMIT 100) e;

  SELECT COALESCE(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('code', e.value -> 'code', 'interruption', e.value -> 'interruption')) ORDER BY e.n), '[]'::jsonb)
    INTO map
    FROM (SELECT x.value, x.n FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v.config -> 'terminal_code_map') = 'array' THEN v.config -> 'terminal_code_map' ELSE '[]'::jsonb END)
                                  WITH ORDINALITY AS x(value, n)
           WHERE jsonb_typeof(x.value) = 'object' ORDER BY x.n LIMIT 200) e;

  RETURN jsonb_build_object(
    'config_version', COALESCE(v.config_version, v.config ->> 'config_version', ''),
    'ord', v.ord,
    'doc', jsonb_build_object(
      'rules', jsonb_strip_nulls(jsonb_build_object('correction_deadline_day', v.config #> '{rules,correction_deadline_day}')),
      'interruptions', ints,
      'terminal_code_map', map));
END $$;

REVOKE ALL ON FUNCTION public.kiosk_terminal_config(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.kiosk_terminal_config(text) TO anon, authenticated;

NOTIFY pgrst, 'reload schema';
