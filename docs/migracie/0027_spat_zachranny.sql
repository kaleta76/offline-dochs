-- 0027 SPÄŤ: ZÁCHRANNÝ skript, ktorý vráti databázu do stavu pred migráciou 0027 (kiosk PIN a prepínač „razenie z aplikácie“).
-- Spúšťajte ho len ak migrácia 0027 niečo pokazila. PORADIE: najprv zastavte kiosky (nový klient volá funkcie, ktoré tu zaniknú; razenie kartou
-- funguje aj po návrate, tlačidlo „Zabudnutá karta“ zmizne, lebo kiosk_sync prestane vracať `pin_login`), potom spustite tento skript.
--
-- Čo urobí:
--   1. vráti funkcie kiosk_sync, kiosk_tap, kiosk_pin_set, kiosk_pin_reset do podoby z migrácie 0024 a kiosk_admin_overview do podoby z 0026
--      (kiosk_tap zasa počíta ako posledné razenie dňa aj zneplatnené; kiosk_pin_set pripustí 4 až 8 číslic bez kontroly jednoduchosti),
--   2. vráti org_transfer.spec(), import_refs() a drift_cols() do podoby z 0024 a v org_export_begin vráti dva riadky z opravy kontroly zmien,
--   3. zruší nové funkcie (kiosk_pin_login, kiosk_login_punch, kiosk_pin_enroll, kiosk_pin_invite, app_punch_*, kiosk_org_options_set, my_app_punch a interné),
--   4. zruší nové tabuľky kiosk_org_options, employee_punch_options, kiosk_pin_invites, kiosk_logins a nové stĺpce kiosk_pins.fail_n, locked_until,
--      kiosks.pin_fail_n, pin_fail_since.
-- ČO SA STRATÍ (nedá sa vrátiť inak než zo zálohy): voľby „razenie z aplikácie“ po zamestnancoch a predvolená hodnota organizácie (po návrate platí
-- razenie z aplikácie všetkým), voľba „prihlásenie PIN-om“, otvorené kódy na PIN, vstupenky po prihlásení a počítadlá chýb a zámky PIN-ov.
-- ČO OSTÁVA: PIN-y zamestnancov (kiosk_pins), razenia (aj tie s príponou „ · PIN“ v stĺpci device), hash reťaz, karty, kiosky a audit_log.
-- Skript je opakovateľný. Predpoklad: migrácia 0024 (tabuľky a funkcie kiosku) a 0026.
DO $predpoklady$
BEGIN
  IF to_regclass('public.kiosks') IS NULL OR to_regclass('public.kiosk_pins') IS NULL OR to_regprocedure('public.kiosk_admin_overview()') IS NULL
     OR to_regprocedure('public.kiosk_tap(text, text)') IS NULL OR to_regprocedure('org_transfer.spec()') IS NULL
     OR to_regprocedure('public.org_export_begin(boolean)') IS NULL THEN
    RAISE EXCEPTION '0027 SPÄŤ: chýba model kiosku (0024) alebo prenos organizácie. Nič sa nezmenilo.';
  END IF;
END
$predpoklady$;

-- 1. funkcie kiosku späť do podoby z 0024 a 0026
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
                        WHERE c.organization_id = k.organization_id AND c.status = 'active'), '[]'::jsonb));
END $$;

