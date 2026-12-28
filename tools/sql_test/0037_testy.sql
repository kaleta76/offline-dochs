-- Testy migrácie 0037 (tools/sql_test/0037.sh). Vymyslené údaje. Po 0032_priprava: A7 vedúci (A10, A3), A2 vedúci (A6), A8 bude zástupca A7, A9 a A1 správcovia, B1 iná organizácia.
\set A1 'a1000000-0000-4000-8000-000000000001'
\set A2 'a2000000-0000-4000-8000-000000000002'
\set A3 'a3000000-0000-4000-8000-000000000003'
\set A6 'a6000000-0000-4000-8000-000000000006'
\set A7 'a7000000-0000-4000-8000-000000000007'
\set A8 'a8000000-0000-4000-8000-000000000008'
\set A10 'aa000000-0000-4000-8000-000000000010'
\set K1 '1111111111111111111111111111111111111111111111111111111111111111'
SELECT organization_id AS org_a FROM public.profiles WHERE id = :'A1' \gset
SELECT id AS kid FROM public.kiosks WHERE organization_id = :'org_a' AND label = 'Vchod A' \gset
CREATE FUNCTION t.ai(fp text) RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN SET LOCAL ROLE anon; RETURN public.kiosk_approval_info(repeat('1', 64), fp); END $$;
CREATE FUNCTION t.al(fp text, p text) RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN SET LOCAL ROLE anon; RETURN public.kiosk_approval_login(repeat('1', 64), fp, p); END $$;
CREATE FUNCTION t.li(fp text, s uuid) RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN SET LOCAL ROLE anon; RETURN public.kiosk_approval_list(repeat('1', 64), fp, s); END $$;
CREATE FUNCTION t.de(fp text, s uuid, kind text, i uuid, ap boolean) RETURNS text LANGUAGE plpgsql AS $$ DECLARE r text;
BEGIN SET LOCAL ROLE anon; r := public.kiosk_approval_decide(repeat('1', 64), fp, s, kind, i, ap) ->> 'result';
  IF auth.uid() IS NOT NULL THEN RAISE EXCEPTION 'TEST ZLYHAL: identita ostala nastavená'; END IF; RETURN r; END $$;
CREATE SEQUENCE t.s37;
CREATE FUNCTION t.mc(u uuid) RETURNS uuid LANGUAGE sql AS $$ INSERT INTO public.corrections (user_id, code, direction, at_time, reason)
  VALUES (u, 'WORK', 'OUT', now() - interval '2 days' - (nextval('t.s37') || ' minutes')::interval, 'Test žiadosti') RETURNING id $$;
CREATE FUNCTION t.mv(u uuid) RETURNS uuid LANGUAGE sql AS $$
  WITH p AS (INSERT INTO public.punches (client_uuid, user_id, code, direction, client_time, source) VALUES (gen_random_uuid(), u, 'WORK', 'IN', now() - interval '5 days' - (nextval('t.s37') || ' minutes')::interval, 'correction') RETURNING id)
  INSERT INTO public.punch_void_requests (punch_id, user_id, requested_by, reason) SELECT id, u, u, 'Test zneplatnenia' FROM p RETURNING id $$;

-- 0. nič existujúce sa nezmenilo
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav37 s WHERE s.def IS DISTINCT FROM (SELECT pg_get_functiondef(p.oid) FROM pg_proc p WHERE p.oid::regprocedure::text = s.k AND p.pronamespace = 'public'::regnamespace))
  AND NOT EXISTS (SELECT 1 FROM t.stav37 s JOIN pg_proc p ON p.oid::regprocedure::text = s.k AND p.pronamespace = 'public'::regnamespace WHERE s.acl <> coalesce(p.proacl::text, '')), 'žiadna existujúca funkcia ani jej práva sa nezmenili');
SELECT t.ok((SELECT h FROM t.pol37) = (SELECT md5(string_agg(tablename || policyname || coalesce(qual, '') || coalesce(with_check, ''), '|' ORDER BY tablename, policyname)) FROM pg_policies WHERE schemaname = 'public'), 'politiky ostali');

