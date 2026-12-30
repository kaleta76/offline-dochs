-- Príprava pred 0053: vlastný server po obnove má práva na celú tabuľku. Vymyslené údaje.
GRANT ALL ON public.profiles TO anon, authenticated;
CREATE TABLE t.citanie53 AS SELECT r.rola, a.attname, has_column_privilege(r.rola, a.attrelid, a.attnum, 'SELECT') AS smie FROM pg_attribute a CROSS JOIN (VALUES ('anon'), ('authenticated')) r(rola)
  WHERE a.attrelid = 'public.profiles'::regclass AND a.attnum > 0 AND NOT a.attisdropped;
CREATE FUNCTION t.c53(who uuid, q text) RETURNS text LANGUAGE plpgsql AS $$ DECLARE n int; BEGIN PERFORM set_config('request.jwt.claim.sub', who::text, true);
  BEGIN SET LOCAL ROLE authenticated; EXECUTE q; GET DIAGNOSTICS n = ROW_COUNT; RESET ROLE; RETURN n::text; EXCEPTION WHEN insufficient_privilege THEN RESET ROLE; RETURN 'zakázané'; WHEN raise_exception THEN RESET ROLE; RETURN SQLERRM; END; END $$;
-- nález: správca mohol voľbu zmeniť priamo
SELECT t.ok(t.c53('a1000000-0000-4000-8000-000000000001', $q$UPDATE public.profiles SET no_attendance_from = '2026-01-01' WHERE id = 'aa000000-0000-4000-8000-000000000010'$q$) = '1', 'pred 0053 priamy zápis prejde');
UPDATE public.profiles SET no_attendance_from = NULL;
