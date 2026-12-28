-- Návrat migrácie 0038 (prihlásenie na kiosku mobilom). Opakovateľný.
-- Zruší nové funkcie, tabuľku kiosk_phone_logins (kódy z kiosku), stĺpec kiosk_org_options.phone_login, index na audit_log a nevyužité vstupenky z mobilu
-- a vráti kiosk_sync, kiosk_admin_overview, kiosk_login_punch, kiosk_correction_request a funkcie prenosu do pôvodnej podoby. Razenia a záznamy auditu ostávajú.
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
  def := pg_get_functiondef('public.kiosk_sync(text)'::regprocedure);
  def := replace(def, ', ''phone_login'', COALESCE((SELECT o.phone_login FROM public.kiosk_org_options o WHERE o.organization_id = k.organization_id), false)', '');
  EXECUTE def;
  def := pg_get_functiondef('public.kiosk_admin_overview()'::regprocedure);
  def := replace(def, ', ''phone_login'', o.phone_login', '');
  def := replace(def, ', ''phone_login'', false', '');
  EXECUTE def;
  def := pg_get_functiondef('public.kiosk_login_punch(text,uuid,text,text,uuid)'::regprocedure);
  def := replace(def, 'CASE WHEN lg.method = ''phone'' THEN left(''kiosk: '' || k.label, 70) || '' · telefón'' ELSE left(''kiosk: '' || k.label, 74) || '' · PIN'' END',
                      'left(''kiosk: '' || k.label, 74) || '' · PIN''');
  EXECUTE def;
  IF to_regprocedure('public.kiosk_correction_request(text,text,uuid,jsonb,text)') IS NOT NULL THEN
    def := pg_get_functiondef('public.kiosk_correction_request(text,text,uuid,jsonb,text)'::regprocedure);
    def := replace(def, 'ELSE COALESCE((SELECT l.method FROM public.kiosk_logins l WHERE l.id = _login_id), ''pin'') END', 'ELSE ''pin'' END');
    EXECUTE def;
  END IF;
  def := pg_get_functiondef('org_transfer.spec()'::regprocedure);
  def := replace(def, ',(32, ''public.kiosk_phone_logins'', NULL, ''organization_id = $1'', ''created_at, id'', ''rows'', ''{}'', ''{}'') ', '');
  EXECUTE def;
  def := pg_get_functiondef('org_transfer.import_refs()'::regprocedure);
  def := replace(def, ', (''public.kiosk_phone_logins'', ''id'', ''own''), (''public.kiosk_phone_logins'', ''organization_id'', ''org''), (''public.kiosk_phone_logins'', ''kiosk_id'', ''kiosk''), (''public.kiosk_phone_logins'', ''claimed_by'', ''user'')', '');
  EXECUTE def;
  def := pg_get_functiondef('public.org_export_begin(boolean)'::regprocedure);
  def := replace(def, ' - ''public.kiosk_phone_logins''', '');
  EXECUTE def;
END
$spat$;

DROP FUNCTION IF EXISTS public.kiosk_phone_start(text);
DROP FUNCTION IF EXISTS public.kiosk_phone_poll(text, uuid);
DROP FUNCTION IF EXISTS public.phone_login_claim(text, boolean);
DROP FUNCTION IF EXISTS public.my_kiosk_phone_login();
DROP FUNCTION IF EXISTS public.kiosk_phone_login_set(boolean);
DROP FUNCTION IF EXISTS public.kiosk_phone_eligible(uuid, uuid);
DELETE FROM public.kiosk_logins WHERE method = 'phone';
DROP TABLE IF EXISTS public.kiosk_phone_logins;
ALTER TABLE public.kiosk_org_options DROP COLUMN IF EXISTS phone_login;
DROP INDEX IF EXISTS public.audit_log_phone_claim_failed;

NOTIFY pgrst, 'reload schema';
