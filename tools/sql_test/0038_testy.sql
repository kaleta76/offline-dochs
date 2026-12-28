-- Testy migrácie 0038 (tools/sql_test/0038.sh). Vymyslené údaje z 0028_priprava a 0030_priprava: A1 správca, A2 (karta, PIN 482916, razenie z aplikácie vypnuté),
-- A3 (razenie z aplikácie zapnuté), A4 (PIN, vypnuté), A10 čistý účet bez razení, B1 správca a B2 zamestnanec organizácie B.
\set A1 'a1000000-0000-4000-8000-000000000001'
\set A2 'a2000000-0000-4000-8000-000000000002'
\set A3 'a3000000-0000-4000-8000-000000000003'
\set A4 'a4000000-0000-4000-8000-000000000004'
\set A10 'aa000000-0000-4000-8000-000000000010'
\set B1 'b1000000-0000-4000-8000-000000000001'
\set B2 'b2000000-0000-4000-8000-000000000002'
\set K1 '1111111111111111111111111111111111111111111111111111111111111111'
\set K2 '2222222222222222222222222222222222222222222222222222222222222222'
\set KB '3333333333333333333333333333333333333333333333333333333333333333'
SELECT set_config('request.jwt.claim.sub', '', false);
SELECT organization_id AS org_a FROM public.profiles WHERE id = :'A1' \gset
SELECT id AS kid FROM public.kiosks WHERE organization_id = :'org_a' AND label = 'Vchod A' \gset
SELECT id AS kid2 FROM public.kiosks WHERE organization_id = :'org_a' AND label = 'Druhy vchod' \gset
CREATE FUNCTION t.sy38(k text) RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN SET LOCAL ROLE anon; RETURN public.kiosk_sync(k); END $$;
CREATE FUNCTION t.ps(k text) RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN SET LOCAL ROLE anon; RETURN public.kiosk_phone_start(k); END $$;
CREATE FUNCTION t.pp(k text, i uuid) RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN SET LOCAL ROLE anon; RETURN public.kiosk_phone_poll(k, i); END $$;
CREATE FUNCTION t.cl(u uuid, c text, ok boolean) RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN PERFORM set_config('request.jwt.claim.sub', u::text, true); SET LOCAL ROLE authenticated; RETURN public.phone_login_claim(c, ok); END $$;
CREATE FUNCTION t.my(u uuid) RETURNS boolean LANGUAGE plpgsql AS $$ BEGIN PERFORM set_config('request.jwt.claim.sub', u::text, true); SET LOCAL ROLE authenticated; RETURN public.my_kiosk_phone_login(); END $$;
-- Volanie správcovskej funkcie pod daným účtom; po príkaze sa rola aj identita vrátia.
CREATE FUNCTION t.as38(u uuid, q text) RETURNS text LANGUAGE plpgsql AS $$ DECLARE r text;
BEGIN PERFORM set_config('request.jwt.claim.sub', u::text, true); SET LOCAL ROLE authenticated; EXECUTE q INTO r; RESET ROLE; PERFORM set_config('request.jwt.claim.sub', '', true); RETURN r; END $$;
-- Celé prihlásenie: nový kód, potvrdenie v mobile, vyzdvihnutie vstupenky na kiosku. Vráti odpoveď pollu.
CREATE FUNCTION t.flow(k text, u uuid) RETURNS jsonb LANGUAGE plpgsql AS $$ DECLARE s jsonb;
BEGIN s := public.kiosk_phone_start(k); PERFORM set_config('request.jwt.claim.sub', u::text, true); PERFORM public.phone_login_claim(s ->> 'code', true);
  PERFORM set_config('request.jwt.claim.sub', '', true); RETURN public.kiosk_phone_poll(k, (s ->> 'id')::uuid); END $$;

