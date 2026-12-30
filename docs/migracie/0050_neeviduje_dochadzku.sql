-- 0050: účet, ktorý neeviduje dochádzku (napr. riaditeľ, ktorý len schvaľuje). Rozhodnuté 30. 12. 2026.
--
-- Čo sa mení:
--   * profiles.no_attendance_from a no_attendance_to: od ktorého mesiaca voľba platí a od ktorého už nie (vždy 1. deň mesiaca, NULL = bez konca). Prenos organizácie ich prenáša sám.
--     Opätovné zapnutie po prestávke staré obdobie prepíše (pamätá sa len posledné).
--   * employee_no_attendance_set(_user, _on, _month): správca voľbu zapne alebo vypne, len od aktuálneho alebo budúceho mesiaca a len so záznamom v audite. Nezapne sa, ak má zamestnanec
--     od toho mesiaca platné razenia, čakajúcu opravu alebo neprítomnosť.
--   * no_attendance_list(): obdobia, ktoré smie volajúci vidieť (vlastné a tie, čo vidí cez can_see). Obrazovky podľa nich vynechajú mesiac z prehľadu tímu, výkazov a uzávierky.
--   * spúšťač b_no_attendance_guard na punches, corrections, punch_void_requests, absence_requests a month_closures: nový záznam za taký mesiac sa odmietne. Staršie záznamy ostávajú.
--   * kiosk: razenie kartou aj PIN-om bez siete sa odmietne ako pri neplatnej karte, prihlásenie PIN-om a mobilom nejde, karta nie je v zozname pre razenie bez siete; kiosk_tap povie
--     `attendance: false`, aby kiosk ukázal len schvaľovanie (karta a PIN ostávajú platné).
--   * approval_basis: pri prísnom schvaľovaní smie zástupca vedúceho, ktorý dochádzku neeviduje, rozhodnúť aj vlastnú žiadosť (základ „self“). Na kiosku ani pri vypnutom prísnom
--     schvaľovaní sa nič nemení. my_approval_count také žiadosti započíta, approval_exceptions ich vypíše správcovi spolu so záložnými, po novom vrátane neprítomností.
--   * approval_setup_summary: účet, ktorý neeviduje dochádzku, sa nepočíta medzi zamestnancov bez vedúceho.
--
-- Vplyv: export razení, hash reťaz, contract/ a access/ bez zmeny. Kým voľbu nikto nezapne, správa sa všetko ako doteraz (okrem neprítomností vo výpise záložných rozhodnutí).
-- Predpoklady: 0032, 0038, 0039, 0043, 0044. Opakovateľná. PRED SPUSTENÍM: záloha. Najprv migrácia, potom aplikácia. Návrat: 0050_spat_zachranny.sql.
-- Prenos organizácie: pred prenosom treba 0050 na oboch serveroch. Spúšťa sa cez psql (-1), nikdy nie na Lovable Cloud bez súhlasu vlastníka.
DO $predpoklady$
BEGIN
  IF to_regprocedure('public.my_approval_count()') IS NULL OR to_regprocedure('public.kiosk_phone_eligible(uuid,uuid)') IS NULL OR to_regclass('public.absence_requests') IS NULL
     OR position('me.deactivated_at' IN pg_get_functiondef(to_regprocedure('public.approval_basis(uuid)'))) = 0 THEN
    RAISE EXCEPTION 'Migrácia 0050 potrebuje migrácie 0032, 0038, 0039, 0043 a 0044. Nič sa nezmenilo.';
  END IF;
  IF EXISTS (SELECT 1 FROM org_transfer.transfers t WHERE t.state IN ('ready', 'exported')) THEN
    RAISE EXCEPTION 'Prebieha prenos organizácie (export). Dokončite alebo zrušte ho a migráciu 0050 spustite znova. Nič sa nezmenilo.';
  END IF;
