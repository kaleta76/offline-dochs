-- Migrácia 0028: PIN na kiosku bez siete (dodatočné overenie na serveri), nepotvrdené razenia a zabudnuté razenie z kiosku.
-- Návrh: claude/kiosk-offline-pin-a-zabudnute-razenie-navrh-16-12-2026.md v projekte (rozhodnuté 16. a 17. 12. 2026). Nadväzuje na 0027 (kiosk PIN).
--
-- Čo táto migrácia robí:
--   1. Nová tabuľka public.kiosk_offline_rejects (RLS zapnuté, klient nemá žiadne právo): razenia z offline fronty kiosku, ktoré server po obnovení
--      spojenia neprijal (zlý PIN, zamestnanec bez PIN-u alebo s razením z aplikácie, uzavretý mesiac). Obsahuje len smer, kód a čas razenia, nikdy PIN.
--   2. Nové funkcie:
--        kiosk_offline_pin_punch  dodatočné overenie PIN-u a razenie (VOLÁ LEN serverová funkcia aplikácie so service_role; PIN dostane už dešifrovaný)
--        kiosk_unverified_list    zoznam nepotvrdených razení prihláseného zamestnanca (karta alebo vstupenka z PIN-u)
--        kiosk_unverified_act     z nepotvrdeného razenia vytvorí žiadosť o doplnenie („request“) alebo ho zahodí („dismiss“)
--        kiosk_forgot_request     zabudnuté razenie zadané na kiosku (žiadosť o opravu čaká na vedúceho)
--      Interné: kiosk_identify (karta alebo vstupenka -> zamestnanec) a kiosk_correction_insert (vloží žiadosť do corrections).
--   3. Prenos organizácie: nová tabuľka je v org_transfer.spec() a import_refs() (ostatné riadky ako v 0027).
--
-- Čo sa NEMENÍ: punches, politiky a práva na punches, hash reťaz (punches_chain), contract/, access/, razenie kartou (kiosk_punch), kiosk_tap,
-- kiosk_pin_login, kiosk_login_punch, kiosk_sync a kiosk_pin_*, tabuľka corrections a decide_correction (zabudnuté razenie ide rovnakou cestou schválenia
-- vedúcim ako každá iná žiadosť). Žiadna existujúca funkcia sa nenahrádza (okrem org_transfer.spec() a import_refs(), kde pribudol jeden riadok).
--
-- Správanie po nasadení: nič sa nezmení, kým klient kiosku nezačne nové funkcie volať. Offline PIN ide cez serverovú funkciu aplikácie
-- (samostatný PR) a vyžaduje tajomstvo KIOSK_PIN_PRIVATE_KEY; bez neho kiosk offline PIN neponúkne.
--
-- Bezpečnosť (dôležité, nemeniť bez nového posúdenia):
--   * kiosk_offline_pin_punch NEPOVIE, či bol PIN správny. Pri všetkom, čo závisí od tajomstva (zlé číslo, zlý PIN, bez PIN-u, razenie z aplikácie,
--     uzavretý mesiac aj správny PIN) vracia rovnako {"result":"accepted"}. Odlišné odpovede (bad_request, bad_code, bad_time, disabled, throttled)
--     závisia len od údajov, ktoré kiosk poslal, alebo od počtu predošlých zlých pokusov na kiosku. Inak by sa cez tú funkciu dal PIN hádať
--     bez zámku (správny PIN z fronty zámok neblokuje, čo je odsúhlasené, preto nesmie existovať odpoveď, z ktorej sa dá hádať).
--   * Funkcia je len pre service_role: nedá sa volať z prehliadača kiosku priamo s čitateľným PIN-om. Serverová funkcia aplikácie najprv dešifruje
--     PIN zapečatený verejným kľúčom (RSA-OAEP); súkromný kľúč je serverové tajomstvo mimo databázy.
--   * Zlý PIN z fronty sa počíta do zámku zamestnanca ako online (5 zlých = 15 minút, 10 = ďalších 15, 15 = zámok do zrušenia PIN-u správcom);
--     správny PIN zámok neblokuje a počítadlo nenuluje. Kioskové počítadlo online pokusov (kiosk_pin_failed) sa pri offline pokusoch nepoužije
--     (inak by niekoľko preklepov z fronty zablokovalo online prihlásenie na kiosku); namiesto toho platí limit: najviac 30 zlých offline pokusov na kiosk
--     za hodinu, potom sa ďalšie položky vrátia ako {"result":"throttled"} a kiosk ich skúsi neskôr.
--   * Neznáme osobné číslo sa zapíše len do audit_log (bez čísla a bez PIN-u), zlý PIN a ostatné odmietnutia aj do kiosk_offline_rejects.
--   * Razenie z offline PIN-u má source = terminal, kiosk_id (teda overené zariadenie), čas z hodín kiosku (okno 14 dní dozadu a 10 minút dopredu
--     ako pri karte) a v stĺpci device príponu „ · PIN offline“. Hash reťaz sa počíta spúšťačom ako vždy.
--   * Zabudnuté razenie nikdy nevznikne bez vedúceho: vloží sa len žiadosť (corrections, status = pending); automatické schvaľovanie sa nepoužije.
--   * Zamestnanec sa na kiosku preukazuje kartou alebo vstupenkou z prihlásenia PIN-om (platí 90 s a pre tieto funkcie ešte 4 minúty po vypršaní,
--     aby stihol zadať údaje). PIN, kľúč zariadenia ani odtlačok karty sa nezapisujú do audit_log.
--
-- Predpoklady: 0027 (a všetko pod ňou). Opakovateľné (CREATE OR REPLACE, IF NOT EXISTS). Údaje sa nemenia, pridáva sa tabuľka a funkcie, takže
-- postup je obvyklý: záloha (docs/ZALOHA-DATABAZY.md), najprv dev-linux, potom vlastný server, nakoniec Lovable Cloud (len so súhlasom vlastníka).
-- Návrat: 0028_spat_zachranny.sql.

