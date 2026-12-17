-- 0028 SPÄŤ: ZÁCHRANNÝ skript, ktorý vráti databázu do stavu pred migráciou 0028 (PIN na kiosku bez siete, nepotvrdené razenia a zabudnuté razenie z kiosku).
-- Spúšťajte ho len ak migrácia 0028 niečo pokazila. PORADIE: najprv zastavte kiosky alebo vypnite „prihlásenie PIN-om“ (nový klient kiosku volá funkcie, ktoré tu
-- zaniknú; razenie kartou a PIN online fungujú aj po návrate), potom spustite tento skript.
--
-- Čo urobí:
--   1. vráti org_transfer.spec() a import_refs() do podoby z migrácie 0027,
--   2. zruší funkcie kiosk_offline_pin_punch, kiosk_unverified_list, kiosk_unverified_act, kiosk_forgot_request, kiosk_identify a kiosk_correction_insert,
--   3. zruší tabuľku kiosk_offline_rejects.
-- ČO SA STRATÍ (nedá sa vrátiť inak než zo zálohy): zoznam nepotvrdených razení z offline PIN-u (kto, kedy, smer; bez PIN-u). Zamestnanci, ktorí si ich ešte
-- nestihli vyžiadať ako doplnenie, ich už na kiosku neuvidia.
-- ČO OSTÁVA: všetky razenia (aj s príponou „ · PIN offline“ v stĺpci device), žiadosti o opravu vrátane zabudnutých razení zadaných na kiosku (corrections),
-- PIN-y zamestnancov (vrátane počítadiel chýb), kiosk_logins, hash reťaz a audit_log (záznamy kiosk.offline_pin_*, kiosk.forgot_requested, kiosk.reject_dismissed).
-- Skript je opakovateľný. Predpoklad: migrácia 0027.
DO $predpoklady$
BEGIN
  IF to_regclass('public.kiosk_logins') IS NULL OR to_regprocedure('org_transfer.spec()') IS NULL OR to_regprocedure('org_transfer.import_refs()') IS NULL THEN
    RAISE EXCEPTION '0028 SPÄŤ: chýba migrácia 0027 alebo prenos organizácie. Nič sa nezmenilo.';
  END IF;
END
$predpoklady$;

-- 1. prenos organizácie späť do podoby z 0027 (zoznam bez kiosk_offline_rejects), pred zrušením tabuľky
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
 (26, 'public.month_closure_snapshots' , NULL                 , 'organization_id = $1'           , 'user_id, year, month'            , 'rows', '{}'               , '{}'),
 (27, 'public.kiosk_org_options'       , NULL                 , 'organization_id = $1'           , 'organization_id'                 , 'rows', '{}'               , '{}'),
 (28, 'public.employee_punch_options'  , NULL                 , 'organization_id = $1'           , 'user_id'                         , 'rows', '{}'               , '{}'),
 (29, 'public.kiosk_pin_invites'       , NULL                 , 'organization_id = $1'           , 'user_id'                         , 'rows', '{}'               , '{}'),
 (30, 'public.kiosk_logins'            , NULL                 , 'organization_id = $1'           , 'created_at, id'                  , 'rows', '{}'               , '{}')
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
 ('public.month_closure_snapshots', 'year', 'own'), ('public.month_closure_snapshots', 'month', 'own'),
 ('public.kiosk_org_options', 'organization_id', 'org'), ('public.kiosk_org_options', 'changed_by', 'user_loose'),
 ('public.employee_punch_options', 'user_id', 'owner'), ('public.employee_punch_options', 'organization_id', 'org'), ('public.employee_punch_options', 'changed_by', 'user_loose'),
 ('public.kiosk_pin_invites', 'user_id', 'owner'), ('public.kiosk_pin_invites', 'organization_id', 'org'), ('public.kiosk_pin_invites', 'created_by', 'user_loose'),
 ('public.kiosk_logins', 'id', 'own'), ('public.kiosk_logins', 'organization_id', 'org'), ('public.kiosk_logins', 'kiosk_id', 'kiosk'), ('public.kiosk_logins', 'user_id', 'owner')
) v(rel, col, kind)
$$;

-- 2. funkcie
DROP FUNCTION IF EXISTS public.kiosk_forgot_request(text, text, uuid, text, text, timestamptz);
DROP FUNCTION IF EXISTS public.kiosk_unverified_act(text, text, uuid, uuid, text);
DROP FUNCTION IF EXISTS public.kiosk_unverified_list(text, text, uuid);
DROP FUNCTION IF EXISTS public.kiosk_offline_pin_punch(text, text, text, text, text, uuid, timestamptz);
DROP FUNCTION IF EXISTS public.kiosk_correction_insert(uuid, text, text, timestamptz, text);
DROP FUNCTION IF EXISTS public.kiosk_identify(public.kiosks, text, uuid);

-- 3. tabuľka
DROP TABLE IF EXISTS public.kiosk_offline_rejects;

NOTIFY pgrst, 'reload schema';

-- Kontrola po návrate (každý riadok má vrátiť true):
--   SELECT to_regclass('public.kiosk_offline_rejects') IS NULL AND to_regprocedure('public.kiosk_forgot_request(text, text, uuid, text, text, timestamptz)') IS NULL;
--   SELECT cardinality(org_transfer.uncovered_tables()) = 0 AND cardinality(org_transfer.import_unclassified()) = 0;
