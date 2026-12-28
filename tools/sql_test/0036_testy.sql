-- Testy migrácie 0036 (tools/sql_test/0036.sh). Vymyslené údaje. A6 má po 0030_priprava kartu, PIN 507318 a razenie z aplikácie vypnuté pred 30 dňami.
\set A1 'a1000000-0000-4000-8000-000000000001'
\set A2 'a2000000-0000-4000-8000-000000000002'
\set A6 'a6000000-0000-4000-8000-000000000006'
\set K1 '1111111111111111111111111111111111111111111111111111111111111111'
CREATE FUNCTION t.app36(who uuid, ct timestamptz) RETURNS text LANGUAGE plpgsql AS $$ DECLARE v text;
BEGIN PERFORM set_config('request.jwt.claim.sub', who::text, true); SET LOCAL ROLE authenticated;
  INSERT INTO public.punches (client_uuid, user_id, code, direction, client_time, source) VALUES (gen_random_uuid(), who, 'WORK', 'IN', ct, 'terminal') RETURNING device_verification INTO v; RETURN v; END $$;
CREATE FUNCTION t.card36(k text, fp text, cu uuid) RETURNS text LANGUAGE plpgsql AS $$ BEGIN SET LOCAL ROLE anon; RETURN public.kiosk_punch(k, fp, 'WORK', 'IN', cu, now()) ->> 'result'; END $$;
CREATE FUNCTION t.pin36(k text, s text, p text) RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN SET LOCAL ROLE anon; RETURN public.kiosk_pin_login(k, s, p); END $$;
CREATE FUNCTION t.lp36(k text, l uuid, cu uuid) RETURNS text LANGUAGE plpgsql AS $$ BEGIN SET LOCAL ROLE anon; RETURN public.kiosk_login_punch(k, l, 'WORK', 'OUT', cu) ->> 'result'; END $$;
CREATE FUNCTION t.off36(k text, s text, p text, cu uuid) RETURNS text LANGUAGE plpgsql AS $$ BEGIN SET LOCAL ROLE service_role; RETURN public.kiosk_offline_pin_punch(k, s, p, 'WORK', 'IN', cu, now()) ->> 'result'; END $$;
CREATE FUNCTION t.rev36(who uuid, c uuid) RETURNS void LANGUAGE plpgsql AS $$ BEGIN PERFORM set_config('request.jwt.claim.sub', who::text, true); SET LOCAL ROLE authenticated; PERFORM public.card_revoke(c); END $$;

-- 0. zmenili sa len dve funkcie, pribudla jedna a jeden spúšťač; práva a politiky ostali
SELECT t.ok((SELECT string_agg(s.k, ',' ORDER BY s.k) FROM t.stav36 s WHERE s.def IS DISTINCT FROM (SELECT pg_get_functiondef(p.oid) FROM pg_proc p WHERE p.oid::regprocedure::text = s.k AND p.pronamespace = 'public'::regnamespace))
  = 'card_revoke(uuid),kiosk_offline_pin_punch(text,text,text,text,text,uuid,timestamp with time zone)', 'zmenili sa presne dve funkcie');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav36 s JOIN pg_proc p ON p.oid::regprocedure::text = s.k AND p.pronamespace = 'public'::regnamespace WHERE s.acl <> coalesce(p.proacl::text, '')), 'práva funkcií ostali');
SELECT t.ok((SELECT string_agg(tgname, ',') FROM pg_trigger WHERE NOT tgisinternal AND tgname NOT IN (SELECT n FROM t.trg36)) = 'c_punches_app_guard'
  AND (SELECT h FROM t.pol36) = (SELECT md5(string_agg(tablename || policyname || coalesce(qual, '') || coalesce(with_check, ''), '|' ORDER BY tablename, policyname)) FROM pg_policies WHERE schemaname = 'public'),
  'pribudol jeden spúšťač, politiky ostali');

