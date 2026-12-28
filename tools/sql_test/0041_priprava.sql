-- Príprava pred 0041: odtlačky funkcií a práv, karta A10 a tri skončené neprítomnosti (vymyslené): prvý deň minulého mesiaca, deň pred ním a zrušená.
CREATE TABLE t.stav41 AS SELECT p.oid::regprocedure::text AS k, pg_get_functiondef(p.oid) AS def, coalesce(p.proacl::text, '') AS acl
  FROM pg_proc p WHERE p.pronamespace IN ('public'::regnamespace, 'org_transfer'::regnamespace) AND p.prokind = 'f';
CREATE TABLE t.m41 AS SELECT (date_trunc('month', now() AT TIME ZONE 'Europe/Bratislava') - interval '1 month')::date AS m;
DELETE FROM public.employee_cards WHERE card_fp = t.fp('A10-k');
INSERT INTO public.employee_cards (organization_id, user_id, card_fp, assigned_by)
SELECT p.organization_id, p.id, t.fp('A10-k'), 'a1000000-0000-4000-8000-000000000001' FROM public.profiles p WHERE p.id = 'aa000000-0000-4000-8000-000000000010';
DELETE FROM public.absence_requests WHERE user_id = 'aa000000-0000-4000-8000-000000000010';
INSERT INTO public.absence_requests (id, user_id, code, date_from, date_to, needs_approval, status, created_by)
SELECT x.id::uuid, 'aa000000-0000-4000-8000-000000000010', 'SICK', m + x.d, m + x.d, false, x.s, 'aa000000-0000-4000-8000-000000000010' FROM t.m41, (VALUES
  ('41000000-0000-4000-8000-000000000001', 0, 'approved'), ('41000000-0000-4000-8000-000000000002', -1, 'approved'),
  ('41000000-0000-4000-8000-000000000003', 5, 'cancelled')) x(id, d, s);
CREATE FUNCTION t.zoznam41() RETURNS text LANGUAGE plpgsql AS $$ DECLARE r jsonb; BEGIN PERFORM set_config('request.jwt.claim.sub', '', true);
  SET LOCAL ROLE anon; r := public.kiosk_absence(repeat('1', 64), t.fp('A10-k'), NULL, 'info', '{}'); RESET ROLE;
  RETURN (r ->> 'result') || ':' || COALESCE((SELECT string_agg(right(i ->> 'id', 1), ',' ORDER BY i ->> 'id') FROM jsonb_array_elements(r -> 'items') i), ''); END $$;
