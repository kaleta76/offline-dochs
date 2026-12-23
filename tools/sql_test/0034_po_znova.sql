-- Kontrola po opätovnom nasadení 0034 (po návrate): spúšťač znova zakladá kódy; kód z verzie vloženej počas návratu sa nespracuje spätne (doplní sa pri najbližšom Prijať).
SELECT t.ok((SELECT count(*) FROM pg_trigger WHERE tgname = 'settings_versions_access_codes' AND tgenabled = 'O') = 1, 'po novom nasadení: spúšťač je zapnutý');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.absence_codes WHERE code = 'PONAVRATE'), 'po novom nasadení: verzia z obdobia návratu sa spätne nespracovala');
SELECT t.vers('A', '2026.12.24.0900', jsonb_build_object('terminal_code_map', jsonb_build_array(jsonb_build_object('code', 'PONAVRATE', 'interruption', 20)),
  'interruptions', jsonb_build_array(jsonb_build_object('code', 20, 'name', 'Po návrate', 'calc', 'WORK'))));
SELECT t.ok((SELECT row(a.name, c.name, c.counts) IS NOT DISTINCT FROM row('PONAVRATE', 'Po návrate', true) FROM public.absence_codes a JOIN public.organization_codes c ON c.code = a.code
              WHERE a.code = 'PONAVRATE' AND c.organization_id = (SELECT id FROM t.org WHERE k = 'A')), 'po novom nasadení: nová verzia kód znova založila');
SELECT 'HOTOVO: kontrola po novom nasadení 0034 prešla' AS vysledok;
