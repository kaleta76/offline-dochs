-- Testy migrácie 0047 (tools/sql_test/0047.sh). A1 správca, A7 vedúci, A10 zamestnanec, B1 správca inej organizácie. Vymyslené údaje.
\set A1 'a1000000-0000-4000-8000-000000000001'
\set A7 'a7000000-0000-4000-8000-000000000007'
\set A10 'aa000000-0000-4000-8000-000000000010'
\set B1 'b1000000-0000-4000-8000-000000000001'
\set KEY '4747474747474747474747474747474747474747474747474747474747474747'
SELECT organization_id AS org_a FROM public.profiles WHERE id = :'A1' \gset
UPDATE public.profiles SET sap_id = '9000010' WHERE id = :'A10';
UPDATE public.kiosks SET status = 'revoked' WHERE organization_id = :'org_a' AND status = 'active';
INSERT INTO public.kiosks (organization_id, label, device_token_hash, status, approved_at) VALUES (:'org_a', 'Kiosk 47', encode(sha256(convert_to(:'KEY', 'UTF8')), 'hex'), 'active', now());
-- volanie ako prihlásený používateľ; výnimka sa vráti ako {"chyba": …}
CREATE FUNCTION t.c47(who uuid, q text) RETURNS jsonb LANGUAGE plpgsql AS $$ DECLARE r jsonb; BEGIN PERFORM set_config('request.jwt.claim.sub', who::text, true);
  BEGIN SET LOCAL ROLE authenticated; EXECUTE 'SELECT to_jsonb(' || q || ')' INTO r; RESET ROLE; RETURN r; EXCEPTION WHEN raise_exception THEN RESET ROLE; RETURN jsonb_build_object('chyba', SQLERRM); END; END $$;
CREATE FUNCTION t.a47(q text) RETURNS jsonb LANGUAGE sql AS $$ SELECT t.c47('a1000000-0000-4000-8000-000000000001', q) $$;
CREATE FUNCTION t.s47() RETURNS public.hr_streams LANGUAGE sql AS $$ SELECT * FROM public.hr_streams WHERE stream = 'HR1' $$;
-- zostaví, uloží a stiahne dávku; vráti hlavičku s odtlačkom
CREATE FUNCTION t.posli() RETURNS jsonb LANGUAGE plpgsql AS $$ DECLARE h jsonb; raw bytea; sha text; r jsonb; BEGIN
  h := t.a47('public.hr_batch_prepare()'); IF h ? 'chyba' THEN RETURN h; END IF;
  raw := convert_to(E'#DOCHS-DAVKA;1\nkind=BATCH\norganization_id=' || (h ->> 'organization_id') || E'\nstream=HR1\ndirection=SRV_HR\ngeneration=' || (h ->> 'generation') || E'\nseq=' || (h ->> 'seq') || E'\nbatch_id=' || (h ->> 'batch_id') || E'\ncreated_at=' || (h ->> 'created_at') || E'\nčokoľvek ' || repeat('x', 900), 'UTF8');
  sha := encode(sha256(raw), 'hex');
  r := t.a47(format('public.hr_batch_store(%L, %L, %L)', h ->> 'batch_id', encode(raw, 'base64'), sha)); IF r ? 'chyba' THEN RETURN r; END IF;
  r := t.a47(format('public.hr_batch_download(%L)', h ->> 'batch_id'));
  IF decode(r ->> 'content', 'base64') <> raw OR r ->> 'sha256' <> sha THEN RAISE EXCEPTION 'stiahnutá dávka nie je tá istá'; END IF;
  RETURN h || jsonb_build_object('sha256', sha); END $$;
