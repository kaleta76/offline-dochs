-- 0038: prihlásenie na kiosku mobilom ako doplnok ku karte a PIN-u (rozhodnuté 28. 12. 2026; poradie karta, mobil, PIN).
--
-- Ako to funguje: kiosk ukáže 6-miestny kód platný 60 s. Zamestnanec ho zadá vo svojej prihlásenej aplikácii v mobile a potvrdí. Kiosk potom dostane
-- rovnakú jednorazovú vstupenku ako po PIN-e (90 s, jedno razenie). Bez ťuknutia na kiosku sa nič nezapíše.
--
-- Čo sa mení:
--   * nová tabuľka kiosk_phone_logins (kód a jeho potvrdenie; riadky staršie ako deň sa mažú), klient k nej nemá žiadne právo,
--   * nový stĺpec kiosk_org_options.phone_login (predvolene vypnuté),
--   * nové funkcie: kiosk_phone_start, kiosk_phone_poll (kiosk), phone_login_claim, my_kiosk_phone_login (prihlásený zamestnanec),
--     kiosk_phone_login_set (správca), kiosk_phone_eligible (interná),
--   * upravené funkcie, vždy náhradou jedného textu v aktuálnej definícii: kiosk_sync a kiosk_admin_overview (pribudne phone_login),
--     kiosk_login_punch (razenie po mobile má príponu „ · telefón“), kiosk_correction_request (audit žiadosti uvedie mobil, nie PIN; len ak je 0031),
--     org_transfer.spec(), org_transfer.import_refs() a org_export_begin (nová tabuľka),
--   * čiastočný index na audit_log pre limit chybných pokusov.
--
-- Kto smie: zamestnanec vlastnej organizácie s osobným číslom, aktívny a s VYPNUTÝM razením z aplikácie (rovnaké pravidlo ako pri PIN-e).
-- Limity: 5 chybných kódov za minútu na zamestnanca, 30 nových kódov za 10 minút na kiosk, jeden otvorený kód na kiosk.
-- Do audit_log pribudne kiosk.phone_claimed (kiosk) a kiosk.phone_claim_failed, nikdy kód ani osobné číslo.
--
-- Vplyv na punches: vzniká razenie ako po PIN-e (source 'terminal', overené kioskom, čas servera), líši sa len text stĺpca device. profiles, hash reťaz,
-- export, contract/ a access/ bez zmeny.
--
-- Predpoklady: 0027, 0028, 0030. Opakovateľná. PRED SPUSTENÍM: záloha (docs/ZALOHA-DATABAZY.md), neprebieha export organizácie.
-- Návrat: 0038_spat_zachranny.sql. Prenos organizácie: pred prenosom treba 0038 na oboch serveroch.
-- Spúšťa sa cez psql (-1) alebo v SQL editore, nikdy nie na Lovable Cloud bez súhlasu vlastníka.

DO $predpoklady$
BEGIN
  IF to_regclass('public.kiosk_logins') IS NULL OR to_regclass('public.kiosk_org_options') IS NULL OR to_regclass('public.kiosk_offline_rejects') IS NULL
     OR to_regprocedure('public.kiosk_by_key(text)') IS NULL OR to_regprocedure('public.kiosk_last_punch(uuid)') IS NULL
     OR to_regprocedure('public.app_punch_allowed(uuid,timestamptz)') IS NULL OR to_regprocedure('public.kiosk_admin_org()') IS NULL
     OR to_regprocedure('public.kiosk_admin_overview()') IS NULL OR to_regprocedure('public.kiosk_login_punch(text,uuid,text,text,uuid)') IS NULL
     OR NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'profiles' AND column_name = 'deactivated_at') THEN
    RAISE EXCEPTION 'Migrácia 0038 potrebuje migrácie 0027, 0028 a 0030 (kiosk PIN, deaktivácia účtu). Nič sa nezmenilo.';
  END IF;
  IF EXISTS (SELECT 1 FROM org_transfer.transfers t WHERE t.state IN ('ready', 'exported')) THEN
    RAISE EXCEPTION 'Prebieha prenos organizácie (export). Dokončite alebo zrušte ho a migráciu 0038 spustite znova. Nič sa nezmenilo.';
  END IF;