DO $predpoklady$
BEGIN
  IF to_regclass('public.kiosk_logins') IS NULL OR to_regclass('public.kiosk_org_options') IS NULL OR to_regclass('public.kiosk_pins') IS NULL
     OR to_regclass('public.corrections') IS NULL OR to_regclass('public.punches') IS NULL OR to_regclass('public.absence_codes') IS NULL THEN
    RAISE EXCEPTION '0028: chýba migrácia 0027 (kiosk PIN) alebo základné tabuľky. Nič sa nezmenilo.';
  END IF;
  IF to_regprocedure('public.kiosk_pin_login(text, text, text)') IS NULL OR to_regprocedure('public.kiosk_login_punch(text, uuid, text, text, uuid)') IS NULL
     OR to_regprocedure('public.app_punch_allowed(uuid, timestamptz)') IS NULL OR to_regprocedure('public.kiosk_by_key(text)') IS NULL
     OR to_regprocedure('public.kiosk_touch(uuid)') IS NULL OR to_regprocedure('public.is_closed(uuid, timestamptz)') IS NULL THEN
    RAISE EXCEPTION '0028: chýbajú funkcie z migrácií 0024 alebo 0027. Nič sa nezmenilo.';
  END IF;
  IF to_regprocedure('extensions.crypt(text, text)') IS NULL OR to_regprocedure('extensions.gen_salt(text, integer)') IS NULL THEN
    RAISE EXCEPTION '0028: chýba rozšírenie pgcrypto v schéme extensions. Nič sa nezmenilo.';
  END IF;
  IF to_regprocedure('org_transfer.spec()') IS NULL OR to_regprocedure('org_transfer.import_refs()') IS NULL
     OR (SELECT count(*) FROM org_transfer.spec() WHERE rel IN ('public.kiosk_org_options', 'public.kiosk_logins')) <> 2 THEN
    RAISE EXCEPTION '0028: prenos organizácie nemá podobu z migrácie 0027. Nič sa nezmenilo.';
  END IF;
END
$predpoklady$;

