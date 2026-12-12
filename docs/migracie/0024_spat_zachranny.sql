-- 0024 SPÄŤ: ZÁCHRANNÝ skript, ktorý vráti databázu do stavu pred migráciou 0024 (model kiosku).
-- Spúšťajte ho len ak migrácia 0024 niečo pokazila. PORADIE: najprv zastavte kiosky (stránka kiosku bez týchto funkcií hlási chybu a razenia,
-- ktoré má vo fronte, drží u seba), potom spustite tento skript.
--
-- Čo urobí:
--   1. vráti org_transfer.spec(), org_transfer.import_refs() a org_transfer.drift_cols() do podoby z migrácií 0022 a 0021 a v org_import_check
--      odoberie druh odkazu „kiosk“,
--   2. vráti spúšťač punches_chain do podoby z migrácie 0003 (vzorec hash reťaze sa nezmenil, razenia a ich hashe ostávajú),
--   3. zruší stĺpec punches.kiosk_id a index; razenia z kioskov ostávajú, text v stĺpci device („kiosk: <názov>“) zostane a ukáže, odkiaľ prišli,
--   4. zruší funkcie kiosk_* a card_*, ich pomocné funkcie a tabuľky kiosks, organization_card_keys, employee_cards, card_claims, kiosk_pins.
-- ČO SA STRATÍ (nedá sa vrátiť inak než zo zálohy): zoznam kioskov, kľúč organizácie na odtlačky kariet, priradenia kariet, nepriradené karty
-- a kiosk PIN-y. Razenia, hash reťaz, uzávierky a audit_log (aj záznamy kiosk.* a card.*) ostávajú. Skript je opakovateľný.

-- 1. prenos organizácie
DO $patch$
DECLARE def text; old text := 'WHEN ''device'' THEN ''public.devices'' WHEN ''punch''';
  new text := 'WHEN ''device'' THEN ''public.devices'' WHEN ''kiosk'' THEN ''public.kiosks'' WHEN ''punch''';
BEGIN
  IF to_regprocedure('public.org_import_check(uuid)') IS NULL THEN RETURN; END IF;
  def := pg_get_functiondef('public.org_import_check(uuid)'::regprocedure);
  IF position(new IN def) > 0 THEN EXECUTE replace(def, new, old); END IF;
END
$patch$;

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
 (13, 'public.punches'                 , 'id'                 , 'user_id = ANY({M})'             , 'id'                              , 'rows', '{id}'             , '{}'),
 (14, 'public.corrections'             , NULL                 , 'user_id = ANY({M})'             , 'created_at, id'                  , 'rows', '{punch_id}'       , '{}'),
 (15, 'public.punch_void_requests'     , NULL                 , 'user_id = ANY({M})'             , 'created_at, id'                  , 'rows', '{punch_id}'       , '{}'),
 (16, 'public.month_closures'          , NULL                 , 'user_id = ANY({M})'             , 'user_id, year, month'            , 'rows', '{}'               , '{}'),
 (17, 'public.personnel_requests'      , NULL                 , 'user_id = ANY({M})'             , 'created_at, id'                  , 'rows', '{}'               , '{}'),
 (18, 'public.notification_preferences', NULL                 , 'user_id = ANY({M})'             , 'user_id'                         , 'rows', '{}'               , '{}'),
 (19, 'public.correction_auto_approvals', NULL                , 'user_id = ANY({M})'             , 'user_id'                         , 'rows', '{}'               , '{}'),
 (20, 'public.audit_log'               , NULL                 , 'actor = ANY({M})'               , 'id'                              , 'rows', '{id}'             , '{}'),
 (21, 'public.month_closure_snapshots' , NULL                 , 'organization_id = $1'           , 'user_id, year, month'            , 'rows', '{}'               , '{}')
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
 ('public.punches', 'client_uuid', 'own'), ('public.punches', 'user_id', 'owner'), ('public.punches', 'device_id', 'device'),
 ('public.punches', 'void_request_id', 'void'),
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
                                          OR (s.rel = 'public.organizations' AND a.attname = 'is_test'))))
  FROM org_transfer.spec() s WHERE s.rel <> 'public.audit_log'
$$;


