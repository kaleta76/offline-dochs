-- Migrácia 0027: kiosk PIN (prihlásenie osobným číslom a PIN-om, keď zamestnanec nemá kartu) a prepínač „razenie z aplikácie“ po zamestnancoch.
-- Návrh: claude/kiosk-pin-a-prepinac-navrh-16-12-2026.md v projekte (rozhodnuté 16. 12. 2026). Nadväzuje na 0024 (model kiosku), 0025 a 0026
-- (kiosk_admin_overview). 0023 je súkromná migrácia, tu sa nepoužíva.
--
-- Čo táto migrácia robí:
--   1. Nové tabuľky (RLS zapnuté, klient k nim nemá žiadne práva, všetko ide cez funkcie):
--        kiosk_org_options        voľby organizácie: „prihlásenie PIN-om“ (predvolene vypnuté) a predvolená hodnota „razenie z aplikácie“ (predvolene zapnuté)
--        employee_punch_options   voľba „razenie z aplikácie“ pri zamestnancovi (chýbajúci riadok = predvolená hodnota organizácie)
--        kiosk_pin_invites        jednorazový kód na prvý PIN pre človeka bez karty (len odtlačok kódu, platí 24 hodín, 5 pokusov)
--        kiosk_logins             jednorazová „vstupenka“ po úspešnom prihlásení PIN-om (platí 90 sekúnd, jedno razenie)
--   2. Nové stĺpce: kiosk_pins.fail_n a locked_until (chyby za sebou a zámok), kiosks.pin_fail_n a pin_fail_since (limit chýb na kiosk).
--   3. Nové funkcie pre kiosk (neprihlásený klient s kľúčom zariadenia): kiosk_pin_login, kiosk_login_punch, kiosk_pin_enroll.
--      Nové funkcie pre správcu: kiosk_pin_invite, app_punch_set, app_punch_set_many, app_punch_enable_all, kiosk_org_options_set.
--      Pre prihláseného zamestnanca: my_app_punch() (smie mu razenie z aplikácie platiť). Interné: app_punch_allowed, app_punch_apply,
--      kiosk_pin_weak, kiosk_pin_blocked, kiosk_pin_failed, kiosk_last_punch.
--   4. Zmeny existujúcich funkcií (CREATE OR REPLACE, podpis ostáva):
--        kiosk_tap          posledné razenie dňa už nepočíta zneplatnené razenia; odpoveď má navyše `has_pin`
--        kiosk_pin_set      PIN má 6 až 8 číslic a nesmie byť triviálny (rovnaké číslice, rad, zhoda s osobným číslom); zruší otvorený kód
--        kiosk_pin_reset    zruší aj otvorený kód na PIN (zamestnanec bez PIN-u, ale s kódom, už nie je chyba)
--        kiosk_sync         odpoveď má navyše `pin_login` (boolean)
--        kiosk_admin_overview  odpoveď má navyše `options`, `punch_options`, `pin_locked`, `pin_invites` (staré polia sa nemenia)
--   5. Prenos organizácie: nové tabuľky sú v org_transfer.spec() a import_refs(); drift_cols() vynecháva samovoľne sa meniace počítadlá
--      (kiosks.pin_fail_*, kiosk_pins.fail_n/locked_until); org_export_begin sa opravuje tak, aby odtlačok „zmien od exportu“ používal tie isté stĺpce
--      aj pre kiosks a kiosk_pins (pozri poznámku pri tejto časti: v 0024 sa kontrola zmien pri kioskoch nezhodovala už aj bez PIN-u).
--
-- Čo sa NEMENÍ: punches, politiky a práva na punches, hash reťaz (punches_chain), contract/, access/, razenie kartou (kiosk_punch), zariadenia
-- zamestnancov (devices), PWA. Prepínač „razenie z aplikácie“ sa v tejto migrácii zatiaľ nikde nevynucuje (RLS na punches sa nemení):
-- skrýva ho až klient v ďalšom kroku; app_punch_allowed() čaká na vynútenie na serveri v samostatnom PR.
--
-- Správanie po nasadení: nič sa nezmení, kým správca niečo nezapne. Prihlásenie PIN-om je vypnuté (kiosk_org_options chýba = vypnuté),
-- razenie z aplikácie je všetkým zapnuté (chýbajúci riadok = zapnuté), nikto nemá PIN a žiadny kód.
--
-- Bezpečnosť:
--   * Prihlásenie PIN-om (kiosk_pin_login) odpovedá na každý neúspech rovnako: neznáme osobné číslo, zlý PIN, zámok, zamestnanec bez PIN-u aj
--     zamestnanec so zapnutým razením z aplikácie dávajú {"result":"bad_login"}; pri neznámom čísle a zámku sa vykoná aj fiktívne overenie,
--     aby čas odpovede neprezradil rozdiel. Obchodné odmietnutia sa vracajú ako výsledok (nie výnimka), inak by sa zápis počítadla chýb vrátil späť.
--   * Zámok: 5 chýb za sebou = 15 minút, 10 = ďalších 15 minút, 15 = zámok do zrušenia PIN-u správcom (kiosk_pin_reset). Správny PIN počas
--     zámku sa neprizná. Úspech počítadlo vynuluje. Limit na kiosk: 10 chýb za 10 minút (pevné okno), potom bad_login pre všetko, kým okno neskončí.
--   * PIN má 6 až 8 číslic a odtlačok je bcrypt (pgcrypto), rovnako ako doteraz. Kód na PIN má 8 číslic, platí 24 hodín, po 5 chybných
--     pokusoch zanikne; vráti sa správcovi jediný raz (nikde sa neukladá v čitateľnej podobe).
--   * PIN, kód ani kľúč zariadenia sa nezapisujú do audit_log, logov ani chýb. Neúspešné prihlásenie zapíše do audit_log len kiosk (bez čísla a bez PIN-u).
--   * Razenie PIN-om dostane čas servera (nie hodiny kiosku), jedna vstupenka platí na jedno razenie, patrí len kiosku, ktorý ju vydal, a v zázname
--     (stĺpec device) má príponu „ · PIN“. Hash reťaz ani overenie razenia z kiosku sa nemenia (kiosk je overené zariadenie ako doteraz).
--   * Nové tabuľky nemajú pre anon ani authenticated žiadne právo; čítanie ide cez kiosk_admin_overview() a my_app_punch().
--
-- Predpoklady: 0024, 0025 a 0026 (a prenos organizácie 0016 až 0021). Opakovateľné (CREATE OR REPLACE, IF NOT EXISTS). Údaje sa nemenia, no ide o zmenu
-- schémy a funkcií, na ktorých beží razenie kartou, takže platí obvyklý postup: záloha (docs/ZALOHA-DATABAZY.md), najprv dev-linux, potom vlastný server.
-- Návrat: 0027_spat_zachranny.sql. Spúšťa sa v SQL editore alebo cez psql, nikdy nie na Lovable Cloud bez súhlasu vlastníka.