-- ===================================================================================================== 1. tabuľka
CREATE TABLE IF NOT EXISTS public.kiosk_offline_rejects (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  kiosk_id uuid NOT NULL REFERENCES public.kiosks(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  client_uuid uuid NOT NULL UNIQUE,
  direction text NOT NULL CHECK (direction IN ('IN', 'OUT')),
  code text NOT NULL,
  client_time timestamptz NOT NULL,
  reason text NOT NULL CHECK (reason IN ('bad_pin', 'not_allowed', 'closed_month')),
  status text NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'requested', 'dismissed')),
  created_at timestamptz NOT NULL DEFAULT now(),
  resolved_at timestamptz
);
CREATE INDEX IF NOT EXISTS kiosk_offline_rejects_kiosk ON public.kiosk_offline_rejects (kiosk_id, created_at);
CREATE INDEX IF NOT EXISTS kiosk_offline_rejects_user_open ON public.kiosk_offline_rejects (user_id) WHERE status = 'open';
CREATE INDEX IF NOT EXISTS kiosk_offline_rejects_org ON public.kiosk_offline_rejects (organization_id);

ALTER TABLE public.kiosk_offline_rejects ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.kiosk_offline_rejects FROM PUBLIC, anon, authenticated;
GRANT ALL ON public.kiosk_offline_rejects TO service_role;

-- ===================================================================================================== 2. interné funkcie
-- Zamestnanec na kiosku: buď kartou (odtlačok), alebo vstupenkou z prihlásenia PIN-om (kiosk_pin_login). Presne jedno z _fp a _login_id musí byť zadané.
-- Vstupenka musí patriť tomuto kiosku, nesmie byť použitá na razenie a platí o 4 minúty dlhšie než na samotné razenie (zadanie zabudnutého razenia trvá).
-- Vráti id zamestnanca alebo NULL (jediná odpoveď na všetko zlé).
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

-- Vloží žiadosť o opravu (zabudnuté razenie) do corrections, status pending; schvaľuje vedúci cez decide_correction. Výsledky: ok, duplicate (rovnaká
-- žiadosť už existuje čakajúca alebo schválená), too_many (zamestnanec má už 20 čakajúcich žiadostí). Stĺpce auto_approved a device_verified sa nenastavujú.
CREATE OR REPLACE FUNCTION public.kiosk_correction_insert(_uid uuid, _code text, _direction text, _at timestamptz, _reason text) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM public.corrections c WHERE c.user_id = _uid AND c.direction = _direction AND c.at_time = _at AND c.status IN ('pending', 'approved')) THEN
    RETURN 'duplicate';
  END IF;
  IF (SELECT count(*) FROM public.corrections c WHERE c.user_id = _uid AND c.status = 'pending') >= 20 THEN RETURN 'too_many'; END IF;
  INSERT INTO public.corrections (user_id, code, direction, at_time, reason, status) VALUES (_uid, _code, _direction, _at, _reason, 'pending');
  RETURN 'ok';
END $$;

-- ===================================================================================================== 3. dodatočné overenie PIN-u z offline fronty
-- Volá ju len serverová funkcia aplikácie (service_role) s už dešifrovaným PIN-om. Výsledky: accepted (spracované; z odpovede sa nedá poznať, či vzniklo razenie),
-- bad_request, bad_code, bad_time, disabled (organizácia vypla prihlásenie PIN-om), throttled (kiosk mal za poslednú hodinu 30 zlých pokusov).
-- Bezpečne opakovateľné (client_uuid): rovnaká položka zopakovaná po výpadku siete vráti znova accepted a nič nezmení ani nespočíta.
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

