-- Testy migrácie 0044 (tools/sql_test/0044.sh). A6 má kartu a razenie z aplikácie vypnuté, A7 ho má zapnuté a je vedúci A10 a A3, A8 jeho zástupca, A1 správca. Vymyslené údaje.
\set A1 'a1000000-0000-4000-8000-000000000001'
\set A3 'a3000000-0000-4000-8000-000000000003'
\set A6 'a6000000-0000-4000-8000-000000000006'
\set A7 'a7000000-0000-4000-8000-000000000007'
\set K1 '1111111111111111111111111111111111111111111111111111111111111111'
\set K2 '2222222222222222222222222222222222222222222222222222222222222222'
SELECT t.ok((SELECT string_agg(s.k, ',' ORDER BY s.k) FROM t.stav44 s WHERE s.def IS DISTINCT FROM (SELECT pg_get_functiondef(p.oid) FROM pg_proc p WHERE p.oid::regprocedure::text = s.k AND p.prokind = 'f'))
  = 'approval_basis(uuid),kiosk_correction_insert(uuid,text,text,timestamp with time zone,text),kiosk_punch(text,text,text,text,uuid,timestamp with time zone),punches_app_guard()', 'zmenili sa presne štyri funkcie');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav44 s JOIN pg_proc p ON p.oid::regprocedure::text = s.k WHERE s.acl <> coalesce(p.proacl::text, '')), 'práva funkcií ostali');

-- A1: vlastné id a ostatné stĺpce
SELECT t.must_fail($$SELECT t.u44('a7000000-0000-4000-8000-000000000007', 'INSERT INTO public.punches (id, client_uuid, user_id, code, direction, client_time) VALUES (3000000000, gen_random_uuid(), ''a7000000-0000-4000-8000-000000000007'', ''WORK'', ''IN'', now())')$$, 'permission denied%');
SELECT t.must_fail($$SELECT t.u44('a7000000-0000-4000-8000-000000000007', 'INSERT INTO public.punches (server_time, client_uuid, user_id, code, direction, client_time) VALUES (now(), gen_random_uuid(), ''a7000000-0000-4000-8000-000000000007'', ''WORK'', ''IN'', now())')$$, 'permission denied%');
SELECT t.u44(:'A7', $$INSERT INTO public.punches (client_uuid, user_id, code, direction, client_time, device, device_token) VALUES ('e4400000-0000-4000-8000-000000000001', 'a7000000-0000-4000-8000-000000000007', 'WORK', 'IN', now(), 'mobil', repeat('a', 64))$$);
SELECT t.ok((SELECT id = (SELECT last_value FROM public.punches_id_seq) AND source = 'terminal' FROM public.punches WHERE client_uuid = 'e4400000-0000-4000-8000-000000000001'), 'bežné razenie z aplikácie prejde a id dá databáza');

-- A2: hranice času
SELECT t.must_fail($$SELECT t.u44('a7000000-0000-4000-8000-000000000007', 'INSERT INTO public.punches (client_uuid, user_id, code, direction, client_time) VALUES (gen_random_uuid(), ''a7000000-0000-4000-8000-000000000007'', ''WORK'', ''IN'', now() + interval ''11 minutes'')')$$, 'Čas razenia je v budúcnosti%');
SELECT t.u44(:'A7', $$INSERT INTO public.punches (client_uuid, user_id, code, direction, client_time) VALUES ('e4400000-0000-4000-8000-000000000002', 'a7000000-0000-4000-8000-000000000007', 'WORK', 'IN', now() - interval '40 days')$$);
SELECT t.ok(EXISTS (SELECT 1 FROM public.punches WHERE client_uuid = 'e4400000-0000-4000-8000-000000000002'), 'zapnuté razenie z aplikácie: staré razenie z fronty sa nestratí');
SELECT t.must_fail($$SELECT t.u44('a6000000-0000-4000-8000-000000000006', 'INSERT INTO public.punches (client_uuid, user_id, code, direction, client_time) VALUES (gen_random_uuid(), ''a6000000-0000-4000-8000-000000000006'', ''WORK'', ''IN'', now() - interval ''40 days'')')$$, 'Razenie z aplikácie je vypnuté%');
SELECT t.must_fail($$SELECT t.u44('a6000000-0000-4000-8000-000000000006', 'INSERT INTO public.punches (client_uuid, user_id, code, direction, client_time) VALUES (gen_random_uuid(), ''a6000000-0000-4000-8000-000000000006'', ''WORK'', ''IN'', now())')$$, 'Razenie z aplikácie je vypnuté%');
-- vypnuté len pred dvoma dňami: razenie spred troch dní (čakalo vo fronte) prejde
CREATE TABLE t.app44 AS SELECT * FROM public.employee_punch_options WHERE user_id = :'A6';
UPDATE public.employee_punch_options SET changed_at = now() - interval '2 days' WHERE user_id = :'A6';
SELECT t.u44(:'A6', $$INSERT INTO public.punches (client_uuid, user_id, code, direction, client_time) VALUES ('e4400000-0000-4000-8000-000000000003', 'a6000000-0000-4000-8000-000000000006', 'WORK', 'IN', now() - interval '3 days')$$);
SELECT t.ok(EXISTS (SELECT 1 FROM public.punches WHERE client_uuid = 'e4400000-0000-4000-8000-000000000003'), 'razenie krátko pred vypnutím sa prijme');
UPDATE public.employee_punch_options e SET changed_at = s.changed_at FROM t.app44 s WHERE s.user_id = e.user_id;