CREATE FUNCTION t.stav(b jsonb) RETURNS text LANGUAGE sql AS $$ SELECT state FROM public.hr_batches WHERE id::text = b ->> 'batch_id' $$;
CREATE FUNCTION t.rec(b jsonb, res text, at_ timestamptz DEFAULT now(), why text DEFAULT '-') RETURNS jsonb LANGUAGE sql AS $$ SELECT jsonb_build_object('batch_id', b ->> 'batch_id', 'sha256', b ->> 'sha256', 'result', res, 'at', public.hr_utc(at_), 'new', 0, 'known', 0, 'waiting', 0, 'failed', 0, 'reason', why) $$;
-- dopyt vidí aj zmeny, ktoré urobila funkcia v tom istom príkaze
CREATE FUNCTION t.q(q text) RETURNS boolean LANGUAGE plpgsql AS $$ DECLARE r boolean; BEGIN EXECUTE 'SELECT ' || q INTO r; RETURN r; END $$;
CREATE SEQUENCE t.cas47;   -- každá hlavička z HR je o sekundu mladšia než predošlá
CREATE FUNCTION t.hlav(n int, gen text DEFAULT '42000000-0000-4000-8000-000000000001', recs jsonb DEFAULT '[]', last jsonb DEFAULT NULL) RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_build_object('kind', CASE WHEN n = 0 THEN 'RECEIPT' ELSE 'BATCH' END, 'organization_id', (SELECT organization_id FROM public.profiles WHERE id = 'a1000000-0000-4000-8000-000000000001'), 'stream', 'HR1', 'direction', 'HR_SRV',
    'generation', gen, 'seq', n, 'batch_id', gen_random_uuid(), 'created_at', public.hr_utc(now() + nextval('t.cas47') * interval '1 second'), 'last_processed', CASE WHEN last IS NOT NULL THEN jsonb_build_object('generation', last -> 'generation', 'seq', last -> 'seq', 'batch_id', last -> 'batch_id') END, 'receipts', recs) $$;
CREATE FUNCTION t.prijmi(h jsonb, sha text, cl jsonb DEFAULT NULL, cfg jsonb DEFAULT NULL, dry boolean DEFAULT false, ng boolean DEFAULT false) RETURNS jsonb LANGUAGE sql AS $$
  SELECT t.a47(format('public.hr_batch_accept(%L, %L, %L, %L, %L, ''2026-12-01'', %L)', h, sha, cl, cfg, dry, ng)) $$;
\set SA 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'
\set SB 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb'

SELECT t.ok((SELECT string_agg(split_part(s.k, '(', 1), ',' ORDER BY s.k) FROM t.stav47 s WHERE s.def IS DISTINCT FROM (SELECT pg_get_functiondef(p.oid) FROM pg_proc p WHERE p.oid::regprocedure::text = s.k))
  = 'org_transfer.import_refs,org_transfer.spec' AND NOT EXISTS (SELECT 1 FROM t.stav47 s JOIN pg_proc p ON p.oid::regprocedure::text = s.k WHERE s.acl <> coalesce(p.proacl::text, '')), 'z doterajších funkcií sa zmenili len dve');

-- práva
SET ROLE authenticated; SELECT t.must_fail('SELECT * FROM public.hr_batches', '%permission denied%'); SELECT t.must_fail('UPDATE public.hr_streams SET enabled = false', '%permission denied%'); RESET ROLE;
SELECT t.ok((SELECT bool_and(t.c47(:'A7', q) ->> 'chyba' = 'Nemáte oprávnenie') FROM unnest(ARRAY['public.hr_transfer_set(true)', 'public.hr_batch_prepare()', 'public.hr_transfer_overview()', 'public.hr_batch_download(gen_random_uuid())',
  'public.hr_receipt_prepare()', 'public.hr_batch_confirm(gen_random_uuid(), ''x'')', 'public.hr_batch_accept(''{}'', ''x'')', 'public.hr_batch_reject(''{}'', ''x'', ''CONTENT'')', 'public.hr_transfer_new_generation(''HR1'', true)',
  'public.hr_batch_store(gen_random_uuid(), '''', '''')']) q), 'všetko smie len správca');
SELECT t.ok(t.a47('public.hr_batch_prepare()') ->> 'chyba' LIKE '%nie je zapnutý%' AND t.a47('public.hr_transfer_overview()') @> '{"streams":[],"batches":[]}', 'prenos je vypnutý, kým ho správca nezapne');

