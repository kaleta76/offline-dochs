-- Návrat migrácie 0039 (neprítomnosti). Opakovateľný.
-- Zruší nové funkcie a tabuľku absence_requests (zmažú sa všetky žiadosti aj ich stav) a vráti kiosk_approval_* a funkcie prenosu do podoby pred 0039.
-- Razenia, ktoré z neprítomností vznikli, ich zneplatnenia a záznamy auditu ostávajú. Pred návratom vráťte aj aplikáciu.
-- PRED SPUSTENÍM: záloha; neprebieha export organizácie.
DO $predpoklady$
BEGIN
  IF to_regclass('org_transfer.transfers') IS NOT NULL AND EXISTS (SELECT 1 FROM org_transfer.transfers t WHERE t.state IN ('ready', 'exported')) THEN
    RAISE EXCEPTION 'Prebieha prenos organizácie (export). Dokončite alebo zrušte ho a návrat spustite znova. Nič sa nezmenilo.';
  END IF;
END
$predpoklady$;

DO $spat$
DECLARE def text;
BEGIN
  def := pg_get_functiondef('public.kiosk_approval_info(text,text)'::regprocedure);
  def := replace(def, ' + (SELECT count(*) FROM public.absence_requests a WHERE a.user_id = ANY (team) AND (a.status = ''pending'' OR a.cancel_from IS NOT NULL OR (a.status = ''approved'' AND NOT a.needs_approval AND a.ack_at IS NULL)))', '');
  EXECUTE def;
  def := pg_get_functiondef('public.kiosk_approval_list(text,text,uuid)'::regprocedure);
  def := replace(def, ' UNION ALL SELECT CASE WHEN a.status = ''pending'' THEN ''absence'' WHEN a.cancel_from IS NOT NULL THEN ''absence_cancel'' ELSE ''absence_ack'' END, a.id, a.user_id, a.code, ''OUT'', (COALESCE(a.cancel_from, a.date_from) + interval ''8 hours'') AT TIME ZONE ''Europe/Bratislava'', '''' FROM public.absence_requests a WHERE a.user_id = ANY (team) AND (a.status = ''pending'' OR a.cancel_from IS NOT NULL OR (a.status = ''approved'' AND NOT a.needs_approval AND a.ack_at IS NULL))', '');
  def := replace(def, ' || COALESCE((SELECT jsonb_build_object(''date_from'', COALESCE(a.cancel_from, a.date_from), ''date_to'', a.date_to, ''half_start_min'', a.half_start_min, ''half_min'', a.half_min) FROM public.absence_requests a WHERE a.id = s.id AND s.kind LIKE ''absence%''), ''{}''::jsonb)', '');
  EXECUTE def;
  def := pg_get_functiondef('public.kiosk_approval_decide(text,text,uuid,text,uuid,boolean)'::regprocedure);
  def := replace(def, ', ''absence'', ''absence_cancel'', ''absence_ack''', '');
  def := replace(def, 'ELSIF _kind LIKE ''absence%'' THEN SELECT a.user_id INTO emp FROM public.absence_requests a WHERE a.id = _id; ', '');
  def := replace(def, 'ELSIF _kind = ''absence'' THEN PERFORM public.decide_absence(_id, _approve); ELSIF _kind = ''absence_cancel'' THEN PERFORM public.decide_absence_cancel(_id, _approve); ELSIF _kind = ''absence_ack'' THEN PERFORM public.absence_ack(_id); ', '');
  EXECUTE def;
  def := pg_get_functiondef('org_transfer.spec()'::regprocedure);
  def := replace(def, ',(33, ''public.absence_requests'', NULL, ''user_id = ANY({M})'', ''created_at, id'', ''rows'', ''{}'', ''{}'') ', '');
  EXECUTE def;
  def := pg_get_functiondef('org_transfer.import_refs()'::regprocedure);
  def := replace(def, ', (''public.absence_requests'', ''id'', ''own''), (''public.absence_requests'', ''user_id'', ''owner''), (''public.absence_requests'', ''created_by'', ''user_loose''), (''public.absence_requests'', ''decided_by'', ''user_loose''), (''public.absence_requests'', ''ack_by'', ''user_loose'')', '');
  EXECUTE def;
END
$spat$;

DROP FUNCTION IF EXISTS public.absence_types(uuid, date);
DROP FUNCTION IF EXISTS public.absence_days(uuid, uuid, date, date);
DROP FUNCTION IF EXISTS public.absence_apply(uuid, date, date);
DROP FUNCTION IF EXISTS public.absence_void(uuid, date, uuid);
DROP FUNCTION IF EXISTS public.absence_overlap(uuid, uuid, date, date, int, int, uuid);
DROP FUNCTION IF EXISTS public.absence_create(uuid, uuid, uuid, text, date, date, int, text);
DROP FUNCTION IF EXISTS public.absence_shorten(uuid, date, uuid);
DROP FUNCTION IF EXISTS public.absence_cancel_core(uuid, uuid, uuid, date, boolean);
DROP FUNCTION IF EXISTS public.absence_prolong(uuid, uuid, uuid, date);
DROP FUNCTION IF EXISTS public.absence_preview_core(uuid, uuid, date, date);
DROP FUNCTION IF EXISTS public.absence_target(uuid);
DROP FUNCTION IF EXISTS public.absence_options(uuid);
DROP FUNCTION IF EXISTS public.absence_preview(date, date, uuid);
DROP FUNCTION IF EXISTS public.absence_request(text, date, date, int, uuid);
DROP FUNCTION IF EXISTS public.absence_cancel(uuid, date);
DROP FUNCTION IF EXISTS public.absence_extend(uuid, date);
DROP FUNCTION IF EXISTS public.decide_absence(uuid, boolean);
DROP FUNCTION IF EXISTS public.decide_absence_cancel(uuid, boolean);
DROP FUNCTION IF EXISTS public.absence_ack(uuid);
DROP FUNCTION IF EXISTS public.kiosk_absence(text, text, uuid, text, jsonb);
DROP TABLE IF EXISTS public.absence_requests;

NOTIFY pgrst, 'reload schema';
