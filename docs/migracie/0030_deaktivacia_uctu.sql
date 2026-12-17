-- 0030: deaktivácia účtu zamestnanca (príznak aktívny / neaktívny, vratný).
--
-- Správca môže zamestnanca DEAKTIVOVAŤ (napr. odišiel z firmy) a kedykoľvek znova AKTIVOVAŤ. Na rozdiel od zmazania (migrácia 0029) sa pri deaktivácii nič nemaže:
-- ostanú razenia, opravy, uzávierky, výkazy a export pre Access, karty, PIN-y aj nastavenia. Deaktivácia len zastaví NOVÉ razenia a prihlásenie.
--
-- Čo sa mení:
--   * profiles.deactivated_at (timestamptz, NULL = aktívny). Z neho sa berie príznak aj okamih deaktivácie; klient ho nečíta ani nezapisuje priamo
--     (stĺpcové práva z migrácie 0004 sa nemenia, nový stĺpec nemá pre klienta žiadne právo). Stĺpec sa v prenose organizácie prenáša sám (režim rows).
--   * public.employee_set_active(_user, _active)  – správca vlastnej organizácie deaktivuje alebo aktivuje zamestnanca,
--   * public.employee_active_summary(_user)       – nič nemení: či sa dá, dôvody, počty, aktuálny stav,
--   * public.employee_inactive_list()             – zoznam neaktívnych (identifikátor a okamih) pre Správu,
--   * public.employee_active_check(_user, _active) – interná kontrola (bez práva pre klientov),
--   * spúšťač b_punches_active_guard na punches   – záchytná sieť: razenie s časom od okamihu deaktivácie sa nedá zapísať žiadnou cestou
--     (aplikácia, kiosk, import neskorých razení, schválená oprava); razenia s časom PRED deaktiváciou sa prijmú aj neskôr (offline fronta kiosku).
--   * šesť funkcií kiosku dostane po jednej doplnenej podmienke (CREATE OR REPLACE, práva ostávajú): kiosk_punch (odmietne „card_not_valid“),
--     kiosk_sync (neaktívny nie je v zozname kariet pre offline), kiosk_pin_login (rovnaká odpoveď „bad_login“ ako pri zlom PIN-e), kiosk_login_punch,
--     kiosk_offline_pin_punch (dôvod „not_allowed“, rovnaký čas odpovede) a kiosk_identify (neaktívny sa nedá identifikovať pre zoznam nepotvrdených a zabudnuté razenie).
--
-- Deaktivácia navyše: zakáže prihlasovací účet (auth.users.banned_until = o 100 rokov) a zruší jeho aktívne relácie (auth.sessions), takže sa nikto nepríde odhlásenia
-- dočkať až do vypršania tokenu. Aktivácia zruší zákaz len ak ho nastavila táto funkcia (banned_until vzdialenejšie ako 50 rokov); ručne nastavený kratší zákaz u aktívneho
-- zamestnanca sa aktiváciou nemení (deaktivácia ho však prepíše).
--
-- Zamietnutie (dôvody): deaktivácia nejde pre self (vlastný účet), admin_role (účet s rolou správcu: najprv sa rola odoberie, aby ostal aspoň jeden aktívny správca);
-- deaktivácia aj aktivácia nejde počas prebiehajúceho prenosu organizácie (transfer_active).
--
-- PRED SPUSTENÍM: záloha (docs/ZALOHA-DATABAZY.md); nesmie prebiehať export prenosu organizácie (migrácia to sama odmietne). Pred prenosom organizácie na iný server
-- treba migráciu 0030 spustiť na oboch serveroch (nový stĺpec profiles sa prenáša). Návrat: docs/migracie/0030_spat_zachranny.sql (vráti funkcie kiosku, zruší stĺpec
-- a zruší zákazy prihlásenia, ktoré nastavila táto migrácia; zoznam neaktívnych sa tým stratí).

