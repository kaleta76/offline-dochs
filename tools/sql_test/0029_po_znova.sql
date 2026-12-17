-- Kontrola po opätovnom nasadení 0029 po návrate: funkcie sú znova na mieste a fungujú. Spúšťa sa cez tools/sql_test/0029.sh.
\set A1 'a1000000-0000-4000-8000-000000000001'
\set A9 'a9000000-0000-4000-8000-000000000009'
\set A14 'ae000000-0000-4000-8000-000000000014'
SELECT t.ok((SELECT count(*) = 3 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname IN ('employee_delete', 'employee_delete_summary', 'employee_delete_check')), 'tri funkcie sú znova');
SELECT t.ok(has_function_privilege('authenticated', 'public.employee_delete(uuid, text)', 'EXECUTE') AND NOT has_function_privilege('anon', 'public.employee_delete(uuid, text)', 'EXECUTE')
        AND NOT has_function_privilege('authenticated', 'public.employee_delete_check(uuid)', 'EXECUTE'), 'práva sú znova rovnaké');
-- čerstvý čistý účet sa zmaže, účet s razením nie
SELECT code AS inv_a FROM public.organization_invites WHERE organization_id = (SELECT organization_id FROM public.profiles WHERE id = :'A1') \gset
INSERT INTO auth.users (id, email, raw_user_meta_data) VALUES ('a0000000-0000-4000-8000-000000000020', 'a20@test', jsonb_build_object('invite_code', :'inv_a', 'sap_id', '9000020'));
SELECT t.del(:'A1', 'a0000000-0000-4000-8000-000000000020', '9000020') ->> 'deleted' AS d \gset
SELECT t.ok(:'d' = 'true' AND t.refs('a0000000-0000-4000-8000-000000000020') = 0, 'po opätovnom nasadení sa čistý účet zmaže');
SELECT t.must_fail('SELECT t.del(''a1000000-0000-4000-8000-000000000001'', ''ae000000-0000-4000-8000-000000000014'', ''9000014'')', 'Účet sa nedá zmazať (dôvody: %has_punches%');
