SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav36 s WHERE s.def IS DISTINCT FROM (SELECT pg_get_functiondef(p.oid) FROM pg_proc p WHERE p.oid::regprocedure::text = s.k AND p.pronamespace = 'public'::regnamespace))
  AND (SELECT count(*) FROM t.stav36) = (SELECT count(*) FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.prokind = 'f'), 'po návrate sú všetky funkcie presne pôvodné');
SELECT t.ok(NOT EXISTS (SELECT tgname::text, pg_get_triggerdef(oid) FROM pg_trigger WHERE NOT tgisinternal EXCEPT SELECT n, d FROM t.trg36), 'po návrate sú spúšťače pôvodné');
