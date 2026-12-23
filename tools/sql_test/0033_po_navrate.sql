-- Kontrola po návratovom skripte 0033 (spustenom dvakrát): kódy LUNCH a ERRAND sú preč z oboch číselníkov, všetko ostatné ostalo.
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.absence_codes WHERE code IN ('LUNCH', 'ERRAND')), 'po návrate: LUNCH ani ERRAND nie sú v absence_codes');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.organization_codes WHERE code IN ('LUNCH', 'ERRAND')), 'po návrate: LUNCH ani ERRAND nie sú v organization_codes');
SELECT t.ok((SELECT count(*) FROM public.absence_codes) = 7, 'po návrate: v absence_codes je zase sedem základných kódov');
SELECT t.ok((SELECT v FROM t.stav33 WHERE k = 'abs7') = (SELECT md5(string_agg(a::text, '|' ORDER BY a.code)) FROM public.absence_codes a), 'po návrate: základných sedem kódov je nezmenených');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav33 s WHERE s.k LIKE 'org7:%' AND s.v IS DISTINCT FROM
  (SELECT md5(string_agg(c::text, '|' ORDER BY c.code)) FROM public.organization_codes c WHERE 'org7:' || c.organization_id = s.k)), 'po návrate: číselníky organizácií sú také ako pred 0033 (bez LUNCH a ERRAND)');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav33 s WHERE s.k LIKE 'def:%' AND s.v IS DISTINCT FROM (SELECT pg_get_functiondef(p.oid) FROM pg_proc p WHERE 'def:' || p.oid::regprocedure::text = s.k)), 'po návrate: žiadna funkcia sa nezmenila');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav33 s WHERE s.k LIKE 'n:%' AND s.v IS DISTINCT FROM (SELECT x.n::text FROM
  (SELECT 'n:punches' AS k, count(*) AS n FROM public.punches UNION ALL SELECT 'n:corrections', count(*) FROM public.corrections UNION ALL SELECT 'n:audit_log', count(*) FROM public.audit_log UNION ALL SELECT 'n:profiles', count(*) FROM public.profiles) x WHERE x.k = s.k)),
  'po návrate: počty razení, opráv, auditu a profilov sa nezmenili');
SELECT 'HOTOVO: kontrola po návrate 0033 prešla' AS vysledok;
