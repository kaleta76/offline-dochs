-- Kontrola po návrate z 0031 (návratový skript spustený dvakrát): päť funkcií je preč, všetko ostatné je presne pôvodné, žiadosti podané cez kiosk ostali.
-- Spúšťa sa cez tools/sql_test/0031.sh.
\set A6 'a6000000-0000-4000-8000-000000000006'
\set K1 '1111111111111111111111111111111111111111111111111111111111111111'
SELECT t.ok(NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname IN ('kiosk_month', 'kiosk_month_settings', 'kiosk_month_plan', 'kiosk_correction_request', 'kiosk_void_request')),
            'päť nových funkcií je preč');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav31 s WHERE s.k LIKE 'def:%' AND s.v IS DISTINCT FROM (SELECT pg_get_functiondef(p.oid) FROM pg_proc p WHERE p.oid::regprocedure::text = substr(s.k, 5)))
        AND (SELECT count(*) FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace) = (SELECT count(*) FROM t.stav31 WHERE k LIKE 'def:%'), 'všetky funkcie sú presne pôvodné a ich počet je pôvodný');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav31 s WHERE s.k LIKE 'acl:%' AND s.v IS DISTINCT FROM (SELECT coalesce(p.proacl::text, 'NULL') FROM pg_proc p WHERE p.oid::regprocedure::text = substr(s.k, 5))), 'práva funkcií sú pôvodné');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav31 s WHERE s.k LIKE 'pol:%'
              AND s.v IS DISTINCT FROM (SELECT md5(string_agg(policyname || cmd || coalesce(qual, '') || coalesce(with_check, ''), '|' ORDER BY policyname)) FROM pg_policies WHERE schemaname = 'public' AND tablename = substr(s.k, 5))), 'politiky RLS sú pôvodné');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav31 s WHERE s.k LIKE 'cols:%'
              AND s.v IS DISTINCT FROM (SELECT string_agg(column_name || ':' || data_type, ',' ORDER BY ordinal_position) FROM information_schema.columns WHERE table_schema = 'public' AND table_name = substr(s.k, 6))), 'stĺpce tabuliek sú pôvodné');
SELECT t.ok((SELECT v FROM t.stav31 WHERE k = 'tables') = (SELECT string_agg(table_name, ',' ORDER BY table_name) FROM information_schema.tables WHERE table_schema = 'public'), 'zoznam tabuliek je rovnaký');
SELECT t.ok((SELECT v FROM t.stav31 WHERE k = 'spec') = (SELECT md5(string_agg(s.ord || s.rel, '|' ORDER BY s.ord)) FROM org_transfer.spec() s)
        AND (SELECT v FROM t.stav31 WHERE k = 'refs') = (SELECT md5(string_agg(r.rel || '.' || r.col || '.' || r.kind, '|' ORDER BY r.rel, r.col)) FROM org_transfer.import_refs() r)
        AND (SELECT v FROM t.stav31 WHERE k = 'drift') = md5(org_transfer.drift_cols()::text), 'prenos organizácie je nezmenený');
-- žiadosti podané cez kiosk ostali (sú to bežné riadky) a audit sa nemazal
SELECT t.ok((SELECT count(*) = 3 FROM public.corrections WHERE user_id = :'A6' AND status = 'pending')
        AND (SELECT count(*) = 2 FROM public.punch_void_requests r WHERE r.user_id = :'A6' AND r.status = 'pending' AND r.requested_by = :'A6')
        AND (SELECT count(*) = 4 FROM public.punch_void_requests r WHERE r.user_id = :'A6')
        AND EXISTS (SELECT 1 FROM public.audit_log WHERE action = 'kiosk.correction_requested') AND EXISTS (SELECT 1 FROM public.audit_log WHERE action = 'void_requested'),
            'žiadosti o opravu a zneplatnenie z kiosku aj ich audit ostali');
-- kiosk po návrate funguje ako pred 0031 (karta, zabudnuté razenie z 0028)
SELECT t.tap(:'K1', t.fp('A6-karta')) ->> 'known' AS kn \gset
SELECT t.forgot(:'K1', t.fp('A6-karta'), NULL, 'WORK', 'OUT', now() - interval '3 hours') ->> 'result' AS fr \gset
SELECT t.ok(:'kn' = 'true' AND :'fr' = 'ok', 'po návrate funguje priloženie karty aj žiadosť o zabudnuté razenie');
