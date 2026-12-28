-- Kontrola po opätovnom nasadení 0032 po návrate: funkcie a stĺpce sú znova na mieste, prepínač je vypnutý, nikto nemá zástupcu, zástupca funguje. Spúšťa sa cez tools/sql_test/0032.sh.
\set A1 'a1000000-0000-4000-8000-000000000001'
\set A7 'a7000000-0000-4000-8000-000000000007'
\set A8 'a8000000-0000-4000-8000-000000000008'
\set A10 'aa000000-0000-4000-8000-000000000010'
SELECT t.ok((SELECT count(*) = 8 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname IN ('is_deputy_of', 'approval_basis', 'approvers_unavailable', 'can_approve_for',
            'set_deputy', 'set_strict_approval', 'approval_setup_summary', 'approval_exceptions'))
        AND EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'profiles' AND column_name = 'deputy_id')
        AND EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'organizations' AND column_name = 'strict_approval'), 'osem funkcií a dva stĺpce sú znova na mieste');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.organizations WHERE strict_approval) AND NOT EXISTS (SELECT 1 FROM public.profiles WHERE deputy_id IS NOT NULL), 'prepínač je vypnutý a nikto nemá zástupcu');
SELECT t.ok(has_function_privilege('authenticated', 'public.set_deputy(uuid, uuid)', 'EXECUTE') AND NOT has_function_privilege('anon', 'public.set_deputy(uuid, uuid)', 'EXECUTE')
        AND NOT has_function_privilege('authenticated', 'public.approval_basis(uuid)', 'EXECUTE') AND has_column_privilege('authenticated', 'public.profiles', 'deputy_id', 'SELECT')
        AND NOT has_column_privilege('authenticated', 'public.profiles', 'deputy_id', 'UPDATE'), 'práva sú znova rovnaké');
SELECT t.ok(pg_get_functiondef('public.can_see(uuid)'::regprocedure) LIKE '%is_deputy_of%' AND pg_get_functiondef('public.decide_correction(uuid,boolean)'::regprocedure) LIKE '%can_approve_for%'
        AND pg_get_functiondef('public.decide_punch_void(uuid,boolean)'::regprocedure) LIKE '%can_approve_for%' AND pg_get_functiondef('public.confirm_unverified_punch(bigint)'::regprocedure) LIKE '%can_approve_for%'
        AND (SELECT with_check LIKE '%can_approve_for%' FROM pg_policies WHERE tablename = 'month_closures' AND policyname = 'closures insert')
        AND (SELECT null_cols @> ARRAY['deputy_id'] FROM org_transfer.spec() WHERE rel = 'public.profiles')
        AND EXISTS (SELECT 1 FROM org_transfer.import_refs() WHERE rel = 'public.profiles' AND col = 'deputy_id')
        AND cardinality(org_transfer.uncovered_tables()) = 0 AND cardinality(org_transfer.import_unclassified()) = 0, 'upravené funkcie, politika a zoznamy prenosu sú znova upravené');
-- úplný cyklus: zástupca → schválenie → zrušenie zástupcu
SELECT t.sd(:'A1', :'A7', :'A8') ->> 'changed' AS c1 \gset
SELECT t.basis(:'A8', :'A10') AS b1 \gset
SELECT t.mkcorr(:'A10') AS cr \gset
SELECT t.dec(:'A8', :'cr', true);
SELECT t.sd(:'A1', :'A7', NULL) ->> 'changed' AS c2 \gset
SELECT t.basis(:'A8', :'A10') IS NULL AS b2 \gset
SELECT t.ok(:'c1' = 'true' AND :'b1' = 'deputy' AND (SELECT status = 'approved' FROM public.corrections WHERE id = :'cr') AND :'c2' = 'true' AND :'b2' = 't',
            'po opätovnom nasadení: zástupca sa nastaví, schváli opravu a po zrušení už nie je zástupcom');