-- kiosk
SET ROLE anon; SELECT public.kiosk_queue_report(:'KEY', 2); RESET ROLE;
SELECT t.ok((SELECT waiting = 2 AND waiting_at = now() FROM public.kiosks WHERE label = 'Kiosk 47') OR (SELECT waiting = 2 AND waiting_at IS NOT NULL FROM public.kiosks WHERE label = 'Kiosk 47'), 'kiosk nahlásil čakajúce razenia');
SELECT t.must_fail(format('SELECT public.kiosk_queue_report(%L, -1)', :'KEY'), '%Neplatný počet%'); SELECT t.must_fail('SELECT public.kiosk_queue_report(repeat(''0'', 64), 1)', '%nie je schválené%');

-- mesiace
SELECT to_char(date_trunc('month', now() AT TIME ZONE 'Europe/Bratislava'), 'YYYY-MM') AS m0, to_char(date_trunc('month', now() AT TIME ZONE 'Europe/Bratislava') - interval '1 month', 'YYYY-MM') AS m1,
  to_char(date_trunc('month', now() AT TIME ZONE 'Europe/Bratislava') - interval '2 months', 'YYYY-MM') AS m2 \gset
SELECT t.ok(t.a47('public.hr_transfer_set(true, (now() + interval ''40 days'')::date)') ->> 'chyba' LIKE '%budúcnosti%' AND NOT COALESCE(t.a47(format('public.hr_transfer_set(true, %L)', :'m2' || '-01')) ? 'chyba', false), 'zapnutie');
SELECT t.posli() AS d1 \gset
SELECT t.ok(:'d1'::jsonb @> jsonb_build_object('seq', 1, 'direction', 'SRV_HR', 'last_processed', NULL, 'receipts', '[]'::jsonb, 'months', jsonb_build_array(:'m2', :'m1', :'m0')) AND :'d1'::jsonb #>> '{sources,0,waiting}' = '2', 'prvá dávka nesie všetky mesiace a stav kiosku');
SELECT t.ok(t.stav(:'d1') = 'SENT' AND (SELECT bool_and(NOT (x.v ->> 'final')::boolean) FROM public.hr_batches b, jsonb_array_elements(b.months) x(v)), 'odoslaná; s čakajúcimi razeniami nie je žiadny mesiac záverečný');
SELECT t.ok(t.a47(format('public.hr_batch_store(%L, ''YQ=='', %L)', :'d1'::jsonb ->> 'batch_id', encode(sha256('a'), 'hex'))) ->> 'chyba' LIKE '%už neplatí%', 'uložená dávka sa nedá prepísať');
SELECT t.a47('public.hr_batch_prepare()') AS dx \gset
SELECT t.ok(t.a47(format('public.hr_batch_store(%L, ''YQ=='', %L)', :'dx'::jsonb ->> 'batch_id', :'SA')) ->> 'chyba' LIKE '%neuložila celá%' AND t.a47(format('public.hr_batch_store(%L, ''YQ=='', %L)', :'dx'::jsonb ->> 'batch_id', encode(sha256('a'), 'hex'))) ->> 'chyba' LIKE '%Hlavička%', 'cudzí obsah sa neuloží');

-- ručný kód
SELECT public.hr_receipt_code((:'d1'::jsonb ->> 'batch_id')::uuid, :'d1'::jsonb ->> 'sha256', 'PROCESSED') AS k1 \gset
SELECT t.ok(t.a47(format('public.hr_batch_confirm(%L, ''AAAAA-AAAAA'')', :'d1'::jsonb ->> 'batch_id')) ->> 'chyba' LIKE '%nepatrí%' AND t.c47(:'B1', format('public.hr_batch_confirm(%L, %L)', :'d1'::jsonb ->> 'batch_id', :'k1')) ->> 'chyba' LIKE '%neexistuje%'
  AND t.stav(:'d1') = 'SENT', 'zlý kód ani cudzia organizácia nič nezmenia');
SET ROLE anon; SELECT public.kiosk_queue_report(:'KEY', 0); RESET ROLE;
SELECT t.posli() AS d2 \gset
SELECT t.ok(:'d2'::jsonb ->> 'seq' = '2' AND jsonb_array_length(:'d2'::jsonb -> 'months') = 3, 'nepotvrdená dávka: ďalšia nesie to isté, opustený koncept poradie nespotreboval');
SELECT public.hr_receipt_code((:'d2'::jsonb ->> 'batch_id')::uuid, :'d2'::jsonb ->> 'sha256', 'PROCESSED') AS k2 \gset
SELECT t.ok(t.a47(format('public.hr_batch_confirm(%L, %L)', :'d2'::jsonb ->> 'batch_id', ' ' || lower(replace(replace(replace(:'k2', '-', ' '), '0', 'O'), '1', 'l')))) = '"PROCESSED"' AND t.stav(:'d2') = 'PROCESSED' AND t.stav(:'d1') = 'SUPERSEDED'
  AND t.q('NOT EXISTS (SELECT 1 FROM public.hr_batches WHERE content IS NOT NULL)'), 'kód potvrdí dávku, staršia je prekonaná, obsah je zmazaný');
SELECT t.ok(t.a47(format('public.hr_batch_download(%L)', :'d2'::jsonb ->> 'batch_id')) ->> 'chyba' LIKE '%nedá stiahnuť%', 'spracovaná dávka sa už nestiahne');

-- po potvrdení: záverečné mesiace už nechodia, zmenený áno
SELECT t.posli() AS d3 \gset
SELECT t.ok(:'d3'::jsonb -> 'months' = jsonb_build_array(:'m0'), 'uzavreté nezmenené mesiace sa neposielajú, bežný vždy');
INSERT INTO public.punches (client_uuid, user_id, code, direction, client_time, source) VALUES ('47000000-0000-4000-8000-000000000001', :'A10', 'WORK', 'IN', ((:'m2' || '-01')::timestamp) AT TIME ZONE 'Europe/Bratislava', 'correction');
SELECT t.posli() AS d4 \gset
SELECT t.ok(:'d4'::jsonb -> 'months' = jsonb_build_array(:'m2', :'m0'), 'dodatočné razenie z prvej minúty mesiaca pridá len ten mesiac');
UPDATE public.kiosks SET waiting_at = now() - interval '70 days' WHERE label = 'Kiosk 47';
SELECT t.ok((SELECT bool_and(NOT (x.v ->> 'final')::boolean) FROM public.hr_streams s, jsonb_array_elements(public.hr_batch_months(s, jsonb_build_array(jsonb_build_object('last_contact', now() - interval '70 days', 'waiting', 0)), now())) x(v) WHERE x.v ->> 'month' = :'m0' OR s.stream IS NOT NULL AND x.v ->> 'month' = :'m1'), 'kiosk, ktorý sa po konci mesiaca nespojil, záverečnú dávku nedovolí');
UPDATE public.kiosks SET waiting_at = now() WHERE label = 'Kiosk 47';

-- potvrdenia v hlavičke z HR
SELECT t.hlav(1, recs => jsonb_build_array(t.rec(:'d4', 'REJECTED', now() - interval '1 minute', 'DAMAGED') || jsonb_build_object('sha256', :'SA')), last => :'d2') AS h1 \gset
SELECT jsonb_build_object('schema_version', 1, 'closures_version', '2026.12.10.0800', 'organization_id', :'org_a', 'closures', '[]'::jsonb, 'overtime_orders', jsonb_build_object('from_month', '2026-12', 'to_month', '2026-12', 'days',
  '[{"personnel_number":"9000010","date":"2026-12-01"},{"personnel_number":"9000098","date":"2026-12-01"}]'::jsonb), 'counts', '{"closures":0,"counted_punches":0,"overtime_order_days":2}'::jsonb) AS doc \gset
SELECT t.prijmi(:'h1', :'SA', :'doc', '{"config_version":"nova"}', true) AS p1 \gset
SELECT t.ok(:'p1'::jsonb @> '{"status":"preview","closures":{"status":"preview","overtime_orders":{"new":1}},"config":{"status":"preview"}}' AND NOT EXISTS (SELECT 1 FROM public.hr_batches WHERE direction = 'HR_SRV') AND NOT EXISTS (SELECT 1 FROM public.hr_overtime_orders)
  AND (t.s47()).peer_generation IS NULL AND t.stav(:'d4') = 'SENT', 'náhľad nič nezapíše');
SELECT t.prijmi(:'h1', :'SA', :'doc', '{"config_version":"nova"}') AS q1 \gset
SELECT t.ok(:'q1'::jsonb @> '{"status":"processed","receipts":1,"config":{"status":"imported","valid_from":"2026-12","confirm":true},"result":{"result":"PROCESSED","new":2,"known":0,"failed":1,"reason":"-"}}'
  AND :'q1'::jsonb ->> 'code' = public.hr_receipt_code((:'h1'::jsonb ->> 'batch_id')::uuid, :'SA', 'PROCESSED') AND (SELECT count(*) FROM public.hr_overtime_orders) = 1, 'dávka z HR sa spracuje a dostane kód');
SELECT t.ok(t.stav(:'d4') = 'REJECTED' AND NOT (t.s47()).resend_all AND NOT (t.s47()).restored, 'poškodenú kópiu HR odmietla, dávka čaká na nové doručenie');
SELECT t.ok(NOT t.a47(format('public.hr_batch_download(%L)', :'d4'::jsonb ->> 'batch_id')) ? 'chyba', 'odmietnutá dávka sa dá stiahnuť znova, bajtovo tá istá');
SELECT t.ok(t.prijmi(:'h1', :'SA', :'doc') @> jsonb_build_object('status', 'already', 'code', :'q1'::jsonb -> 'code') AND t.prijmi(:'h1', :'SB', :'doc') @> '{"status":"rejected","reason":"DUPLICATE_SEQ"}'
  AND t.q('(SELECT count(*) = 1 AND bool_and(state = ''PROCESSED'' AND sha256 = repeat(''a'', 64)) FROM public.hr_batches WHERE direction = ''HR_SRV'')'), 'tá istá dávka znova dá to isté potvrdenie, iný obsah pod tým istým číslom nie');

-- potvrdenie s iným odtlačkom sa neuzná; správne áno; RECEIVED po PROCESSED nič nezmení
SELECT t.ok(t.prijmi(t.hlav(0, recs => jsonb_build_array(t.rec(:'d4', 'PROCESSED') || jsonb_build_object('sha256', :'SB')), last => :'d2'), :'SB') @> '{"status":"receipts","receipts":0}' AND t.stav(:'d4') = 'REJECTED', 'potvrdenie cudzieho obsahu neplatí');
SELECT t.ok(t.prijmi(t.hlav(0, recs => jsonb_build_array(t.rec(:'d4', 'RECEIVED', now() - interval '2 minutes')), last => :'d2'), :'SB') @> '{"receipts":0}' AND t.stav(:'d4') = 'REJECTED', 'staršia správa neprepíše novšiu');
SELECT t.posli() AS d5 \gset
SELECT t.ok(:'d5'::jsonb -> 'receipts' @> jsonb_build_array(jsonb_build_object('batch_id', :'h1'::jsonb ->> 'batch_id', 'result', 'PROCESSED', 'sha256', :'SA')) AND :'d5'::jsonb -> 'last_processed' = jsonb_build_object('generation', '42000000-0000-4000-8000-000000000001', 'seq', 1, 'batch_id', :'h1'::jsonb ->> 'batch_id'),
  'ďalšia dávka nesie potvrdenie a poslednú spracovanú z HR');
SELECT t.ok(t.a47('public.hr_receipt_prepare()') @> '{"kind":"RECEIPT","seq":0}', 'potvrdenie sa dá poslať aj samostatne');
SELECT t.ok(t.prijmi(t.hlav(0, last => :'d5'), :'SB') @> '{"receipts":1}' AND t.stav(:'d5') = 'PROCESSED' AND t.stav(:'d4') = 'SUPERSEDED' AND t.stav(:'d3') = 'SUPERSEDED' AND t.a47('public.hr_receipt_prepare()') ->> 'chyba' LIKE 'Nie je čo%',
  'posledná spracovaná dávka stačí ako potvrdenie a HR už naše potvrdenia pozná');
SELECT t.ok(t.prijmi(t.hlav(0, recs => jsonb_build_array(t.rec(:'d5', 'RECEIVED')), last => :'d5'), :'SB') @> '{"receipts":0}' AND t.stav(:'d5') = 'PROCESSED', 'neskoré „prevzatá“ nezmení „spracovaná“');

UPDATE public.hr_batches SET done_at = now() - interval '2 days' WHERE state = 'PROCESSED' AND direction = 'SRV_HR';
SELECT t.ok(NOT t.prijmi(t.hlav(0) || jsonb_build_object('created_at', public.hr_utc(now() - interval '1 day')), :'SB') ? 'chyba' AND NOT (t.s47()).resend_all, 'stará hlavička o stave HR nič nehovorí');

-- poradie z HR
SELECT t.hlav(5, last => :'d5') AS h5 \gset
SELECT t.hlav(4, last => :'d5') AS h4 \gset
SELECT t.ok(t.prijmi(:'h5', :'SA', NULL, '{"config_version":"rovnaka"}') @> '{"status":"processed","result":{"new":0,"known":1}}' AND t.prijmi(:'h4', :'SB', :'doc') @> '{"status":"superseded","result":{"result":"SUPERSEDED"},"closures":null}'
  AND t.prijmi(t.hlav(5, last => :'d5'), :'SB', :'doc') @> '{"status":"rejected","reason":"DUPLICATE_SEQ"}', 'medzera v poradí nevadí, staršia sa nepoužije, dvojité číslo sa odmietne');
SELECT t.hlav(6, last => :'d5') AS h6 \gset
SELECT t.ok(t.prijmi(:'h6', :'SA', :'doc', '{"config_version":"zla"}') ->> 'chyba' = 'Súbor je starší' AND t.stav(:'h6') IS NULL, 'chyba v jednom súbore zastaví celú dávku');
SELECT t.ok(t.a47(format('public.hr_batch_reject(%L, %L, ''CONTENT'')', :'h6', :'SA')) @> '{"status":"rejected"}' AND t.stav(:'h6') = 'REJECTED' AND t.prijmi(:'h6', :'SA', :'doc') @> '{"status":"processed"}' AND t.a47(format('public.hr_batch_reject(%L, %L, ''CONTENT'')', :'h6', :'SA')) ->> 'chyba' LIKE '%už vybavená%',
  'odmietnutú dávku možno neskôr prijať, spracovanú odmietnuť nie');
SELECT t.ok(t.prijmi(:'h6'::jsonb || '{"organization_id":"b0000000-0000-4000-8000-00000000000b"}', :'SA') ->> 'chyba' LIKE '%inej organizácii%' AND t.prijmi(:'h6'::jsonb || '{"direction":"SRV_HR"}', :'SA') ->> 'chyba' LIKE '%pre HR%' AND t.prijmi(:'h6'::jsonb || '{"stream":"HR2"}', :'SA') ->> 'chyba' LIKE '%nie je zapnutý%'
  AND t.prijmi(:'h6'::jsonb || '{"created_at":"2099-01-01T00:00:00Z"}', :'SA') ->> 'chyba' LIKE '%budúcnosti%' AND (SELECT bool_and(t.prijmi(:'h6'::jsonb || z, :'SA') ->> 'chyba' = 'Neplatná hlavička dávky') FROM unnest(ARRAY['{"seq":0}', '{"kind":"X"}', '{"generation":null}', '{"receipts":null}', '{"receipts":[{}]}',
    '{"last_processed":{}}', '{"last_processed":5}', '{"batch_id":"x"}', '{"created_at":"x"}']::jsonb[]) z), 'neplatná hlavička');

-- HR obnovená zo zálohy: pozná staršiu dávku, než už spracovala
UPDATE public.hr_batches SET done_at = now() - interval '1 hour' WHERE state = 'PROCESSED' AND direction = 'SRV_HR';
SELECT t.ok(NOT t.prijmi(t.hlav(0, last => :'d2'), :'SB') ? 'chyba' AND (t.s47()).resend_all AND NOT (t.s47()).restored, 'HR po obnove: treba poslať všetko');
SELECT t.posli() AS d6 \gset
SELECT t.ok(jsonb_array_length(:'d6'::jsonb -> 'months') = 3 AND NOT t.prijmi(t.hlav(0, last => :'d6'), :'SB') ? 'chyba' AND NOT (t.s47()).resend_all, 'úplná dávka to vyrieši');
UPDATE public.hr_batches SET done_at = now() - interval '1 hour' WHERE state = 'PROCESSED' AND direction = 'SRV_HR';
SELECT t.ok(NOT t.prijmi(t.hlav(0), :'SB') ? 'chyba' AND (t.s47()).resend_all, 'HR bez akejkoľvek spracovanej dávky tiež');

-- server obnovený zo zálohy: HR pozná dávku, ktorú server nemá
SELECT t.ok(NOT t.prijmi(t.hlav(0, last => jsonb_build_object('generation', (t.s47()).generation, 'seq', 99, 'batch_id', gen_random_uuid())), :'SB') ? 'chyba' AND (t.s47()).restored AND t.posli() ->> 'chyba' LIKE '%obnovený zo zálohy%', 'obnovený server dávku nevytvorí');
SELECT (t.s47()).generation AS g_old \gset
SELECT t.ok(t.a47('public.hr_transfer_new_generation()') ->> 'chyba' LIKE '%potvrdená%' AND NOT COALESCE(t.a47('public.hr_transfer_new_generation(''HR1'', true)') ? 'chyba', false), 'nová generácia len po potvrdení');
SELECT t.posli() AS d7 \gset
SELECT t.ok(:'d7'::jsonb ->> 'seq' = '1' AND :'d7'::jsonb ->> 'generation' <> :'g_old' AND jsonb_array_length(:'d7'::jsonb -> 'months') = 3 AND NOT t.prijmi(t.hlav(0, last => :'d6'), :'SB') ? 'chyba' AND NOT (t.s47()).restored, 'číslovanie odznova; HR ešte so starou generáciou nevadí');

-- nová generácia HR
SELECT t.hlav(1, '42000000-0000-4000-8000-000000000002') AS g2 \gset
SELECT t.ok(t.prijmi(:'g2', :'SA', :'doc') = '{"status":"generation"}' AND t.stav(:'g2') IS NULL AND t.prijmi(:'g2', :'SA', :'doc', ng => true) @> '{"status":"processed"}' AND (t.s47()).peer_generation = '42000000-0000-4000-8000-000000000002'
  AND t.prijmi(t.hlav(9), :'SA', :'doc') @> '{"status":"rejected","reason":"GENERATION"}', 'novú databázu HR potvrdí človek, stará sa už neprijme');

-- prehľad, vypnutie, lehota
UPDATE public.hr_batches SET sent_at = now() - interval '4 days' WHERE id::text = :'d7'::jsonb ->> 'batch_id';
SELECT t.a47('public.hr_transfer_overview()') AS o \gset
SELECT t.ok(:'o'::jsonb #>> '{streams,0,overdue}' = '1' AND :'o'::jsonb #>> '{kiosks,0,waiting}' = '0' AND :'o'::text NOT LIKE '%content%' AND :'o'::text !~ '9000010|9000098' AND t.c47(:'B1', 'public.hr_transfer_overview()') @> '{"streams":[],"batches":[]}' AND t.c47(:'B1', 'public.hr_transfer_overview()')::text !~ 'Kiosk 47',
  'prehľad: dávka bez odpovede 4 dni, bez obsahu a osobných čísel; iná organizácia nič nevidí');
SELECT t.a47('public.hr_transfer_set(false)');
SELECT t.ok(t.a47('public.hr_batch_prepare()') ->> 'chyba' LIKE '%nie je zapnutý%' AND NOT t.a47(format('public.import_hr_data(%L, true)', :'doc')) ? 'chyba', 'vypnutý prenos: samotný súbor sa prijíma ďalej');
SELECT t.ok((SELECT count(*) > 10 AND bool_and(details::text !~ '9000010|9000098') FROM public.audit_log WHERE action LIKE 'hr.batch%'), 'audit bez osobných čísel');
DELETE FROM public.punches WHERE client_uuid = '47000000-0000-4000-8000-000000000001';
SELECT t.ok(NOT EXISTS (SELECT * FROM t.raz47 EXCEPT SELECT * FROM public.punches), 'razenia sa nezmenili');
SELECT t.ok(cardinality(org_transfer.uncovered_tables()) = 0 AND cardinality(org_transfer.import_unclassified()) = 0, 'prenos organizácie pozná nové tabuľky');
