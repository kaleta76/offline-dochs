-- Testy migrácie 0049 (tools/sql_test/0049.sh). A1 správca, A7 vedúci, B1 správca inej organizácie. Vymyslené údaje.
\set A1 'a1000000-0000-4000-8000-000000000001'
\set A7 'a7000000-0000-4000-8000-000000000007'
\set B1 'b1000000-0000-4000-8000-000000000001'
SELECT organization_id AS org_a FROM public.profiles WHERE id = :'A1' \gset
CREATE FUNCTION t.c49(who uuid, q text) RETURNS jsonb LANGUAGE plpgsql AS $$ DECLARE r jsonb; BEGIN PERFORM set_config('request.jwt.claim.sub', who::text, true);
  BEGIN SET LOCAL ROLE authenticated; EXECUTE 'SELECT to_jsonb(' || q || ')' INTO r; RESET ROLE; RETURN r; EXCEPTION WHEN raise_exception THEN RESET ROLE; RETURN jsonb_build_object('chyba', SQLERRM); END; END $$;
CREATE FUNCTION t.a49(q text) RETURNS jsonb LANGUAGE sql AS $$ SELECT t.c49('a1000000-0000-4000-8000-000000000001', q) $$;
CREATE FUNCTION t.pridaj(i int) RETURNS jsonb LANGUAGE sql AS $$ SELECT t.a49(format('public.hr_key_add(''HR1'', %L, %L)', sig, enc)) FROM t.k49 WHERE n = i $$;
CREATE FUNCTION t.zrus(i int) RETURNS jsonb LANGUAGE sql AS $$ SELECT COALESCE(t.a49(format('public.hr_key_revoke(''HR1'', %L)', sid)), '{}') FROM t.k49 WHERE n = i $$;
CREATE FUNCTION t.prud() RETURNS jsonb LANGUAGE sql AS $$ SELECT t.a49('public.hr_transfer_overview()') #> '{streams,0}' $$;

SELECT t.ok((SELECT string_agg(split_part(s.k, '(', 1), ',' ORDER BY s.k) FROM t.stav49 s WHERE s.def IS DISTINCT FROM (SELECT pg_get_functiondef(p.oid) FROM pg_proc p WHERE p.oid::regprocedure::text = s.k))
  = 'hr_transfer_overview,org_transfer.import_refs,org_transfer.spec' AND NOT EXISTS (SELECT 1 FROM t.stav49 s JOIN pg_proc p ON p.oid::regprocedure::text = s.k WHERE s.acl <> coalesce(p.proacl::text, '')), 'z doterajších funkcií sa zmenili len tri');
SET ROLE authenticated; SELECT t.must_fail('SELECT * FROM public.hr_peer_keys', '%permission denied%'); SELECT t.must_fail('SELECT public.hr_key_fingerprint(NULL, NULL, NULL, NULL, NULL)', '%permission denied%'); RESET ROLE;
SELECT t.ok((SELECT bool_and(t.c49(:'A7', q) ->> 'chyba' = 'Nemáte oprávnenie') FROM unnest(ARRAY['public.hr_key_add(''HR1'', ''x'', ''x'')', 'public.hr_key_revoke(''HR1'', ''x'')', 'public.hr_encryption_set(''HR1'', false)']) q), 'všetko smie len správca');
SELECT t.ok(t.pridaj(1) ->> 'chyba' LIKE '%nie je zapnutý%', 'bez zapnutého prenosu sa kľúč nepridá');
SELECT t.a49('public.hr_transfer_set(true)');
SELECT t.ok(t.prud() @> '{"encrypted": false, "keys": []}' AND t.a49('public.hr_transfer_overview()') ->> 'organization_id' = :'org_a', 'šifrovanie je predvolene vypnuté');
SELECT t.ok(t.a49('public.hr_encryption_set(''HR1'', true)') ->> 'chyba' LIKE '%aspoň jeden kľúč%', 'bez kľúča sa nezapne');

-- odtlačok je rovnaký ako v referencii kontraktu
SELECT t.ok((SELECT bool_and(public.hr_key_fingerprint('0b6f2f0e-5a7e-4b8e-9a43-2c1d5e7a9f01', 'HR', 'HR1', sig, enc) = odtlacok) FROM t.k49), 'odtlačok sedí s kontraktom');
SELECT t.pridaj(1) AS o1 \gset
SELECT t.pridaj(2) AS o2 \gset
SELECT t.ok(:'o1' <> :'o2' AND t.prud() #>> '{keys,0,fingerprint}' IN (:'o1'::jsonb #>> '{}', :'o2'::jsonb #>> '{}') AND jsonb_array_length(t.prud() -> 'keys') = 2
  AND (SELECT count(*) FROM public.hr_peer_keys x JOIN t.k49 k ON (k.sid, k.eid) = (x.sign_id, x.enc_id)) = 2, 'dva kľúče HR s označením podľa kontraktu');
