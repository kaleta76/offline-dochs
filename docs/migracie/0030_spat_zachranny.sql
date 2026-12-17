-- 0030 SPÄŤ: ZÁCHRANNÝ skript, ktorý vráti databázu do stavu pred migráciou 0030 (deaktivácia účtu zamestnanca).
-- Spúšťajte ho len ak migrácia 0030 niečo pokazila. Skript je opakovateľný.
--
-- Čo urobí:
--   1. vráti pôvodné znenie šiestich funkcií kiosku (kiosk_punch, kiosk_sync, kiosk_pin_login, kiosk_login_punch, kiosk_offline_pin_punch, kiosk_identify),
--   2. zruší spúšťač b_punches_active_guard a funkcie employee_set_active, employee_active_summary, employee_inactive_list, employee_active_check, punches_active_guard,
--   3. zruší zákazy prihlásenia, ktoré nastavila migrácia 0030 (banned_until vzdialenejšie ako 50 rokov, len u účtov, ktoré boli neaktívne),
--   4. zruší stĺpec profiles.deactivated_at.
-- ČO SA STRATÍ: zoznam neaktívnych zamestnancov (všetci sa stanú aktívnymi a môžu sa znova prihlásiť a raziť). Zrušené relácie sa neobnovia.
-- ČO OSTÁVA: všetky razenia, opravy, uzávierky, karty, PIN-y, audit (vrátane záznamov employee.deactivated a employee.reactivated).
-- Predpoklad: migrácie 0024 až 0028. Pred spustením nesmie prebiehať export prenosu organizácie (stĺpec profiles sa zruší).
DO $predpoklady$
BEGIN
  IF to_regprocedure('public.kiosk_identify(public.kiosks,text,uuid)') IS NULL OR to_regprocedure('public.kiosk_offline_pin_punch(text,text,text,text,text,uuid,timestamptz)') IS NULL
     OR to_regclass('org_transfer.transfers') IS NULL THEN
    RAISE EXCEPTION '0030 SPÄŤ: chýbajú migrácie 0024 až 0028 alebo prenos organizácie. Nič sa nezmenilo.';
  END IF;
  IF EXISTS (SELECT 1 FROM org_transfer.transfers t WHERE t.state IN ('ready', 'exported')) THEN
    RAISE EXCEPTION '0030 SPÄŤ: prebieha prenos organizácie (export). Dokončite alebo zrušte ho a skript spustite znova. Nič sa nezmenilo.';
  END IF;
END
$predpoklady$;

-- 1. pôvodné znenia funkcií kiosku (práva sa pri CREATE OR REPLACE zachovávajú). Pôvodné sú ešte bez stĺpca deactivated_at, preto idú pred jeho zrušením.

