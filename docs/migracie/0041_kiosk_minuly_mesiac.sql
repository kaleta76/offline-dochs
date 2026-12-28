-- 0041: kiosk ukáže v zozname „Dovolenka a PN“ všetky neprítomnosti minulého mesiaca. Nález zo skúšky 28. 12. 2026 (K5).
--
-- Doteraz: kiosk_absence (operácia info) vracala len neprítomnosti, ktoré sa skončili najviac pred 31 dňami. Koncom mesiaca preto PN zo začiatku minulého mesiaca
-- v zozname chýbala a na kiosku sa nedala predĺžiť, skrátiť ani zrušiť, hoci zapísať a zmeniť v aplikácii sa ešte dala.
-- Po novom: zoznam začína prvým dňom minulého mesiaca, rovnako ako žiadosti (absence_create).
--
-- Vplyv: mení sa jedna podmienka v jednej funkcii. Tabuľky, práva, punches, profiles, export, hash reťaz, contract/ ani access/ sa nemenia. Aplikáciu netreba meniť.
-- Riziká: zamestnanec na kiosku vidí o niečo staršie vlastné záznamy (druh a dni). Či sa dajú zmeniť, rozhodujú ako doteraz funkcie z 0039 a 0040.
-- Predpoklady: 0039 (0040 môže byť pred aj po). Opakovateľná. Po opätovnom spustení 0039 treba 0041 spustiť znova. PRED SPUSTENÍM: záloha. Návrat: 0041_spat_zachranny.sql.
-- Spúšťa sa cez psql (-1) alebo v SQL editore, nikdy nie na Lovable Cloud bez súhlasu vlastníka.
DO $uprava$
DECLARE
  def text; pocet int;
  stare constant text := 'a.date_to >= today - 31';
  nove constant text := 'a.date_to >= (date_trunc(''month'', today) - interval ''1 month'')::date';
BEGIN
  IF to_regprocedure('public.kiosk_absence(text,text,uuid,text,jsonb)') IS NULL THEN
    RAISE EXCEPTION 'Migrácia 0041 potrebuje migráciu 0039. Nič sa nezmenilo.';
  END IF;
  def := pg_get_functiondef('public.kiosk_absence(text,text,uuid,text,jsonb)'::regprocedure);
  IF position(nove IN def) > 0 THEN RETURN; END IF;
  pocet := (length(def) - length(replace(def, stare, ''))) / length(stare);
  IF pocet <> 1 THEN
    RAISE EXCEPTION 'Migrácia 0041: kiosk_absence má inú podobu, než sa očakávalo (hľadaný text je % ×, nie raz). Nič sa nezmenilo.', pocet;
  END IF;
  EXECUTE replace(def, stare, nove);
END
$uprava$;

NOTIFY pgrst, 'reload schema';