-- A3: uzávierka len za skončený mesiac
SELECT t.must_fail($$SELECT t.u44('a1000000-0000-4000-8000-000000000001', 'INSERT INTO public.month_closures (user_id, year, month, closed_by) SELECT ''a3000000-0000-4000-8000-000000000003'', extract(year FROM d)::int, extract(month FROM d)::int, ''a1000000-0000-4000-8000-000000000001'' FROM (SELECT now() AT TIME ZONE ''Europe/Bratislava'' AS d) x')$$, '%row-level security%');
SELECT t.must_fail($$SELECT t.u44('a1000000-0000-4000-8000-000000000001', 'INSERT INTO public.month_closures (user_id, year, month, closed_by) VALUES (''a3000000-0000-4000-8000-000000000003'', 2099, 12, ''a1000000-0000-4000-8000-000000000001'')')$$, '%row-level security%');
SELECT t.u44(:'A1', $$INSERT INTO public.month_closures (user_id, year, month, closed_by) SELECT 'a3000000-0000-4000-8000-000000000003', extract(year FROM d)::int, extract(month FROM d)::int, 'a1000000-0000-4000-8000-000000000001'
  FROM (SELECT date_trunc('month', now() AT TIME ZONE 'Europe/Bratislava') - interval '1 day' AS d) x$$);
SELECT t.ok((SELECT count(*) = 1 FROM public.month_closures WHERE user_id = :'A3' AND closed_by = :'A1'), 'minulý mesiac sa uzavrieť dá');
DELETE FROM public.month_closures WHERE user_id = :'A3';

-- A4: deaktivovaný vedúci
CREATE FUNCTION t.b44(who uuid, emp uuid) RETURNS text LANGUAGE plpgsql AS $$ BEGIN PERFORM set_config('request.jwt.claim.sub', who::text, true); SET LOCAL ROLE service_role; RETURN public.approval_basis(emp); END $$;
SELECT t.ok(t.b44(:'A7', :'A3') = 'manager', 'aktívny vedúci smie schvaľovať');
UPDATE public.profiles SET deactivated_at = now() WHERE id = :'A7';
SELECT t.ok(t.b44(:'A7', :'A3') IS NULL, 'deaktivovaný vedúci nesmie schvaľovať');
UPDATE public.profiles SET deactivated_at = NULL WHERE id = :'A7';

-- B2: znovu spárovaný kiosk a žiadosť o doplnenie
INSERT INTO public.kiosks (organization_id, label, device_token_hash, status, approved_at)
SELECT p.organization_id, 'Znovu spárovaný', encode(sha256(convert_to(repeat('4', 64), 'UTF8')), 'hex'), 'active', now() FROM public.profiles p WHERE p.id = :'A6';
UPDATE public.employee_cards SET assigned_at = now() - interval '1 day' WHERE user_id = :'A6' AND status = 'active';
SELECT card_fp AS f6 FROM public.employee_cards WHERE user_id = :'A6' AND status = 'active' LIMIT 1 \gset
SELECT now() - interval '1 hour' AS c1 \gset
SELECT t.ok(t.k44(:'K1', :'f6', 'e4400000-0000-4000-8000-000000000010', :'c1') = 'ok', 'kiosk razenie zapíše');
SELECT t.ok(t.k44(:'K1', :'f6', 'e4400000-0000-4000-8000-000000000010', :'c1') = 'duplicate', 'ten istý kiosk: duplicita');
SELECT t.ok(t.k44(repeat('4', 64), :'f6', 'e4400000-0000-4000-8000-000000000010', :'c1') = 'duplicate', 'znovu spárovaný kiosk: duplicita, nie odmietnutie');
SELECT t.ok(t.k44(repeat('4', 64), :'f6', 'e4400000-0000-4000-8000-000000000010', :'c1', 'OUT') = 'bad_request', 'iný smer s tým istým identifikátorom sa odmietne');
SELECT t.ok(t.k44(repeat('4', 64), t.fp('cudzia-44'), 'e4400000-0000-4000-8000-000000000010', :'c1') = 'bad_request', 'cudzia karta s tým istým identifikátorom sa odmietne');
SELECT t.ok((SELECT count(*) = 1 FROM public.punches WHERE client_uuid = 'e4400000-0000-4000-8000-000000000010'), 'razenie je zapísané raz');
SELECT t.ok(t.c44(:'K1', :'f6', :'c1') = 'duplicate', 'žiadosť o doplnenie existujúceho razenia nevznikne');
SELECT t.ok(t.c44(:'K1', :'f6', now() - interval '50 minutes') = 'ok', 'žiadosť o chýbajúce razenie vznikne');
