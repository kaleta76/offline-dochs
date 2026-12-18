-- 0031 SPÄŤ: ZÁCHRANNÝ skript, ktorý vráti databázu do stavu pred migráciou 0031 (kiosk: Môj mesiac a žiadosti zamestnanca).
-- Spúšťajte ho len ak migrácia 0031 niečo pokazila. Skript je opakovateľný.
--
-- Čo urobí: zruší päť funkcií, ktoré 0031 pridala (kiosk_month, kiosk_correction_request, kiosk_void_request, kiosk_month_settings, kiosk_month_plan).
-- Nič iné sa nemení, lebo 0031 nezmenila žiadnu tabuľku, stĺpec, politiku RLS ani existujúcu funkciu.
-- ČO OSTÁVA: žiadosti o opravu a zneplatnenie, ktoré zamestnanci cez kiosk podali (sú to bežné riadky corrections a punch_void_requests, vedúci ich vybavuje ako doteraz),
-- audit (kiosk.correction_requested, void_requested). Kiosk bez týchto funkcií vo svojej obrazovke ukáže, že Môj mesiac a žiadosti nie sú dostupné; razenie to neovplyvní.
-- Predpoklad: žiadny (DROP FUNCTION IF EXISTS).
DROP FUNCTION IF EXISTS public.kiosk_month(text, text, uuid, date);
DROP FUNCTION IF EXISTS public.kiosk_correction_request(text, text, uuid, jsonb, text);
DROP FUNCTION IF EXISTS public.kiosk_void_request(text, text, uuid, bigint, text);
DROP FUNCTION IF EXISTS public.kiosk_month_plan(uuid, uuid, date);
DROP FUNCTION IF EXISTS public.kiosk_month_settings(uuid, uuid, date);

NOTIFY pgrst, 'reload schema';