END
$predpoklady$;

-- Náhrada jedného textu v definícii funkcie: iná podoba, než sa čaká, migráciu zastaví.
CREATE OR REPLACE FUNCTION pg_temp.zamen_raz(def text, old text, new text, nazov text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE pocet int := (length(def) - length(replace(def, old, ''))) / length(old);
BEGIN
  IF pocet <> 1 THEN
    RAISE EXCEPTION 'Migrácia 0038: % má inú podobu, než sa očakávalo (hľadaný text je % ×, nie raz). Nič sa nezmenilo. Pošlite výpis definície funkcie.', nazov, pocet;
  END IF;
  RETURN replace(def, old, new);
END $$;

-- ===================================================================================================== 1. tabuľka a prepínač
CREATE TABLE IF NOT EXISTS public.kiosk_phone_logins (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  kiosk_id uuid NOT NULL REFERENCES public.kiosks(id) ON DELETE CASCADE,
  code text NOT NULL CHECK (code ~ '^[0-9]{6}$'),
  status text NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'claimed', 'used')),
  created_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL,
  claimed_by uuid REFERENCES public.profiles(id) ON DELETE CASCADE,
  claimed_at timestamptz
);
CREATE UNIQUE INDEX IF NOT EXISTS kiosk_phone_logins_open_code ON public.kiosk_phone_logins (organization_id, code) WHERE status = 'open';
CREATE INDEX IF NOT EXISTS kiosk_phone_logins_kiosk ON public.kiosk_phone_logins (kiosk_id, created_at);
ALTER TABLE public.kiosk_phone_logins ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.kiosk_phone_logins FROM PUBLIC, anon, authenticated;
GRANT ALL ON public.kiosk_phone_logins TO service_role;

ALTER TABLE public.kiosk_org_options ADD COLUMN IF NOT EXISTS phone_login boolean NOT NULL DEFAULT false;

CREATE INDEX IF NOT EXISTS audit_log_phone_claim_failed ON public.audit_log (actor, at) WHERE action = 'kiosk.phone_claim_failed';

