-- Návrat migrácie 0041: zoznam neprítomností na kiosku znova len 31 dní dozadu. Opakovateľný, údaje sa nemenia. Netreba ho pred návratom 0040 ani 0039.
DO $spat$
BEGIN
  IF to_regprocedure('public.kiosk_absence(text,text,uuid,text,jsonb)') IS NULL THEN RETURN; END IF;
  EXECUTE replace(pg_get_functiondef('public.kiosk_absence(text,text,uuid,text,jsonb)'::regprocedure),
    'a.date_to >= (date_trunc(''month'', today) - interval ''1 month'')::date', 'a.date_to >= today - 31');
END
$spat$;

NOTIFY pgrst, 'reload schema';
