-- Kontrola po návrate (0027_spat_zachranny.sql): databáza je v stave po 0026 (funkcie kiosku z 0024 a 0026, prenos z 0024), nové tabuľky a funkcie zanikli,
-- PIN-y a razenia ostali. Spúšťa sa cez tools/sql_test/0027.sh.
\set A1 'a1000000-0000-4000-8000-000000000001'
\set A2 'a2000000-0000-4000-8000-000000000002'
\set A3 'a3000000-0000-4000-8000-000000000003'
SELECT t.ok(to_regclass('public.kiosk_org_options') IS NULL AND to_regclass('public.employee_punch_options') IS NULL AND to_regclass('public.kiosk_pin_invites') IS NULL AND to_regclass('public.kiosk_logins') IS NULL,
            'nové tabuľky zanikli');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace
              AND p.proname IN ('kiosk_pin_login', 'kiosk_login_punch', 'kiosk_pin_enroll', 'kiosk_pin_invite', 'app_punch_set', 'app_punch_set_many', 'app_punch_enable_all',
                                'kiosk_org_options_set', 'my_app_punch', 'app_punch_allowed', 'app_punch_apply', 'kiosk_pin_weak', 'kiosk_pin_blocked', 'kiosk_pin_failed', 'kiosk_last_punch')),
            'nové funkcie zanikli');
SELECT t.ok((SELECT v FROM t.stav27 WHERE k = 'cols:kiosks') = (SELECT string_agg(column_name, ',' ORDER BY ordinal_position) FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'kiosks')
        AND (SELECT v FROM t.stav27 WHERE k = 'cols:kiosk_pins') = (SELECT string_agg(column_name, ',' ORDER BY ordinal_position) FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'kiosk_pins'),
            'kiosks a kiosk_pins majú pôvodné stĺpce');
-- funkcie sú presne také ako pred 0027 (zhodný text) a majú tie isté práva
SELECT t.ok((SELECT v FROM t.stav27 WHERE k = 'tap24') = md5(pg_get_functiondef('public.kiosk_tap(text, text)'::regprocedure))
        AND (SELECT v FROM t.stav27 WHERE k = 'sync24') = md5(pg_get_functiondef('public.kiosk_sync(text)'::regprocedure))
        AND (SELECT v FROM t.stav27 WHERE k = 'pinset24') = md5(pg_get_functiondef('public.kiosk_pin_set(text, text, text)'::regprocedure))
        AND (SELECT v FROM t.stav27 WHERE k = 'pinreset24') = md5(pg_get_functiondef('public.kiosk_pin_reset(uuid)'::regprocedure))
        AND (SELECT v FROM t.stav27 WHERE k = 'overview26') = md5(pg_get_functiondef('public.kiosk_admin_overview()'::regprocedure)), 'kiosk_tap, kiosk_sync, kiosk_pin_set, kiosk_pin_reset a prehľad sú presne pôvodné');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav27 s WHERE s.k LIKE 'acl:%'
              AND s.v IS DISTINCT FROM (SELECT coalesce(p.proacl::text, 'NULL') FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = substr(s.k, 5))), 'práva funkcií sú ako pred 0027');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav27 s WHERE s.k LIKE 'def:%'
              AND s.v IS DISTINCT FROM (SELECT md5(pg_get_functiondef(p.oid)) FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = substr(s.k, 5))), 'ostatné funkcie kiosku sú pôvodné');
SELECT t.ok((SELECT v FROM t.stav27 WHERE k = 'spec26') = (SELECT md5(string_agg(s.ord || s.rel, '|' ORDER BY s.ord)) FROM org_transfer.spec() s)
        AND (SELECT v FROM t.stav27 WHERE k = 'refs26') = (SELECT md5(string_agg(r.rel || '.' || r.col || '.' || r.kind, '|' ORDER BY r.rel, r.col)) FROM org_transfer.import_refs() r)
        AND (SELECT v FROM t.stav27 WHERE k = 'drift24') = md5(org_transfer.drift_cols()::text), 'spec(), import_refs() a drift_cols() sú pôvodné');
SELECT t.ok((SELECT v FROM t.stav27 WHERE k = 'export_begin') = md5(pg_get_functiondef('public.org_export_begin(boolean)'::regprocedure)), 'org_export_begin je presne pôvodný');
SELECT t.ok(cardinality(org_transfer.uncovered_tables()) = 0 AND cardinality(org_transfer.import_unclassified()) = 0, 'prenos je v poriadku');
-- údaje ostali: PIN-y zamestnancov, razenia a karty
SELECT t.ok(EXISTS (SELECT 1 FROM public.kiosk_pins WHERE user_id = :'A2') AND EXISTS (SELECT 1 FROM public.punches WHERE user_id = :'A3' AND device LIKE '%· PIN')
        AND (SELECT count(*) >= 2 FROM public.employee_cards WHERE status = 'active'), 'PIN-y, razenia (aj s príponou „ · PIN“) a karty ostali');
-- razenie kartou po návrate stále funguje a posledné razenie dňa sa počíta ako v 0024 (vrátane zneplatnených)
SELECT t.tap('1111111111111111111111111111111111111111111111111111111111111111', t.fp('A2-karta')) AS tp \gset
SELECT t.ok((:'tp'::jsonb ->> 'known')::boolean AND NOT (:'tp'::jsonb) ? 'has_pin', 'kiosk_tap po návrate: známa karta, bez has_pin');
SELECT t.tap('1111111111111111111111111111111111111111111111111111111111111111', t.fp('A2-karta')) -> 'last_punch' ->> 'direction' AS dir_back \gset
SELECT t.ok(:'dir_back' IS NOT NULL, 'po návrate sa do posledného razenia počítajú aj zneplatnené (správanie z 0024)');
SELECT t.cardpunch('1111111111111111111111111111111111111111111111111111111111111111', t.fp('A2-karta'), gen_random_uuid(), now() - interval '1 minute') ->> 'result' AS cp \gset
SELECT t.ok(:'cp' = 'ok', 'razenie kartou po návrate funguje');
SELECT t.pinset('1111111111111111111111111111111111111111111111111111111111111111', t.fp('A3-karta'), '1234') ->> 'result' AS ps \gset
SELECT t.ok(:'ps' = 'ok' OR :'ps' = 'already_set', 'kiosk_pin_set po návrate pripúšťa aj 4 číslice (správanie z 0024)');
SELECT t.ok(org_transfer.chain_problems_live(ARRAY[:'A2', :'A3']::uuid[]) = 0, 'hash reťaze po návrate bez chyby');