-- 1. razenie z aplikácie
SELECT t.must_fail('SELECT t.app36(''a6000000-0000-4000-8000-000000000006'', now())', 'Razenie z aplikácie je vypnuté%');
SELECT t.ok(t.app36(:'A6', now() - interval '31 days') = 'unverified', 'razenie s časom pred vypnutím (z fronty) sa prijme');
SELECT t.ok(t.app36('a7000000-0000-4000-8000-000000000007', now()) = 'unverified', 'zamestnanec so zapnutým razením z aplikácie razí ako doteraz');
SELECT t.ok(t.card36(:'K1', t.fp('A6-karta'), 'e3600000-0000-4000-8000-000000000001') = 'ok', 'razenie kartou na kiosku ide ďalej');
SELECT t.pin36(:'K1', '9000006', '507318') ->> 'login_id' AS l1 \gset
SELECT t.ok(t.lp36(:'K1', :'l1', 'e3600000-0000-4000-8000-000000000002') = 'ok', 'razenie PIN-om na kiosku ide ďalej');
INSERT INTO public.punches (client_uuid, user_id, code, direction, client_time, source) VALUES ('e3600000-0000-4000-8000-000000000003', :'A6', 'WORK', 'IN', now(), 'correction');
SELECT t.ok(EXISTS (SELECT 1 FROM public.punches WHERE client_uuid = 'e3600000-0000-4000-8000-000000000003'), 'schválená oprava sa zapíše');
SELECT set_config('request.jwt.claim.sub', :'A1', false);
INSERT INTO public.punches (client_uuid, user_id, code, direction, client_time, source) VALUES ('e3600000-0000-4000-8000-000000000004', :'A6', 'WORK', 'IN', now(), 'terminal');
SELECT t.ok((SELECT device_verification = 'unverified' FROM public.punches WHERE client_uuid = 'e3600000-0000-4000-8000-000000000004'), 'neskoré razenie, ktoré vloží správca, prejde (neoverené)');
SELECT set_config('request.jwt.claim.sub', '', false);
-- PIN bez siete z kiosku pri zapnutom spúšťači
SELECT t.off36(:'K1', '9000006', '507318', 'e3600000-0000-4000-8000-000000000005') AS off \gset
SELECT t.ok(:'off' = 'accepted' AND EXISTS (SELECT 1 FROM public.punches WHERE client_uuid = 'e3600000-0000-4000-8000-000000000005'),
  'správny PIN bez siete vytvorí razenie');

-- 2. zámky pri PIN-e bez siete
UPDATE public.kiosk_pins SET fail_n = 10, locked_until = now() + interval '15 minutes' WHERE user_id = :'A6';
SELECT t.off36(:'K1', '9000006', '507318', 'e3600000-0000-4000-8000-000000000006') AS off \gset
SELECT t.ok(:'off' = 'accepted' AND EXISTS (SELECT 1 FROM public.punches WHERE client_uuid = 'e3600000-0000-4000-8000-000000000006'),
  '15-minútový zámok razenie bez siete neblokuje');
UPDATE public.kiosk_pins SET fail_n = 14, locked_until = NULL WHERE user_id = :'A6';
SELECT t.off36(:'K1', '9000006', '999111', 'e3600000-0000-4000-8000-000000000007') AS off \gset
SELECT t.ok(:'off' = 'accepted' AND (SELECT fail_n = 15 FROM public.kiosk_pins WHERE user_id = :'A6'), 'pätnásta chyba zamkne PIN');
SELECT t.off36(:'K1', '9000006', '507318', 'e3600000-0000-4000-8000-000000000008') AS off \gset
SELECT t.ok(:'off' = 'accepted' AND NOT EXISTS (SELECT 1 FROM public.punches WHERE client_uuid = 'e3600000-0000-4000-8000-000000000008')
  AND (SELECT reason = 'not_allowed' AND status = 'open' FROM public.kiosk_offline_rejects WHERE client_uuid = 'e3600000-0000-4000-8000-000000000008'), 'po trvalom zámku správny PIN bez siete nevytvorí razenie, ostane nepotvrdené');

-- 3. zrušenie karty zruší PIN, kód aj vstupenku
UPDATE public.kiosk_pins SET fail_n = 0 WHERE user_id = :'A6';
UPDATE public.kiosks SET pin_fail_n = 0;
SELECT t.pin36(:'K1', '9000006', '507318') ->> 'login_id' AS l2 \gset
SELECT id AS c6 FROM public.employee_cards WHERE user_id = :'A6' AND status = 'active' \gset
SELECT t.must_fail(format('SELECT t.rev36(''a2000000-0000-4000-8000-000000000002'', %L)', :'c6'), 'Nemáte oprávnenie%');
SELECT t.ok(EXISTS (SELECT 1 FROM public.kiosk_pins WHERE user_id = :'A6'), 'zamietnuté zrušenie PIN nezmaže');
SELECT t.rev36(:'A1', :'c6');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.kiosk_pins WHERE user_id = :'A6') AND t.pin36(:'K1', '9000006', '507318') ->> 'result' = 'bad_login', 'po zrušení karty starý PIN neplatí');
SELECT t.ok(t.lp36(:'K1', :'l2', 'e3600000-0000-4000-8000-000000000009') = 'not_valid', 'vstupenka vydaná pred zrušením karty neplatí');
SELECT t.ok((SELECT count(*) = 1 FROM public.audit_log WHERE action = 'kiosk.pin_reset' AND target = :'A6' AND details ->> 'via' = 'card_revoked')
  AND EXISTS (SELECT 1 FROM public.audit_log WHERE action = 'card.revoked' AND target = :'A6'), 'audit má zrušenie karty aj PIN-u');
