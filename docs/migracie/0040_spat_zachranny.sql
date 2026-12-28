-- Návrat migrácie 0040 (údaje z HR). Opakovateľný.
-- Zmaže prijaté uzávierky a neprítomnosti z HR (dajú sa nahrať znova zo súboru z HR) a vráti upravené funkcie do podoby pred 0040.
-- Razenia, žiadosti ani audit sa nemenia. Pred návratom vráťte aj aplikáciu. Návrat 0039 je možný až po tomto návrate.
-- PRED SPUSTENÍM: záloha; neprebieha export organizácie.
DO $predpoklady$
BEGIN
  IF to_regclass('org_transfer.transfers') IS NOT NULL AND EXISTS (SELECT 1 FROM org_transfer.transfers t WHERE t.state IN ('ready', 'exported')) THEN
    RAISE EXCEPTION 'Prebieha prenos organizácie (export). Dokončite alebo zrušte ho a návrat spustite znova. Nič sa nezmenilo.';
  END IF;
END
$predpoklady$;

DO $spat$
DECLARE def text; r record;
BEGIN
  FOR r IN SELECT p.oid FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname <> 'month_locked' AND position('public.month_locked(' IN p.prosrc) > 0 LOOP
    EXECUTE replace(pg_get_functiondef(r.oid), 'public.month_locked(', 'public.is_closed(');
  END LOOP;
  def := pg_get_functiondef('public.absence_overlap(uuid,uuid,date,date,int,int,uuid)'::regprocedure);
  EXECUTE replace(def, 'OR EXISTS (SELECT 1 FROM public.hr_absences h WHERE h.user_id = _uid AND h.day BETWEEN _from AND _to AND jsonb_array_length(h.items) > 0) ', '');
  def := pg_get_functiondef('public.settings_for_month(date,uuid)'::regprocedure);
  EXECUTE replace(def, '''hr'', public.hr_month_data(_user, m), ', '');
  def := pg_get_functiondef('public.kiosk_month_settings(uuid,uuid,date)'::regprocedure);
  EXECUTE replace(def, '''hr'', public.hr_month_data(_uid, m), ', '');
  def := pg_get_functiondef('org_transfer.spec()'::regprocedure);
  EXECUTE replace(def, ',(34, ''public.hr_closures'', NULL, ''user_id = ANY({M})'', ''user_id, year, month'', ''rows'', ''{}'', ''{}''),(35, ''public.hr_absences'', NULL, ''user_id = ANY({M})'', ''user_id, day'', ''rows'', ''{}'', ''{}''),(36, ''public.hr_imports'', NULL, ''organization_id = $1'', ''imported_at, id'', ''rows'', ''{}'', ''{}'') ', '');
  def := pg_get_functiondef('org_transfer.import_refs()'::regprocedure);
  EXECUTE replace(def, ', (''public.hr_closures'', ''user_id'', ''owner''), (''public.hr_absences'', ''user_id'', ''owner''), (''public.hr_imports'', ''id'', ''own''), (''public.hr_imports'', ''organization_id'', ''org''), (''public.hr_imports'', ''imported_by'', ''user_loose'')', '');
END
$spat$;

DROP TRIGGER IF EXISTS hr_guard_corrections ON public.corrections;
DROP FUNCTION IF EXISTS public.hr_guard_request();
DROP FUNCTION IF EXISTS public.import_hr_data(jsonb, boolean);
DROP FUNCTION IF EXISTS public.hr_month_data(uuid, date);
DROP FUNCTION IF EXISTS public.month_locked(uuid, timestamptz);
DROP FUNCTION IF EXISTS public.hr_closed(uuid, timestamptz);
DROP FUNCTION IF EXISTS public.hr_user(uuid, text);
DROP FUNCTION IF EXISTS public.hr_check_keys(jsonb, text[], text[], text);
DROP FUNCTION IF EXISTS public.hr_int(jsonb, int, int);
DROP TABLE IF EXISTS public.hr_closures, public.hr_absences, public.hr_imports;

NOTIFY pgrst, 'reload schema';
