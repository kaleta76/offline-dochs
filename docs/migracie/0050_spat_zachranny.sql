-- 0050 SPÄŤ: vráti funkcie, odstráni spúšťač, voľbu a oba stĺpce. Opakovateľný (aj tam, kde 0050 nebežala). Údaje o tom, kto dochádzku neeviduje, sa stratia; razenia ostávajú.
-- Spúšťa sa pred návratom 0044 a starších migrácií. Aplikácia bez migrácie voľbu neponúkne.
DO $spat$
DECLARE u record; def text; t text;
BEGIN
  IF EXISTS (SELECT 1 FROM org_transfer.transfers x WHERE x.state IN ('ready', 'exported')) THEN
    RAISE EXCEPTION 'Prebieha prenos organizácie (export). Dokončite alebo zrušte ho a návrat spustite znova. Nič sa nezmenilo.';
  END IF;
  FOR u IN SELECT * FROM (VALUES
    ('public.approval_basis(uuid)', 'IF _emp = uid THEN RETURN NULL; END IF;',
     'IF _emp = uid THEN RETURN CASE WHEN EXISTS (SELECT 1 FROM public.profiles b WHERE b.id = mgr AND b.organization_id = org AND b.deputy_id = uid AND public.no_attendance(b.id, now())) THEN ''self'' END; END IF;'),
    ('public.my_approval_count()', '(''manager'', ''deputy'', ''admin_fallback'')', '(''manager'', ''deputy'', ''admin_fallback'', ''self'')'),
    ('public.approval_exceptions(timestamptz,timestamptz)', 'a.details ->> ''as'' = ''admin_fallback''', 'a.details ->> ''as'' IN (''admin_fallback'', ''self'')'),
    ('public.approval_exceptions(timestamptz,timestamptz)', '''void_rejected'', ''punch.device_confirmed'')',
     '''void_rejected'', ''punch.device_confirmed'', ''absence.approved'', ''absence.rejected'', ''absence.cancel_approved'', ''absence.cancel_rejected'', ''absence.acknowledged'')'),
    ('public.approval_setup_summary()', 'p.deactivated_at IS NULL AND p.manager_id IS NULL)', 'p.deactivated_at IS NULL AND p.manager_id IS NULL AND NOT public.no_attendance(p.id, now()))'),
    ('public.kiosk_tap(text,text)', '''last_punch'', public.kiosk_last_punch(uid),', '''last_punch'', public.kiosk_last_punch(uid), ''attendance'', NOT public.no_attendance(uid, now()),'),
    ('public.kiosk_sync(text)', 'c.status = ''active'' AND p.deactivated_at IS NULL)', 'c.status = ''active'' AND p.deactivated_at IS NULL AND NOT public.no_attendance(p.id, now()))'),
    ('public.kiosk_punch(text,text,text,text,uuid,timestamptz)', 'q.deactivated_at <= _client_time) THEN', 'q.deactivated_at <= _client_time) OR public.no_attendance(uid, _client_time) THEN'),
    ('public.kiosk_offline_pin_punch(text,text,text,text,text,uuid,timestamptz)', 'q.deactivated_at <= _client_time) THEN', 'q.deactivated_at <= _client_time) OR public.no_attendance(uid, _client_time) THEN'),
    ('public.kiosk_pin_login(text,text,text)', 'q.deactivated_at IS NOT NULL) THEN', 'q.deactivated_at IS NOT NULL) OR public.no_attendance(uid, now()) THEN'),
    ('public.kiosk_phone_eligible(uuid,uuid)', 'AND NOT public.app_punch_allowed(_user, now())', 'AND NOT public.app_punch_allowed(_user, now()) AND NOT public.no_attendance(_user, now())')
  ) x(fn, stary, novy) LOOP
    CONTINUE WHEN to_regprocedure(u.fn) IS NULL;
    def := pg_get_functiondef(u.fn::regprocedure);
    IF position(u.novy IN def) > 0 THEN EXECUTE replace(def, u.novy, u.stary); END IF;
  END LOOP;
  FOREACH t IN ARRAY ARRAY['punches', 'corrections', 'punch_void_requests', 'absence_requests', 'month_closures'] LOOP
    IF to_regclass('public.' || t) IS NOT NULL THEN EXECUTE format('DROP TRIGGER IF EXISTS b_no_attendance_guard ON public.%I', t); END IF;
  END LOOP;
END
$spat$;
DROP FUNCTION IF EXISTS public.employee_no_attendance_set(uuid, boolean, date), public.no_attendance_list(), public.no_attendance_guard(), public.no_attendance(uuid, timestamptz), public.no_attendance_days(uuid, date, date);
ALTER TABLE public.profiles DROP CONSTRAINT IF EXISTS profiles_no_attendance_months;
ALTER TABLE public.profiles DROP COLUMN IF EXISTS no_attendance_from, DROP COLUMN IF EXISTS no_attendance_to;
NOTIFY pgrst, 'reload schema';
