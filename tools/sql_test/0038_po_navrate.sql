-- Po dvojitom návrate 0038 je všetko ako pred migráciou.
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav38 s WHERE s.def IS DISTINCT FROM (SELECT pg_get_functiondef(p.oid) FROM pg_proc p WHERE p.oid::regprocedure::text = s.k)
    OR s.acl IS DISTINCT FROM (SELECT coalesce(p.proacl::text, '') FROM pg_proc p WHERE p.oid::regprocedure::text = s.k))
  AND (SELECT count(*) FROM t.stav38) = (SELECT count(*) FROM pg_proc p WHERE p.pronamespace IN ('public'::regnamespace, 'org_transfer'::regnamespace) AND p.prokind = 'f'),
  'po návrate sú funkcie a práva pôvodné');
SELECT t.ok(to_regclass('public.kiosk_phone_logins') IS NULL AND to_regclass('public.audit_log_phone_claim_failed') IS NULL
  AND NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'kiosk_org_options' AND column_name = 'phone_login')
  AND NOT EXISTS (SELECT 1 FROM public.kiosk_logins WHERE method = 'phone'), 'po návrate nie je tabuľka, stĺpec, index ani vstupenky z mobilu');
SELECT t.ok(EXISTS (SELECT 1 FROM public.punches WHERE device LIKE '% · telefón'), 'razenia z mobilu po návrate ostávajú');