-- 0. zmenili sa len vymenované funkcie, práva, spúšťače a politiky ostali
SELECT t.ok((SELECT string_agg(s.k, ';' ORDER BY s.k COLLATE "C") FROM t.stav38 s WHERE s.def IS DISTINCT FROM (SELECT pg_get_functiondef(p.oid) FROM pg_proc p WHERE p.oid::regprocedure::text = s.k))
  = 'kiosk_admin_overview();kiosk_correction_request(text,text,uuid,jsonb,text);kiosk_login_punch(text,uuid,text,text,uuid);kiosk_sync(text);org_export_begin(boolean);org_transfer.import_refs();org_transfer.spec()',
  'zmenilo sa presne sedem funkcií');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav38 s JOIN pg_proc p ON p.oid::regprocedure::text = s.k WHERE s.acl <> coalesce(p.proacl::text, '')), 'práva existujúcich funkcií ostali');
SELECT t.ok((SELECT h FROM t.pol38) = (SELECT md5(string_agg(tablename || policyname || coalesce(qual, '') || coalesce(with_check, ''), '|' ORDER BY tablename, policyname)) FROM pg_policies WHERE schemaname = 'public')
  AND (SELECT count(*) FROM pg_trigger WHERE NOT tgisinternal) = (SELECT count(*) FROM t.trg38), 'politiky a spúšťače ostali');

-- 1. predvolene vypnuté
SELECT t.ok(t.sy38(:'K1') ->> 'phone_login' = 'false', 'kiosk_sync: vypnuté');
SELECT t.ok(t.ps(:'K1') = '{"result":"disabled"}'::jsonb, 'kód sa nevydá');
SELECT t.ok(t.cl(:'A2', '000000', false) = '{"result":"disabled"}'::jsonb, 'potvrdiť sa nedá');
SELECT t.ok(NOT t.my(:'A2'), 'v aplikácii sa neponúkne');

-- 2. zapnutie len správcom
SELECT t.must_fail('SELECT t.as38(''a3000000-0000-4000-8000-000000000003'', ''SELECT public.kiosk_phone_login_set(true)::text'')', '%oprávnenie%');
SELECT t.as38(:'A1', 'SELECT public.kiosk_phone_login_set(true)::text');
SELECT t.ok((t.as38(:'A1', 'SELECT (public.kiosk_admin_overview() -> ''options'')::text'))::jsonb = '{"app_punch_default":true,"pin_login":true,"phone_login":true}'::jsonb, 'prehľad správcu: zapnuté');
SELECT t.ok((t.as38(:'B1', 'SELECT (public.kiosk_admin_overview() -> ''options'')::text'))::jsonb = '{"app_punch_default":true,"pin_login":false,"phone_login":false}'::jsonb, 'druhá organizácia: predvolené hodnoty');
SELECT t.ok(t.sy38(:'K1') ->> 'phone_login' = 'true' AND t.sy38(:'K1') ->> 'pin_login' = 'true', 'kiosk_sync: zapnuté');
SELECT t.ok(t.sy38(:'KB') ->> 'phone_login' = 'false', 'kiosk druhej organizácie: vypnuté');
SELECT t.ok(EXISTS (SELECT 1 FROM public.audit_log WHERE action = 'kiosk.options_set' AND details = '{"phone_login": true}'::jsonb), 'zapnutie je v audite');

-- 3. nárok: len s vypnutým razením z aplikácie
SELECT t.ok(t.my(:'A2'), 'A2 smie');
SELECT t.ok(t.my(:'A4'), 'A4 smie (bez karty)');
SELECT t.ok(NOT t.my(:'A3'), 'A3 so zapnutým razením z aplikácie nesmie');
SELECT t.ok(t.cl(:'A3', '000000', false) = '{"result":"not_allowed"}'::jsonb, 'A3 sa kód ani neoverí');

