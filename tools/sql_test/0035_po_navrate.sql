-- Kontrola po návrate z 0035: funkcia je zrušená a všetko ostatné je ako pred ňou.
SELECT t.ok(to_regprocedure('public.kiosk_terminal_config(text)') IS NULL, 'po návrate: funkcia kiosk_terminal_config neexistuje');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav35 s WHERE s.k LIKE 'def:%' AND s.v <> (SELECT md5(pg_get_functiondef(p.oid)) FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND 'def:' || p.proname = s.k)),
            'po návrate: definície ostatných funkcií sú nezmenené');
SELECT t.ok((SELECT string_agg(table_name, ',' ORDER BY table_name) FROM information_schema.tables WHERE table_schema = 'public') = (SELECT v FROM t.stav35 WHERE k = 'tables'), 'po návrate: tabuľky sú nezmenené');
SELECT t.ok((SELECT count(*) FROM public.settings_versions) = 7, 'po návrate: verzie nastavení ostali (' || (SELECT count(*) FROM public.settings_versions) || ')');