DO $predpoklady$
DECLARE def text;
BEGIN
  IF to_regclass('public.kiosks') IS NULL OR to_regclass('public.kiosk_pins') IS NULL OR to_regclass('public.employee_cards') IS NULL
     OR to_regclass('public.punches') IS NULL OR to_regclass('public.profiles') IS NULL OR to_regclass('public.audit_log') IS NULL
     OR to_regclass('public.absence_codes') IS NULL OR to_regclass('public.organizations') IS NULL THEN
    RAISE EXCEPTION '0027: chýbajú tabuľky kiosku (migrácia 0024). Nič sa nezmenilo.';
  END IF;
  IF to_regprocedure('public.kiosk_tap(text, text)') IS NULL OR to_regprocedure('public.kiosk_punch(text, text, text, text, uuid, timestamptz)') IS NULL
     OR to_regprocedure('public.kiosk_pin_set(text, text, text)') IS NULL OR to_regprocedure('public.kiosk_pin_reset(uuid)') IS NULL
     OR to_regprocedure('public.kiosk_sync(text)') IS NULL OR to_regprocedure('public.kiosk_by_key(text)') IS NULL
     OR to_regprocedure('public.kiosk_touch(uuid)') IS NULL OR to_regprocedure('public.kiosk_admin_org()') IS NULL THEN
    RAISE EXCEPTION '0027: chýbajú funkcie kiosku (migrácia 0024). Nič sa nezmenilo.';
  END IF;
  IF to_regprocedure('public.kiosk_admin_overview()') IS NULL THEN
    RAISE EXCEPTION '0027: chýba migrácia 0025 (kiosk_admin_overview). Nič sa nezmenilo.';
  END IF;
  SELECT p.prosrc INTO def FROM pg_proc p WHERE p.oid = 'public.kiosk_admin_overview()'::regprocedure;
  IF def NOT LIKE '%revoked_cards%' THEN
    RAISE EXCEPTION '0027: chýba migrácia 0026 (zrušené karty v kiosk_admin_overview). Nič sa nezmenilo.';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_attribute a WHERE a.attrelid = 'public.punches'::regclass AND a.attname = 'voided_at' AND NOT a.attisdropped) THEN
    RAISE EXCEPTION '0027: chýba punches.voided_at (migrácia 0006). Nič sa nezmenilo.';
  END IF;
  IF to_regprocedure('extensions.gen_random_bytes(integer)') IS NULL OR to_regprocedure('extensions.crypt(text, text)') IS NULL
     OR to_regprocedure('extensions.gen_salt(text, integer)') IS NULL THEN
    RAISE EXCEPTION '0027: chýba rozšírenie pgcrypto v schéme extensions. Nič sa nezmenilo.';
  END IF;
  IF to_regprocedure('org_transfer.spec()') IS NULL OR to_regprocedure('org_transfer.import_refs()') IS NULL
     OR to_regprocedure('org_transfer.drift_cols()') IS NULL OR to_regprocedure('public.org_export_begin(boolean)') IS NULL THEN
    RAISE EXCEPTION '0027: chýba prenos organizácie (migrácie 0016 až 0021). Nič sa nezmenilo.';
  END IF;
END
$predpoklady$;

-- ===================================================================================================== 1. tabuľky a stĺpce
CREATE TABLE IF NOT EXISTS public.kiosk_org_options (
  organization_id uuid PRIMARY KEY REFERENCES public.organizations(id) ON DELETE CASCADE,
  app_punch_default boolean NOT NULL DEFAULT true,
  app_punch_default_changed_at timestamptz NOT NULL DEFAULT now(),
  pin_login boolean NOT NULL DEFAULT false,
  changed_at timestamptz NOT NULL DEFAULT now(),
  changed_by uuid
);