-- ===================================================================================================== 2. funkcie
-- Smie sa zamestnanec prihlásiť na kiosku mobilom? Interná, klient ju nevolá.
CREATE OR REPLACE FUNCTION public.kiosk_phone_eligible(_org uuid, _user uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT EXISTS (SELECT 1 FROM public.profiles p
                  WHERE p.id = _user AND p.organization_id = _org AND p.sap_id ~ '^[0-9]{7,8}$' AND p.deactivated_at IS NULL)
     AND NOT public.app_punch_allowed(_user, now())
$$;

-- Kiosk: nový kód. Nahradí predchádzajúci otvorený kód toho istého kiosku.
CREATE OR REPLACE FUNCTION public.kiosk_phone_start(_key text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE k public.kiosks; new_code text; lid uuid;
BEGIN
  k := public.kiosk_by_key(_key);
  IF NOT COALESCE((SELECT o.phone_login FROM public.kiosk_org_options o WHERE o.organization_id = k.organization_id), false) THEN
    RETURN jsonb_build_object('result', 'disabled');
  END IF;
  PERFORM public.kiosk_touch(k.id);
  PERFORM pg_advisory_xact_lock(hashtext('kiosk_phone:' || k.id::text));
  DELETE FROM public.kiosk_phone_logins l WHERE l.created_at < now() - interval '1 day';
  IF (SELECT count(*) FROM public.kiosk_phone_logins l WHERE l.kiosk_id = k.id AND l.created_at > now() - interval '10 minutes') >= 30 THEN
    RETURN jsonb_build_object('result', 'too_many');
  END IF;
  UPDATE public.kiosk_phone_logins l SET status = 'used'
   WHERE l.status <> 'used' AND (l.kiosk_id = k.id OR (l.organization_id = k.organization_id AND l.expires_at <= now()));
  FOR i IN 1..10 LOOP
    new_code := lpad(((('x' || encode(extensions.gen_random_bytes(5), 'hex'))::bit(40)::bigint) % 1000000)::text, 6, '0');
    BEGIN
      INSERT INTO public.kiosk_phone_logins (organization_id, kiosk_id, code, expires_at)
      VALUES (k.organization_id, k.id, new_code, now() + interval '60 seconds') RETURNING id INTO lid;
    EXCEPTION WHEN unique_violation THEN lid := NULL;
    END;
    EXIT WHEN lid IS NOT NULL;
  END LOOP;
  IF lid IS NULL THEN RETURN jsonb_build_object('result', 'too_many'); END IF;
  RETURN jsonb_build_object('result', 'ok', 'id', lid, 'code', new_code, 'ttl', 60);
END $$;

-- Kiosk: stav kódu. Po potvrdení v mobile vydá jednorazovú vstupenku (rovnaký tvar odpovede ako kiosk_pin_login).
CREATE OR REPLACE FUNCTION public.kiosk_phone_poll(_key text, _id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE k public.kiosks; r public.kiosk_phone_logins; sap text; lid uuid; lexp timestamptz;
BEGIN
  k := public.kiosk_by_key(_key);
  IF _id IS NULL THEN RETURN jsonb_build_object('result', 'bad_request'); END IF;
  IF NOT COALESCE((SELECT o.phone_login FROM public.kiosk_org_options o WHERE o.organization_id = k.organization_id), false) THEN
    RETURN jsonb_build_object('result', 'disabled');
  END IF;
  SELECT * INTO r FROM public.kiosk_phone_logins l WHERE l.id = _id AND l.kiosk_id = k.id FOR UPDATE;
  IF r.id IS NULL OR r.status = 'used' THEN RETURN jsonb_build_object('result', 'not_valid'); END IF;
  IF r.expires_at <= now() THEN RETURN jsonb_build_object('result', 'expired'); END IF;
  IF r.status = 'open' THEN RETURN jsonb_build_object('result', 'waiting'); END IF;
  UPDATE public.kiosk_phone_logins l SET status = 'used' WHERE l.id = r.id;
  IF r.claimed_by IS NULL OR NOT public.kiosk_phone_eligible(k.organization_id, r.claimed_by) THEN
    RETURN jsonb_build_object('result', 'not_valid');
  END IF;
  SELECT p.sap_id INTO sap FROM public.profiles p WHERE p.id = r.claimed_by;
  DELETE FROM public.kiosk_logins l WHERE l.created_at < now() - interval '1 day' OR (l.kiosk_id = k.id AND l.user_id = r.claimed_by AND l.used_at IS NULL);
  lexp := now() + interval '90 seconds';
  INSERT INTO public.kiosk_logins (organization_id, kiosk_id, user_id, method, expires_at)
  VALUES (k.organization_id, k.id, r.claimed_by, 'phone', lexp) RETURNING id INTO lid;
  RETURN jsonb_build_object('result', 'ok', 'login_id', lid, 'sap_id', sap, 'last_punch', public.kiosk_last_punch(r.claimed_by),
                            'expires_at', to_char(lexp AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'));
END $$;

-- Mobil: prihlásený zamestnanec potvrdí kód z kiosku. Bez _confirm len povie názov kiosku. Neplatný, vypršaný a cudzí kód dajú tú istú odpoveď.
-- Chybný pokus sa vracia ako výsledok, nie ako výnimka (výnimka by zápis do auditu vrátila späť a limit by nefungoval).
CREATE OR REPLACE FUNCTION public.phone_login_claim(_code text, _confirm boolean DEFAULT false) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE uid uuid := auth.uid(); org uuid := public.my_organization(); lid uuid; kid uuid; klabel text;
BEGIN
  IF uid IS NULL OR org IS NULL THEN RAISE EXCEPTION 'Prihlásenie je potrebné'; END IF;
  IF NOT COALESCE((SELECT o.phone_login FROM public.kiosk_org_options o WHERE o.organization_id = org), false) THEN
    RETURN jsonb_build_object('result', 'disabled');
  END IF;
  IF NOT public.kiosk_phone_eligible(org, uid) THEN RETURN jsonb_build_object('result', 'not_allowed'); END IF;
  IF _code IS NULL OR _code !~ '^[0-9]{6}$' THEN RETURN jsonb_build_object('result', 'bad_request'); END IF;
  PERFORM pg_advisory_xact_lock(hashtext('phone_claim:' || uid::text));
  IF (SELECT count(*) FROM public.audit_log a
       WHERE a.actor = uid AND a.action = 'kiosk.phone_claim_failed' AND a.at > now() - interval '1 minute') >= 5 THEN
    RETURN jsonb_build_object('result', 'too_many');
  END IF;
  SELECT l.id, x.id, x.label INTO lid, kid, klabel
    FROM public.kiosk_phone_logins l JOIN public.kiosks x ON x.id = l.kiosk_id
   WHERE l.organization_id = org AND x.organization_id = org AND x.status = 'active'
     AND l.code = _code AND l.status = 'open' AND l.expires_at > now()
     FOR UPDATE OF l;
  IF lid IS NULL THEN
    INSERT INTO public.audit_log (actor, action, target, details) VALUES (uid, 'kiosk.phone_claim_failed', uid::text, '{}'::jsonb);
    RETURN jsonb_build_object('result', 'invalid');
  END IF;
  IF _confirm IS NOT TRUE THEN RETURN jsonb_build_object('result', 'preview', 'kiosk', klabel); END IF;
  UPDATE public.kiosk_phone_logins l
     SET status = 'claimed', claimed_by = uid, claimed_at = now(), expires_at = now() + interval '90 seconds'
   WHERE l.id = lid;
  INSERT INTO public.audit_log (actor, action, target, details) VALUES (uid, 'kiosk.phone_claimed', uid::text, jsonb_build_object('kiosk_id', kid));
  RETURN jsonb_build_object('result', 'ok', 'kiosk', klabel);
END $$;

-- Mobil: má sa zamestnancovi ponúknuť prihlásenie na kiosku? Odpovedá len za prihláseného.
CREATE OR REPLACE FUNCTION public.my_kiosk_phone_login() RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT COALESCE((SELECT o.phone_login FROM public.kiosk_org_options o WHERE o.organization_id = public.my_organization()), false)
     AND public.kiosk_phone_eligible(public.my_organization(), auth.uid())
$$;

-- Správca: zapnúť alebo vypnúť prihlásenie mobilom.
CREATE OR REPLACE FUNCTION public.kiosk_phone_login_set(_on boolean) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE org uuid := public.kiosk_admin_org();
BEGIN
  IF _on IS NULL THEN RAISE EXCEPTION 'Neplatná hodnota'; END IF;
  INSERT INTO public.kiosk_org_options AS o (organization_id, phone_login, changed_by) VALUES (org, _on, auth.uid())
  ON CONFLICT (organization_id) DO UPDATE SET phone_login = _on, changed_at = now(), changed_by = auth.uid();
  INSERT INTO public.audit_log (actor, action, target, details) VALUES (auth.uid(), 'kiosk.options_set', org::text, jsonb_build_object('phone_login', _on));
END $$;

REVOKE ALL ON FUNCTION public.kiosk_phone_eligible(uuid, uuid), public.kiosk_phone_start(text), public.kiosk_phone_poll(text, uuid),
  public.phone_login_claim(text, boolean), public.my_kiosk_phone_login(), public.kiosk_phone_login_set(boolean) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.kiosk_phone_eligible(uuid, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.kiosk_phone_start(text), public.kiosk_phone_poll(text, uuid) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.phone_login_claim(text, boolean), public.my_kiosk_phone_login(), public.kiosk_phone_login_set(boolean) TO authenticated, service_role;

-- ===================================================================================================== 3. úpravy existujúcich funkcií
DO $uprava$
DECLARE def text; lbl text;
BEGIN
  def := pg_get_functiondef('public.kiosk_sync(text)'::regprocedure);
  IF position('''phone_login''' IN def) = 0 THEN
    lbl := '''pin_login'', COALESCE((SELECT o.pin_login FROM public.kiosk_org_options o WHERE o.organization_id = k.organization_id), false)';
    EXECUTE pg_temp.zamen_raz(def, lbl,
      lbl || ', ''phone_login'', COALESCE((SELECT o.phone_login FROM public.kiosk_org_options o WHERE o.organization_id = k.organization_id), false)', 'kiosk_sync');
  END IF;

  def := pg_get_functiondef('public.kiosk_admin_overview()'::regprocedure);
  IF position('''phone_login''' IN def) = 0 THEN
    def := pg_temp.zamen_raz(def, '''pin_login'', o.pin_login)', '''pin_login'', o.pin_login, ''phone_login'', o.phone_login)', 'kiosk_admin_overview (voľby)');
    def := pg_temp.zamen_raz(def, '''pin_login'', false))', '''pin_login'', false, ''phone_login'', false))', 'kiosk_admin_overview (predvolené voľby)');
    EXECUTE def;
  END IF;

  -- razenie po mobile má v zázname príponu „ · telefón“, po PIN-e ostáva „ · PIN“
  def := pg_get_functiondef('public.kiosk_login_punch(text,uuid,text,text,uuid)'::regprocedure);
  IF position('telefón' IN def) = 0 THEN
    EXECUTE pg_temp.zamen_raz(def, 'left(''kiosk: '' || k.label, 74) || '' · PIN''',
      'CASE WHEN lg.method = ''phone'' THEN left(''kiosk: '' || k.label, 70) || '' · telefón'' ELSE left(''kiosk: '' || k.label, 74) || '' · PIN'' END',
      'kiosk_login_punch');
  END IF;

  -- audit žiadosti o opravu z kiosku má uviesť skutočný spôsob prihlásenia (funkcia z 0031, ak je nainštalovaná)
  IF to_regprocedure('public.kiosk_correction_request(text,text,uuid,jsonb,text)') IS NOT NULL THEN
    def := pg_get_functiondef('public.kiosk_correction_request(text,text,uuid,jsonb,text)'::regprocedure);
    IF position('l.method FROM public.kiosk_logins' IN def) = 0 THEN
      EXECUTE pg_temp.zamen_raz(def, 'ELSE ''pin'' END', 'ELSE COALESCE((SELECT l.method FROM public.kiosk_logins l WHERE l.id = _login_id), ''pin'') END', 'kiosk_correction_request');
    END IF;
  END IF;

  -- prenos organizácie: nová tabuľka ide s organizáciou (po kioskoch a profiloch)
  def := pg_get_functiondef('org_transfer.spec()'::regprocedure);
  IF position('kiosk_phone_logins' IN def) = 0 THEN
    lbl := ') v(ord, rel, key_col, filter, order_by, mode, digest_exclude, null_cols) ORDER BY ord';
    EXECUTE pg_temp.zamen_raz(def, lbl,
      ',(32, ''public.kiosk_phone_logins'', NULL, ''organization_id = $1'', ''created_at, id'', ''rows'', ''{}'', ''{}'') ' || lbl, 'org_transfer.spec()');
  END IF;
  def := pg_get_functiondef('org_transfer.import_refs()'::regprocedure);
  IF position('kiosk_phone_logins' IN def) = 0 THEN
    lbl := '(''public.kiosk_offline_rejects'', ''client_uuid'', ''own'')';
    EXECUTE pg_temp.zamen_raz(def, lbl,
      lbl || ', (''public.kiosk_phone_logins'', ''id'', ''own''), (''public.kiosk_phone_logins'', ''organization_id'', ''org''),'
          || ' (''public.kiosk_phone_logins'', ''kiosk_id'', ''kiosk''), (''public.kiosk_phone_logins'', ''claimed_by'', ''user'')', 'org_transfer.import_refs()');
  END IF;
  -- krátkodobé kódy sa (rovnako ako vstupenky) nesledujú v kontrole zmien od exportu
  def := pg_get_functiondef('public.org_export_begin(boolean)'::regprocedure);
  IF position('public.kiosk_phone_logins' IN def) = 0 THEN
    EXECUTE pg_temp.zamen_raz(def, '- ''public.kiosk_logins'')', '- ''public.kiosk_logins'' - ''public.kiosk_phone_logins'')', 'org_export_begin');
  END IF;
END
$uprava$;

NOTIFY pgrst, 'reload schema';
