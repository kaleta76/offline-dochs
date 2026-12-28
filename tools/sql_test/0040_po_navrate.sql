-- Po návrate 0040 je všetko ako pred ňou (funkcie, práva, spúšťače); žiadosti z 0039 ostali.
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav40 s WHERE s.def IS DISTINCT FROM (SELECT pg_get_functiondef(p.oid) FROM pg_proc p WHERE p.oid::regprocedure::text = s.k)
    OR s.acl IS DISTINCT FROM (SELECT coalesce(p.proacl::text, '') FROM pg_proc p WHERE p.oid::regprocedure::text = s.k))
  AND (SELECT count(*) FROM t.stav40) = (SELECT count(*) FROM pg_proc p WHERE p.pronamespace IN ('public'::regnamespace, 'org_transfer'::regnamespace) AND p.prokind = 'f'), 'po návrate 0040 sú funkcie a práva pôvodné');
SELECT t.ok(to_regclass('public.hr_closures') IS NULL AND to_regclass('public.absence_requests') IS NOT NULL
  AND NOT EXISTS (SELECT tgname::text, pg_get_triggerdef(oid) FROM pg_trigger WHERE NOT tgisinternal EXCEPT SELECT n, d FROM t.trg40), 'po návrate 0040 nie sú tabuľky ani spúšťač, 0039 ostáva');
-- 0039_po_navrate kontroluje, že razenia z neprítomností ostávajú
INSERT INTO public.punches (client_uuid, user_id, code, direction, client_time, source, device)
SELECT gen_random_uuid(), 'a3000000-0000-4000-8000-000000000003', 'LEAVE', 'OUT', (m + 3 + time '08:00') AT TIME ZONE 'Europe/Bratislava', 'correction', 'neprítomnosť skúška' FROM t.m40;
