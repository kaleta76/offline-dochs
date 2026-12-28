-- 0033 SPÄŤ: ZÁCHRANNÝ skript, ktorý vráti číselníky do stavu pred migráciou 0033 (kódy LUNCH a ERRAND v absence_codes a organization_codes).
-- Spúšťajte ho len ak migrácia 0033 niečo pokazila. Skript je opakovateľný (aj na databáze, kde 0033 nikdy nebežala).
--
-- Čo urobí: zmaže riadky LUNCH a ERRAND z organization_codes (všetkých organizácií) a potom z absence_codes.
-- ODMIETNE sa (nič sa nezmení), ak niektorý z kódov už používa nejaký riadok v ktorejkoľvek tabuľke s cudzím kľúčom na absence_codes (razenie, oprava, ...):
--   zmazať sa nesmie kód, ktorý je v údajoch, lebo by sa tým stratili alebo odmietli razenia. Takú databázu skript nechá tak a vypíše, ktorý kód a v ktorej tabuľke.
-- Pozor: na databáze, kde sa LUNCH alebo ERRAND doplnili ručne (dev-linux: LUNCH 4. 12., ERRAND 23. 12.), skript zmaže aj tie, ak ich nikto nepoužil. Ručne upravený SAP kód
-- sa tým stratí (pri ďalšom spustení 0033 sa vloží východisková hodnota).
-- Predpoklad: neprebieha prenos organizácie (export); inak skript skončí chybou a nič nezmení.
DO $spat$
DECLARE
  r record;
  pocet bigint;
BEGIN
  IF to_regclass('public.absence_codes') IS NULL OR to_regclass('public.organization_codes') IS NULL THEN
    RAISE EXCEPTION 'Návrat 0033: chýbajú tabuľky číselníkov (základ a 0002). Nič sa nezmenilo.';
  END IF;
  IF to_regclass('org_transfer.transfers') IS NOT NULL AND EXISTS (SELECT 1 FROM org_transfer.transfers t WHERE t.state IN ('ready', 'exported')) THEN
    RAISE EXCEPTION 'Prebieha prenos organizácie (export). Dokončite alebo zrušte ho a návrat spustite znova. Nič sa nezmenilo.';
  END IF;

  -- Kontrola použitia: každý cudzí kľúč na absence_codes okrem organization_codes (ten sa maže spolu s kódom).
  FOR r IN
    SELECT c.conrelid::regclass::text AS tabulka, a.attname AS stlpec
      FROM pg_constraint c
      JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = c.conkey[1]
     WHERE c.contype = 'f' AND c.confrelid = 'public.absence_codes'::regclass AND array_length(c.conkey, 1) = 1
       AND c.conrelid <> 'public.organization_codes'::regclass
  LOOP
    EXECUTE format('SELECT count(*) FROM %s WHERE %I IN (''LUNCH'', ''ERRAND'')', r.tabulka, r.stlpec) INTO pocet;
    IF pocet > 0 THEN
      RAISE EXCEPTION 'Návrat 0033: kód LUNCH alebo ERRAND používa % riadkov v tabuľke % (stĺpec %). Kód sa nesmie zmazať. Nič sa nezmenilo.', pocet, r.tabulka, r.stlpec;
    END IF;
  END LOOP;

  DELETE FROM public.organization_codes WHERE code IN ('LUNCH', 'ERRAND');
  DELETE FROM public.absence_codes WHERE code IN ('LUNCH', 'ERRAND');
END
$spat$;

NOTIFY pgrst, 'reload schema';