DO $predpoklady$
BEGIN
  IF to_regprocedure('public.has_role(uuid,public.app_role)') IS NULL OR to_regprocedure('public.my_organization()') IS NULL
     OR to_regclass('org_transfer.transfers') IS NULL OR to_regclass('public.punches') IS NULL OR to_regprocedure('public.app_punch_allowed(uuid,timestamptz)') IS NULL
     OR to_regprocedure('public.kiosk_identify(public.kiosks,text,uuid)') IS NULL OR to_regprocedure('public.kiosk_offline_pin_punch(text,text,text,text,text,uuid,timestamptz)') IS NULL
     OR to_regprocedure('public.kiosk_sync(text)') IS NULL OR to_regprocedure('public.kiosk_pin_login(text,text,text)') IS NULL
     OR to_regprocedure('public.kiosk_login_punch(text,uuid,text,text,uuid)') IS NULL OR to_regprocedure('public.kiosk_punch(text,text,text,text,uuid,timestamptz)') IS NULL THEN
    RAISE EXCEPTION 'Migrácia 0030 potrebuje migrácie 0002, 0016 a 0024 až 0028 (chýba funkcia alebo schéma). Nič sa nezmenilo.';
  END IF;
  IF to_regclass('auth.sessions') IS NULL OR NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'auth' AND table_name = 'users' AND column_name = 'banned_until') THEN
    RAISE EXCEPTION 'Migrácia 0030 potrebuje auth.users.banned_until a auth.sessions (prihlasovacia služba). Nič sa nezmenilo.';
  END IF;
  IF EXISTS (SELECT 1 FROM org_transfer.transfers t WHERE t.state IN ('ready', 'exported')) THEN
    RAISE EXCEPTION 'Prebieha prenos organizácie (export). Dokončite alebo zrušte ho a migráciu 0030 spustite znova. Nič sa nezmenilo.';
  END IF;
END
$predpoklady$;

-- 1. príznak
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS deactivated_at timestamptz;
COMMENT ON COLUMN public.profiles.deactivated_at IS 'NULL = aktívny zamestnanec; inak okamih deaktivácie (migrácia 0030). Mení ho len employee_set_active.';

-- 2. záchytná sieť: po deaktivácii sa nezapíše razenie s časom od okamihu deaktivácie
CREATE OR REPLACE FUNCTION public.punches_active_guard() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM public.profiles p WHERE p.id = NEW.user_id AND p.deactivated_at IS NOT NULL AND p.deactivated_at <= NEW.client_time) THEN
    RAISE EXCEPTION 'Účet zamestnanca je neaktívny. Razenie sa nedá zapísať.';
  END IF;
  RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION public.punches_active_guard() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS b_punches_active_guard ON public.punches;
CREATE TRIGGER b_punches_active_guard BEFORE INSERT ON public.punches FOR EACH ROW EXECUTE FUNCTION public.punches_active_guard();

-- 3. kontrola, zhrnutie, zmena a zoznam
-- Dôvody zamietnutia (text[]): self, admin_role (len pri deaktivácii), transfer_active (pri oboch).
CREATE OR REPLACE FUNCTION public.employee_active_check(_user uuid, _target boolean) RETURNS text[]
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE org uuid := public.my_organization(); reasons text[] := ARRAY[]::text[];
BEGIN
  IF NOT _target THEN
    IF _user = auth.uid() THEN reasons := array_append(reasons, 'self'); END IF;
    IF public.has_role(_user, 'admin') THEN reasons := array_append(reasons, 'admin_role'); END IF;
  END IF;
  IF EXISTS (SELECT 1 FROM org_transfer.transfers t WHERE t.organization_id = org AND t.state IN ('ready', 'exported')) THEN
    reasons := array_append(reasons, 'transfer_active');
  END IF;
  RETURN reasons;
END $$;

