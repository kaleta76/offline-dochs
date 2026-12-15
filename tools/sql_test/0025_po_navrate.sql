-- Kontrola po návrate (0025_spat_zachranny.sql): funkcia je zrušená, všetko z 0024 ostalo. Spúšťa sa cez tools/sql_test/0025.sh.
SELECT t.ok(to_regprocedure('public.kiosk_admin_overview()') IS NULL, 'funkcia kiosk_admin_overview je zrušená');
SELECT t.ok(to_regclass('public.kiosks') IS NOT NULL AND to_regclass('public.employee_cards') IS NOT NULL AND to_regclass('public.kiosk_pins') IS NOT NULL
            AND to_regprocedure('public.kiosk_approve(text, text)') IS NOT NULL AND to_regprocedure('public.card_assign(text, uuid)') IS NOT NULL
            AND to_regprocedure('public.kiosk_admin_org()') IS NOT NULL, 'model kiosku z 0024 ostal');
SELECT t.ok((SELECT count(*) FROM public.kiosks WHERE status = 'active') >= 1 AND (SELECT count(*) FROM public.employee_cards) >= 3, 'údaje kiosku ostali');