-- karty a PIN-y: A7 (vedúci), A8 (zástupca), A1 (správca bez tímu)
UPDATE public.profiles SET deputy_id = :'A8' WHERE id = :'A7';
UPDATE public.profiles SET manager_id = NULL WHERE manager_id = :'A1';
INSERT INTO public.employee_cards (organization_id, user_id, card_fp, assigned_by) VALUES (:'org_a', :'A7', t.fp('A7-k'), :'A1'), (:'org_a', :'A8', t.fp('A8-k'), :'A1'), (:'org_a', :'A1', t.fp('A1-k'), :'A1');
INSERT INTO public.kiosk_pins (user_id, organization_id, pin_hash) SELECT u, :'org_a', extensions.crypt('482915', extensions.gen_salt('bf', 4)) FROM unnest(ARRAY[:'A7', :'A8', :'A1']::uuid[]) u ON CONFLICT (user_id) DO UPDATE SET pin_hash = EXCLUDED.pin_hash;
DELETE FROM public.corrections WHERE status = 'pending'; DELETE FROM public.punch_void_requests WHERE status = 'pending';
UPDATE public.kiosks SET pin_fail_n = 0, pin_fail_since = NULL;
SELECT t.mc(:'A10') AS c1 \gset
SELECT t.mc(:'A10') AS c2 \gset
SELECT t.mc(:'A3') AS c3 \gset
SELECT t.mv(:'A10') AS v1 \gset
SELECT t.mc(:'A6') AS cudz \gset
SELECT t.mc(:'A7') AS vlastna \gset

-- 1. informácia po priložení karty
SELECT t.ok(t.ai(t.fp('A7-k')) = '{"result":"ok","approver":true,"has_pin":true,"pending":4}'::jsonb, 'vedúci: má tím, PIN a štyri čakajúce');
SELECT t.ok(t.ai(t.fp('A8-k')) ->> 'pending' = '4' AND t.ai(t.fp('A1-k')) = '{"result":"ok","approver":false,"has_pin":true,"pending":0}'::jsonb, 'zástupca vidí ten istý počet, správca bez tímu nie je schvaľovateľ');
SELECT t.ok(t.ai(t.fp('neznama')) = '{"result":"not_valid"}'::jsonb, 'neznáma karta');
SET ROLE anon; SELECT t.must_fail('SELECT public.kiosk_approval_info(repeat(''9'', 64), repeat(''a'', 64))', 'Zariadenie nie je schválené%'); RESET ROLE;

-- 2. prihlásenie
SELECT t.ok(t.al(t.fp('A1-k'), '482915') ->> 'result' = 'not_valid', 'správca bez tímu sa na schvaľovanie neprihlási');
SELECT t.ok(t.al(t.fp('A6-karta'), '507318') ->> 'result' = 'not_valid', 'bežný zamestnanec sa na schvaľovanie neprihlási');
SELECT t.ok(t.al(t.fp('A7-k'), '12') ->> 'result' = 'bad_request', 'zlý tvar PIN-u');
SELECT t.al(t.fp('A7-k'), '999111') ->> 'result' AS r \gset
SELECT t.ok(:'r' = 'bad_pin' AND (SELECT fail_n = 1 FROM public.kiosk_pins WHERE user_id = :'A7') AND (SELECT pin_fail_n = 1 FROM public.kiosks WHERE id = :'kid'), 'zlý PIN sa počíta zamestnancovi aj kiosku');
SELECT t.al(t.fp('A7-k'), '482915') AS j \gset
SELECT :'j'::jsonb ->> 'session' AS s7 \gset
SELECT t.ok(:'j'::jsonb ->> 'result' = 'ok' AND (SELECT fail_n = 0 FROM public.kiosk_pins WHERE user_id = :'A7'), 'správny PIN vydá vstupenku a vynuluje chyby');
SELECT t.al(t.fp('A8-k'), '482915') ->> 'session' AS s8 \gset
-- schvaľovacia vstupenka nie je prihlásenie na razenie ani na žiadosti
SET ROLE anon;
SELECT public.kiosk_login_punch(:'K1', :'s7', 'WORK', 'IN', gen_random_uuid()) ->> 'result' AS r1 \gset
SELECT public.kiosk_forgot_request(:'K1', NULL, :'s7', 'WORK', 'IN', now() - interval '1 hour') ->> 'result' AS r2 \gset
RESET ROLE;
SELECT t.ok(:'r1' = 'not_valid' AND :'r2' = 'not_valid', 'vstupenkou sa nedá raziť ani podať žiadosť');

