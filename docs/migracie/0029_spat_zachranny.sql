-- 0029 SPÄŤ: ZÁCHRANNÝ skript, ktorý vráti databázu do stavu pred migráciou 0029 (zmazanie účtu zamestnanca bez razení).
-- Spúšťajte ho len ak migrácia 0029 niečo pokazila alebo ak sa funkcia nemá používať. Ak je Správa už nasadená s tlačidlom „Zmazať účet“,
-- po návrate tlačidlo vráti chybu (funkcia neexistuje); ostatné časti aplikácie nie sú dotknuté.
--
-- Čo urobí: zruší funkcie employee_delete, employee_delete_summary a employee_delete_check.
-- Čo NEVRÁTI: účty, ktoré sa medzitým zmazali (zmazanie bolo nevratné; vráti ich len obnova zálohy podľa docs/ZALOHA-DATABAZY.md).
-- Čo ostáva: všetky tabuľky, razenia, uzávierky, zoznam auditu vrátane záznamov `employee.deleted`.
-- Skript je opakovateľný a nemení žiadne dáta.
DROP FUNCTION IF EXISTS public.employee_delete(uuid, text);
DROP FUNCTION IF EXISTS public.employee_delete_summary(uuid);
DROP FUNCTION IF EXISTS public.employee_delete_check(uuid);
