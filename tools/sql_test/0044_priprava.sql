-- Príprava pred 0044: odtlačky funkcií a druhý kiosk (znovu spárovaný). Vymyslené údaje.
CREATE TABLE t.stav44 AS SELECT p.oid::regprocedure::text AS k, pg_get_functiondef(p.oid) AS def, coalesce(p.proacl::text, '') AS acl
  FROM pg_proc p WHERE p.pronamespace IN ('public'::regnamespace, 'org_transfer'::regnamespace) AND p.prokind = 'f';
CREATE TABLE t.pol44 AS SELECT with_check FROM pg_policies WHERE tablename = 'month_closures' AND policyname = 'closures insert';
CREATE FUNCTION t.u44(who uuid, q text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN PERFORM set_config('request.jwt.claim.sub', who::text, true); SET LOCAL ROLE authenticated; EXECUTE q; END $$;
CREATE FUNCTION t.k44(k text, fp text, cu uuid, ct timestamptz, dir text DEFAULT 'IN') RETURNS text LANGUAGE plpgsql AS $$
BEGIN SET LOCAL ROLE anon; RETURN public.kiosk_punch(k, fp, 'WORK', dir, cu, ct) ->> 'result'; END $$;
CREATE FUNCTION t.c44(k text, fp text, ct timestamptz) RETURNS text LANGUAGE plpgsql AS $$
BEGIN SET LOCAL ROLE anon; RETURN public.kiosk_correction_request(k, fp, null, jsonb_build_array(jsonb_build_object('code', 'WORK', 'direction', 'IN', 'at_time', ct)), 'skúška') ->> 'result'; END $$;
-- pred opravou: vlastné id prejde (nález A1); riadok sa hneď vráti späť
BEGIN;
SELECT t.u44('a7000000-0000-4000-8000-000000000007', $$INSERT INTO public.punches (id, client_uuid, user_id, code, direction, client_time) VALUES (3000000000, 'e4400000-0000-4000-8000-0000000000ff', 'a7000000-0000-4000-8000-000000000007', 'WORK', 'IN', now())$$);
SELECT t.ok(EXISTS (SELECT 1 FROM public.punches WHERE id = 3000000000), 'pred 0044 si zamestnanec určil id');
ROLLBACK;