-- 3. zoznam
SELECT t.li(t.fp('A7-k'), :'s7') AS l \gset
SELECT t.ok((:'l'::jsonb ->> 'total') = '4' AND jsonb_array_length(:'l'::jsonb -> 'items') = 4 AND (SELECT count(*) = 1 FROM jsonb_array_elements(:'l'::jsonb -> 'items') e WHERE e ->> 'kind' = 'void')
  AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(:'l'::jsonb -> 'items') e WHERE e ->> 'id' IN (:'cudz', :'vlastna')), 'zoznam má len žiadosti tímu, nie cudzie ani vlastné');
SELECT t.ok(t.li(t.fp('A8-k'), :'s7') = '{"result":"expired"}'::jsonb AND t.li(t.fp('A7-k'), gen_random_uuid()) = '{"result":"expired"}'::jsonb, 'vstupenka platí len s kartou, ktorej patrí');

-- 4. rozhodovanie
SELECT count(*) AS p0 FROM public.punches WHERE user_id = :'A10' \gset
SELECT t.de(t.fp('A7-k'), :'s7', 'correction', :'c1', true) AS r \gset
SELECT t.ok(:'r' = 'ok' AND (SELECT status = 'approved' AND decided_by = :'A7' FROM public.corrections WHERE id = :'c1') AND (SELECT count(*) = :p0 + 1 FROM public.punches WHERE user_id = :'A10')
  AND (SELECT details ->> 'as' = 'manager' AND actor = :'A7' FROM public.audit_log WHERE action = 'correction_approved' ORDER BY id DESC LIMIT 1), 'vedúci schváli opravu: razenie, rozhodnutie aj audit ako z aplikácie');
SELECT t.ok((SELECT actor = :'A7' AND target = :'A10' AND details ->> 'kiosk_id' = :'kid' AND NOT details ? 'reason' FROM public.audit_log WHERE action = 'kiosk.approval_decided' ORDER BY id DESC LIMIT 1), 'audit kiosku má kiosk a identifikátory, nie dôvod');
SELECT t.ok(t.de(t.fp('A7-k'), :'s7', 'correction', :'c1', true) = 'gone', 'už vybavená žiadosť');
SELECT t.de(t.fp('A8-k'), :'s8', 'correction', :'c2', false) AS r \gset
SELECT t.ok(:'r' = 'ok' AND (SELECT status = 'rejected' AND decided_by = :'A8' FROM public.corrections WHERE id = :'c2')
  AND (SELECT details ->> 'as' = 'deputy' FROM public.audit_log WHERE action = 'correction_rejected' ORDER BY id DESC LIMIT 1), 'zástupca zamietne opravu');
SELECT t.de(t.fp('A8-k'), :'s8', 'void', :'v1', true) AS r \gset
SELECT t.ok(:'r' = 'ok' AND (SELECT x.voided_at IS NOT NULL FROM public.punches x JOIN public.punch_void_requests v ON v.punch_id = x.id WHERE v.id = :'v1'), 'zástupca schváli zneplatnenie');
SELECT t.ok(t.de(t.fp('A7-k'), :'s7', 'correction', :'cudz', true) = 'not_allowed' AND t.de(t.fp('A7-k'), :'s7', 'correction', :'vlastna', true) = 'not_allowed'
  AND t.de(t.fp('A8-k'), :'s8', 'correction', :'vlastna', true) = 'not_allowed' AND t.de(t.fp('A7-k'), :'s7', 'correction', gen_random_uuid(), true) = 'not_allowed', 'cudzia, vlastná, žiadosť vedúceho u zástupcu aj neexistujúca');