CREATE OR REPLACE FUNCTION public.kiosk_punch(_key text, _fp text, _code text, _direction text, _client_uuid uuid, _client_time timestamptz) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE k public.kiosks; uid uuid; last_holder uuid; sap text; pid bigint; ex record; rejected text;
BEGIN
  k := public.kiosk_by_key(_key);
  IF _fp IS NULL OR _fp !~ '^[0-9a-f]{64}$' OR _code IS NULL OR _direction IS NULL OR _direction NOT IN ('IN', 'OUT')
     OR _client_uuid IS NULL OR _client_time IS NULL THEN
    RETURN jsonb_build_object('result', 'bad_request');
  END IF;
  SELECT x.id, x.kiosk_id INTO ex FROM public.punches x WHERE x.client_uuid = _client_uuid;
  IF ex.id IS NOT NULL THEN
    IF ex.kiosk_id = k.id THEN RETURN jsonb_build_object('result', 'duplicate', 'punch_id', ex.id); END IF;
    RETURN jsonb_build_object('result', 'bad_request');
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.absence_codes a WHERE a.code = _code) THEN RETURN jsonb_build_object('result', 'bad_code'); END IF;
  IF _client_time > now() + interval '10 minutes' OR _client_time < now() - interval '14 days' THEN RETURN jsonb_build_object('result', 'bad_time'); END IF;
  -- Karta platila v čase razenia: nebola zrušená skôr a bola priradená (s toleranciou 10 minút na rozdiel hodín kiosku a servera).
  SELECT c.user_id INTO uid FROM public.employee_cards c
   WHERE c.organization_id = k.organization_id AND c.card_fp = _fp
     AND (c.revoked_at IS NULL OR c.revoked_at > _client_time) AND c.assigned_at <= _client_time + interval '10 minutes'
   ORDER BY (c.assigned_at <= _client_time) DESC, c.assigned_at DESC LIMIT 1;
  IF uid IS NULL THEN
    SELECT c.user_id INTO last_holder FROM public.employee_cards c
     WHERE c.organization_id = k.organization_id AND c.card_fp = _fp ORDER BY c.assigned_at DESC LIMIT 1;
    IF last_holder IS NULL THEN RETURN jsonb_build_object('result', 'unknown_card'); END IF;
    rejected := 'card_not_valid'; uid := last_holder;
  ELSIF public.is_closed(uid, _client_time) THEN
    rejected := 'closed_month';
  END IF;
  IF rejected IS NOT NULL THEN
    IF NOT EXISTS (SELECT 1 FROM public.audit_log a WHERE a.action = 'kiosk.punch_rejected' AND a.details ->> 'client_uuid' = _client_uuid::text) THEN
      INSERT INTO public.audit_log (actor, action, target, details)
      VALUES (uid, 'kiosk.punch_rejected', k.id::text,
              jsonb_build_object('reason', rejected, 'client_uuid', _client_uuid, 'client_time', _client_time, 'code', _code, 'direction', _direction));
    END IF;
    RETURN jsonb_build_object('result', rejected);
  END IF;
  SELECT p.sap_id INTO sap FROM public.profiles p WHERE p.id = uid;
  PERFORM set_config('dochs.kiosk_id', k.id::text, true);
  INSERT INTO public.punches (client_uuid, user_id, code, direction, client_time, source, device)
  VALUES (_client_uuid, uid, _code, _direction, _client_time, 'terminal', left('kiosk: ' || k.label, 80))
  ON CONFLICT (client_uuid) DO NOTHING RETURNING id INTO pid;
  PERFORM set_config('dochs.kiosk_id', '', true);
  PERFORM public.kiosk_touch(k.id);
  IF pid IS NULL THEN RETURN jsonb_build_object('result', 'duplicate'); END IF;
  RETURN jsonb_build_object('result', 'ok', 'punch_id', pid, 'sap_id', sap);
END $$;

