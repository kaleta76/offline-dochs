-- Príprava pred migráciou 0033 (kódy LUNCH a ERRAND do číselníkov): pomocné funkcie, dve organizácie a odtlačky stavu, ktorý migrácia nesmie zmeniť.
-- Spúšťa sa cez tools/sql_test/0033.sh po základe (0007, 0008, 0016 až 0021) a pred 0033. Údaje sú vymyslené (osobné čísla 9000001 až 9000099), žiadne reálne.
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

-- Súkromné balíky 0008 až 0015 sa v tomto teste nespúšťajú; prenos organizácie (export) potrebuje len existenciu týchto tabuliek (rovnaké náhrady ako v 0024_priprava.sql; tabuľky settings_versions a month_closure_snapshots tu nie sú, lebo ich pozná až 0024).
CREATE TABLE public.access_config (organization_id uuid NOT NULL PRIMARY KEY, config jsonb);
CREATE TABLE public.employee_month_plan (organization_id uuid NOT NULL, version_id uuid, personnel_number text, month date);
CREATE TABLE public.correction_auto_approvals (user_id uuid NOT NULL, manager_id uuid NOT NULL);

-- Organizácia A (správca A1, zamestnanec A2) a B (správca B1).
INSERT INTO auth.users (id, email, raw_user_meta_data) VALUES
  ('a1000000-0000-4000-8000-000000000001', 'a1@test', '{"organization_name":"TEST A","sap_id":"9000001"}');
SELECT code AS inv_a FROM public.organization_invites WHERE organization_id = (SELECT organization_id FROM public.profiles WHERE id = 'a1000000-0000-4000-8000-000000000001') \gset
INSERT INTO auth.users (id, email, raw_user_meta_data) VALUES
  ('a2000000-0000-4000-8000-000000000002', 'a2@test', jsonb_build_object('invite_code', :'inv_a', 'sap_id', '9000002')),
  ('b1000000-0000-4000-8000-000000000001', 'b1@test', '{"organization_name":"ORG B","sap_id":"9000001"}');

-- Stav ako na dev-linux 4. 12.: LUNCH je ručne doplnený v absence_codes a v organizácii A, kde má upravený názov a SAP kód (migrácia ich nesmie prepísať);
-- organizácia B ho nemá. ERRAND nie je nikde.
INSERT INTO public.absence_codes (code, sap_code, name, calc_type, counts, limit_days, sort) VALUES ('LUNCH', '0510', 'Obed', 'REAL', false, NULL, 8);
INSERT INTO public.organization_codes (organization_id, code, sap_code, name, calc_type, counts, limit_days, sort)
  SELECT p.organization_id, 'LUNCH', 'RUCNE', 'Obed (ručne)', 'REAL', false, NULL, 8 FROM public.profiles p WHERE p.id = 'a1000000-0000-4000-8000-000000000001';

-- odtlačky stavu pred migráciou: nič z toho 0033 nesmie zmeniť (okrem pridaných riadkov kódov LUNCH a ERRAND)
CREATE TABLE t.stav33 (k text PRIMARY KEY, v text);
INSERT INTO t.stav33 SELECT 'abs7', md5(string_agg(a::text, '|' ORDER BY a.code)) FROM public.absence_codes a WHERE a.code NOT IN ('LUNCH', 'ERRAND');
INSERT INTO t.stav33 SELECT 'org7:' || c.organization_id, md5(string_agg(c::text, '|' ORDER BY c.code)) FROM public.organization_codes c WHERE c.code NOT IN ('LUNCH', 'ERRAND') GROUP BY c.organization_id;
INSERT INTO t.stav33 SELECT 'def:' || p.oid::regprocedure::text, pg_get_functiondef(p.oid) FROM pg_proc p WHERE p.pronamespace IN ('public'::regnamespace, 'org_transfer'::regnamespace) AND p.prokind IN ('f', 'p');
INSERT INTO t.stav33 SELECT 'pol:' || tablename, md5(string_agg(policyname || cmd || coalesce(qual, '') || coalesce(with_check, ''), '|' ORDER BY policyname))
  FROM pg_policies WHERE schemaname = 'public' GROUP BY tablename;
INSERT INTO t.stav33 SELECT 'cols:' || table_name, string_agg(column_name || ':' || data_type, ',' ORDER BY ordinal_position)
  FROM information_schema.columns WHERE table_schema = 'public' GROUP BY table_name;
INSERT INTO t.stav33 SELECT 'trg:' || g.tgname || ':' || g.tgrelid::regclass, pg_get_triggerdef(g.oid) FROM pg_trigger g JOIN pg_class c ON c.oid = g.tgrelid WHERE NOT g.tgisinternal AND c.relnamespace = 'public'::regnamespace;
INSERT INTO t.stav33 SELECT 'n:' || x.t, x.n::text FROM (SELECT 'punches' AS t, count(*) AS n FROM public.punches UNION ALL SELECT 'corrections', count(*) FROM public.corrections
  UNION ALL SELECT 'audit_log', count(*) FROM public.audit_log UNION ALL SELECT 'profiles', count(*) FROM public.profiles) x;
SELECT t.ok((SELECT count(*) FROM t.stav33) > 50, 'príprava: odtlačky stavu pred 0033 sú uložené (' || (SELECT count(*) FROM t.stav33) || ')');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.absence_codes WHERE code = 'ERRAND') AND (SELECT count(*) FROM public.organization_codes WHERE code = 'LUNCH') = 1,
            'príprava: ERRAND chýba, LUNCH je len v organizácii A');
-- bez kódu sa razenie odmietne cudzím kľúčom (to bola pôvodná chyba)
SELECT t.must_fail($q$INSERT INTO public.punches (client_uuid, user_id, code, direction, client_time, source) VALUES ('c0000000-0000-4000-8000-000000000001', 'a2000000-0000-4000-8000-000000000002', 'ERRAND', 'OUT', now(), 'terminal')$q$, '%violates foreign key%');