SELECT t.ok((SELECT count(*) = 2 FROM public.corrections WHERE id IN (:'cudz', :'vlastna') AND status = 'pending'), 'odmietnuté pokusy nič nezmenili');
-- zástupca, ktorý je sám členom tímu: vlastnú žiadosť nevidí ani nerozhodne, vedúci áno
UPDATE public.profiles SET manager_id = :'A7' WHERE id = :'A8';
SELECT t.mc(:'A8') AS c8 \gset
SELECT t.ok(NOT EXISTS (SELECT 1 FROM jsonb_array_elements(t.li(t.fp('A8-k'), :'s8') -> 'items') e WHERE e ->> 'id' = :'c8') AND t.de(t.fp('A8-k'), :'s8', 'correction', :'c8', true) = 'not_allowed', 'zástupca nevidí ani nerozhodne vlastnú žiadosť');
SELECT t.de(t.fp('A7-k'), :'s7', 'correction', :'c8', true) AS r \gset
SELECT t.ok(:'r' = 'ok', 'žiadosť zástupcu rozhodne vedúci');
UPDATE public.profiles SET manager_id = NULL WHERE id = :'A8';
-- vedúci, ktorý je aj správca: cudziu žiadosť na kiosku nerozhodne ani vo voľnom režime
INSERT INTO public.user_roles (user_id, role) VALUES (:'A7', 'admin') ON CONFLICT DO NOTHING;
SELECT t.ok(t.de(t.fp('A7-k'), :'s7', 'correction', :'cudz', true) = 'not_allowed', 'rola správcu na kiosku nestačí');
DELETE FROM public.user_roles WHERE user_id = :'A7' AND role = 'admin';
-- uzavretý mesiac
INSERT INTO public.month_closures (user_id, year, month, closed_by) SELECT :'A3', extract(year FROM at_time AT TIME ZONE 'Europe/Bratislava')::int, extract(month FROM at_time AT TIME ZONE 'Europe/Bratislava')::int, :'A7' FROM public.corrections WHERE id = :'c3';
SELECT t.de(t.fp('A7-k'), :'s7', 'correction', :'c3', true) AS r \gset
SELECT t.ok(:'r' = 'closed_month' AND (SELECT status = 'pending' FROM public.corrections WHERE id = :'c3'), 'uzavretý mesiac: žiadosť ostane čakať');
-- prísny režim
UPDATE public.organizations SET strict_approval = true WHERE id = :'org_a';
SELECT t.mc(:'A10') AS c4 \gset
SELECT t.de(t.fp('A7-k'), :'s7', 'correction', :'c4', true) AS r \gset
SELECT t.ok(:'r' = 'ok' AND t.de(t.fp('A7-k'), :'s7', 'correction', :'cudz', true) = 'not_allowed' AND t.de(t.fp('A7-k'), :'s7', 'correction', :'vlastna', true) = 'not_allowed', 'prísny režim: rovnaké pravidlá na kiosku');
UPDATE public.organizations SET strict_approval = false WHERE id = :'org_a';

-- 5. koniec platnosti a zámky
UPDATE public.kiosk_logins SET expires_at = now() - interval '1 second' WHERE id = :'s8';
SELECT t.ok(t.li(t.fp('A8-k'), :'s8') ->> 'result' = 'expired', 'po piatich minútach vstupenka neplatí');
UPDATE public.employee_cards SET status = 'revoked', revoked_at = now() WHERE user_id = :'A7' AND status = 'active';
SELECT t.ok(t.li(t.fp('A7-k'), :'s7') ->> 'result' = 'expired', 'zrušená karta ukončí schvaľovanie hneď');
UPDATE public.kiosk_pins SET fail_n = 4 WHERE user_id = :'A8';
SELECT t.al(t.fp('A8-k'), '999111') ->> 'result' AS r \gset
SELECT t.ok(:'r' = 'bad_pin' AND t.al(t.fp('A8-k'), '482915') ->> 'result' = 'bad_pin' AND (SELECT locked_until > now() FROM public.kiosk_pins WHERE user_id = :'A8'), 'piata chyba zamkne, správny PIN počas zámku neprejde');
UPDATE public.kiosk_pins SET fail_n = 0, locked_until = NULL WHERE user_id = :'A8'; UPDATE public.kiosks SET pin_fail_n = 10, pin_fail_since = now();
SELECT t.ok(t.al(t.fp('A8-k'), '482915') ->> 'result' = 'bad_pin', 'limit kiosku platí aj pre schvaľovanie');
UPDATE public.kiosks SET pin_fail_n = 0; DELETE FROM public.kiosk_pins WHERE user_id = :'A8';
SELECT t.ok(t.al(t.fp('A8-k'), '482915') ->> 'result' = 'no_pin', 'bez PIN-u');
UPDATE public.profiles SET deactivated_at = now() WHERE id = :'A8';
SELECT t.ok(t.ai(t.fp('A8-k')) ->> 'result' = 'not_valid', 'neaktívny účet');
UPDATE public.profiles SET deactivated_at = NULL WHERE id = :'A8';
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.audit_log WHERE details::text LIKE '%482915%' OR details::text LIKE '%999111%'), 'PIN nie je v audite');
