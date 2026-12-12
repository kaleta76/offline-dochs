-- Príprava pred migráciou 0024 (model kiosku): pomocné funkcie, náhrady tabuliek z migrácie 0022 a údaje dvoch organizácií.
-- Spúšťa sa cez tools/sql_test/0024.sh (poradie súborov je tam). Osobné čísla sú vymyslené (rad 9000001 a ďalej), žiadne reálne údaje.
CREATE SCHEMA t;
GRANT USAGE ON SCHEMA t TO PUBLIC;

CREATE FUNCTION t.ok(cond boolean, msg text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF cond IS NOT TRUE THEN RAISE EXCEPTION 'TEST ZLYHAL: %', msg; END IF; END $$;

-- Príkaz musí zlyhať s chybou zodpovedajúcou vzoru (LIKE).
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

-- Chybová správa príkazu (na porovnanie, že rôzne zlé kľúče dávajú rovnakú odpoveď).
CREATE FUNCTION t.err(q text) RETURNS text LANGUAGE plpgsql AS $$
BEGIN
  EXECUTE q;
  RETURN NULL;
EXCEPTION WHEN OTHERS THEN
  RETURN SQLSTATE || ' ' || SQLERRM;
END $$;
GRANT EXECUTE ON FUNCTION t.ok(boolean, text), t.must_fail(text, text), t.err(text) TO PUBLIC;

-- Odtlačok „karty“ v teste (skutočný kiosk počíta HMAC s kľúčom organizácie; server odtlačok len porovnáva).
CREATE FUNCTION t.fp(label text) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT encode(sha256(convert_to('karta:' || label, 'UTF8')), 'hex') $$;
GRANT EXECUTE ON FUNCTION t.fp(text) TO PUBLIC;

-- Migrácia 0022 sa v tomto teste nespúšťa (potrebuje súkromné balíky 0008 až 0015); 0024 z nej kontroluje len existenciu týchto dvoch tabuliek
-- a zoznam tabuliek prenosu s nimi počíta. Náhrady majú len stĺpce, ktoré prenos klasifikuje (uuid stĺpce musia byť v import_refs()).
CREATE TABLE public.settings_versions (id uuid PRIMARY KEY, organization_id uuid NOT NULL, created_by uuid);
CREATE TABLE public.month_closure_snapshots (organization_id uuid NOT NULL, user_id uuid NOT NULL, settings_version_id uuid, year int, month int);
CREATE TABLE public.employee_month_plan (organization_id uuid NOT NULL, version_id uuid, personnel_number text, month date);
CREATE TABLE public.correction_auto_approvals (user_id uuid NOT NULL, manager_id uuid NOT NULL);

-- Organizácia A (správca A1, zamestnanci A2, A3) a organizácia B (správca B1, zamestnanec B2), rovnaké osobné čísla v oboch.
INSERT INTO auth.users (id, email, raw_user_meta_data) VALUES
  ('a1000000-0000-4000-8000-000000000001', 'a1@test', '{"organization_name":"TEST A","sap_id":"9000001"}');
SELECT code AS inv_a FROM public.organization_invites WHERE organization_id = (SELECT organization_id FROM public.profiles WHERE id = 'a1000000-0000-4000-8000-000000000001') \gset
INSERT INTO auth.users (id, email, raw_user_meta_data) VALUES
  ('a2000000-0000-4000-8000-000000000002', 'a2@test', jsonb_build_object('invite_code', :'inv_a', 'sap_id', '9000002')),
  ('a3000000-0000-4000-8000-000000000003', 'a3@test', jsonb_build_object('invite_code', :'inv_a', 'sap_id', '9000003'));
INSERT INTO auth.users (id, email, raw_user_meta_data) VALUES
  ('b1000000-0000-4000-8000-000000000001', 'b1@test', '{"organization_name":"ORG B","sap_id":"9000001"}');
SELECT code AS inv_b FROM public.organization_invites WHERE organization_id = (SELECT organization_id FROM public.profiles WHERE id = 'b1000000-0000-4000-8000-000000000001') \gset
INSERT INTO auth.users (id, email, raw_user_meta_data) VALUES
  ('b2000000-0000-4000-8000-000000000002', 'b2@test', jsonb_build_object('invite_code', :'inv_b', 'sap_id', '9000002'));

-- Razenia pred migráciou (A2 s overeným zariadením, A3 bez, B2) a ich odtlačok: migrácia ich nesmie zmeniť.
INSERT INTO public.devices (user_id, organization_id, device_token_hash, status, approved_by, approved_at)
VALUES ('a2000000-0000-4000-8000-000000000002', (SELECT organization_id FROM public.profiles WHERE id = 'a2000000-0000-4000-8000-000000000002'),
        encode(sha256(convert_to(repeat('a', 64), 'UTF8')), 'hex'), 'active', 'a1000000-0000-4000-8000-000000000001', now());
INSERT INTO public.punches (client_uuid, user_id, code, direction, client_time, device_token) VALUES
  (gen_random_uuid(), 'a2000000-0000-4000-8000-000000000002', 'WORK', 'IN',  now() - interval '30 hours', repeat('a', 64)),
  (gen_random_uuid(), 'a2000000-0000-4000-8000-000000000002', 'WORK', 'OUT', now() - interval '28 hours', repeat('a', 64)),
  (gen_random_uuid(), 'a3000000-0000-4000-8000-000000000003', 'WORK', 'IN',  now() - interval '30 hours', NULL),
  (gen_random_uuid(), 'b2000000-0000-4000-8000-000000000002', 'WORK', 'IN',  now() - interval '30 hours', NULL);
CREATE TABLE t.pred (id bigint, user_id uuid, prev_hash text, record_hash text, device_id uuid, device_verification text);
INSERT INTO t.pred SELECT id, user_id, prev_hash, record_hash, device_id, device_verification FROM public.punches;
SELECT t.ok((SELECT count(*) FROM t.pred) = 4, 'príprava: 4 razenia pred migráciou');
SELECT md5(string_agg(s.def, '|' ORDER BY s.def)) AS dev_fn_pred
  FROM (SELECT pg_get_functiondef(p.oid) AS def FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
         WHERE n.nspname = 'public' AND p.proname IN ('register_device', 'approve_device', 'revoke_device', 'confirm_unverified_punch')) s \gset
SELECT md5(pg_get_functiondef('public.punches_chain()'::regprocedure)) AS chain_fn_pred \gset
-- Políticiy a práva na punches pred migráciou (migrácia ich nesmie zmeniť).
SELECT md5(string_agg(policyname || cmd || coalesce(qual, '') || coalesce(with_check, ''), '|' ORDER BY policyname)) AS pol_pred
  FROM pg_policies WHERE schemaname = 'public' AND tablename = 'punches' \gset
SELECT md5(string_agg(grantee || privilege_type || column_name, '|' ORDER BY grantee, privilege_type, column_name)) AS grants_pred
  FROM information_schema.column_privileges WHERE table_schema = 'public' AND table_name = 'punches' AND column_name <> 'kiosk_id' \gset
CREATE TABLE t.stav (k text PRIMARY KEY, v text);
INSERT INTO t.stav VALUES ('dev_fn', :'dev_fn_pred'), ('chain_fn', :'chain_fn_pred'), ('pol', :'pol_pred'), ('grants', :'grants_pred');
