-- 0035 SPÄŤ: ZÁCHRANNÝ skript, ktorý vráti databázu do stavu pred migráciou 0035 (kiosk berie tlačidlá z konfigurácie z Accessu).
-- Spúšťajte ho len ak migrácia 0035 niečo pokazila. Skript je opakovateľný (aj na databáze, kde 0035 nikdy nebežala).
--
-- Čo urobí: zruší funkciu public.kiosk_terminal_config(text). Nový klient kiosku ju potom nevie zavolať a ostane pri pevnom menu (Príchod, Odchod, Lekár, Sprievod, Služobná cesta,
-- Súkromne); kiosk, ktorý už konfiguráciu stiahol, ju používa z lokálnej kópie, kým ho správca nevráti na predchádzajúcu verziu klienta.
-- Čo ostane: všetko ostatné (kiosk_sync, kiosk_punch, číselníky kódov, razenia). Funkcia nič nezapisovala, takže nie je čo vracať v dátach.
-- Predpoklad: žiadny.
DROP FUNCTION IF EXISTS public.kiosk_terminal_config(text);

NOTIFY pgrst, 'reload schema';