SELECT count(*) AS audit0 FROM public.audit_log WHERE action LIKE 'hr.key%' \gset
SELECT t.ok(t.pridaj(1) = :'o1'::jsonb, 'opakované pridanie vráti ten istý odtlačok');
SELECT t.ok((SELECT count(*) FROM public.audit_log WHERE action LIKE 'hr.key%') = :audit0, 'opakované pridanie nič nezmení');

-- neplatné kľúče
SELECT t.ok((SELECT bool_and(t.a49(format('public.hr_key_add(''HR1'', %L, %L)', x.s, x.e)) ? 'chyba') FROM t.k49 k, LATERAL (VALUES (k.sig, k.sig), (k.sig, NULL), ('', k.enc), (left(k.sig, 560), k.enc), (overlay(k.sig PLACING 'AAAA' FROM 1), k.enc),
  (left(k.sig, 552) || 'AAAAAAAAAAA=', k.enc), (left(k.sig, 562) || 'B=', k.enc)) x(s, e) WHERE k.n = 3), 'neplatný kľúč sa odmietne');
SELECT t.ok((SELECT t.a49(format('public.hr_key_add(''HR1'', %L, %L)', a.sig, b.enc)) ->> 'chyba' FROM t.k49 a, t.k49 b WHERE a.n = 1 AND b.n = 3) LIKE '%Polovica%', 'zmiešaný pár sa odmietne');
SELECT t.ok((SELECT t.a49(format('public.hr_key_add(''HR1'', %L, %L)', a.sig, b.enc)) ->> 'chyba' FROM t.k49 a, t.k49 b WHERE a.n = 3 AND b.n = 1) LIKE '%Polovica%', 'zmiešaný pár sa odmietne aj naopak');

-- zapnutie a zrušenie
SELECT t.a49('public.hr_encryption_set(''HR1'', true)');
SELECT t.ok((t.prud() ->> 'encrypted')::boolean AND t.a49('public.hr_encryption_set(''HR1'', NULL)') ? 'chyba', 'šifrovanie je zapnuté');
SELECT t.ok(NOT t.zrus(1) ? 'chyba' AND t.zrus(1) ->> 'chyba' LIKE '%už zrušený%' AND t.zrus(2) ->> 'chyba' LIKE '%posledný platný%', 'posledný kľúč sa pri zapnutom šifrovaní nedá zrušiť');
SELECT t.ok(t.pridaj(1) = :'o1'::jsonb, 'zrušený kľúč sa dá znova povoliť');
SELECT t.ok((SELECT count(*) FROM public.hr_peer_keys WHERE revoked_at IS NULL) = 2, 'platné sú znova dva kľúče');
INSERT INTO public.hr_peer_keys (organization_id, stream, sign_id, enc_id, sign_key, enc_key) SELECT :'org_a', 'HR1', repeat(i::text, 64), repeat(i::text, 64), 'x', 'x' FROM generate_series(1, 3) i;
SELECT t.ok(t.pridaj(3) ->> 'chyba' LIKE '%Najviac 5%', 'najviac päť platných kľúčov');
DELETE FROM public.hr_peer_keys WHERE sign_key = 'x';
SELECT t.ok((SELECT count(DISTINCT action) = 3 AND bool_and(details::text !~ '[A-Za-z0-9+/]{100}') FROM public.audit_log WHERE action IN ('hr.key_added', 'hr.key_revoked', 'hr.encryption_set')), 'zmeny sú v audite, kľúč v ňom nie je');
SELECT t.ok(t.c49(:'B1', 'public.hr_transfer_overview()') @> '{"streams": []}' AND t.c49(:'B1', format('public.hr_key_revoke(''HR1'', %L)', (SELECT sid FROM t.k49 WHERE n = 1))) ? 'chyba', 'iná organizácia kľúče nevidí ani nezruší');
SELECT t.a49('public.hr_encryption_set(''HR1'', false)'); SELECT t.ok(NOT t.zrus(1) ? 'chyba' AND NOT t.zrus(2) ? 'chyba', 'po vypnutí sa dá zrušiť aj posledný');
SELECT t.ok(cardinality(org_transfer.uncovered_tables()) = 0 AND cardinality(org_transfer.import_unclassified()) = 0, 'prenos organizácie pozná novú tabuľku');