-- 4. celý priebeh
SELECT t.ps(:'K1') AS s \gset
SELECT :'s'::jsonb ->> 'id' AS pid, :'s'::jsonb ->> 'code' AS code \gset
SELECT t.ok(:'s'::jsonb ->> 'result' = 'ok' AND :'code' ~ '^[0-9]{6}$' AND :'s'::jsonb ->> 'ttl' = '60'
  AND (SELECT status = 'open' AND expires_at BETWEEN now() + interval '50 seconds' AND now() + interval '60 seconds' FROM public.kiosk_phone_logins WHERE id = :'pid'), 'nový kód platí 60 sekúnd');
SELECT t.ok(t.pp(:'K1', :'pid') = '{"result":"waiting"}'::jsonb, 'kiosk čaká');
SELECT t.ok(t.pp(:'K2', :'pid') = '{"result":"not_valid"}'::jsonb, 'iný kiosk kód nevidí');
SELECT t.ok(t.cl(:'A2', :'code', false) = '{"result":"preview","kiosk":"Vchod A"}'::jsonb, 'náhľad ukáže kiosk');
SELECT t.ok((SELECT status = 'open' AND claimed_by IS NULL FROM public.kiosk_phone_logins WHERE id = :'pid'), 'náhľad nič nepotvrdí');
SELECT t.ok(t.cl(:'A2', :'code', true) = '{"result":"ok","kiosk":"Vchod A"}'::jsonb, 'potvrdenie');
SELECT t.ok(t.cl(:'A4', :'code', true) = '{"result":"invalid"}'::jsonb, 'druhý už nepotvrdí');
SELECT t.pp(:'K1', :'pid') AS p \gset
SELECT :'p'::jsonb ->> 'login_id' AS lid \gset
SELECT t.ok(:'p'::jsonb ->> 'result' = 'ok' AND :'p'::jsonb ->> 'sap_id' = '9000002' AND :'p'::jsonb ? 'last_punch'
  AND (SELECT method = 'phone' AND used_at IS NULL AND user_id = :'A2' AND expires_at <= now() + interval '90 seconds' FROM public.kiosk_logins WHERE id = :'lid'), 'kiosk dostane vstupenku na 90 sekúnd');
SELECT t.ok(t.pp(:'K1', :'pid') = '{"result":"not_valid"}'::jsonb, 'vstupenka sa vydá len raz');
SELECT t.ok(EXISTS (SELECT 1 FROM public.audit_log WHERE action = 'kiosk.phone_claimed' AND actor = :'A2' AND target = :'A2' AND details = jsonb_build_object('kiosk_id', :'kid'::uuid)), 'audit potvrdenia má len kiosk');
SELECT t.lpunch(:'K1', :'lid', 'WORK', 'IN', gen_random_uuid()) AS lp \gset
SELECT t.ok(:'lp'::jsonb ->> 'result' = 'ok' AND (SELECT device = 'kiosk: Vchod A · telefón' AND source = 'terminal' AND device_verification = 'verified' AND user_id = :'A2'
  FROM public.punches WHERE id = (:'lp'::jsonb ->> 'punch_id')::bigint), 'razenie po mobile: overené kioskom, s príponou telefón');
SELECT t.ok(t.lpunch(:'K1', :'lid', 'WORK', 'OUT', gen_random_uuid()) ->> 'result' = 'not_valid', 'jedna vstupenka = jedno razenie');
SELECT t.reset_kiosks();
SELECT t.login(:'K1', '9000002', '482916') ->> 'login_id' AS l2 \gset
SELECT t.lpunch(:'K1', :'l2', 'WORK', 'OUT', gen_random_uuid()) ->> 'punch_id' AS pin_punch \gset
SELECT t.ok((SELECT device = 'kiosk: Vchod A · PIN' FROM public.punches WHERE id = :'pin_punch'::bigint), 'razenie po PIN-e má príponu PIN ako doteraz');

