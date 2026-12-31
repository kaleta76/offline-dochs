-- Kontrola PRED migráciou 0032 (len čítanie, nič nemení): vie migrácia upraviť všetky funkcie, ktoré upravuje?
-- Migrácia mení šesť funkcií náhradou presného textu v ich AKTUÁLNEJ definícii. Ak by niektorá mala inú podobu (napr. po súkromnom balíku), migrácia skončí chybou
-- a nič nezmení. Táto kontrola to ukáže vopred. Očakávané: v stĺpci „stav“ je všade „ok“ (hľadaný text je v definícii raz) alebo „už upravené“ (po 0032).
-- Spustenie (vlastný server): docker exec -i supabase-db psql -U supabase_admin -d postgres -X -f - < docs/migracie/0032_kontrola_pred.sql
WITH f(nazov, def, hladany, upraveny) AS (VALUES
  ('can_see',                  pg_get_functiondef('public.can_see(uuid)'::regprocedure),                  'public.is_manager_of(_emp)', 'is_deputy_of'),
  ('decide_correction',        pg_get_functiondef('public.decide_correction(uuid,boolean)'::regprocedure), 'IF NOT(public.same_organization(c.user_id) AND (public.is_manager_of(c.user_id) OR public.has_role(auth.uid(),''admin''))) THEN', 'can_approve_for'),
  ('decide_punch_void',        pg_get_functiondef('public.decide_punch_void(uuid,boolean)'::regprocedure), 'IF NOT (public.same_organization(v.user_id) AND (public.is_manager_of(v.user_id) OR public.has_role(auth.uid(), ''admin''))) THEN', 'can_approve_for'),
  ('confirm_unverified_punch', pg_get_functiondef('public.confirm_unverified_punch(bigint)'::regprocedure), 'IF NOT public.device_manager_ok(p.user_id) THEN', 'can_approve_for'),
  ('org_transfer.spec',        pg_get_functiondef('org_transfer.spec()'::regprocedure),                    '''{manager_id}''', '{manager_id,deputy_id}'),
  ('org_transfer.import_refs', pg_get_functiondef('org_transfer.import_refs()'::regprocedure),             '(''public.profiles'', ''manager_id'', ''user''),', '''deputy_id''')
)
SELECT nazov,
       (length(def) - length(replace(def, hladany, ''))) / length(hladany) AS vyskytov,
       CASE WHEN position(upraveny IN def) > 0 THEN 'už upravené'
            WHEN (length(def) - length(replace(def, hladany, ''))) / length(hladany) = 1 THEN 'ok'
            ELSE 'INÁ PODOBA: migrácia by skončila chybou' END AS stav
  FROM f;
-- Politika uzávierky: má obsahovať closed_by, is_manager_of a has_role (alebo už can_approve_for).
SELECT policyname, with_check FROM pg_policies WHERE schemaname = 'public' AND tablename = 'month_closures' AND policyname = 'closures insert';
-- Funkcie, ktoré odkazujú na vedúceho alebo na právo vedúceho (len názvy): migrácia ich nemení; ak je tu niečo neznáme (súkromný balík), pošlite zoznam.
SELECT n.nspname AS schema, p.proname AS funkcia
  FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
 WHERE n.nspname IN ('public', 'org_transfer') AND p.prokind IN ('f', 'p') AND p.prosrc ~ '(can_see|is_manager_of|device_manager_ok|manager_id)'
 ORDER BY 1, 2;