CREATE TABLE IF NOT EXISTS public.employee_punch_options (
  user_id uuid PRIMARY KEY REFERENCES public.profiles(id) ON DELETE CASCADE,
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  app_punch boolean NOT NULL,
  changed_at timestamptz NOT NULL DEFAULT now(),
  changed_by uuid
);
CREATE INDEX IF NOT EXISTS employee_punch_options_org ON public.employee_punch_options (organization_id);

CREATE TABLE IF NOT EXISTS public.kiosk_pin_invites (
  user_id uuid PRIMARY KEY REFERENCES public.profiles(id) ON DELETE CASCADE,
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  code_hash text NOT NULL,
  expires_at timestamptz NOT NULL,
  fail_n int NOT NULL DEFAULT 0,
  created_at timestamptz NOT NULL DEFAULT now(),
  created_by uuid
);
CREATE INDEX IF NOT EXISTS kiosk_pin_invites_org ON public.kiosk_pin_invites (organization_id);

CREATE TABLE IF NOT EXISTS public.kiosk_logins (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  kiosk_id uuid NOT NULL REFERENCES public.kiosks(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  method text NOT NULL CHECK (method IN ('pin', 'phone')),
  created_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL,
  used_at timestamptz
);
CREATE INDEX IF NOT EXISTS kiosk_logins_kiosk_user ON public.kiosk_logins (kiosk_id, user_id);
CREATE INDEX IF NOT EXISTS kiosk_logins_org ON public.kiosk_logins (organization_id);

ALTER TABLE public.kiosk_pins ADD COLUMN IF NOT EXISTS fail_n int NOT NULL DEFAULT 0, ADD COLUMN IF NOT EXISTS locked_until timestamptz;
ALTER TABLE public.kiosks ADD COLUMN IF NOT EXISTS pin_fail_n int NOT NULL DEFAULT 0, ADD COLUMN IF NOT EXISTS pin_fail_since timestamptz;

-- Práva: nové tabuľky bez akéhokoľvek práva pre anon a authenticated (Supabase im ich dáva automaticky, tu sa odoberú). Nové stĺpce kiosks a kiosk_pins
-- ostávajú pre klienta skryté, lebo ich právo SELECT je z 0024 vymenované po stĺpcoch.
ALTER TABLE public.kiosk_org_options ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.employee_punch_options ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.kiosk_pin_invites ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.kiosk_logins ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.kiosk_org_options, public.employee_punch_options, public.kiosk_pin_invites, public.kiosk_logins FROM PUBLIC, anon, authenticated;
GRANT ALL ON public.kiosk_org_options, public.employee_punch_options, public.kiosk_pin_invites, public.kiosk_logins TO service_role;

-- ===================================================================================================== 2. pomocné funkcie (klient ich nevolá)
-- Smie zamestnancovi platiť razenie z aplikácie v čase _at? Riadok zamestnanca prebíja predvolenú hodnotu organizácie; chýbajúca organizácia
-- alebo riadok = áno. Po vypnutí platí „odkladná lehota“: razenie s časom pred prepnutím (napr. z offline fronty) sa ešte prijme.
CREATE OR REPLACE FUNCTION public.app_punch_allowed(_user uuid, _at timestamptz DEFAULT now()) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE o record; d record; at_t timestamptz := COALESCE(_at, now());
BEGIN
  SELECT x.app_punch, x.changed_at INTO o FROM public.employee_punch_options x WHERE x.user_id = _user;
  IF FOUND THEN RETURN o.app_punch OR at_t < o.changed_at; END IF;
  SELECT z.app_punch_default, z.app_punch_default_changed_at INTO d
    FROM public.kiosk_org_options z JOIN public.profiles p ON p.organization_id = z.organization_id WHERE p.id = _user;
  IF NOT FOUND THEN RETURN true; END IF;
  RETURN d.app_punch_default OR at_t < d.app_punch_default_changed_at;
END $$;

-- Pre prihláseného zamestnanca: smie mu platiť razenie z aplikácie práve teraz? (bez odkladnej lehoty). Bez prihlásenia = áno.
CREATE OR REPLACE FUNCTION public.my_app_punch() RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT CASE WHEN auth.uid() IS NULL THEN true ELSE public.app_punch_allowed(auth.uid(), now()) END
$$;

-- Príliš jednoduchý PIN: samé rovnaké číslice, súvislý rad hore alebo dole, zhoda s osobným číslom alebo s jeho začiatkom či koncom.
CREATE OR REPLACE FUNCTION public.kiosk_pin_weak(_pin text, _sap text) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = '' AS $$
  SELECT _pin ~ '^(.)\1*$'
      OR position(_pin IN '0123456789') > 0
      OR position(_pin IN '9876543210') > 0
      OR (_sap IS NOT NULL AND length(_pin) <= length(_sap)
          AND (_sap = _pin OR right(_sap, length(_pin)) = _pin OR left(_sap, length(_pin)) = _pin))
$$;

-- Limit chýb na kiosk: pevné okno 10 minút, najviac 10 chýb.
CREATE OR REPLACE FUNCTION public.kiosk_pin_blocked(_kiosk uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT EXISTS (SELECT 1 FROM public.kiosks k WHERE k.id = _kiosk AND k.pin_fail_n >= 10 AND k.pin_fail_since > now() - interval '10 minutes')
$$;

-- Zapíše neúspešný pokus kiosku (počítadlo a záznam v audit_log bez čísla zamestnanca a bez PIN-u).
CREATE OR REPLACE FUNCTION public.kiosk_pin_failed(_kiosk uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  UPDATE public.kiosks k
     SET pin_fail_n = CASE WHEN k.pin_fail_since IS NULL OR k.pin_fail_since <= now() - interval '10 minutes' THEN 1 ELSE k.pin_fail_n + 1 END,
         pin_fail_since = CASE WHEN k.pin_fail_since IS NULL OR k.pin_fail_since <= now() - interval '10 minutes' THEN now() ELSE k.pin_fail_since END
   WHERE k.id = _kiosk;
  INSERT INTO public.audit_log (actor, action, target, details) VALUES (NULL, 'kiosk.pin_failed', _kiosk::text, '{}'::jsonb);
END $$;

-- Posledné razenie dňa (bez zneplatnených) v tvare, ktorý kiosk už pozná z kiosk_tap.
CREATE OR REPLACE FUNCTION public.kiosk_last_punch(_uid uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT jsonb_build_object('direction', x.direction, 'code', x.code,
           'client_time', to_char(x.client_time AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'))
    FROM public.punches x
   WHERE x.user_id = _uid AND x.voided_at IS NULL
     AND x.client_time >= date_trunc('day', now() AT TIME ZONE 'Europe/Bratislava') AT TIME ZONE 'Europe/Bratislava'
   ORDER BY x.client_time DESC, x.id DESC LIMIT 1
$$;

-- Zápis voľby „razenie z aplikácie“ pre zoznam zamestnancov organizácie (volajú ho funkcie správcu); vráti počet dotknutých riadkov.
CREATE OR REPLACE FUNCTION public.app_punch_apply(_org uuid, _users uuid[], _allowed boolean, _actor uuid) RETURNS int
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE n int;
BEGIN
  INSERT INTO public.employee_punch_options AS o (user_id, organization_id, app_punch, changed_at, changed_by)
  SELECT p.id, _org, _allowed, now(), _actor FROM public.profiles p WHERE p.organization_id = _org AND p.id = ANY (_users)
  ON CONFLICT (user_id) DO UPDATE
     SET app_punch = EXCLUDED.app_punch, changed_by = EXCLUDED.changed_by,
         changed_at = CASE WHEN o.app_punch IS DISTINCT FROM EXCLUDED.app_punch THEN now() ELSE o.changed_at END
   WHERE o.organization_id = _org;
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN n;
END $$;

-- ===================================================================================================== 3. zmeny existujúcich funkcií kiosku
-- kiosk_sync: odpoveď má navyše `pin_login`; ostatné polia ako v 0024.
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

-- kiosk_tap: ako v 0024, ale posledné razenie dňa ignoruje zneplatnené a odpoveď pri známej karte má `has_pin`.
CREATE OR REPLACE FUNCTION public.kiosk_tap(_key text, _fp text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE k public.kiosks; uid uuid; sap text; cl public.card_claims; new_code text; tries int := 0;
BEGIN
  k := public.kiosk_by_key(_key);
  IF _fp IS NULL OR _fp !~ '^[0-9a-f]{64}$' THEN RAISE EXCEPTION 'Neplatný odtlačok karty'; END IF;
  PERFORM public.kiosk_touch(k.id);
  SELECT c.user_id, p.sap_id INTO uid, sap FROM public.employee_cards c JOIN public.profiles p ON p.id = c.user_id
   WHERE c.organization_id = k.organization_id AND c.card_fp = _fp AND c.status = 'active';
  IF uid IS NOT NULL THEN
    RETURN jsonb_build_object('known', true, 'sap_id', sap, 'last_punch', public.kiosk_last_punch(uid),
                              'has_pin', EXISTS (SELECT 1 FROM public.kiosk_pins x WHERE x.user_id = uid));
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

-- kiosk_pin_set: PIN pre držiteľa karty, len ak ešte žiadny nemá. Nový PIN má 6 až 8 číslic a nesmie byť triviálny. Otvorený kód na PIN zaniká.
CREATE OR REPLACE FUNCTION public.kiosk_pin_set(_key text, _fp text, _pin text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE k public.kiosks; uid uuid; sap text; n int;
BEGIN
  k := public.kiosk_by_key(_key);
  IF _fp IS NULL OR _fp !~ '^[0-9a-f]{64}$' THEN RETURN jsonb_build_object('result', 'bad_request'); END IF;
  IF _pin IS NULL OR _pin !~ '^[0-9]{6,8}$' THEN RETURN jsonb_build_object('result', 'bad_pin'); END IF;
  SELECT c.user_id, p.sap_id INTO uid, sap FROM public.employee_cards c JOIN public.profiles p ON p.id = c.user_id
   WHERE c.organization_id = k.organization_id AND c.card_fp = _fp AND c.status = 'active';
  IF uid IS NULL THEN RETURN jsonb_build_object('result', 'unknown_card'); END IF;
  IF public.kiosk_pin_weak(_pin, sap) THEN RETURN jsonb_build_object('result', 'bad_pin'); END IF;
  INSERT INTO public.kiosk_pins (user_id, organization_id, pin_hash)
  VALUES (uid, k.organization_id, extensions.crypt(_pin, extensions.gen_salt('bf', 10))) ON CONFLICT (user_id) DO NOTHING;
  GET DIAGNOSTICS n = ROW_COUNT;
  IF n = 0 THEN RETURN jsonb_build_object('result', 'already_set'); END IF;
  DELETE FROM public.kiosk_pin_invites i WHERE i.user_id = uid;
  INSERT INTO public.audit_log (actor, action, target, details) VALUES (uid, 'kiosk.pin_set', uid::text, jsonb_build_object('kiosk_id', k.id));
  RETURN jsonb_build_object('result', 'ok');
END $$;

-- kiosk_pin_reset: správca zruší PIN aj otvorený kód; zamestnanec dostane nový kód alebo si nastaví PIN kartou. Zrušenie PIN-u zároveň odomkne
-- zámok (riadok s počítadlom zanikne).
CREATE OR REPLACE FUNCTION public.kiosk_pin_reset(_user uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE org uuid := public.kiosk_admin_org(); n int; m int;
BEGIN
  DELETE FROM public.kiosk_pins x WHERE x.user_id = _user AND x.organization_id = org;
  GET DIAGNOSTICS n = ROW_COUNT;
  DELETE FROM public.kiosk_pin_invites x WHERE x.user_id = _user AND x.organization_id = org;
  GET DIAGNOSTICS m = ROW_COUNT;
  IF n = 0 AND m = 0 THEN RAISE EXCEPTION 'Zamestnanec nemá nastavený kiosk PIN'; END IF;
  INSERT INTO public.audit_log (actor, action, target, details)
  VALUES (auth.uid(), 'kiosk.pin_reset', _user::text, jsonb_build_object('had_pin', n > 0, 'had_invite', m > 0));
END $$;

-- ===================================================================================================== 4. nové funkcie pre kiosk (neprihlásený klient s kľúčom zariadenia)
-- Prihlásenie osobným číslom a PIN-om. Vráti {result:'ok', login_id, sap_id, last_punch, expires_at} alebo {result:'bad_login'} (jediná odpoveď
-- na každý neúspech), {result:'disabled'} (organizácia ho nezapla) alebo {result:'bad_request'} (zlý tvar vstupu, chyba klienta).
-- Prihlásiť sa PIN-om môže len zamestnanec s vypnutým razením z aplikácie a s nastaveným PIN-om.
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

-- Razenie po prihlásení PIN-om: jedna vstupenka = jedno razenie, čas razenia je čas servera. Bezpečne opakovateľné (client_uuid): rovnaké razenie
-- zopakované po výpadku siete vráti `duplicate`. Výsledky: ok, duplicate, bad_request, bad_code, closed_month, expired, not_valid.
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

-- Prvý PIN pre človeka, ktorému správca vydal jednorazový kód (kiosk_pin_invite). Vráti {result:'ok'}, {result:'bad_pin'} (príliš jednoduchý alebo zlý
-- tvar PIN-u; nepočíta sa ako pokus o kód), {result:'bad_login'} (jediná odpoveď na neznáme číslo, zlý, vypršaný či minutý kód),
-- {result:'disabled'} alebo {result:'bad_request'}. Po 5 chybných pokusoch o kód pozvánka zanikne.
CREATE OR REPLACE FUNCTION public.kiosk_pin_enroll(_key text, _sap text, _code text, _pin text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE k public.kiosks; uid uuid; inv public.kiosk_pin_invites; found_inv boolean := false; code_ok boolean;
BEGIN
  k := public.kiosk_by_key(_key);
  IF _sap IS NULL OR _sap !~ '^[0-9]{7,8}$' OR _code IS NULL OR _code !~ '^[0-9]{8}$' OR _pin IS NULL OR _pin !~ '^[0-9]{6,8}$' THEN
    RETURN jsonb_build_object('result', 'bad_request');
  END IF;
  IF NOT COALESCE((SELECT o.pin_login FROM public.kiosk_org_options o WHERE o.organization_id = k.organization_id), false) THEN
    RETURN jsonb_build_object('result', 'disabled');
  END IF;
  PERFORM public.kiosk_touch(k.id);
  IF public.kiosk_pin_blocked(k.id) THEN RETURN jsonb_build_object('result', 'bad_login'); END IF;
  IF public.kiosk_pin_weak(_pin, _sap) THEN RETURN jsonb_build_object('result', 'bad_pin'); END IF;
  SELECT p.id INTO uid FROM public.profiles p WHERE p.organization_id = k.organization_id AND p.sap_id = _sap;
  IF uid IS NOT NULL THEN
    SELECT * INTO inv FROM public.kiosk_pin_invites i WHERE i.user_id = uid FOR UPDATE;
    found_inv := FOUND;
  END IF;
  IF NOT found_inv OR inv.expires_at <= now() OR inv.fail_n >= 5 OR EXISTS (SELECT 1 FROM public.kiosk_pins x WHERE x.user_id = uid) THEN
    PERFORM extensions.crypt(_code, extensions.gen_salt('bf', 10));
    PERFORM public.kiosk_pin_failed(k.id);
    RETURN jsonb_build_object('result', 'bad_login');
  END IF;
  code_ok := extensions.crypt(_code, inv.code_hash) = inv.code_hash;
  IF NOT code_ok THEN
    IF inv.fail_n + 1 >= 5 THEN
      DELETE FROM public.kiosk_pin_invites i WHERE i.user_id = uid;
    ELSE
      UPDATE public.kiosk_pin_invites i SET fail_n = i.fail_n + 1 WHERE i.user_id = uid;
    END IF;
    PERFORM public.kiosk_pin_failed(k.id);
    RETURN jsonb_build_object('result', 'bad_login');
  END IF;
  INSERT INTO public.kiosk_pins (user_id, organization_id, pin_hash)
  VALUES (uid, k.organization_id, extensions.crypt(_pin, extensions.gen_salt('bf', 10))) ON CONFLICT (user_id) DO NOTHING;
  DELETE FROM public.kiosk_pin_invites i WHERE i.user_id = uid;
  INSERT INTO public.audit_log (actor, action, target, details) VALUES (uid, 'kiosk.pin_set', uid::text, jsonb_build_object('kiosk_id', k.id, 'via', 'invite'));
  RETURN jsonb_build_object('result', 'ok');
END $$;

-- ===================================================================================================== 5. nové funkcie pre správcu
-- Jednorazový kód na prvý PIN pre zamestnanca bez PIN-u (napr. nový zamestnanec bez karty). Kód (8 číslic, platí 24 hodín) sa vráti jediný raz;
-- uložený je len jeho odtlačok. Nový kód nahradí predošlý. Správca ho odovzdá osobne.
CREATE OR REPLACE FUNCTION public.kiosk_pin_invite(_user uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE org uuid := public.kiosk_admin_org(); target_sap text; code text; exp timestamptz := now() + interval '24 hours';
BEGIN
  SELECT p.sap_id INTO target_sap FROM public.profiles p WHERE p.id = _user AND p.organization_id = org;
  IF NOT FOUND THEN RAISE EXCEPTION 'Zamestnanec neexistuje v tejto organizácii'; END IF;
  IF target_sap IS NULL THEN RAISE EXCEPTION 'Zamestnanec nemá osobné číslo'; END IF;
  IF EXISTS (SELECT 1 FROM public.kiosk_pins x WHERE x.user_id = _user) THEN RAISE EXCEPTION 'Zamestnanec už má kiosk PIN. Najprv ho zrušte.'; END IF;
  code := lpad(((('x' || encode(extensions.gen_random_bytes(5), 'hex'))::bit(40)::bigint) % 100000000)::text, 8, '0');
  INSERT INTO public.kiosk_pin_invites (user_id, organization_id, code_hash, expires_at, fail_n, created_at, created_by)
  VALUES (_user, org, extensions.crypt(code, extensions.gen_salt('bf', 10)), exp, 0, now(), auth.uid())
  ON CONFLICT (user_id) DO UPDATE SET code_hash = EXCLUDED.code_hash, expires_at = EXCLUDED.expires_at, fail_n = 0,
                                      created_at = EXCLUDED.created_at, created_by = EXCLUDED.created_by;
  INSERT INTO public.audit_log (actor, action, target, details) VALUES (auth.uid(), 'kiosk.pin_invited', _user::text, '{}'::jsonb);
  RETURN jsonb_build_object('code', code, 'expires_at', to_char(exp AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'));
END $$;

-- Voľba „razenie z aplikácie“ pre jedného zamestnanca.
CREATE OR REPLACE FUNCTION public.app_punch_set(_user uuid, _allowed boolean) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE org uuid := public.kiosk_admin_org();
BEGIN
  IF _allowed IS NULL THEN RAISE EXCEPTION 'Neplatná hodnota'; END IF;
  IF public.app_punch_apply(org, ARRAY[_user], _allowed, auth.uid()) = 0 THEN RAISE EXCEPTION 'Zamestnanec neexistuje v tejto organizácii'; END IF;
  INSERT INTO public.audit_log (actor, action, target, details) VALUES (auth.uid(), 'employee.app_punch_set', _user::text, jsonb_build_object('allowed', _allowed));
END $$;

-- Voľba „razenie z aplikácie“ pre zoznam zamestnancov (najviac 500) jedným krokom; ak niekto nie je v organizácii, nezmení sa nič.
CREATE OR REPLACE FUNCTION public.app_punch_set_many(_users uuid[], _allowed boolean) RETURNS int
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE org uuid := public.kiosk_admin_org(); want int; have int; n int;
BEGIN
  IF _allowed IS NULL THEN RAISE EXCEPTION 'Neplatná hodnota'; END IF;
  IF _users IS NULL OR cardinality(_users) = 0 OR cardinality(_users) > 500 THEN RAISE EXCEPTION 'Zoznam zamestnancov musí mať 1 až 500 položiek'; END IF;
  SELECT count(DISTINCT u) INTO want FROM unnest(_users) u;
  SELECT count(*) INTO have FROM public.profiles p WHERE p.organization_id = org AND p.id = ANY (_users);
  IF want <> have THEN RAISE EXCEPTION 'Niektorý zamestnanec neexistuje v tejto organizácii. Nič sa nezmenilo.'; END IF;
  n := public.app_punch_apply(org, _users, _allowed, auth.uid());
  INSERT INTO public.audit_log (actor, action, target, details) VALUES (auth.uid(), 'employee.app_punch_set_many', org::text, jsonb_build_object('allowed', _allowed, 'count', n));
  RETURN n;
END $$;

-- Núdzovo: razenie z aplikácie sa zapne všetkým v organizácii (aj predvolená hodnota organizácie). Vráti počet zamestnancov.
CREATE OR REPLACE FUNCTION public.app_punch_enable_all() RETURNS int
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE org uuid := public.kiosk_admin_org(); n int;
BEGIN
  INSERT INTO public.kiosk_org_options AS o (organization_id, app_punch_default, app_punch_default_changed_at, changed_at, changed_by)
  VALUES (org, true, now(), now(), auth.uid())
  ON CONFLICT (organization_id) DO UPDATE
     SET app_punch_default = true, changed_at = now(), changed_by = auth.uid(),
         app_punch_default_changed_at = CASE WHEN o.app_punch_default THEN o.app_punch_default_changed_at ELSE now() END;
  n := public.app_punch_apply(org, ARRAY(SELECT p.id FROM public.profiles p WHERE p.organization_id = org), true, auth.uid());
  INSERT INTO public.audit_log (actor, action, target, details) VALUES (auth.uid(), 'employee.app_punch_enable_all', org::text, jsonb_build_object('count', n));
  RETURN n;
END $$;

-- Voľby organizácie: NULL = nemeniť. _app_punch_default = predvolená hodnota „razenie z aplikácie“ pre zamestnancov bez vlastného riadku,
-- _pin_login = zapnúť či vypnúť prihlásenie PIN-om na kioskoch.
CREATE OR REPLACE FUNCTION public.kiosk_org_options_set(_app_punch_default boolean DEFAULT NULL, _pin_login boolean DEFAULT NULL) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE org uuid := public.kiosk_admin_org();
BEGIN
  IF _app_punch_default IS NULL AND _pin_login IS NULL THEN RAISE EXCEPTION 'Nič na zmenu'; END IF;
  INSERT INTO public.kiosk_org_options AS o (organization_id, app_punch_default, pin_login, changed_by)
  VALUES (org, COALESCE(_app_punch_default, true), COALESCE(_pin_login, false), auth.uid())
  ON CONFLICT (organization_id) DO UPDATE
     SET app_punch_default = COALESCE(_app_punch_default, o.app_punch_default),
         app_punch_default_changed_at = CASE WHEN _app_punch_default IS NOT NULL AND _app_punch_default IS DISTINCT FROM o.app_punch_default THEN now()
                                             ELSE o.app_punch_default_changed_at END,
         pin_login = COALESCE(_pin_login, o.pin_login), changed_at = now(), changed_by = auth.uid();
  INSERT INTO public.audit_log (actor, action, target, details)
  VALUES (auth.uid(), 'kiosk.options_set', org::text, jsonb_build_object('app_punch_default', _app_punch_default, 'pin_login', _pin_login));
END $$;

-- ===================================================================================================== 6. prehľad pre správcu (rozšírenie funkcie z 0025 a 0026)
-- Staré polia (kiosks, cards, revoked_cards, pin_users) ostávajú bez zmeny. Nové: options, punch_options (len riadky s vlastnou voľbou), pin_locked
-- (zamestnanci so zámkom PIN-u), pin_invites (otvorené kódy na PIN, bez kódov).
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
        FROM (SELECT x.user_id FROM public.kiosk_pins x WHERE x.organization_id = org ORDER BY x.user_id LIMIT 1000) p), '[]'::jsonb),
    'options', COALESCE((
      SELECT jsonb_build_object('app_punch_default', o.app_punch_default, 'pin_login', o.pin_login)
        FROM public.kiosk_org_options o WHERE o.organization_id = org),
      jsonb_build_object('app_punch_default', true, 'pin_login', false)),
    'punch_options', COALESCE((
      SELECT jsonb_agg(jsonb_build_object('user_id', e.user_id, 'app_punch', e.app_punch, 'changed_at', e.changed_at) ORDER BY e.user_id)
        FROM (SELECT x.user_id, x.app_punch, x.changed_at FROM public.employee_punch_options x
               WHERE x.organization_id = org ORDER BY x.user_id LIMIT 2000) e), '[]'::jsonb),
    'pin_locked', COALESCE((
      SELECT jsonb_agg(jsonb_build_object('user_id', l.user_id, 'until_reset', l.until_reset) ORDER BY l.user_id)
        FROM (SELECT x.user_id, x.fail_n >= 15 AS until_reset FROM public.kiosk_pins x
               WHERE x.organization_id = org AND (x.fail_n >= 15 OR x.locked_until > now()) ORDER BY x.user_id LIMIT 1000) l), '[]'::jsonb),
    'pin_invites', COALESCE((
      SELECT jsonb_agg(jsonb_build_object('user_id', i.user_id, 'expires_at', i.expires_at) ORDER BY i.user_id)
        FROM (SELECT x.user_id, x.expires_at FROM public.kiosk_pin_invites x
               WHERE x.organization_id = org AND x.expires_at > now() AND x.fail_n < 5 ORDER BY x.user_id LIMIT 1000) i), '[]'::jsonb));
END $$;

-- ===================================================================================================== 7. práva na funkcie
-- Interné funkcie nikto okrem service_role; kiosk_* pre kiosk aj prihláseného (kiosk môže bežať v prehliadači s prihlásením); správcovské len prihlásení.
-- app_punch_allowed zatiaľ len service_role (zamestnanec by cez ňu mohol zisťovať voľbu cudzieho zamestnanca); pri vynútení na serveri v samostatnom PR
-- sa jej právo a vstup upravia spolu s politikou na punches.
REVOKE ALL ON FUNCTION public.app_punch_allowed(uuid, timestamptz), public.kiosk_pin_weak(text, text), public.kiosk_pin_blocked(uuid), public.kiosk_pin_failed(uuid),
  public.kiosk_last_punch(uuid), public.app_punch_apply(uuid, uuid[], boolean, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.app_punch_allowed(uuid, timestamptz), public.kiosk_pin_weak(text, text), public.kiosk_pin_blocked(uuid), public.kiosk_pin_failed(uuid),
  public.kiosk_last_punch(uuid), public.app_punch_apply(uuid, uuid[], boolean, uuid) TO service_role;
REVOKE ALL ON FUNCTION public.kiosk_pin_login(text, text, text), public.kiosk_login_punch(text, uuid, text, text, uuid), public.kiosk_pin_enroll(text, text, text, text),
  public.my_app_punch(), public.kiosk_pin_invite(uuid), public.app_punch_set(uuid, boolean), public.app_punch_set_many(uuid[], boolean),
  public.app_punch_enable_all(), public.kiosk_org_options_set(boolean, boolean) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.kiosk_pin_login(text, text, text), public.kiosk_login_punch(text, uuid, text, text, uuid), public.kiosk_pin_enroll(text, text, text, text) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.my_app_punch(), public.kiosk_pin_invite(uuid), public.app_punch_set(uuid, boolean), public.app_punch_set_many(uuid[], boolean),
  public.app_punch_enable_all(), public.kiosk_org_options_set(boolean, boolean) TO authenticated;
-- Funkcie, ktoré sa tu len nahradili (kiosk_sync, kiosk_tap, kiosk_pin_set, kiosk_pin_reset, kiosk_admin_overview), si ponechávajú práva z 0024 až 0026
-- (CREATE OR REPLACE práva nemení); test to overuje porovnaním pred a po migrácii.

-- ===================================================================================================== 8. prenos organizácie
-- Nové tabuľky idú s organizáciou (poradie = poradie vkladania: po profiloch a kioskoch). Ostatné riadky zoznamu sú bez zmeny z 0024.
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

-- Kontrola „údaje sa od exportu zmenili“ nesleduje samovoľne sa meniace počítadlá: kiosks.last_seen_at (ako v 0024), kiosks.pin_fail_n a pin_fail_since,
-- kiosk_pins.fail_n a locked_until. Tabuľka kiosk_logins (90-sekundové vstupenky) sa v kontrole zmien nesleduje vôbec (pozri org_export_begin nižšie).
CREATE OR REPLACE FUNCTION org_transfer.drift_cols() RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
  SELECT jsonb_object_agg(s.rel, (SELECT jsonb_agg(a.attname::text ORDER BY a.attnum)
                                  FROM pg_attribute a
                                  WHERE a.attrelid = s.rel::regclass AND a.attnum > 0 AND NOT a.attisdropped
                                    AND NOT ((s.rel = 'public.devices' AND a.attname IN ('last_seen_at', 'pairing_code', 'pairing_expires_at'))
                                          OR (s.rel = 'public.kiosks' AND a.attname IN ('last_seen_at', 'pin_fail_n', 'pin_fail_since'))
                                          OR (s.rel = 'public.kiosk_pins' AND a.attname IN ('fail_n', 'locked_until'))
                                          OR (s.rel = 'public.organizations' AND a.attname = 'is_test'))))
  FROM org_transfer.spec() s WHERE s.rel <> 'public.audit_log'
$$;

-- Oprava org_export_begin: odtlačok na zisťovanie zmien od exportu sa v 0016 prepočítaval s vynechanými stĺpcami len pre devices a organizations
-- (ostatné tabuľky sa preberali z hlavného odtlačku so všetkými stĺpcami), kým kontrola po exporte (drift_cols) vynecháva aj stĺpce iných tabuliek.
-- Pri tabuľke kiosks (0024) preto kontrola hlásila zmenu vždy, aj keď sa nič nezmenilo. Teraz sa rovnako prepočítajú aj kiosks a kiosk_pins a kiosk_logins sa
-- z odtlačku vynechá. Zmena je v dvoch riadkoch funkcie; ak má funkcia v tejto databáze inú podobu, migrácia sa zastaví a nič nezmení.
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
  IF position(new1 IN def) > 0 AND position(new2 IN def) > 0 THEN RETURN; END IF;
  IF position(old1 IN def) = 0 OR position(old1 IN substr(def, position(old1 IN def) + 1)) > 0
     OR position(old2 IN def) = 0 OR position(old2 IN substr(def, position(old2 IN def) + 1)) > 0 THEN
    RAISE EXCEPTION '0027: org_export_begin má v tejto databáze inú podobu, než sa očakávalo (migrácia 0016). Nič sa nezmenilo; pošlite výpis pg_get_functiondef(''public.org_export_begin(boolean)''::regprocedure).';
  END IF;
  EXECUTE replace(replace(def, old1, new1), old2, new2);
END
$patch$;

NOTIFY pgrst, 'reload schema';

-- Kontrola po spustení (každý riadok má vrátiť true):
--   SELECT cardinality(org_transfer.uncovered_tables()) = 0 AND cardinality(org_transfer.import_unclassified()) = 0;
--   SELECT NOT has_function_privilege('anon', 'public.kiosk_pin_invite(uuid)', 'EXECUTE') AND has_function_privilege('anon', 'public.kiosk_pin_login(text, text, text)', 'EXECUTE');
--   SELECT NOT has_table_privilege('anon', 'public.kiosk_logins', 'SELECT') AND NOT has_table_privilege('authenticated', 'public.kiosk_pin_invites', 'SELECT');
--   SELECT position('kiosk_logins' IN pg_get_functiondef('public.org_export_begin(boolean)'::regprocedure)) > 0;
