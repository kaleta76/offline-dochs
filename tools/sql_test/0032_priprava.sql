-- Príprava pred migráciou 0032 (zástupca vedúceho, prepínač prísneho schvaľovania, záložné schvaľovanie správcom): odtlačky stavu, ktorý migrácia nesmie zmeniť
-- (okrem jasne vymenovaných vecí), a údaje na test. Spúšťa sa cez tools/sql_test/0032.sh po 0030 a pred 0032. Údaje sú vymyslené (osobné čísla 9000001 až 9000099).
-- Po 0030_priprava.sql sú v organizácii A: správca A1, druhý správca A9, zamestnanci A2 (aktívne zariadenie), A3 (neoverené razenie), A6 (aktívna karta), A7, A8, A10.
\set A1 'a1000000-0000-4000-8000-000000000001'
\set A2 'a2000000-0000-4000-8000-000000000002'
\set A3 'a3000000-0000-4000-8000-000000000003'
\set A6 'a6000000-0000-4000-8000-000000000006'
\set A7 'a7000000-0000-4000-8000-000000000007'
\set A8 'a8000000-0000-4000-8000-000000000008'
\set A9 'a9000000-0000-4000-8000-000000000009'
\set A10 'aa000000-0000-4000-8000-000000000010'
\set N1 'c1000000-0000-4000-8000-000000000021'

-- 1. odtlačky stavu pred migráciou
CREATE TABLE t.stav32 (k text PRIMARY KEY, v text, fname text);
-- každá funkcia v schémach public a org_transfer: definícia a práva
INSERT INTO t.stav32 SELECT 'fdef:' || p.oid::regprocedure::text, pg_get_functiondef(p.oid), p.proname
  FROM pg_proc p WHERE p.pronamespace IN ('public'::regnamespace, 'org_transfer'::regnamespace) AND p.prokind IN ('f', 'p');
INSERT INTO t.stav32 SELECT 'facl:' || p.oid::regprocedure::text, coalesce(p.proacl::text, 'NULL'), p.proname
  FROM pg_proc p WHERE p.pronamespace IN ('public'::regnamespace, 'org_transfer'::regnamespace) AND p.prokind IN ('f', 'p');
-- politiky RLS po tabuľkách (politika „closures insert“ sa mení zámerne, preto je zvlášť)
INSERT INTO t.stav32 SELECT 'pol:' || tablename, md5(string_agg(policyname || cmd || coalesce(qual, '') || coalesce(with_check, ''), '|' ORDER BY policyname)), NULL
  FROM pg_policies WHERE schemaname = 'public' AND NOT (tablename = 'month_closures' AND policyname = 'closures insert') GROUP BY tablename;
INSERT INTO t.stav32 SELECT 'closures_insert', with_check, NULL FROM pg_policies WHERE schemaname = 'public' AND tablename = 'month_closures' AND policyname = 'closures insert';
INSERT INTO t.stav32 SELECT 'cols:' || table_name, string_agg(column_name || ':' || data_type, ',' ORDER BY ordinal_position), NULL
  FROM information_schema.columns WHERE table_schema = 'public' GROUP BY table_name;
INSERT INTO t.stav32 SELECT 'tables', string_agg(table_name, ',' ORDER BY table_name), NULL FROM information_schema.tables WHERE table_schema = 'public';
INSERT INTO t.stav32 SELECT 'triggers', md5(string_agg(pg_get_triggerdef(g.oid), '|' ORDER BY g.tgname, g.tgrelid::regclass::text)), NULL
  FROM pg_trigger g JOIN pg_class c ON c.oid = g.tgrelid WHERE NOT g.tgisinternal AND c.relnamespace IN ('public'::regnamespace, 'org_transfer'::regnamespace);
INSERT INTO t.stav32 SELECT 'drift', org_transfer.drift_cols()::text, NULL;
INSERT INTO t.stav32 SELECT 'profiles_data', md5(string_agg(to_jsonb(p)::text, '|' ORDER BY p.id)), NULL FROM public.profiles p;
CREATE TABLE t.colgr32 AS SELECT grantee, privilege_type, column_name FROM information_schema.column_privileges WHERE table_schema = 'public' AND table_name IN ('profiles', 'organizations');
CREATE TABLE t.spec32 AS SELECT * FROM org_transfer.spec();
CREATE TABLE t.refs32 AS SELECT * FROM org_transfer.import_refs();
SELECT t.ok((SELECT count(*) FROM t.stav32 WHERE k LIKE 'fdef:%') >= 100 AND (SELECT count(*) FROM t.spec32) >= 31 AND (SELECT count(*) FROM t.refs32) >= 30,
            'príprava: odtlačky stavu pred migráciou 0032 sú uložené (' || (SELECT count(*) FROM t.stav32) || ' hodnôt)');

-- 2. tím: A7 je vedúci (zamestnanci A10 a A3), A2 je vedúci (zamestnanec A6), A8 bude zástupca, N1 je zamestnanec bez vedúceho
SELECT code AS inv_a FROM public.organization_invites WHERE organization_id = (SELECT organization_id FROM public.profiles WHERE id = :'A1') \gset
INSERT INTO auth.users (id, email, raw_user_meta_data) VALUES (:'N1', 'n1@test', jsonb_build_object('invite_code', :'inv_a', 'sap_id', '9000021'));
INSERT INTO public.user_roles (user_id, role) VALUES (:'A7', 'manager'), (:'A2', 'manager');
UPDATE public.profiles SET manager_id = :'A7' WHERE id IN (:'A10', :'A3');
UPDATE public.profiles SET manager_id = :'A2' WHERE id = :'A6';
-- údaje v odtlačku „profiles_data“ sa menia po tejto príprave, preto sa uložia znova
UPDATE t.stav32 SET v = (SELECT md5(string_agg(to_jsonb(p)::text, '|' ORDER BY p.id)) FROM public.profiles p) WHERE k = 'profiles_data';
SELECT t.ok((SELECT count(*) = 2 FROM public.profiles WHERE manager_id = :'A7') AND (SELECT count(*) = 1 FROM public.profiles WHERE manager_id = :'A2')
        AND EXISTS (SELECT 1 FROM public.profiles WHERE id = :'N1' AND manager_id IS NULL) AND (SELECT count(*) = 2 FROM public.user_roles WHERE role = 'manager' AND user_id IN (:'A7', :'A2')),
            'príprava: vedúci A7 a A2, traja zamestnanci s vedúcim, N1 bez vedúceho');
SELECT t.ok(EXISTS (SELECT 1 FROM public.devices WHERE user_id = :'A2' AND status = 'active') AND EXISTS (SELECT 1 FROM public.employee_cards WHERE user_id = :'A6' AND status = 'active')
        AND NOT EXISTS (SELECT 1 FROM public.devices WHERE user_id IN (:'A7', :'A8') OR user_id IN (SELECT user_id FROM public.employee_cards WHERE user_id IN (:'A7', :'A8')))
        AND (SELECT device_verification = 'unverified' FROM public.punches WHERE user_id = :'A3' LIMIT 1),
            'príprava: vedúci A2 má aktívne zariadenie, A6 aktívnu kartu, A7 a A8 nemajú nič, A3 má neoverené razenie');