-- ===================================================================================================== 4. nepotvrdené razenia a zabudnuté razenie (volá kiosk)
-- Zoznam nepotvrdených razení prihláseného zamestnanca (najviac 10, najnovšie prvé). Dôvod odmietnutia sa nevracia, len či sa dá požiadať o doplnenie.
CREATE OR REPLACE FUNCTION public.kiosk_unverified_list(_key text, _fp text, _login_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE k public.kiosks; uid uuid;
BEGIN
  k := public.kiosk_by_key(_key);
  uid := public.kiosk_identify(k, _fp, _login_id);
  IF uid IS NULL THEN RETURN jsonb_build_object('result', 'not_valid'); END IF;
  PERFORM public.kiosk_touch(k.id);
  RETURN jsonb_build_object('result', 'ok', 'items', COALESCE((
    SELECT jsonb_agg(jsonb_build_object('id', r.id, 'direction', r.direction, 'code', r.code,
             'client_time', to_char(r.client_time AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
             'can_request', r.reason <> 'closed_month' AND r.client_time >= now() - interval '14 days') ORDER BY r.client_time DESC)
      FROM (SELECT x.* FROM public.kiosk_offline_rejects x WHERE x.user_id = uid AND x.status = 'open' ORDER BY x.client_time DESC LIMIT 10) r), '[]'::jsonb));
END $$;

-- Rozhodnutie zamestnanca o nepotvrdenom razení: _action = 'request' (žiadosť o doplnenie, rozhodne vedúci) alebo 'dismiss' (nebolo moje / nechcem).
-- Výsledky: ok, duplicate (rovnaká žiadosť už existuje; záznam sa uzavrie), not_valid, not_found, bad_request, closed_month, bad_time, too_many.
CREATE OR REPLACE FUNCTION public.kiosk_unverified_act(_key text, _fp text, _login_id uuid, _reject_id uuid, _action text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE k public.kiosks; uid uuid; r public.kiosk_offline_rejects; res text;
BEGIN
  k := public.kiosk_by_key(_key);
  IF _reject_id IS NULL OR _action IS NULL OR _action NOT IN ('request', 'dismiss') THEN RETURN jsonb_build_object('result', 'bad_request'); END IF;
  uid := public.kiosk_identify(k, _fp, _login_id);
  IF uid IS NULL THEN RETURN jsonb_build_object('result', 'not_valid'); END IF;
  PERFORM public.kiosk_touch(k.id);
  SELECT * INTO r FROM public.kiosk_offline_rejects x WHERE x.id = _reject_id AND x.user_id = uid AND x.organization_id = k.organization_id FOR UPDATE;
  IF r.id IS NULL OR r.status <> 'open' THEN RETURN jsonb_build_object('result', 'not_found'); END IF;
  IF _action = 'dismiss' THEN
    UPDATE public.kiosk_offline_rejects x SET status = 'dismissed', resolved_at = now() WHERE x.id = r.id;
    INSERT INTO public.audit_log (actor, action, target, details) VALUES (uid, 'kiosk.reject_dismissed', k.id::text, jsonb_build_object('reject_id', r.id));
    RETURN jsonb_build_object('result', 'ok');
  END IF;
  IF r.reason = 'closed_month' OR public.is_closed(uid, r.client_time) THEN RETURN jsonb_build_object('result', 'closed_month'); END IF;
  IF r.client_time < now() - interval '14 days' THEN RETURN jsonb_build_object('result', 'bad_time'); END IF;
  res := public.kiosk_correction_insert(uid, r.code, r.direction, r.client_time, 'Zabudnuté razenie z kiosku (PIN offline sa nepodarilo overiť)');
  IF res = 'too_many' THEN RETURN jsonb_build_object('result', 'too_many'); END IF;
  UPDATE public.kiosk_offline_rejects x SET status = 'requested', resolved_at = now() WHERE x.id = r.id;
  INSERT INTO public.audit_log (actor, action, target, details) VALUES (uid, 'kiosk.forgot_requested', k.id::text, jsonb_build_object('reject_id', r.id, 'via', 'reject'));
  RETURN jsonb_build_object('result', CASE WHEN res = 'duplicate' THEN 'duplicate' ELSE 'ok' END);
END $$;

-- Zabudnuté razenie zadané na kiosku: smer, kód a čas (najviac 14 dní dozadu a 10 minút dopredu, nie v uzavretom mesiaci). Vznikne len žiadosť o opravu,
-- ktorú schváli vedúci. Výsledky: ok, duplicate, not_valid, bad_request, bad_code, bad_time, closed_month, too_many.
CREATE OR REPLACE FUNCTION public.kiosk_forgot_request(_key text, _fp text, _login_id uuid, _code text, _direction text, _at_time timestamptz) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE k public.kiosks; uid uuid; res text;
BEGIN
  k := public.kiosk_by_key(_key);
  IF _code IS NULL OR _direction IS NULL OR _direction NOT IN ('IN', 'OUT') OR _at_time IS NULL THEN RETURN jsonb_build_object('result', 'bad_request'); END IF;
  uid := public.kiosk_identify(k, _fp, _login_id);
  IF uid IS NULL THEN RETURN jsonb_build_object('result', 'not_valid'); END IF;
  PERFORM public.kiosk_touch(k.id);
  IF NOT EXISTS (SELECT 1 FROM public.absence_codes a WHERE a.code = _code) THEN RETURN jsonb_build_object('result', 'bad_code'); END IF;
  IF _at_time > now() + interval '10 minutes' OR _at_time < now() - interval '14 days' THEN RETURN jsonb_build_object('result', 'bad_time'); END IF;
  IF public.is_closed(uid, _at_time) THEN RETURN jsonb_build_object('result', 'closed_month'); END IF;
  res := public.kiosk_correction_insert(uid, _code, _direction, _at_time, 'Zabudnuté razenie zadané na kiosku');
  IF res = 'too_many' THEN RETURN jsonb_build_object('result', 'too_many'); END IF;
  IF res = 'ok' THEN
    INSERT INTO public.audit_log (actor, action, target, details) VALUES (uid, 'kiosk.forgot_requested', k.id::text, jsonb_build_object('via', 'kiosk'));
  END IF;
  RETURN jsonb_build_object('result', res);
END $$;

-- ===================================================================================================== 5. práva
REVOKE ALL ON FUNCTION public.kiosk_identify(public.kiosks, text, uuid), public.kiosk_correction_insert(uuid, text, text, timestamptz, text),
  public.kiosk_offline_pin_punch(text, text, text, text, text, uuid, timestamptz),
  public.kiosk_unverified_list(text, text, uuid), public.kiosk_unverified_act(text, text, uuid, uuid, text),
  public.kiosk_forgot_request(text, text, uuid, text, text, timestamptz) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.kiosk_identify(public.kiosks, text, uuid), public.kiosk_correction_insert(uuid, text, text, timestamptz, text),
  public.kiosk_offline_pin_punch(text, text, text, text, text, uuid, timestamptz) TO service_role;
GRANT EXECUTE ON FUNCTION public.kiosk_unverified_list(text, text, uuid), public.kiosk_unverified_act(text, text, uuid, uuid, text),
  public.kiosk_forgot_request(text, text, uuid, text, text, timestamptz) TO anon, authenticated, service_role;

-- ===================================================================================================== 6. prenos organizácie
-- Nová tabuľka ide s organizáciou (poradie = poradie vkladania: po kioskoch a profiloch). Ostatné riadky zoznamu a odkazov sú bez zmeny z 0027,
-- drift_cols() a org_export_begin zostávajú z 0027 (nové stĺpce sa nemenia samovoľne, preto netreba nič vynechávať).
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
 (30, 'public.kiosk_logins'            , NULL                 , 'organization_id = $1'           , 'created_at, id'                  , 'rows', '{}'               , '{}'),
 (31, 'public.kiosk_offline_rejects'   , NULL                 , 'organization_id = $1'           , 'created_at, id'                  , 'rows', '{}'               , '{}')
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
 ('public.kiosk_logins', 'id', 'own'), ('public.kiosk_logins', 'organization_id', 'org'), ('public.kiosk_logins', 'kiosk_id', 'kiosk'), ('public.kiosk_logins', 'user_id', 'owner'),
 ('public.kiosk_offline_rejects', 'id', 'own'), ('public.kiosk_offline_rejects', 'organization_id', 'org'), ('public.kiosk_offline_rejects', 'kiosk_id', 'kiosk'),
 ('public.kiosk_offline_rejects', 'user_id', 'owner'), ('public.kiosk_offline_rejects', 'client_uuid', 'own')
) v(rel, col, kind)
$$;

NOTIFY pgrst, 'reload schema';

-- Kontrola po spustení (každý riadok má vrátiť true):
--   SELECT cardinality(org_transfer.uncovered_tables()) = 0 AND cardinality(org_transfer.import_unclassified()) = 0;
--   SELECT NOT has_function_privilege('anon', 'public.kiosk_offline_pin_punch(text, text, text, text, text, uuid, timestamptz)', 'EXECUTE')
--      AND has_function_privilege('service_role', 'public.kiosk_offline_pin_punch(text, text, text, text, text, uuid, timestamptz)', 'EXECUTE');
--   SELECT has_function_privilege('anon', 'public.kiosk_forgot_request(text, text, uuid, text, text, timestamptz)', 'EXECUTE');
--   SELECT NOT has_table_privilege('anon', 'public.kiosk_offline_rejects', 'SELECT') AND NOT has_table_privilege('authenticated', 'public.kiosk_offline_rejects', 'SELECT');
