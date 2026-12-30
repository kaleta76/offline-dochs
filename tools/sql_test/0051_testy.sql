-- Testy migrácie 0051 (tools/sql_test/0051.sh). A1 správca, A2 zamestnanec, B1 správca inej organizácie. Vymyslené údaje.
\set A1 'a1000000-0000-4000-8000-000000000001'
\set A2 'a2000000-0000-4000-8000-000000000002'
\set B1 'b1000000-0000-4000-8000-000000000001'
CREATE FUNCTION t.c51(who uuid, q text) RETURNS jsonb LANGUAGE plpgsql AS $$ DECLARE r jsonb; BEGIN PERFORM set_config('request.jwt.claim.sub', who::text, true);
  BEGIN SET LOCAL ROLE authenticated; EXECUTE 'SELECT to_jsonb(' || q || ')' INTO r; RESET ROLE; RETURN COALESCE(r, '{}'); EXCEPTION WHEN raise_exception THEN RESET ROLE; RETURN jsonb_build_object('chyba', SQLERRM); END; END $$;
SELECT t.ok(t.c51(:'A1', 'public.server_alert_get()') @> '{"email": null, "checked_at": null, "test_waiting": false}', 'na začiatku nič');
SELECT t.ok(t.c51(:'A2', 'public.server_alert_get()') ->> 'chyba' = 'Nemáte oprávnenie' AND t.c51(:'A2', 'public.server_alert_set(''a@b.sk'')::text') ->> 'chyba' = 'Nemáte oprávnenie' AND t.c51(:'A2', 'public.server_alert_test()::text') ->> 'chyba' = 'Nemáte oprávnenie', 'len správca');
SET ROLE anon; SELECT t.must_fail('SELECT public.server_alert_get()', '%permission denied%'); RESET ROLE;
SET ROLE authenticated; SELECT t.must_fail('SELECT * FROM dochs_server.alerts', '%permission denied%'); RESET ROLE;
SELECT t.ok(t.c51(:'A1', 'public.server_alert_test()::text') ->> 'chyba' = 'Najprv uložte adresu', 'skúška bez adresy');
SELECT t.ok((SELECT bool_and(t.c51(:'A1', format('public.server_alert_set(%L)::text', e)) ->> 'chyba' = 'Neplatná e-mailová adresa') FROM unnest(ARRAY['abc', 'a@b', 'a b@c.sk', E'a@c.sk\nx', 'a@c.sk,b@c.sk', '"a"@c.sk', '-a@c.sk>', repeat('a', 200) || '@c.sk']) e), 'neplatné adresy');
SELECT t.ok(NOT t.c51(:'A1', 'public.server_alert_set('' spravca@test.invalid '')::text') ? 'chyba' AND NOT t.c51(:'A1', 'public.server_alert_test()::text') ? 'chyba', 'adresa a skúšobný mail');
SELECT t.ok(t.c51(:'A1', 'public.server_alert_get()') @> '{"email": "spravca@test.invalid", "test_waiting": true}' AND t.c51(:'B1', 'public.server_alert_get()') @> '{"email": null}', 'iná organizácia adresu nevidí');
UPDATE dochs_server.alerts SET test_at = NULL, sent_at = now();
SELECT t.ok(t.c51(:'A1', 'public.server_alert_test()::text') ->> 'chyba' LIKE 'Mail odišiel pred chvíľou%', 'skúška sa nedá zahltiť');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.audit_log WHERE action LIKE 'server.%' AND details::text || coalesce(target, '') LIKE '%@%'), 'adresa nie je v audite');
SELECT t.c51(:'A1', 'public.server_alert_set('''')::text');
SELECT t.ok((SELECT count(*) = 0 FROM dochs_server.alerts), 'prázdna adresa vypne');
SELECT t.ok(cardinality(org_transfer.uncovered_tables()) = 0, 'prenos organizácie bez zmeny');