-- Pre správcu: aktuálny stav, či sa dá zmeniť, dôvody a počty (informačne). Nič nemení.
CREATE OR REPLACE FUNCTION public.employee_active_summary(_user uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE org uuid := public.my_organization(); p public.profiles; reasons text[];
BEGIN
  IF auth.uid() IS NULL OR org IS NULL THEN RAISE EXCEPTION 'Prihlásenie je potrebné'; END IF;
  IF NOT public.has_role(auth.uid(), 'admin') THEN RAISE EXCEPTION 'Nemáte oprávnenie'; END IF;
  SELECT * INTO p FROM public.profiles WHERE id = _user AND organization_id = org;
  IF p.id IS NULL THEN RAISE EXCEPTION 'Zamestnanec neexistuje'; END IF;
  reasons := public.employee_active_check(_user, p.deactivated_at IS NOT NULL);
  RETURN jsonb_build_object(
    'active', p.deactivated_at IS NULL,
    'allowed', cardinality(reasons) = 0,
    'reasons', to_jsonb(reasons),
    'counts', jsonb_build_object(
      'team', (SELECT count(*) FROM public.profiles x WHERE x.manager_id = _user),
      'pending_corrections', (SELECT count(*) FROM public.corrections c WHERE c.user_id = _user AND c.status = 'pending'),
      'cards', (SELECT count(*) FROM public.employee_cards c WHERE c.user_id = _user AND c.status = 'active')));
END $$;

-- Deaktivuje (_active = false) alebo aktivuje (_active = true). Opakované volanie nič nemení a nezapisuje do auditu. Všetko v jednej transakcii.
CREATE OR REPLACE FUNCTION public.employee_set_active(_user uuid, _active boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE org uuid := public.my_organization(); p public.profiles; reasons text[]; changed boolean;
BEGIN
  IF auth.uid() IS NULL OR org IS NULL THEN RAISE EXCEPTION 'Prihlásenie je potrebné'; END IF;
  IF NOT public.has_role(auth.uid(), 'admin') THEN RAISE EXCEPTION 'Nemáte oprávnenie'; END IF;
  IF _active IS NULL THEN RAISE EXCEPTION 'Neplatná požiadavka'; END IF;
  -- Funkcia patrí vlastníkovi migrácie: ak by ten nesmel meniť prihlasovacie účty, zlyhá hneď a nič sa nezmení.
  IF NOT has_table_privilege('auth.users', 'UPDATE') OR NOT has_table_privilege('auth.sessions', 'DELETE') THEN
    RAISE EXCEPTION 'Databáza nedovoľuje meniť prihlasovacie účty (auth.users, auth.sessions). Zmena sa nedá urobiť.';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtext(org::text));
  SELECT * INTO p FROM public.profiles WHERE id = _user AND organization_id = org FOR UPDATE;
  IF p.id IS NULL THEN RAISE EXCEPTION 'Zamestnanec neexistuje'; END IF;
  reasons := public.employee_active_check(_user, _active);
  IF cardinality(reasons) > 0 THEN
    RAISE EXCEPTION 'Zmena sa nedá urobiť (dôvody: %)', array_to_string(reasons, ', ');
  END IF;
  IF _active THEN
    UPDATE public.profiles SET deactivated_at = NULL WHERE id = _user AND deactivated_at IS NOT NULL;
    changed := FOUND;
    UPDATE auth.users SET banned_until = NULL WHERE id = _user AND banned_until > now() + interval '50 years';
  ELSE
    UPDATE public.profiles SET deactivated_at = now() WHERE id = _user AND deactivated_at IS NULL;
    changed := FOUND;
    UPDATE auth.users SET banned_until = now() + interval '876000 hours' WHERE id = _user;
    DELETE FROM auth.sessions WHERE user_id = _user;
  END IF;
  IF changed THEN
    INSERT INTO public.audit_log (actor, action, target, details)
    VALUES (auth.uid(), CASE WHEN _active THEN 'employee.reactivated' ELSE 'employee.deactivated' END, _user::text, '{}'::jsonb);
  END IF;
  RETURN jsonb_build_object('active', _active, 'changed', changed);
END $$;

-- Zoznam neaktívnych zamestnancov organizácie správcu: identifikátor a okamih deaktivácie.
CREATE OR REPLACE FUNCTION public.employee_inactive_list() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE org uuid := public.my_organization();
BEGIN
  IF auth.uid() IS NULL OR org IS NULL THEN RAISE EXCEPTION 'Prihlásenie je potrebné'; END IF;
  IF NOT public.has_role(auth.uid(), 'admin') THEN RAISE EXCEPTION 'Nemáte oprávnenie'; END IF;
  RETURN COALESCE((SELECT jsonb_agg(jsonb_build_object('id', p.id, 'since', to_char(p.deactivated_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')) ORDER BY p.deactivated_at, p.id)
                     FROM public.profiles p WHERE p.organization_id = org AND p.deactivated_at IS NOT NULL), '[]'::jsonb);
END $$;

REVOKE ALL ON FUNCTION public.employee_active_check(uuid, boolean) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.employee_active_summary(uuid), public.employee_set_active(uuid, boolean), public.employee_inactive_list() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.employee_active_summary(uuid), public.employee_set_active(uuid, boolean), public.employee_inactive_list() TO authenticated;

-- 4. funkcie kiosku: jediná doplnená podmienka v každej (CREATE OR REPLACE zachová práva). Pôvodné znenia sú v návratovom skripte.

-- kiosk_punch: razenie kartou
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
  ELSIF EXISTS (SELECT 1 FROM public.profiles q WHERE q.id = uid AND q.deactivated_at IS NOT NULL AND q.deactivated_at <= _client_time) THEN
    rejected := 'card_not_valid';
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

-- kiosk_sync: zoznam kariet pre kiosk (offline)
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
                        WHERE c.organization_id = k.organization_id AND c.status = 'active' AND p.deactivated_at IS NULL), '[]'::jsonb),
    'pin_login', COALESCE((SELECT o.pin_login FROM public.kiosk_org_options o WHERE o.organization_id = k.organization_id), false));
END $$;

-- kiosk_pin_login: prihlásenie PIN-om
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
  IF NOT has_pin OR p_fail >= 15 OR (p_locked IS NOT NULL AND p_locked > now()) OR public.app_punch_allowed(uid, now())
     OR EXISTS (SELECT 1 FROM public.profiles q WHERE q.id = uid AND q.deactivated_at IS NOT NULL) THEN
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

-- kiosk_login_punch: razenie po prihlásení PIN-om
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
  IF EXISTS (SELECT 1 FROM public.profiles q WHERE q.id = lg.user_id AND q.deactivated_at IS NOT NULL) THEN RETURN jsonb_build_object('result', 'not_valid'); END IF;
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

-- kiosk_offline_pin_punch: PIN bez siete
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
  ELSIF public.app_punch_allowed(uid, _client_time)
     OR EXISTS (SELECT 1 FROM public.profiles q WHERE q.id = uid AND q.deactivated_at IS NOT NULL AND q.deactivated_at <= _client_time) THEN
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

-- kiosk_identify: identifikácia zamestnanca pre nepotvrdené a zabudnuté razenia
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
  IF uid IS NOT NULL AND EXISTS (SELECT 1 FROM public.profiles q WHERE q.id = uid AND q.deactivated_at IS NOT NULL) THEN RETURN NULL; END IF;
  RETURN uid;
END $$;

NOTIFY pgrst, 'reload schema';

-- Kontrola po spustení (výsledky majú byť true):
--   SELECT has_function_privilege('anon', 'public.employee_set_active(uuid, boolean)', 'EXECUTE') = false;
--   SELECT has_function_privilege('authenticated', 'public.employee_set_active(uuid, boolean)', 'EXECUTE');
--   SELECT has_function_privilege('authenticated', 'public.employee_active_check(uuid, boolean)', 'EXECUTE') = false;
--   SELECT count(*) = 0 FROM public.profiles WHERE deactivated_at IS NOT NULL;   -- hneď po migrácii nikto nie je neaktívny
--   SELECT position('deactivated_at' IN pg_get_functiondef('public.kiosk_punch(text, text, text, text, uuid, timestamptz)'::regprocedure)) > 0;