END
$predpoklady$;

ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS no_attendance_from date, ADD COLUMN IF NOT EXISTS no_attendance_to date;
COMMENT ON COLUMN public.profiles.no_attendance_from IS 'Migrácia 0050: 1. deň mesiaca, od ktorého účet neeviduje dochádzku; NULL = eviduje. Mení ho len employee_no_attendance_set.';
COMMENT ON COLUMN public.profiles.no_attendance_to IS 'Migrácia 0050: 1. deň mesiaca, od ktorého dochádzku znova eviduje; NULL = bez konca.';
DO $obmedzenie$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'profiles_no_attendance_months' AND conrelid = 'public.profiles'::regclass) THEN
    ALTER TABLE public.profiles ADD CONSTRAINT profiles_no_attendance_months CHECK (
      (no_attendance_from IS NULL OR extract(day FROM no_attendance_from) = 1)
      AND (no_attendance_to IS NULL OR (no_attendance_from IS NOT NULL AND no_attendance_to > no_attendance_from AND extract(day FROM no_attendance_to) = 1)));
  END IF;
END
$obmedzenie$;

-- Prekrýva sa obdobie dní _from až _to (vrátane) s obdobím bez dochádzky? Interná.
CREATE OR REPLACE FUNCTION public.no_attendance_days(_user uuid, _from date, _to date) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT EXISTS (SELECT 1 FROM public.profiles p WHERE p.id = _user AND p.no_attendance_from <= _to AND (p.no_attendance_to IS NULL OR p.no_attendance_to > _from))
$$;
CREATE OR REPLACE FUNCTION public.no_attendance(_user uuid, _at timestamptz) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT public.no_attendance_days(_user, (_at AT TIME ZONE 'Europe/Bratislava')::date, (_at AT TIME ZONE 'Europe/Bratislava')::date)
$$;

CREATE OR REPLACE FUNCTION public.no_attendance_guard() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE blocked boolean;
BEGIN
  CASE TG_TABLE_NAME
    WHEN 'punches' THEN blocked := public.no_attendance(NEW.user_id, NEW.client_time);
    WHEN 'corrections' THEN blocked := public.no_attendance(NEW.user_id, NEW.at_time);
    WHEN 'punch_void_requests' THEN blocked := public.no_attendance(NEW.user_id, (SELECT x.client_time FROM public.punches x WHERE x.id = NEW.punch_id));
    WHEN 'absence_requests' THEN blocked := public.no_attendance_days(NEW.user_id, NEW.date_from, NEW.date_to);
    ELSE blocked := public.no_attendance_days(NEW.user_id, make_date(NEW.year, NEW.month, 1), make_date(NEW.year, NEW.month, 1));
  END CASE;
  IF blocked THEN RAISE EXCEPTION 'Tento účet neeviduje dochádzku. Záznam sa nedá zapísať.'; END IF;
  RETURN NEW;
END $$;
DO $spustace$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['punches', 'corrections', 'punch_void_requests', 'absence_requests', 'month_closures'] LOOP
    EXECUTE format('DROP TRIGGER IF EXISTS b_no_attendance_guard ON public.%I', t);
    EXECUTE format('CREATE TRIGGER b_no_attendance_guard BEFORE INSERT ON public.%I FOR EACH ROW EXECUTE FUNCTION public.no_attendance_guard()', t);
  END LOOP;
END
$spustace$;