CREATE OR REPLACE FUNCTION public.kiosk_sync(_key text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE k public.kiosks;
BEGIN
  k := public.kiosk_by_key(_key);
  PERFORM public.kiosk_touch(k.id);
  RETURN jsonb_build_object(
    'server_time', to_char(now() AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
    'kiosk_id', k.id, 'label', k.label,
    'card_key', (SELECT c.card_key FROM public.organization_card_keys c WHERE c.organization_id = k.organization_id),
    'cards', COALESCE((SELECT jsonb_agg(jsonb_build_object('fp', c.card_fp, 'sap_id', p.sap_id) ORDER BY p.sap_id, c.card_fp)
                         FROM public.employee_cards c JOIN public.profiles p ON p.id = c.user_id
                        WHERE c.organization_id = k.organization_id AND c.status = 'active'), '[]'::jsonb),
    'pin_login', COALESCE((SELECT o.pin_login FROM public.kiosk_org_options o WHERE o.organization_id = k.organization_id), false));
END $$;

CREATE OR REPLACE FUNCTION public.kiosk_pin_login(_key text, _sap text, _pin text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE k public.kiosks; uid uuid; has_pin boolean := false; p_hash text; p_fail int; p_locked timestamptz; new_fail int; lid uuid; lexp timestamptz;
BEGIN
  k := public.kiosk_by_key(_key);
  IF _sap IS NULL OR _sap !~ '^[0-9]{7,8}$' OR _pin IS NULL OR _pin !~ '^[0-9]{6,8}$' THEN RETURN jsonb_build_object('result', 'bad_request'); END IF;
  IF NOT COALESCE((SELECT o.pin_login FROM public.kiosk_org_options o WHERE o.organization_id = k.organization_id), false) THEN
    RETURN jsonb_build_object('result', 'disabled');
  END IF;
  PERFORM public.kiosk_touch(k.id);
  IF public.kiosk_pin_blocked(k.id) THEN RETURN jsonb_build_object('result', 'bad_login'); END IF;
  SELECT p.id INTO uid FROM public.profiles p WHERE p.organization_id = k.organization_id AND p.sap_id = _sap;
  IF uid IS NOT NULL THEN
    SELECT x.pin_hash, x.fail_n, x.locked_until INTO p_hash, p_fail, p_locked FROM public.kiosk_pins x WHERE x.user_id = uid FOR UPDATE;
    has_pin := FOUND;
  END IF;
  IF NOT has_pin OR p_fail >= 15 OR (p_locked IS NOT NULL AND p_locked > now()) OR public.app_punch_allowed(uid, now()) THEN
    PERFORM extensions.crypt(_pin, extensions.gen_salt('bf', 10));
    PERFORM public.kiosk_pin_failed(k.id);
    RETURN jsonb_build_object('result', 'bad_login');
  END IF;
  IF extensions.crypt(_pin, p_hash) <> p_hash THEN
    new_fail := p_fail + 1;
    UPDATE public.kiosk_pins x
       SET fail_n = new_fail,
           locked_until = CASE WHEN new_fail >= 15 THEN x.locked_until WHEN new_fail % 5 = 0 THEN now() + interval '15 minutes' ELSE x.locked_until END
     WHERE x.user_id = uid;
    IF new_fail % 5 = 0 THEN
      INSERT INTO public.audit_log (actor, action, target, details)
      VALUES (uid, 'kiosk.pin_locked', uid::text, jsonb_build_object('kiosk_id', k.id, 'failures', new_fail, 'until_reset', new_fail >= 15));
    END IF;
    PERFORM public.kiosk_pin_failed(k.id);
    RETURN jsonb_build_object('result', 'bad_login');
  END IF;
  UPDATE public.kiosk_pins x SET fail_n = 0, locked_until = NULL WHERE x.user_id = uid AND (x.fail_n <> 0 OR x.locked_until IS NOT NULL);
  DELETE FROM public.kiosk_logins l WHERE l.created_at < now() - interval '1 day' OR (l.kiosk_id = k.id AND l.user_id = uid AND l.used_at IS NULL);
  lexp := now() + interval '90 seconds';
  INSERT INTO public.kiosk_logins (organization_id, kiosk_id, user_id, method, expires_at) VALUES (k.organization_id, k.id, uid, 'pin', lexp) RETURNING id INTO lid;
  RETURN jsonb_build_object('result', 'ok', 'login_id', lid, 'sap_id', _sap, 'last_punch', public.kiosk_last_punch(uid),
                            'expires_at', to_char(lexp AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'));
END $$;

CREATE OR REPLACE FUNCTION public.kiosk_login_punch(_key text, _login_id uuid, _code text, _direction text, _client_uuid uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE k public.kiosks; lg public.kiosk_logins; ex record; sap text; pid bigint;
BEGIN
  k := public.kiosk_by_key(_key);
  IF _login_id IS NULL OR _code IS NULL OR _direction IS NULL OR _direction NOT IN ('IN', 'OUT') OR _client_uuid IS NULL THEN
    RETURN jsonb_build_object('result', 'bad_request');
  END IF;
  SELECT * INTO lg FROM public.kiosk_logins l WHERE l.id = _login_id AND l.kiosk_id = k.id FOR UPDATE;
  SELECT x.id, x.kiosk_id, x.user_id INTO ex FROM public.punches x WHERE x.client_uuid = _client_uuid;
  IF ex.id IS NOT NULL THEN
    IF ex.kiosk_id = k.id AND lg.id IS NOT NULL AND ex.user_id = lg.user_id THEN RETURN jsonb_build_object('result', 'duplicate', 'punch_id', ex.id); END IF;
    RETURN jsonb_build_object('result', 'bad_request');
  END IF;
  IF lg.id IS NULL OR lg.used_at IS NOT NULL THEN RETURN jsonb_build_object('result', 'not_valid'); END IF;
  IF lg.expires_at < now() THEN RETURN jsonb_build_object('result', 'expired'); END IF;
  IF NOT EXISTS (SELECT 1 FROM public.absence_codes a WHERE a.code = _code) THEN RETURN jsonb_build_object('result', 'bad_code'); END IF;
  SELECT p.sap_id INTO sap FROM public.profiles p WHERE p.id = lg.user_id AND p.organization_id = k.organization_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('result', 'not_valid'); END IF;
  IF public.is_closed(lg.user_id, now()) THEN RETURN jsonb_build_object('result', 'closed_month'); END IF;
  PERFORM set_config('dochs.kiosk_id', k.id::text, true);
  INSERT INTO public.punches (client_uuid, user_id, code, direction, client_time, source, device)
  VALUES (_client_uuid, lg.user_id, _code, _direction, now(), 'terminal', left('kiosk: ' || k.label, 74) || ' · PIN')
  ON CONFLICT (client_uuid) DO NOTHING RETURNING id INTO pid;
  PERFORM set_config('dochs.kiosk_id', '', true);
  PERFORM public.kiosk_touch(k.id);
  IF pid IS NULL THEN RETURN jsonb_build_object('result', 'duplicate'); END IF;
  UPDATE public.kiosk_logins l SET used_at = now() WHERE l.id = lg.id;
  RETURN jsonb_build_object('result', 'ok', 'punch_id', pid, 'sap_id', sap);
END $$;

CREATE OR REPLACE FUNCTION public.kiosk_offline_pin_punch(_key text, _sap text, _pin text, _code text, _direction text, _client_uuid uuid, _client_time timestamptz) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE k public.kiosks; uid uuid; has_pin boolean := false; p_hash text; p_fail int; ex record; reason text; new_fail int; pid bigint;
BEGIN
  k := public.kiosk_by_key(_key);
  IF _sap IS NULL OR _sap !~ '^[0-9]{7,8}$' OR _pin IS NULL OR _pin !~ '^[0-9]{6,8}$' OR _code IS NULL OR _direction IS NULL OR _direction NOT IN ('IN', 'OUT')
     OR _client_uuid IS NULL OR _client_time IS NULL THEN
    RETURN jsonb_build_object('result', 'bad_request');
  END IF;
  IF NOT COALESCE((SELECT o.pin_login FROM public.kiosk_org_options o WHERE o.organization_id = k.organization_id), false) THEN
    RETURN jsonb_build_object('result', 'disabled');
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.absence_codes a WHERE a.code = _code) THEN RETURN jsonb_build_object('result', 'bad_code'); END IF;
  IF _client_time > now() + interval '10 minutes' OR _client_time < now() - interval '14 days' THEN RETURN jsonb_build_object('result', 'bad_time'); END IF;
  PERFORM public.kiosk_touch(k.id);
  -- Už spracovaná položka (razenie alebo odmietnutie s týmto client_uuid z tohto kiosku): rovnaká odpoveď, nič sa nepočíta znova.
  SELECT x.id, x.kiosk_id INTO ex FROM public.punches x WHERE x.client_uuid = _client_uuid;
  IF ex.id IS NOT NULL THEN
    IF ex.kiosk_id = k.id THEN RETURN jsonb_build_object('result', 'accepted'); END IF;
    RETURN jsonb_build_object('result', 'bad_request');
  END IF;
  IF EXISTS (SELECT 1 FROM public.kiosk_offline_rejects r WHERE r.client_uuid = _client_uuid AND r.kiosk_id = k.id) THEN RETURN jsonb_build_object('result', 'accepted'); END IF;
  IF EXISTS (SELECT 1 FROM public.audit_log a WHERE a.action = 'kiosk.offline_pin_unknown' AND a.details ->> 'client_uuid' = _client_uuid::text) THEN
    RETURN jsonb_build_object('result', 'accepted');
  END IF;
  IF (SELECT count(*) FROM public.kiosk_offline_rejects r WHERE r.kiosk_id = k.id AND r.reason = 'bad_pin' AND r.created_at > now() - interval '1 hour') >= 30 THEN
    RETURN jsonb_build_object('result', 'throttled');
  END IF;

  SELECT p.id INTO uid FROM public.profiles p WHERE p.organization_id = k.organization_id AND p.sap_id = _sap;
  IF uid IS NULL THEN
    PERFORM extensions.crypt(_pin, extensions.gen_salt('bf', 10));
    INSERT INTO public.audit_log (actor, action, target, details)
    VALUES (NULL, 'kiosk.offline_pin_unknown', k.id::text, jsonb_build_object('client_uuid', _client_uuid));
    RETURN jsonb_build_object('result', 'accepted');
  END IF;
  SELECT x.pin_hash, x.fail_n INTO p_hash, p_fail FROM public.kiosk_pins x WHERE x.user_id = uid FOR UPDATE;
  has_pin := FOUND;
  -- Vo všetkých vetvách prebehne presne jedno porovnanie bcrypt, aby čas nepovedal, ktorá vetva nastala.
  IF NOT has_pin THEN
    PERFORM extensions.crypt(_pin, extensions.gen_salt('bf', 10));
    reason := 'not_allowed';
  ELSIF public.app_punch_allowed(uid, _client_time) THEN
    PERFORM extensions.crypt(_pin, extensions.gen_salt('bf', 10));
    reason := 'not_allowed';
  ELSIF extensions.crypt(_pin, p_hash) <> p_hash THEN
    reason := 'bad_pin';
    IF p_fail < 15 THEN
      new_fail := p_fail + 1;
      UPDATE public.kiosk_pins x
         SET fail_n = new_fail,
             locked_until = CASE WHEN new_fail >= 15 THEN x.locked_until WHEN new_fail % 5 = 0 THEN now() + interval '15 minutes' ELSE x.locked_until END
       WHERE x.user_id = uid;
      IF new_fail % 5 = 0 THEN
        INSERT INTO public.audit_log (actor, action, target, details)
        VALUES (uid, 'kiosk.pin_locked', uid::text, jsonb_build_object('kiosk_id', k.id, 'failures', new_fail, 'until_reset', new_fail >= 15, 'offline', true));
      END IF;
    END IF;
  ELSIF public.is_closed(uid, _client_time) THEN
    reason := 'closed_month';
  END IF;

  IF reason IS NOT NULL THEN
    DELETE FROM public.kiosk_offline_rejects r WHERE r.created_at < now() - interval '60 days';
    INSERT INTO public.kiosk_offline_rejects (organization_id, kiosk_id, user_id, client_uuid, direction, code, client_time, reason)
    VALUES (k.organization_id, k.id, uid, _client_uuid, _direction, _code, _client_time, reason) ON CONFLICT (client_uuid) DO NOTHING;
    INSERT INTO public.audit_log (actor, action, target, details)
    VALUES (NULL, 'kiosk.offline_pin_rejected', k.id::text, jsonb_build_object('client_uuid', _client_uuid, 'reason', reason));
    RETURN jsonb_build_object('result', 'accepted');
  END IF;

  PERFORM set_config('dochs.kiosk_id', k.id::text, true);
  INSERT INTO public.punches (client_uuid, user_id, code, direction, client_time, source, device)
  VALUES (_client_uuid, uid, _code, _direction, _client_time, 'terminal', left('kiosk: ' || k.label, 66) || ' · PIN offline')
  ON CONFLICT (client_uuid) DO NOTHING RETURNING id INTO pid;
  PERFORM set_config('dochs.kiosk_id', '', true);
  RETURN jsonb_build_object('result', 'accepted');
END $$;

CREATE OR REPLACE FUNCTION public.kiosk_identify(_k public.kiosks, _fp text, _login_id uuid) RETURNS uuid
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE uid uuid;
BEGIN
  IF (_fp IS NULL) = (_login_id IS NULL) THEN RETURN NULL; END IF;
  IF _fp IS NOT NULL THEN
    IF _fp !~ '^[0-9a-f]{64}$' THEN RETURN NULL; END IF;
    SELECT c.user_id INTO uid FROM public.employee_cards c
     WHERE c.organization_id = _k.organization_id AND c.card_fp = _fp AND c.status = 'active';
  ELSE
    SELECT l.user_id INTO uid FROM public.kiosk_logins l
     WHERE l.id = _login_id AND l.kiosk_id = _k.id AND l.organization_id = _k.organization_id
       AND l.used_at IS NULL AND l.expires_at > now() - interval '4 minutes';
  END IF;
  RETURN uid;
END $$;

-- 2. spúšťač a funkcie
DROP TRIGGER IF EXISTS b_punches_active_guard ON public.punches;
DROP FUNCTION IF EXISTS public.punches_active_guard();
DROP FUNCTION IF EXISTS public.employee_set_active(uuid, boolean);
DROP FUNCTION IF EXISTS public.employee_active_summary(uuid);
DROP FUNCTION IF EXISTS public.employee_inactive_list();
DROP FUNCTION IF EXISTS public.employee_active_check(uuid, boolean);

-- 3. zákazy prihlásenia nastavené migráciou 0030 (len u neaktívnych; ak stĺpec už nie je, nič sa nerobí)
DO $zakazy$
BEGIN
  IF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'profiles' AND column_name = 'deactivated_at') THEN
    UPDATE auth.users u SET banned_until = NULL
     WHERE u.banned_until > now() + interval '50 years' AND EXISTS (SELECT 1 FROM public.profiles p WHERE p.id = u.id AND p.deactivated_at IS NOT NULL);
  END IF;
END
$zakazy$;

-- 4. stĺpec
ALTER TABLE public.profiles DROP COLUMN IF EXISTS deactivated_at;
