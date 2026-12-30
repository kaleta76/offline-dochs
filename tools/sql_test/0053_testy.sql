-- Testy migrácie 0053 (tools/sql_test/0053.sh). A1 správca, A10 zamestnanec. Vymyslené údaje.
\set A1 '''a1000000-0000-4000-8000-000000000001'''
\set A10 '''aa000000-0000-4000-8000-000000000010'''
SELECT t.ok((SELECT bool_and(t.c53(:A1, 'UPDATE public.profiles SET ' || k || ' WHERE id = ''aa000000-0000-4000-8000-000000000010''') = 'zakázané') FROM unnest(ARRAY['no_attendance_from = ''2026-01-01''', 'no_attendance_to = NULL',
  'deputy_id = NULL', 'deactivated_at = now()', 'organization_id = organization_id', 'created_at = now()']) k), 'správca nezapíše stĺpce, ktoré menia len funkcie');
SELECT t.ok(t.c53(:A1, $q$INSERT INTO public.profiles (id) VALUES (gen_random_uuid())$q$) = 'zakázané' AND t.c53(:A1, 'DELETE FROM public.profiles') = 'zakázané' AND t.c53(:A1, 'TRUNCATE public.profiles CASCADE') = 'zakázané', 'vkladanie a mazanie nie');
SELECT t.ok((SELECT bool_and(t.c53(:A1, 'UPDATE public.profiles SET ' || k || ' WHERE id = ''aa000000-0000-4000-8000-000000000010''') = '1') FROM unnest(ARRAY['department = ''X''', 'sap_id = ''9000010''', 'manager_id = manager_id', 'daily_fund = 8']) k), 'Správa funguje ďalej');
SELECT t.ok(t.c53(:A10, $q$UPDATE public.profiles SET daily_fund = 1$q$) = '0', 'zamestnanec nezmení nič');
SELECT t.ok(t.c53(:A1, format('SELECT public.employee_no_attendance_set(%L, true, %L)', :A10, (date_trunc('month', now() AT TIME ZONE 'Europe/Bratislava') + interval '2 months')::date)) = '1', 'funkcia volí ďalej');
SELECT t.ok((SELECT no_attendance_from IS NOT NULL FROM public.profiles WHERE id = :A10), 'a zapísala');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.citanie53 c WHERE c.smie <> has_column_privilege(c.rola, 'public.profiles', c.attname, 'SELECT')), 'čítanie sa nezmenilo');