CREATE OR REPLACE FUNCTION public.employee_no_attendance_set(_user uuid, _on boolean, _month date) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE org uuid := public.my_organization(); p public.profiles; this_month date := date_trunc('month', now() AT TIME ZONE 'Europe/Bratislava')::date; f date; t date; start timestamptz;
BEGIN
  IF auth.uid() IS NULL OR org IS NULL THEN RAISE EXCEPTION 'Prihlásenie je potrebné'; END IF;
  IF NOT public.has_role(auth.uid(), 'admin') THEN RAISE EXCEPTION 'Nemáte oprávnenie'; END IF;
  IF _on IS NULL OR _month IS NULL OR _month <> date_trunc('month', _month)::date OR _month < this_month OR _month > (this_month + interval '12 months')::date THEN
    RAISE EXCEPTION 'Voľba sa dá zmeniť len od 1. dňa tohto alebo budúceho mesiaca';
  END IF;
  IF EXISTS (SELECT 1 FROM org_transfer.transfers x WHERE x.organization_id = org AND x.state IN ('ready', 'exported')) THEN
    RAISE EXCEPTION 'Prebieha prenos organizácie (export). Dokončite alebo zrušte ho a skúste znova.';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtext(org::text));
  SELECT * INTO p FROM public.profiles x WHERE x.id = _user AND x.organization_id = org FOR UPDATE;
  IF p.id IS NULL THEN RAISE EXCEPTION 'Zamestnanec neexistuje'; END IF;
  f := p.no_attendance_from; t := p.no_attendance_to;
  IF _on THEN
    IF f <= _month AND t IS NULL THEN RETURN jsonb_build_object('changed', false, 'from', f, 'to', t); END IF;
    start := _month::timestamp AT TIME ZONE 'Europe/Bratislava';
    IF EXISTS (SELECT 1 FROM public.punches x WHERE x.user_id = _user AND x.client_time >= start AND x.voided_at IS NULL)
       OR EXISTS (SELECT 1 FROM public.corrections c WHERE c.user_id = _user AND c.at_time >= start AND c.status = 'pending')
       OR EXISTS (SELECT 1 FROM public.absence_requests a WHERE a.user_id = _user AND a.date_to >= _month AND a.status IN ('pending', 'approved')) THEN
      RAISE EXCEPTION 'Zamestnanec má od tohto mesiaca razenia, čakajúcu opravu alebo neprítomnosť. Zvoľte neskorší mesiac.';
    END IF;
    -- nadväzuje na predošlé obdobie: len sa zruší jeho koniec
    IF f IS NULL OR f > _month OR t < _month THEN f := _month; END IF;
    t := NULL;
  ELSE
    IF f IS NULL OR t <= _month THEN RETURN jsonb_build_object('changed', false, 'from', f, 'to', t); END IF;
    IF f >= _month THEN f := NULL; t := NULL; ELSE t := _month; END IF;
  END IF;
  UPDATE public.profiles x SET no_attendance_from = f, no_attendance_to = t WHERE x.id = _user;
  INSERT INTO public.audit_log (actor, action, target, details)
  VALUES (auth.uid(), CASE WHEN _on THEN 'employee.no_attendance_on' ELSE 'employee.no_attendance_off' END, _user::text, jsonb_build_object('month', _month));
  RETURN jsonb_build_object('changed', true, 'from', f, 'to', t);
END $$;

CREATE OR REPLACE FUNCTION public.no_attendance_list() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT COALESCE(jsonb_agg(jsonb_build_object('id', p.id, 'from', p.no_attendance_from, 'to', p.no_attendance_to) ORDER BY p.id), '[]'::jsonb)
    FROM public.profiles p
   WHERE p.no_attendance_from IS NOT NULL AND auth.uid() IS NOT NULL AND p.organization_id = public.my_organization() AND (p.id = auth.uid() OR public.can_see(p.id))
$$;

REVOKE ALL ON FUNCTION public.no_attendance_days(uuid, date, date), public.no_attendance(uuid, timestamptz), public.no_attendance_guard() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.employee_no_attendance_set(uuid, boolean, date), public.no_attendance_list() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.no_attendance_days(uuid, date, date), public.no_attendance(uuid, timestamptz) TO service_role;
GRANT EXECUTE ON FUNCTION public.employee_no_attendance_set(uuid, boolean, date), public.no_attendance_list() TO authenticated, service_role;

-- Úpravy existujúcich funkcií: v každej sa nahradí presne jedno miesto; iná podoba migráciu zastaví.
DO $uprava$
DECLARE u record; def text; pocet int;
BEGIN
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
    def := pg_get_functiondef(u.fn::regprocedure);
    CONTINUE WHEN position(u.novy IN def) > 0;
    pocet := (length(def) - length(replace(def, u.stary, ''))) / length(u.stary);
    IF pocet <> 1 THEN
      RAISE EXCEPTION 'Migrácia 0050: % má inú podobu, než sa očakávalo (hľadaný text je % ×, nie raz). Nič sa nezmenilo. Pošlite výpis definície funkcie.', u.fn, pocet;
    END IF;
    EXECUTE replace(def, u.stary, u.novy);
  END LOOP;
END
$uprava$;

NOTIFY pgrst, 'reload schema';
-- Kontrola po spustení: docs/migracie/0050_kontrola_po.sql (všade t).