CREATE OR REPLACE FUNCTION public.kiosk_tap(_key text, _fp text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE k public.kiosks; uid uuid; sap text; last_punch jsonb; cl public.card_claims; new_code text; tries int := 0; day_start timestamptz;
BEGIN
  k := public.kiosk_by_key(_key);
  IF _fp IS NULL OR _fp !~ '^[0-9a-f]{64}$' THEN RAISE EXCEPTION 'Neplatný odtlačok karty'; END IF;
  PERFORM public.kiosk_touch(k.id);
  SELECT c.user_id, p.sap_id INTO uid, sap FROM public.employee_cards c JOIN public.profiles p ON p.id = c.user_id
   WHERE c.organization_id = k.organization_id AND c.card_fp = _fp AND c.status = 'active';
  IF uid IS NOT NULL THEN
    day_start := date_trunc('day', now() AT TIME ZONE 'Europe/Bratislava') AT TIME ZONE 'Europe/Bratislava';
    SELECT jsonb_build_object('direction', x.direction, 'code', x.code,
             'client_time', to_char(x.client_time AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')) INTO last_punch
      FROM public.punches x WHERE x.user_id = uid AND x.client_time >= day_start ORDER BY x.client_time DESC, x.id DESC LIMIT 1;
    RETURN jsonb_build_object('known', true, 'sap_id', sap, 'last_punch', last_punch);
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('card_claims:' || k.organization_id::text, 0));
  DELETE FROM public.card_claims c WHERE c.organization_id = k.organization_id AND (c.created_at < now() - interval '1 day' OR (c.status = 'open' AND c.expires_at < now()));
  SELECT * INTO cl FROM public.card_claims c WHERE c.kiosk_id = k.id AND c.card_fp = _fp AND c.status = 'open' AND c.expires_at > now();
  IF cl.id IS NULL THEN
    IF (SELECT count(*) FROM public.card_claims c WHERE c.kiosk_id = k.id AND c.status = 'open') >= 10 THEN
      RAISE EXCEPTION 'Príliš veľa nepriradených kariet na kiosku. Skúste to o 15 minút.';
    END IF;
    LOOP
      new_code := public.new_pairing_code();
      EXIT WHEN NOT EXISTS (SELECT 1 FROM public.card_claims c WHERE c.organization_id = k.organization_id AND c.status = 'open' AND c.code = new_code);
      tries := tries + 1;
      IF tries > 20 THEN RAISE EXCEPTION 'Kód sa nepodarilo vytvoriť, skúste to znova.'; END IF;
    END LOOP;
    INSERT INTO public.card_claims (organization_id, kiosk_id, card_fp, code, expires_at)
    VALUES (k.organization_id, k.id, _fp, new_code, now() + interval '15 minutes') RETURNING * INTO cl;
  END IF;
  RETURN jsonb_build_object('known', false, 'claim_code', cl.code,
    'expires_at', to_char(cl.expires_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'));
END $$;

CREATE OR REPLACE FUNCTION public.kiosk_pin_set(_key text, _fp text, _pin text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE k public.kiosks; uid uuid; n int;
BEGIN
  k := public.kiosk_by_key(_key);
  IF _fp IS NULL OR _fp !~ '^[0-9a-f]{64}$' THEN RETURN jsonb_build_object('result', 'bad_request'); END IF;
  IF _pin IS NULL OR _pin !~ '^[0-9]{4,8}$' THEN RETURN jsonb_build_object('result', 'bad_pin'); END IF;
  SELECT c.user_id INTO uid FROM public.employee_cards c
   WHERE c.organization_id = k.organization_id AND c.card_fp = _fp AND c.status = 'active';
  IF uid IS NULL THEN RETURN jsonb_build_object('result', 'unknown_card'); END IF;
  INSERT INTO public.kiosk_pins (user_id, organization_id, pin_hash)
  VALUES (uid, k.organization_id, extensions.crypt(_pin, extensions.gen_salt('bf', 10))) ON CONFLICT (user_id) DO NOTHING;
  GET DIAGNOSTICS n = ROW_COUNT;
  IF n = 0 THEN RETURN jsonb_build_object('result', 'already_set'); END IF;
  INSERT INTO public.audit_log (actor, action, target, details) VALUES (uid, 'kiosk.pin_set', uid::text, jsonb_build_object('kiosk_id', k.id));
  RETURN jsonb_build_object('result', 'ok');
END $$;

CREATE OR REPLACE FUNCTION public.kiosk_pin_reset(_user uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE org uuid := public.kiosk_admin_org(); n int;
BEGIN
  DELETE FROM public.kiosk_pins x WHERE x.user_id = _user AND x.organization_id = org;
  GET DIAGNOSTICS n = ROW_COUNT;
  IF n = 0 THEN RAISE EXCEPTION 'Zamestnanec nemá nastavený kiosk PIN'; END IF;
  INSERT INTO public.audit_log (actor, action, target, details) VALUES (auth.uid(), 'kiosk.pin_reset', _user::text, '{}'::jsonb);
END $$;

CREATE OR REPLACE FUNCTION public.kiosk_admin_overview() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE org uuid := public.kiosk_admin_org();
BEGIN
  RETURN jsonb_build_object(
    'kiosks', COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
               'id', k.id, 'label', k.label, 'status', k.status, 'approved_at', k.approved_at,
               'last_seen_at', k.last_seen_at, 'revoked_at', k.revoked_at)
             ORDER BY k.approved_at DESC NULLS LAST, k.id)
        FROM (SELECT x.id, x.label, x.status, x.approved_at, x.last_seen_at, x.revoked_at
                FROM public.kiosks x
               WHERE x.organization_id = org AND x.status IN ('active', 'revoked')
               ORDER BY x.approved_at DESC NULLS LAST, x.id
               LIMIT 50) k), '[]'::jsonb),
    'cards', COALESCE((
      SELECT jsonb_agg(jsonb_build_object('id', c.id, 'user_id', c.user_id, 'assigned_at', c.assigned_at)
             ORDER BY c.assigned_at DESC, c.id)
        FROM (SELECT x.id, x.user_id, x.assigned_at
                FROM public.employee_cards x
               WHERE x.organization_id = org AND x.status = 'active'
               ORDER BY x.assigned_at DESC, x.id
               LIMIT 1000) c), '[]'::jsonb),
    'revoked_cards', COALESCE((
      SELECT jsonb_agg(jsonb_build_object('id', r.id, 'user_id', r.user_id, 'assigned_at', r.assigned_at, 'revoked_at', r.revoked_at)
             ORDER BY r.revoked_at DESC, r.id)
        FROM (SELECT x.id, x.user_id, x.assigned_at, x.revoked_at
                FROM public.employee_cards x
               WHERE x.organization_id = org AND x.status = 'revoked'
               ORDER BY x.revoked_at DESC, x.id
               LIMIT 100) r), '[]'::jsonb),
    'pin_users', COALESCE((
      SELECT jsonb_agg(p.user_id ORDER BY p.user_id)
        FROM (SELECT x.user_id FROM public.kiosk_pins x WHERE x.organization_id = org ORDER BY x.user_id LIMIT 1000) p), '[]'::jsonb));
END $$;

-- 2. prenos organizácie späť (spec, import_refs, drift_cols z 0024) a org_export_begin bez opravy kontroly zmien
CREATE OR REPLACE FUNCTION org_transfer.spec()
RETURNS TABLE(ord int, rel text, key_col text, filter text, order_by text, mode text, digest_exclude text[], null_cols text[])
LANGUAGE sql IMMUTABLE AS $$
SELECT * FROM (VALUES
 ( 1, 'public.organizations'           , 'id'                 , 'id = $1'                        , 'id'                              , 'rows', '{}'::text[]       , '{}'::text[]),
 ( 2, 'public.organization_settings'   , NULL::text           , 'organization_id = $1'           , 'key'                             , 'rows', '{}'               , '{}'),
 ( 3, 'public.organization_codes'      , NULL                 , 'organization_id = $1'           , 'code'                            , 'rows', '{}'               , '{}'),
 ( 4, 'public.organization_holidays'   , NULL                 , 'organization_id = $1'           , 'day'                             , 'rows', '{}'               , '{}'),
 ( 5, 'public.organization_invites'    , NULL                 , 'organization_id = $1'           , 'code'                            , 'rows', '{}'               , '{}'),
 ( 6, 'public.settings_versions'       , 'id'                 , 'organization_id = $1'           , 'ord'                             , 'rows', '{}'               , '{}'),
 ( 7, 'auth.users'                     , 'id'                 , 'id = ANY({M})'                  , 'id'                              , 'ids' , '{}'               , '{}'),
 ( 8, 'auth.identities'                , 'id'                 , 'user_id = ANY({M})'             , 'id'                              , 'ids' , '{}'               , '{}'),
 ( 9, 'public.profiles'                , 'id'                 , 'organization_id = $1'           , 'id'                              , 'rows', '{}'               , '{manager_id}'),
 (10, 'public.employee_month_plan'     , NULL                 , 'organization_id = $1'           , 'version_id, personnel_number, month', 'rows', '{}'            , '{}'),
 (11, 'public.user_roles'              , NULL                 , 'user_id = ANY({M})'             , 'user_id, role::text'             , 'rows', '{}'               , '{}'),
 (12, 'public.devices'                 , 'id'                 , 'organization_id = $1'           , 'created_at, id'                  , 'rows', '{}'               , '{replaces_device_id}'),
 (13, 'public.kiosks'               , 'id'                 , 'organization_id = $1'           , 'created_at, id'                    , 'rows', '{}'             , '{}'),
 (14, 'public.organization_card_keys', NULL                 , 'organization_id = $1'           , 'organization_id'                   , 'rows', '{}'             , '{}'),
 (15, 'public.employee_cards'       , NULL                 , 'organization_id = $1'           , 'assigned_at, id'                   , 'rows', '{}'             , '{}'),
 (16, 'public.kiosk_pins'           , NULL                 , 'organization_id = $1'           , 'user_id'                           , 'rows', '{}'             , '{}'),
 (17, 'public.card_claims'          , NULL                 , 'organization_id = $1'           , 'created_at, id'                    , 'rows', '{}'             , '{}'),
 (18, 'public.punches'                 , 'id'                 , 'user_id = ANY({M})'             , 'id'                              , 'rows', '{id}'             , '{}'),
 (19, 'public.corrections'             , NULL                 , 'user_id = ANY({M})'             , 'created_at, id'                  , 'rows', '{punch_id}'       , '{}'),
 (20, 'public.punch_void_requests'     , NULL                 , 'user_id = ANY({M})'             , 'created_at, id'                  , 'rows', '{punch_id}'       , '{}'),
 (21, 'public.month_closures'          , NULL                 , 'user_id = ANY({M})'             , 'user_id, year, month'            , 'rows', '{}'               , '{}'),
 (22, 'public.personnel_requests'      , NULL                 , 'user_id = ANY({M})'             , 'created_at, id'                  , 'rows', '{}'               , '{}'),
 (23, 'public.notification_preferences', NULL                 , 'user_id = ANY({M})'             , 'user_id'                         , 'rows', '{}'               , '{}'),
 (24, 'public.correction_auto_approvals', NULL                , 'user_id = ANY({M})'             , 'user_id'                         , 'rows', '{}'               , '{}'),
 (25, 'public.audit_log'               , NULL                 , 'actor = ANY({M})'               , 'id'                              , 'rows', '{id}'             , '{}'),
 (26, 'public.month_closure_snapshots' , NULL                 , 'organization_id = $1'           , 'user_id, year, month'            , 'rows', '{}'               , '{}')
) v(ord, rel, key_col, filter, order_by, mode, digest_exclude, null_cols) ORDER BY ord
$$;

CREATE OR REPLACE FUNCTION org_transfer.import_refs() RETURNS TABLE(rel text, col text, kind text) LANGUAGE sql IMMUTABLE AS $$
SELECT * FROM (VALUES
 ('public.organizations', 'id', 'own'), ('public.organizations', 'created_by', 'user_loose'),
 ('public.organization_settings', 'organization_id', 'org'),
 ('public.organization_codes', 'organization_id', 'org'),
 ('public.organization_holidays', 'organization_id', 'org'),
 ('public.organization_invites', 'organization_id', 'org'),
 ('public.settings_versions', 'id', 'own'), ('public.settings_versions', 'organization_id', 'org'), ('public.settings_versions', 'created_by', 'user_loose'),
 ('public.employee_month_plan', 'organization_id', 'org'), ('public.employee_month_plan', 'version_id', 'own'),
 ('auth.identities', 'user_id', 'owner'),
 ('public.profiles', 'id', 'own'), ('public.profiles', 'organization_id', 'org'), ('public.profiles', 'manager_id', 'user'),
 ('public.user_roles', 'id', 'own'), ('public.user_roles', 'user_id', 'owner'),
 ('public.devices', 'id', 'own'), ('public.devices', 'organization_id', 'org'), ('public.devices', 'user_id', 'owner'),
 ('public.devices', 'replaces_device_id', 'device'), ('public.devices', 'approved_by', 'user_loose'), ('public.devices', 'revoked_by', 'user_loose'),
 ('public.kiosks', 'id', 'own'), ('public.kiosks', 'organization_id', 'org'),
 ('public.kiosks', 'approved_by', 'user_loose'), ('public.kiosks', 'revoked_by', 'user_loose'),
 ('public.organization_card_keys', 'organization_id', 'org'),
 ('public.employee_cards', 'id', 'own'), ('public.employee_cards', 'organization_id', 'org'), ('public.employee_cards', 'user_id', 'owner'),
 ('public.employee_cards', 'assigned_by', 'user_loose'), ('public.employee_cards', 'revoked_by', 'user_loose'),
 ('public.kiosk_pins', 'user_id', 'owner'), ('public.kiosk_pins', 'organization_id', 'org'),
 ('public.card_claims', 'id', 'own'), ('public.card_claims', 'organization_id', 'org'), ('public.card_claims', 'kiosk_id', 'kiosk'),
 ('public.card_claims', 'assigned_to', 'user'),
 ('public.punches', 'client_uuid', 'own'), ('public.punches', 'user_id', 'owner'), ('public.punches', 'device_id', 'device'),
 ('public.punches', 'void_request_id', 'void'), ('public.punches', 'kiosk_id', 'kiosk'),
 ('public.corrections', 'id', 'own'), ('public.corrections', 'user_id', 'owner'), ('public.corrections', 'decided_by', 'user_loose'),
 ('public.corrections', 'punch_id', 'punch'),
 ('public.punch_void_requests', 'id', 'own'), ('public.punch_void_requests', 'user_id', 'owner'), ('public.punch_void_requests', 'punch_id', 'punch'),
 ('public.punch_void_requests', 'requested_by', 'user_loose'), ('public.punch_void_requests', 'decided_by', 'user_loose'),
 ('public.month_closures', 'user_id', 'owner'), ('public.month_closures', 'closed_by', 'user_loose'),
 ('public.personnel_requests', 'id', 'own'), ('public.personnel_requests', 'user_id', 'owner'), ('public.personnel_requests', 'decided_by', 'user_loose'),
 ('public.notification_preferences', 'user_id', 'owner'),
 ('public.correction_auto_approvals', 'user_id', 'owner'), ('public.correction_auto_approvals', 'manager_id', 'owner'),
 ('public.audit_log', 'actor', 'owner'),
 ('public.month_closure_snapshots', 'organization_id', 'org'), ('public.month_closure_snapshots', 'user_id', 'owner'),
 ('public.month_closure_snapshots', 'settings_version_id', 'own'),
 ('public.month_closure_snapshots', 'year', 'own'), ('public.month_closure_snapshots', 'month', 'own')
) v(rel, col, kind)
$$;

CREATE OR REPLACE FUNCTION org_transfer.drift_cols() RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
  SELECT jsonb_object_agg(s.rel, (SELECT jsonb_agg(a.attname::text ORDER BY a.attnum)
                                  FROM pg_attribute a
                                  WHERE a.attrelid = s.rel::regclass AND a.attnum > 0 AND NOT a.attisdropped
                                    AND NOT ((s.rel = 'public.devices' AND a.attname IN ('last_seen_at', 'pairing_code', 'pairing_expires_at'))
                                          OR (s.rel = 'public.kiosks' AND a.attname = 'last_seen_at')
                                          OR (s.rel = 'public.organizations' AND a.attname = 'is_test'))))
  FROM org_transfer.spec() s WHERE s.rel <> 'public.audit_log'
$$;

DO $patch$
DECLARE def text;
  old1 text := 'dfp := (fp - ''public.audit_log'' - ''public.devices'' - ''public.organizations'')';
  new1 text := 'dfp := (fp - ''public.audit_log'' - ''public.devices'' - ''public.organizations'' - ''public.kiosks'' - ''public.kiosk_pins'' - ''public.kiosk_logins'')';
  old2 text := '''public.organizations'', org_transfer.fp_one(org, ''public.organizations'', dcols->''public.organizations''));';
  new2 text := '''public.organizations'', org_transfer.fp_one(org, ''public.organizations'', dcols->''public.organizations''),'
               || ' ''public.kiosks'', org_transfer.fp_one(org, ''public.kiosks'', dcols->''public.kiosks''),'
               || ' ''public.kiosk_pins'', org_transfer.fp_one(org, ''public.kiosk_pins'', dcols->''public.kiosk_pins''));';
BEGIN
  def := pg_get_functiondef('public.org_export_begin(boolean)'::regprocedure);
  IF position(new1 IN def) > 0 THEN def := replace(def, new1, old1); END IF;
  IF position(new2 IN def) > 0 THEN def := replace(def, new2, old2); END IF;
  EXECUTE def;
END
$patch$;

-- 3. nové funkcie zaniknú
DROP FUNCTION IF EXISTS public.kiosk_pin_login(text, text, text);
DROP FUNCTION IF EXISTS public.kiosk_login_punch(text, uuid, text, text, uuid);
DROP FUNCTION IF EXISTS public.kiosk_pin_enroll(text, text, text, text);
DROP FUNCTION IF EXISTS public.kiosk_pin_invite(uuid);
DROP FUNCTION IF EXISTS public.app_punch_set(uuid, boolean);
DROP FUNCTION IF EXISTS public.app_punch_set_many(uuid[], boolean);
DROP FUNCTION IF EXISTS public.app_punch_enable_all();
DROP FUNCTION IF EXISTS public.kiosk_org_options_set(boolean, boolean);
DROP FUNCTION IF EXISTS public.my_app_punch();
DROP FUNCTION IF EXISTS public.app_punch_apply(uuid, uuid[], boolean, uuid);
DROP FUNCTION IF EXISTS public.app_punch_allowed(uuid, timestamptz);
DROP FUNCTION IF EXISTS public.kiosk_pin_weak(text, text);
DROP FUNCTION IF EXISTS public.kiosk_pin_blocked(uuid);
DROP FUNCTION IF EXISTS public.kiosk_pin_failed(uuid);
DROP FUNCTION IF EXISTS public.kiosk_last_punch(uuid);

-- 4. nové tabuľky a stĺpce zaniknú
DROP TABLE IF EXISTS public.kiosk_logins;
DROP TABLE IF EXISTS public.kiosk_pin_invites;
DROP TABLE IF EXISTS public.employee_punch_options;
DROP TABLE IF EXISTS public.kiosk_org_options;
ALTER TABLE public.kiosk_pins DROP COLUMN IF EXISTS fail_n, DROP COLUMN IF EXISTS locked_until;
ALTER TABLE public.kiosks DROP COLUMN IF EXISTS pin_fail_n, DROP COLUMN IF EXISTS pin_fail_since;

NOTIFY pgrst, 'reload schema';