-- 4b. po prihlásení mobilom sa dá požiadať o opravu (rovnaká identifikácia ako pre Môj mesiac) a audit uvedie mobil
SELECT t.flow(:'K1', :'A2') ->> 'login_id' AS l5 \gset
SET ROLE anon;
SELECT public.kiosk_correction_request(:'K1', NULL, :'l5', jsonb_build_array(jsonb_build_object('code', 'WORK', 'direction', 'OUT',
  'at_time', to_char((now() - interval '1 day') AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'))), 'Skúška z mobilu') ->> 'result' AS cr \gset
RESET ROLE;
SELECT t.ok(:'cr' = 'ok', 'žiadosť po prihlásení mobilom: ' || :'cr');
SELECT t.ok((SELECT details = '{"via":"phone","count":1}'::jsonb FROM public.audit_log WHERE action = 'kiosk.correction_requested' AND actor = :'A2' ORDER BY id DESC LIMIT 1), 'audit žiadosti uvádza mobil');

-- 5. dlhý názov kiosku: prípona sa zachová
UPDATE public.kiosks SET label = repeat('x', 60) WHERE id = :'kid';
SELECT t.flow(:'K1', :'A2') ->> 'login_id' AS l3 \gset
SELECT t.lpunch(:'K1', :'l3', 'WORK', 'IN', gen_random_uuid()) ->> 'punch_id' AS long_punch \gset
SELECT t.ok((SELECT length(device) <= 80 AND device LIKE 'kiosk: x% · telefón' FROM public.punches WHERE id = :'long_punch'::bigint), 'dlhý názov: text do 80 znakov s príponou');
UPDATE public.kiosks SET label = 'Vchod A' WHERE id = :'kid';

-- 6. hádanie kódu: 5 chýb za minútu
UPDATE public.audit_log SET at = now() - interval '2 minutes' WHERE action = 'kiosk.phone_claim_failed';
SELECT t.ps(:'K1') AS s \gset
SELECT :'s'::jsonb ->> 'id' AS pid, :'s'::jsonb ->> 'code' AS code \gset
SELECT lpad(((:'code'::int + 1) % 1000000)::text, 6, '0') AS wrong \gset
SELECT t.ok(t.cl(:'A2', '12ab', false) = '{"result":"bad_request"}'::jsonb, 'zlý tvar sa nepočíta');
SELECT t.ok((SELECT count(*) FILTER (WHERE t.cl(:'A2', :'wrong', false) ->> 'result' = 'invalid') = 5 FROM generate_series(1, 5)), 'päť chybných pokusov');
SELECT t.ok(t.cl(:'A2', :'code', true) = '{"result":"too_many"}'::jsonb, 'po piatich chybách neprejde ani správny kód');
SELECT t.ok((SELECT count(*) = 5 AND bool_and(details = '{}'::jsonb AND target = actor::text) FROM public.audit_log
  WHERE action = 'kiosk.phone_claim_failed' AND actor = :'A2' AND at > now() - interval '1 minute'), 'v audite je 5 pokusov bez kódu; šiesty sa už nezapisuje');
UPDATE public.audit_log SET at = now() - interval '2 minutes' WHERE action = 'kiosk.phone_claim_failed';
SELECT t.ok(t.cl(:'A2', :'code', false) ->> 'result' = 'preview', 'po minúte sa dá znova');

-- 7. cudzia organizácia
SELECT t.as38(:'B1', 'SELECT public.kiosk_phone_login_set(true)::text');
SELECT t.as38(:'B1', 'SELECT public.app_punch_set(''b2000000-0000-4000-8000-000000000002'', false)::text');
SELECT t.ok(t.cl(:'B2', :'code', true) = '{"result":"invalid"}'::jsonb, 'kód kiosku z inej organizácie neplatí');

-- 8. vypršaný kód
UPDATE public.kiosk_phone_logins SET expires_at = now() - interval '1 second' WHERE id = :'pid';
SELECT t.ok(t.cl(:'A2', :'code', true) = '{"result":"invalid"}'::jsonb, 'vypršaný kód sa nepotvrdí');
SELECT t.ok(t.pp(:'K1', :'pid') = '{"result":"expired"}'::jsonb, 'kiosk vidí, že vypršal');

-- 9. nový kód nahradí predchádzajúci, aj potvrdený a nevyzdvihnutý
SELECT t.ps(:'K1') AS s \gset
SELECT :'s'::jsonb ->> 'id' AS p1, :'s'::jsonb ->> 'code' AS c1 \gset
SELECT t.cl(:'A2', :'c1', true) ->> 'result' AS r \gset
SELECT t.ps(:'K1') AS s \gset
SELECT :'s'::jsonb ->> 'id' AS p2 \gset
SELECT t.ok(t.pp(:'K1', :'p1') = '{"result":"not_valid"}'::jsonb, 'starý potvrdený kód už vstupenku nevydá');
SELECT t.ok(t.pp(:'K1', :'p2') = '{"result":"waiting"}'::jsonb, 'platí nový');
SELECT t.ok((SELECT count(*) = 1 FROM public.kiosk_phone_logins WHERE kiosk_id = :'kid' AND status <> 'used'), 'jeden otvorený kód na kiosk');

-- 10. limit kódov na kiosk
DELETE FROM public.kiosk_phone_logins;
SELECT t.ok((SELECT count(*) FILTER (WHERE t.ps(:'K1') ->> 'result' = 'ok') = 30 FROM generate_series(1, 30)), '30 kódov za 10 minút');
SELECT t.ok(t.ps(:'K1') = '{"result":"too_many"}'::jsonb, '31. sa odmietne');
SELECT t.ok(t.ps(:'K2') ->> 'result' = 'ok', 'druhý kiosk má vlastný limit');
UPDATE public.kiosk_phone_logins SET created_at = now() - interval '2 days';
SELECT t.ok(t.ps(:'K1') ->> 'result' = 'ok', 'po čase sa dá znova');
SELECT t.ok((SELECT count(*) = 1 FROM public.kiosk_phone_logins), 'staré riadky sa zmazali');

-- 11. deaktivácia medzi potvrdením a vyzdvihnutím
SELECT t.ps(:'K1') AS s \gset
SELECT :'s'::jsonb ->> 'id' AS pid, :'s'::jsonb ->> 'code' AS code \gset
SELECT t.cl(:'A4', :'code', true) ->> 'result' AS r \gset
SELECT t.as38(:'A1', 'SELECT public.employee_set_active(''a4000000-0000-4000-8000-000000000004'', false)::text');
SELECT t.ok(:'r' = 'ok' AND t.pp(:'K1', :'pid') = '{"result":"not_valid"}'::jsonb, 'deaktivovaný vstupenku nedostane');
SELECT t.ok(t.cl(:'A4', '000000', false) = '{"result":"not_allowed"}'::jsonb, 'deaktivovaný nesmie potvrdiť');
SELECT t.as38(:'A1', 'SELECT public.employee_set_active(''a4000000-0000-4000-8000-000000000004'', true)::text');

-- 12. zrušenie karty zruší aj nevyužitú vstupenku z mobilu
SELECT t.flow(:'K1', :'A2') ->> 'login_id' AS l4 \gset
SELECT id AS c2 FROM public.employee_cards WHERE user_id = :'A2' AND status = 'active' \gset
SELECT t.as38(:'A1', format('SELECT public.card_revoke(%L)::text', :'c2'));
SELECT t.ok(t.lpunch(:'K1', :'l4', 'WORK', 'IN', gen_random_uuid()) ->> 'result' = 'not_valid', 'po zrušení karty vstupenka neplatí');

-- 13. zrušený kiosk
SELECT t.ps(:'K2') AS s \gset
SELECT :'s'::jsonb ->> 'id' AS pid, :'s'::jsonb ->> 'code' AS code \gset
SELECT t.as38(:'A1', format('SELECT public.kiosk_revoke(%L)::text', :'kid2'));
SELECT t.ok(t.cl(:'A2', :'code', true) = '{"result":"invalid"}'::jsonb, 'kód zrušeného kiosku neplatí');
SELECT t.must_fail(format('SELECT t.pp(%L, %L)', :'K2', :'pid'), 'Zariadenie nie je schválené%');

-- 14. práva
SET ROLE anon;
SELECT t.must_fail('SELECT public.phone_login_claim(''000000'', true)', 'permission denied%');
SELECT t.must_fail('SELECT * FROM public.kiosk_phone_logins', 'permission denied%');
SELECT t.must_fail('SELECT public.kiosk_phone_login_set(true)', 'permission denied%');
RESET ROLE;
SET ROLE authenticated;
SELECT t.must_fail('SELECT * FROM public.kiosk_phone_logins', 'permission denied%');
SELECT t.must_fail('SELECT public.kiosk_phone_eligible(gen_random_uuid(), gen_random_uuid())', 'permission denied%');
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', '', false);

-- 15. zmazanie účtu bez razení zmaže aj jeho potvrdený kód
SELECT t.as38(:'A1', 'SELECT public.app_punch_set(''aa000000-0000-4000-8000-000000000010'', false)::text');
SELECT t.ps(:'K1') AS s \gset
SELECT :'s'::jsonb ->> 'code' AS code \gset
SELECT t.cl(:'A10', :'code', true) ->> 'result' AS r \gset
SELECT t.as38(:'A1', 'SELECT public.employee_delete(''aa000000-0000-4000-8000-000000000010'', ''9000010'')::text');
SELECT t.ok(:'r' = 'ok' AND NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = :'A10') AND NOT EXISTS (SELECT 1 FROM public.kiosk_phone_logins WHERE claimed_by = :'A10'), 'po zmazaní účtu nič neostane');

-- 16. prenos organizácie
SELECT t.ok(cardinality(org_transfer.uncovered_tables()) = 0 AND cardinality(org_transfer.import_unclassified()) = 0, 'prenos pozná novú tabuľku a jej odkazy');
SELECT t.ok((SELECT count(*) = count(DISTINCT ord) FROM org_transfer.spec())
  AND (SELECT ord > (SELECT ord FROM org_transfer.spec() WHERE rel = 'public.kiosks') AND ord > (SELECT ord FROM org_transfer.spec() WHERE rel = 'public.profiles')
         FROM org_transfer.spec() WHERE rel = 'public.kiosk_phone_logins'), 'poradie vkladania: po profiloch a kioskoch');
SELECT t.as38(:'A1', 'SELECT public.org_export_begin(false) ->> ''transfer_id''') AS tid \gset
SELECT t.ps(:'K1') ->> 'result' AS r \gset
SELECT t.ok(:'r' = 'ok' AND org_transfer.drift(:'org_a', (SELECT drift_fp FROM org_transfer.transfers WHERE id = :'tid'::uuid)) = '{}'::jsonb, 'nový kód z kiosku nie je zmena od exportu');
UPDATE org_transfer.transfers SET state = 'cancelled' WHERE id = :'tid'::uuid;

-- 17. vypnutie
SELECT t.ps(:'K1') ->> 'id' AS pid \gset
SELECT t.as38(:'A1', 'SELECT public.kiosk_phone_login_set(false)::text');
SELECT t.ok(t.pp(:'K1', :'pid') = '{"result":"disabled"}'::jsonb AND t.ps(:'K1') = '{"result":"disabled"}'::jsonb, 'po vypnutí kiosk kód nevydá ani nevyzdvihne');
SELECT t.ok(t.cl(:'A2', '000000', false) = '{"result":"disabled"}'::jsonb, 'ani mobil nepotvrdí');
