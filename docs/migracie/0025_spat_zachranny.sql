-- 0025 SPÄŤ: ZÁCHRANNÝ skript, ktorý vráti databázu do stavu pred migráciou 0025 (prehľad kioskov a kariet pre správcu).
-- Spúšťajte ho len ak migrácia 0025 niečo pokazila. Zruší jedinú funkciu public.kiosk_admin_overview(); tabuľky a údaje kiosku (0024) sa nemenia.
-- ČO SA STRATÍ: nič (funkcia nič neukladá). Karta „Kiosky a karty“ v Správe po zrušení číta zoznamy staršou cestou (`select=`); schvaľovanie kiosku
-- a priraďovanie kariet na tom nezávisí. Skript je opakovateľný.
DROP FUNCTION IF EXISTS public.kiosk_admin_overview();
