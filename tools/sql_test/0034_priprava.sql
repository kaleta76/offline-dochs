-- Príprava pred migráciou 0034 (kódy z Accessu sa zakladajú pri prijatí konfigurácie): pomocné funkcie, tri organizácie a odtlačky stavu, ktorý migrácia nesmie zmeniť.
-- Spúšťa sa cez tools/sql_test/0034.sh po základe (0007, 0008, 0016 až 0021), po 0033 a po tabuľke settings_versions z 0022 (vybranej priamo zo súboru migrácie).
-- Údaje sú vymyslené (osobné čísla 9000001 až 9000099), žiadne reálne.
CREATE SCHEMA t;
GRANT USAGE ON SCHEMA t TO PUBLIC;
CREATE FUNCTION t.ok(cond boolean, msg text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF cond IS NOT TRUE THEN RAISE EXCEPTION 'TEST ZLYHAL: %', msg; END IF; END $$;
CREATE FUNCTION t.must_fail(q text, pat text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  BEGIN
    EXECUTE q;
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE pat THEN RETURN; END IF;
    RAISE EXCEPTION 'TEST ZLYHAL: [%] zlyhal s inou chybou: %', q, SQLERRM;
  END;
  RAISE EXCEPTION 'TEST ZLYHAL: [%] malo zlyhať', q;
END $$;
GRANT EXECUTE ON FUNCTION t.ok(boolean, text), t.must_fail(text, text) TO PUBLIC;

-- Organizácia A (správca A1, zamestnanec A2), B (správca B1) a C (správca C1).
INSERT INTO auth.users (id, email, raw_user_meta_data) VALUES
  ('a1000000-0000-4000-8000-000000000001', 'a1@test', '{"organization_name":"TEST A","sap_id":"9000001"}');
SELECT code AS inv_a FROM public.organization_invites WHERE organization_id = (SELECT organization_id FROM public.profiles WHERE id = 'a1000000-0000-4000-8000-000000000001') \gset
INSERT INTO auth.users (id, email, raw_user_meta_data) VALUES
  ('a2000000-0000-4000-8000-000000000002', 'a2@test', jsonb_build_object('invite_code', :'inv_a', 'sap_id', '9000002')),
  ('b1000000-0000-4000-8000-000000000001', 'b1@test', '{"organization_name":"ORG B","sap_id":"9000001"}'),
  ('c1000000-0000-4000-8000-000000000001', 'c1@test', '{"organization_name":"ORG C","sap_id":"9000001"}');

-- Pomôcka: id organizácií podľa písmena a vloženie verzie nastavení (origin 'access' alebo 'terminal') s poradím ako v skutočnom importe.
CREATE TABLE t.org (k text PRIMARY KEY, id uuid NOT NULL);
INSERT INTO t.org SELECT 'A', organization_id FROM public.profiles WHERE id = 'a1000000-0000-4000-8000-000000000001';
INSERT INTO t.org SELECT 'B', organization_id FROM public.profiles WHERE id = 'b1000000-0000-4000-8000-000000000001';
INSERT INTO t.org SELECT 'C', organization_id FROM public.profiles WHERE id = 'c1000000-0000-4000-8000-000000000001';
CREATE FUNCTION t.vers(_org text, _ver text, _cfg jsonb, _origin text DEFAULT 'access') RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE o uuid := (SELECT id FROM t.org WHERE k = _org); n int; v uuid;
BEGIN
  SELECT COALESCE(max(ord), 0) + 1 INTO n FROM public.settings_versions WHERE organization_id = o;
  INSERT INTO public.settings_versions (organization_id, ord, origin, valid_from, reason, config, config_version, created_by)
  VALUES (o, n, _origin, CASE WHEN _origin = 'access' THEN NULL ELSE date '2026-12-01' END,
          CASE WHEN _origin = 'access' THEN 'import' ELSE 'edit' END, _cfg, CASE WHEN _origin = 'access' THEN _ver END,
          CASE WHEN _origin = 'access' THEN 'a1000000-0000-4000-8000-000000000001'::uuid END)
  RETURNING id INTO v;
  RETURN v;
END $$;
GRANT EXECUTE ON FUNCTION t.vers(text, text, jsonb, text) TO PUBLIC;

-- Ručne upravený riadok v organizácii A (WORK má vlastný názov a SAP kód: migrácia ani spúšťač ho nesmú prepísať).
UPDATE public.organization_codes SET name = 'Práca (ručne)', sap_code = 'RUCNE' WHERE organization_id = (SELECT id FROM t.org WHERE k = 'A') AND code = 'WORK';
-- Organizácia C nemá riadok ERRAND (stav ako po dávnom založení organizácie), hoci v spoločnom číselníku ERRAND je (z 0033).
DELETE FROM public.organization_codes WHERE organization_id = (SELECT id FROM t.org WHERE k = 'C') AND code = 'ERRAND';

-- odtlačky stavu pred migráciou: nič z toho 0034 nesmie zmeniť (okrem svojho spúšťača a funkcie)
CREATE TABLE t.stav34 (k text PRIMARY KEY, v text);
CREATE TABLE t.abs_pred AS SELECT code FROM public.absence_codes;
CREATE TABLE t.kody_pred AS SELECT organization_id, code FROM public.organization_codes;
INSERT INTO t.stav34 SELECT 'abs', md5(string_agg(a::text, '|' ORDER BY a.code)) FROM public.absence_codes a;
INSERT INTO t.stav34 SELECT 'org:' || c.organization_id, md5(string_agg(c::text, '|' ORDER BY c.code)) FROM public.organization_codes c GROUP BY c.organization_id;
INSERT INTO t.stav34 SELECT 'def:' || p.oid::regprocedure::text, pg_get_functiondef(p.oid) FROM pg_proc p WHERE p.pronamespace IN ('public'::regnamespace, 'org_transfer'::regnamespace) AND p.prokind IN ('f', 'p');
INSERT INTO t.stav34 SELECT 'pol:' || tablename, md5(string_agg(policyname || cmd || coalesce(qual, '') || coalesce(with_check, ''), '|' ORDER BY policyname))
  FROM pg_policies WHERE schemaname = 'public' GROUP BY tablename;
INSERT INTO t.stav34 SELECT 'cols:' || table_name, string_agg(column_name || ':' || data_type, ',' ORDER BY ordinal_position)
  FROM information_schema.columns WHERE table_schema = 'public' GROUP BY table_name;
INSERT INTO t.stav34 SELECT 'trg:' || g.tgname || ':' || g.tgrelid::regclass, pg_get_triggerdef(g.oid) FROM pg_trigger g JOIN pg_class c ON c.oid = g.tgrelid WHERE NOT g.tgisinternal AND c.relnamespace = 'public'::regnamespace;
INSERT INTO t.stav34 SELECT 'n:' || x.t, x.n::text FROM (SELECT 'corrections' AS t, count(*) AS n FROM public.corrections UNION ALL SELECT 'profiles', count(*) FROM public.profiles
  UNION ALL SELECT 'audit_inych', count(*) FROM public.audit_log WHERE action <> 'codes.created_from_access' UNION ALL SELECT 'verzii', count(*) FROM public.settings_versions) x;
SELECT t.ok((SELECT count(*) FROM t.stav34) > 50, 'príprava: odtlačky stavu pred 0034 sú uložené (' || (SELECT count(*) FROM t.stav34) || ')');
SELECT t.ok(EXISTS (SELECT 1 FROM public.absence_codes WHERE code = 'ERRAND') AND EXISTS (SELECT 1 FROM public.absence_codes WHERE code = 'LUNCH'), 'príprava: 0033 je nasadená (LUNCH a ERRAND sú v spoločnom číselníku)');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.organization_codes WHERE organization_id = (SELECT id FROM t.org WHERE k = 'C') AND code = 'ERRAND'), 'príprava: organizácia C nemá ERRAND');
-- pred 0034 verzia z Accessu s novým kódom žiadny kód nezaloží (pôvodný stav, ktorý 0034 opravuje); verzia sa vráti späť
DO $$
BEGIN
  BEGIN
    PERFORM t.vers('B', '2026.12.01.0900', jsonb_build_object('terminal_code_map', jsonb_build_array(jsonb_build_object('code', 'SKOLENIE', 'interruption', 12))));
    PERFORM t.ok(NOT EXISTS (SELECT 1 FROM public.absence_codes WHERE code = 'SKOLENIE'), 'príprava: bez 0034 sa kód SKOLENIE nezaloží');
    RAISE EXCEPTION 'SPAT_POKUS';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM <> 'SPAT_POKUS' THEN RAISE; END IF;
  END;
END $$;
