-- Kontrola po návratovom skripte 0034 (spustenom dvakrát): spúšťač a funkcia sú preč, už založené kódy ostali, ostatné spúšťače fungujú a nová verzia z Accessu už kódy nezakladá.
SELECT t.ok(NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'settings_versions_access_codes'), 'po návrate: spúšťač je preč');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM pg_proc WHERE proname = 'settings_versions_access_codes'), 'po návrate: funkcia je preč');
SELECT t.ok((SELECT count(*) FROM pg_trigger WHERE tgname = 'settings_versions_immutable' AND tgrelid = 'public.settings_versions'::regclass) = 1, 'po návrate: spúšťač nemennosti verzií ostal');
SELECT t.ok(EXISTS (SELECT 1 FROM public.absence_codes WHERE code = 'SKOLENIE') AND EXISTS (SELECT 1 FROM public.organization_codes WHERE code = 'SKOLENIE'), 'po návrate: už založené kódy ostali');
SELECT t.ok(EXISTS (SELECT 1 FROM public.audit_log WHERE action = 'codes.created_from_access'), 'po návrate: záznamy v audite ostali');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav34 s WHERE s.k LIKE 'def:%' AND s.v IS DISTINCT FROM (SELECT pg_get_functiondef(p.oid) FROM pg_proc p WHERE 'def:' || p.oid::regprocedure::text = s.k)), 'po návrate: definície pôvodných funkcií sa nezmenili');
SELECT t.ok((SELECT count(*) FROM pg_proc p WHERE p.pronamespace IN ('public'::regnamespace, 'org_transfer'::regnamespace) AND p.prokind IN ('f', 'p')) = (SELECT count(*) FROM t.stav34 WHERE k LIKE 'def:%'), 'po návrate: počet funkcií je ako pred 0034');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav34 s WHERE s.k LIKE 'trg:%' AND s.v IS DISTINCT FROM (SELECT pg_get_triggerdef(g.oid) FROM pg_trigger g WHERE 'trg:' || g.tgname || ':' || g.tgrelid::regclass = s.k))
        AND (SELECT count(*) FROM pg_trigger g JOIN pg_class c ON c.oid = g.tgrelid WHERE NOT g.tgisinternal AND c.relnamespace = 'public'::regnamespace) = (SELECT count(*) FROM t.stav34 WHERE k LIKE 'trg:%'), 'po návrate: spúšťače sú ako pred 0034');
SELECT t.vers('A', '2026.12.24.0800', jsonb_build_object('terminal_code_map', jsonb_build_array(jsonb_build_object('code', 'PONAVRATE', 'interruption', 20)),
  'interruptions', jsonb_build_array(jsonb_build_object('code', 20, 'name', 'Po návrate', 'calc', 'WORK'))));
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.absence_codes WHERE code = 'PONAVRATE'), 'po návrate: nová verzia z Accessu už kódy nezakladá (pôvodné správanie)');
SELECT 'HOTOVO: kontrola po návrate 0034 prešla' AS vysledok;
