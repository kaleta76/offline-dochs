-- Kontrola po návrate (0024_spat_zachranny.sql): databáza je v stave pred migráciou 0024. Spúšťa sa cez tools/sql_test/0024.sh.
SELECT t.ok(to_regclass('public.kiosks') IS NULL AND to_regclass('public.employee_cards') IS NULL AND to_regclass('public.card_claims') IS NULL
        AND to_regclass('public.kiosk_pins') IS NULL AND to_regclass('public.organization_card_keys') IS NULL, 'tabuľky kiosku sú zrušené');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace WHERE n.nspname = 'public' AND (p.proname LIKE 'kiosk\_%' OR p.proname LIKE 'card\_%')),
            'funkcie kiosku sú zrušené');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'punches' AND column_name = 'kiosk_id'), 'stĺpec kiosk_id je zrušený');
SELECT t.ok(md5(pg_get_functiondef('public.punches_chain()'::regprocedure)) = (SELECT v FROM t.stav WHERE k = 'chain_fn'), 'punches_chain je presne pôvodný');
SELECT t.ok((SELECT md5(string_agg(policyname || cmd || coalesce(qual, '') || coalesce(with_check, ''), '|' ORDER BY policyname))
               FROM pg_policies WHERE schemaname = 'public' AND tablename = 'punches') = (SELECT v FROM t.stav WHERE k = 'pol'), 'politiky na punches sú pôvodné');
SELECT t.ok((SELECT md5(string_agg(grantee || privilege_type || column_name, '|' ORDER BY grantee, privilege_type, column_name))
               FROM information_schema.column_privileges WHERE table_schema = 'public' AND table_name = 'punches') = (SELECT v FROM t.stav WHERE k = 'grants'), 'práva na punches sú pôvodné');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM org_transfer.spec() WHERE rel IN ('public.kiosks', 'public.employee_cards', 'public.card_claims', 'public.kiosk_pins', 'public.organization_card_keys')),
            'spec() je bez tabuliek kiosku');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM org_transfer.import_refs() WHERE kind = 'kiosk' OR rel LIKE 'public.kiosk%'), 'import_refs() je bez odkazov na kiosk');
SELECT t.ok(position('''kiosk''' IN pg_get_functiondef('public.org_import_check(uuid)'::regprocedure)) = 0, 'org_import_check je pôvodný');
SELECT t.ok(NOT (org_transfer.drift_cols() -> 'public.devices') ? 'last_seen_at' AND NOT (org_transfer.drift_cols() -> 'public.devices') ? 'pairing_code', 'drift_cols je ako v migrácii 0021');
SELECT t.ok(cardinality(org_transfer.uncovered_tables()) = 0 AND cardinality(org_transfer.import_unclassified()) = 0, 'prenos je v poriadku');
-- razenia z doby pred migráciou ostali (zrušená organizácia A bola odstránená v testoch, ostáva B a nové razenia z kiosku sa nevytvárali po návrate)
SELECT t.ok((SELECT count(*) FROM public.punches WHERE user_id = 'b2000000-0000-4000-8000-000000000002') = 1, 'razenia organizácie B ostali');
-- po návrate funguje bežné razenie zamestnanca
SELECT t.ok((SELECT count(*) FROM public.profiles WHERE id = 'b2000000-0000-4000-8000-000000000002') = 1, 'profil B2 ostal');
INSERT INTO public.punches (client_uuid, user_id, code, direction, client_time, source) VALUES (gen_random_uuid(), 'b2000000-0000-4000-8000-000000000002', 'WORK', 'OUT', now() - interval '1 hour', 'terminal');
SELECT t.ok((SELECT device_verification = 'unverified' FROM public.punches WHERE user_id = 'b2000000-0000-4000-8000-000000000002' ORDER BY id DESC LIMIT 1), 'bežné razenie po návrate je neoverené bez kľúča zariadenia');
SELECT t.ok(org_transfer.chain_problems_live(ARRAY['b2000000-0000-4000-8000-000000000002']::uuid[]) = 0, 'reťaz po návrate bez chyby');