-- 2. spúšťač punches_chain ako v migrácii 0003
CREATE OR REPLACE FUNCTION public.punches_chain()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE last_hash text; dev uuid;
BEGIN
  IF public.is_closed(NEW.user_id, NEW.client_time) THEN RAISE EXCEPTION 'Mesiac je uzavretý'; END IF;
  NEW.device_id := NULL;
  IF NEW.source <> 'terminal' THEN
    NEW.device_verification := 'confirmed';
  ELSE
    IF NEW.device_token IS NOT NULL AND NEW.device_token ~ '^[0-9a-f]{64}$' THEN
      SELECT id INTO dev FROM public.devices WHERE user_id = NEW.user_id AND status IN ('active','backup')
        AND device_token_hash = encode(sha256(convert_to(NEW.device_token,'UTF8')),'hex');
    END IF;
    IF dev IS NOT NULL THEN
      NEW.device_id := dev; NEW.device_verification := 'verified';
      UPDATE public.devices SET last_seen_at = now() WHERE id = dev;
    ELSE
      NEW.device_verification := 'unverified';
    END IF;
  END IF;
  NEW.device_token := NULL;
  NEW.server_time := now();
  NEW.drift_minutes := round(extract(epoch FROM (NEW.server_time - NEW.client_time)) / 60);
  PERFORM pg_advisory_xact_lock(hashtext(NEW.user_id::text));
  SELECT record_hash INTO last_hash FROM public.punches WHERE user_id = NEW.user_id ORDER BY id DESC LIMIT 1;
  NEW.prev_hash := COALESCE(last_hash, 'GENESIS');
  NEW.record_hash := encode(sha256(convert_to(
    NEW.prev_hash || '|' || NEW.user_id || '|' || NEW.code || '|' || NEW.direction || '|' ||
    to_char(NEW.client_time AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS') || '|' ||
    to_char(NEW.server_time AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS') || '|' || NEW.client_uuid ||
    CASE WHEN NEW.device_id IS NULL THEN '' ELSE '|' || NEW.device_id END, 'UTF8')), 'hex');
  RETURN NEW;
END $$;

-- 3. stĺpec kiosk_id
DROP INDEX IF EXISTS public.punches_kiosk_idx;
ALTER TABLE public.punches DROP COLUMN IF EXISTS kiosk_id;

-- 4. funkcie a tabuľky kiosku
DROP FUNCTION IF EXISTS public.kiosk_register(text, text);
DROP FUNCTION IF EXISTS public.kiosk_sync(text);
DROP FUNCTION IF EXISTS public.kiosk_tap(text, text);
DROP FUNCTION IF EXISTS public.kiosk_punch(text, text, text, text, uuid, timestamptz);
DROP FUNCTION IF EXISTS public.kiosk_pin_set(text, text, text);
DROP FUNCTION IF EXISTS public.kiosk_approve(text, text);
DROP FUNCTION IF EXISTS public.kiosk_revoke(uuid, text);
DROP FUNCTION IF EXISTS public.card_assign(text, uuid);
DROP FUNCTION IF EXISTS public.card_revoke(uuid);
DROP FUNCTION IF EXISTS public.kiosk_pin_reset(uuid);
DROP FUNCTION IF EXISTS public.kiosk_touch(uuid);
DROP FUNCTION IF EXISTS public.kiosk_by_key(text);
DROP FUNCTION IF EXISTS public.kiosk_admin_org();
DROP TABLE IF EXISTS public.card_claims;
DROP TABLE IF EXISTS public.kiosk_pins;
DROP TABLE IF EXISTS public.employee_cards;
DROP TABLE IF EXISTS public.organization_card_keys;
DROP TABLE IF EXISTS public.kiosks;

NOTIFY pgrst, 'reload schema';

-- Kontrola po spustení (každý riadok má vrátiť true):
--   SELECT to_regclass('public.kiosks') IS NULL AND to_regprocedure('public.kiosk_punch(text, text, text, text, uuid, timestamptz)') IS NULL;
--   SELECT NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'punches' AND column_name = 'kiosk_id');
--   SELECT cardinality(org_transfer.uncovered_tables()) = 0 AND cardinality(org_transfer.import_unclassified()) = 0;
