-- 0034 SPÄŤ: ZÁCHRANNÝ skript, ktorý vráti databázu do stavu pred migráciou 0034 (kódy tlačidiel z Accessu sa zakladajú pri prijatí konfigurácie).
-- Spúšťajte ho len ak migrácia 0034 niečo pokazila alebo chcete kódy zakladať ručne. Skript je opakovateľný (aj na databáze, kde 0034 nikdy nebežala).
--
-- Čo urobí: zruší spúšťač settings_versions_access_codes na settings_versions a rovnomennú funkciu.
-- Čo ostane: kódy, ktoré spúšťač už založil (v absence_codes ani organization_codes sa nič nemaže, môžu ich používať razenia); zoznam, čo a kedy založil, je v audit_log
-- (akcia „codes.created_from_access“, len identifikátory kódov). Po návrate treba nové kódy z Accessu doplniť ručne (SQL ako v 0033) alebo nasadiť 0034 znova.
-- Predpoklad: žiadny.
DROP TRIGGER IF EXISTS settings_versions_access_codes ON public.settings_versions;
DROP FUNCTION IF EXISTS public.settings_versions_access_codes();

NOTIFY pgrst, 'reload schema';
