-- Migrácia 0024: model kiosku (karty zamestnancov, zariadenie kiosku, razenie z kiosku).
-- Návrh: claude/navrh-model-kiosku-12-12-2026.md v projekte. Rozhodnuté 12. 12. 2026: kiosk nemá účet, v každom volaní posiela kľúč zariadenia;
-- odtlačok karty počíta kiosk (UID sa na server nikdy nedostane); zrušená karta platí pre razenie, ak platila v čase razenia; etapa 1 = karty,
-- razenie a nastavenie kiosk PIN-u (prihlásenie PIN-om a „Môj mesiac“ na kiosku prídu v ďalšej etape).
--
-- Čo táto migrácia robí:
--   1. Nové tabuľky: kiosks (zariadenia kioskov), organization_card_keys (kľúč organizácie na odtlačky kariet), employee_cards (karty), card_claims
--      (neznáma karta čakajúca na priradenie), kiosk_pins (odtlačok kiosk PIN-u). Všetky majú zapnuté RLS, klient do nich nezapisuje; čítať
--      smie len správca organizácie (kiosky), zamestnanec a jeho vedúci (karty bez odtlačku) a zamestnanec/správca (PIN: len že existuje).
--   2. Nový stĺpec punches.kiosk_id (kiosk, z ktorého razenie prišlo) a spúšťač punches_chain s jednou novou vetvou: razenie z kiosku je
--      „overené“ (device_verification = 'verified', kiosk je schválené zariadenie organizácie), device_id ostáva prázdny.
--   3. Funkcie pre kiosk (volá ich neprihlásený klient, kľúč zariadenia je v každom volaní): kiosk_register, kiosk_sync, kiosk_tap, kiosk_punch,
--      kiosk_pin_set. Funkcie pre správcu: kiosk_approve, kiosk_revoke, card_assign, card_revoke, kiosk_pin_reset.
--   4. Prenos organizácie: nové tabuľky sú v org_transfer.spec(), ich odkazy v org_transfer.import_refs(), kontrola importu pozná druh odkazu
--      „kiosk“ (org_import_check) a kontrola „údaje sa od exportu zmenili“ nesleduje kiosks.last_seen_at (org_transfer.drift_cols).
--
-- Čo sa NEMENÍ: vzorec hash reťaze (AGENTS.md pravidlo 4), stĺpce a hodnoty device_verification, contract/ a export razení, politiky na punches,
-- práva na punches, razenia zamestnancov z terminálu, zariadenia zamestnancov (devices). Razenie z kiosku je zapísané ako source = 'terminal',
-- device = 'kiosk: <názov>', takže ho dnešný export a výpočet vidia ako každé iné razenie.
--
-- Bezpečnosť:
--   * kiosk_id v punches nikdy nepríde od klienta: spúšťač ho vždy najprv vynuluje a prevezme ho len z premennej dochs.kiosk_id, ktorú v rámci
--     jednej transakcie nastaví výlučne kiosk_punch po overení kľúča a karty. Oprávnenia na punches sú nastavené na celú tabuľku, preto sa stĺpec
--     nedá chrániť odobratím práva; ochrana je v spúšťači (a UPDATE/DELETE na punches nedovoľuje žiadna politika).
--   * Funkcie pre kiosk majú pevný search_path, vracajú pri zlom, zrušenom alebo neschválenom kľúči vždy tú istú chybu a nezapisujú do audit_log
--     ani UID, ani odtlačok karty, ani PIN. Kľúč zariadenia sa hashuje na serveri a zahodí.
--   * Strop na čakajúce kiosky (20), otvorené kódy na kiosk (10), aktívne kiosky v organizácii (10); 10 neúspešných párovaní za hodinu zamkne
--     správcu na hodinu. Čas razenia z kiosku musí byť najviac 14 dní v minulosti a 10 minút v budúcnosti.
--   * Odtlačok kiosk PIN-u je soľený pomalý (bcrypt cez pgcrypto). Krátky číselný PIN sa pri úniku databázy dá aj tak uhádnuť, preto sa v etape 1
--     na nič nepoužíva a overovanie PIN-u (so zámkom po 5 chybách) príde až s prihlásením PIN-om.
--
-- Predpoklady: 0000 až 0022 (vrátane prenosu organizácie 0016 a 0017 a verzií nastavení 0022). Opakovateľné: ak je punches_chain už z tejto migrácie,
-- skript ho len znova zapíše. Pred spustením urobte zálohu (docs/ZALOHA-DATABAZY.md). Návrat: 0024_spat_zachranny.sql.
-- Súkromný balík 0015 (operátorský prenos cez psql) má vlastnú kópiu org_transfer.spec(): po tejto migrácii ho neinštalujte znova.
-- Spúšťa sa v SQL editore alebo cez psql, nikdy nie na Lovable Cloud bez súhlasu vlastníka.

DO $predpoklady$
DECLARE src text;
BEGIN
  IF to_regclass('public.organizations') IS NULL OR to_regclass('public.profiles') IS NULL OR to_regclass('public.punches') IS NULL
     OR to_regclass('public.devices') IS NULL OR to_regclass('public.audit_log') IS NULL OR to_regclass('public.absence_codes') IS NULL
     OR to_regprocedure('public.my_organization()') IS NULL OR to_regprocedure('public.has_role(uuid, public.app_role)') IS NULL
     OR to_regprocedure('public.can_see(uuid)') IS NULL OR to_regprocedure('public.is_closed(uuid, timestamptz)') IS NULL
     OR to_regprocedure('public.new_pairing_code()') IS NULL OR to_regprocedure('public.punches_chain()') IS NULL THEN
    RAISE EXCEPTION '0024: chýbajú objekty aplikácie (migrácie 0000 až 0014). Nič sa nezmenilo.';
  END IF;
  IF to_regprocedure('org_transfer.spec()') IS NULL OR to_regprocedure('org_transfer.import_refs()') IS NULL
     OR to_regprocedure('org_transfer.drift_cols()') IS NULL OR to_regprocedure('public.org_import_check(uuid)') IS NULL THEN
    RAISE EXCEPTION '0024: chýbajú migrácie 0016, 0017 a 0021 (prenos organizácie). Nič sa nezmenilo.';
  END IF;
  IF to_regclass('public.settings_versions') IS NULL OR to_regclass('public.month_closure_snapshots') IS NULL THEN
    RAISE EXCEPTION '0024: chýba migrácia 0022 (verzie nastavení); zoznam tabuliek prenosu v tejto migrácii na nej stavia. Nič sa nezmenilo.';
  END IF;
  IF to_regprocedure('extensions.gen_random_bytes(integer)') IS NULL OR to_regprocedure('extensions.crypt(text, text)') IS NULL THEN
    RAISE EXCEPTION '0024: chýba rozšírenie pgcrypto v schéme extensions. Nič sa nezmenilo.';
  END IF;
  -- punches_chain musí byť v tej podobe, v akej sme ho videli na vlastnom serveri (migrácia 0003), alebo už z tejto migrácie; inú podobu neprepisujeme naslepo.
  SELECT p.prosrc INTO src FROM pg_proc p WHERE p.oid = 'public.punches_chain()'::regprocedure;
  IF src NOT LIKE '%dochs.kiosk_id%' AND md5(regexp_replace(src, '\s+', ' ', 'g')) <> 'ac11bc5a810fa9cec71e5e26abce9f82' THEN
    RAISE EXCEPTION '0024: punches_chain v tejto databáze nie je v očakávanej podobe (migrácia 0003). Nič sa nezmenilo; pošlite výpis pg_get_functiondef(''public.punches_chain''::regproc).';
  END IF;
END
$predpoklady$;

-- ===================================================================================================== 1. tabuľky
-- Zariadenie kiosku. Kiosk nemá účet: pozná ho len odtlačok jeho náhodného kľúča (SHA-256), rovnako ako devices. Čakajúci kiosk nemá organizáciu,
-- priradí mu ju správca zadaním párovacieho kódu, ktorý kiosk ukazuje na obrazovke.
CREATE TABLE IF NOT EXISTS public.kiosks (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid REFERENCES public.organizations(id) ON DELETE CASCADE,
  label text CHECK (label IS NULL OR length(btrim(label)) BETWEEN 1 AND 60),
  name_hint text CHECK (name_hint IS NULL OR length(name_hint) <= 60),
  device_token_hash text NOT NULL UNIQUE CHECK (device_token_hash ~ '^[0-9a-f]{64}$'),
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'active', 'revoked')),
  pairing_code text CHECK (pairing_code IS NULL OR pairing_code ~ '^[0-9]{6}$'),
  pairing_expires_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  approved_by uuid,
  approved_at timestamptz,
  revoked_by uuid,
  revoked_at timestamptz,
  revoke_reason text,
  last_seen_at timestamptz,
  CHECK ((status = 'pending') = (organization_id IS NULL)),
  CHECK (status <> 'active' OR (label IS NOT NULL AND approved_at IS NOT NULL))
);
CREATE UNIQUE INDEX IF NOT EXISTS kiosks_pending_code ON public.kiosks (pairing_code) WHERE status = 'pending';
CREATE INDEX IF NOT EXISTS kiosks_org_status ON public.kiosks (organization_id, status);

-- Kľúč organizácie na odtlačky kariet: card_fp = HMAC-SHA256(card_key, UID). Dostane ho len schválený kiosk (kiosk_sync).
CREATE TABLE IF NOT EXISTS public.organization_card_keys (
  organization_id uuid PRIMARY KEY REFERENCES public.organizations(id) ON DELETE CASCADE,
  card_key text NOT NULL CHECK (card_key ~ '^[0-9a-f]{64}$'),
  created_at timestamptz NOT NULL DEFAULT now()
);

-- Karty. Zrušená karta ostáva v tabuľke (revoked_at), aby sa dalo rozhodnúť, či platila v čase razenia z offline kiosku.
CREATE TABLE IF NOT EXISTS public.employee_cards (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  card_fp text NOT NULL CHECK (card_fp ~ '^[0-9a-f]{64}$'),
  status text NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'revoked')),
  assigned_by uuid,
  assigned_at timestamptz NOT NULL DEFAULT now(),
  revoked_by uuid,
  revoked_at timestamptz,
  CHECK ((status = 'revoked') = (revoked_at IS NOT NULL))
);
CREATE UNIQUE INDEX IF NOT EXISTS employee_cards_active_fp ON public.employee_cards (organization_id, card_fp) WHERE status = 'active';
CREATE INDEX IF NOT EXISTS employee_cards_user ON public.employee_cards (user_id);
CREATE INDEX IF NOT EXISTS employee_cards_fp ON public.employee_cards (organization_id, card_fp);

-- Neznáma karta priložená na kiosku: kiosk dostane šesťmiestny kód a správca ním kartu priradí zamestnancovi (platnosť 15 minút).
CREATE TABLE IF NOT EXISTS public.card_claims (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  kiosk_id uuid NOT NULL REFERENCES public.kiosks(id) ON DELETE CASCADE,
  card_fp text NOT NULL CHECK (card_fp ~ '^[0-9a-f]{64}$'),
  code text NOT NULL CHECK (code ~ '^[0-9]{6}$'),
  status text NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'assigned')),
  created_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL,
  assigned_to uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  assigned_at timestamptz
);
CREATE UNIQUE INDEX IF NOT EXISTS card_claims_open_code ON public.card_claims (organization_id, code) WHERE status = 'open';
CREATE INDEX IF NOT EXISTS card_claims_kiosk ON public.card_claims (kiosk_id, status);

-- Odtlačok kiosk PIN-u (len nastavenie; overovanie príde s prihlásením PIN-om).
CREATE TABLE IF NOT EXISTS public.kiosk_pins (
  user_id uuid PRIMARY KEY REFERENCES public.profiles(id) ON DELETE CASCADE,
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  pin_hash text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

-- Razenia: kiosk, z ktorého prišlo (prázdne pri razeniach z terminálu a z Accessu).
ALTER TABLE public.punches ADD COLUMN IF NOT EXISTS kiosk_id uuid REFERENCES public.kiosks(id);
CREATE INDEX IF NOT EXISTS punches_kiosk_idx ON public.punches (kiosk_id) WHERE kiosk_id IS NOT NULL;

-- ===================================================================================================== 2. práva a RLS
ALTER TABLE public.kiosks ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.organization_card_keys ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.employee_cards ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.card_claims ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.kiosk_pins ENABLE ROW LEVEL SECURITY;
-- Supabase dáva novým tabuľkám práva rolám anon a authenticated; tu ich odoberieme a vrátime len čítanie bezpečných stĺpcov.
REVOKE ALL ON public.kiosks, public.organization_card_keys, public.employee_cards, public.card_claims, public.kiosk_pins FROM PUBLIC, anon, authenticated;
GRANT ALL ON public.kiosks, public.organization_card_keys, public.employee_cards, public.card_claims, public.kiosk_pins TO service_role;
GRANT SELECT (id, organization_id, label, status, created_at, approved_by, approved_at, revoked_by, revoked_at, revoke_reason, last_seen_at)
  ON public.kiosks TO authenticated;
GRANT SELECT (id, organization_id, user_id, status, assigned_by, assigned_at, revoked_by, revoked_at) ON public.employee_cards TO authenticated;
GRANT SELECT (user_id, organization_id, created_at) ON public.kiosk_pins TO authenticated;
DROP POLICY IF EXISTS kiosks_admin_read ON public.kiosks;
CREATE POLICY kiosks_admin_read ON public.kiosks FOR SELECT TO authenticated
  USING (organization_id = public.my_organization() AND public.has_role(auth.uid(), 'admin'));
DROP POLICY IF EXISTS employee_cards_read ON public.employee_cards;
CREATE POLICY employee_cards_read ON public.employee_cards FOR SELECT TO authenticated USING (public.can_see(user_id));
DROP POLICY IF EXISTS kiosk_pins_read ON public.kiosk_pins;
CREATE POLICY kiosk_pins_read ON public.kiosk_pins FOR SELECT TO authenticated
  USING (user_id = auth.uid() OR (organization_id = public.my_organization() AND public.has_role(auth.uid(), 'admin')));

-- ===================================================================================================== 3. spúšťač punches_chain
-- Vzorec hash reťaze, serverový čas, odchýlka hodín, kontrola uzavretého mesiaca a overenie zariadenia zamestnanca sú ako v migrácii 0003.
-- Pribudlo len: (a) kiosk_id sa najprv vynuluje; (b) ak kiosk_punch nastavil dochs.kiosk_id a kiosk je aktívny a v organizácii zamestnanca, razenie je
-- „overené“ (device_id ostáva prázdny, preto sa hash nemení). Neplatná hodnota premennej je chyba, nie tiché prijatie.
CREATE OR REPLACE FUNCTION public.punches_chain()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE last_hash text; dev uuid; kid_txt text; kid uuid;
BEGIN
  IF public.is_closed(NEW.user_id, NEW.client_time) THEN RAISE EXCEPTION 'Mesiac je uzavretý'; END IF;
  NEW.device_id := NULL;
  NEW.kiosk_id := NULL;
  kid_txt := current_setting('dochs.kiosk_id', true);
  IF kid_txt IS NOT NULL AND kid_txt <> '' THEN
    IF kid_txt !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RAISE EXCEPTION 'Neplatný kiosk'; END IF;
    SELECT k.id INTO kid FROM public.kiosks k JOIN public.profiles p ON p.organization_id = k.organization_id
     WHERE k.id = kid_txt::uuid AND k.status = 'active' AND p.id = NEW.user_id;
    IF kid IS NULL THEN RAISE EXCEPTION 'Kiosk nie je platný pre organizáciu zamestnanca'; END IF;
    NEW.kiosk_id := kid;
  END IF;
  IF NEW.source <> 'terminal' THEN
    NEW.device_verification := 'confirmed';
  ELSIF NEW.kiosk_id IS NOT NULL THEN
    NEW.device_verification := 'verified';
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

-- ===================================================================================================== 4. pomocné funkcie (klient ich nevolá)
CREATE OR REPLACE FUNCTION public.kiosk_admin_org() RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE org uuid := public.my_organization();
BEGIN
  IF auth.uid() IS NULL OR org IS NULL THEN RAISE EXCEPTION 'Prihlásenie je potrebné'; END IF;
  IF NOT public.has_role(auth.uid(), 'admin') THEN RAISE EXCEPTION 'Nemáte oprávnenie'; END IF;
  RETURN org;
END $$;

-- Kiosk podľa kľúča. Zlý, neznámy, čakajúci aj zrušený kiosk dávajú tú istú chybu, aby sa z odpovede nedalo nič vyčítať.
CREATE OR REPLACE FUNCTION public.kiosk_by_key(_key text) RETURNS public.kiosks
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE k public.kiosks;
BEGIN
  IF _key IS NOT NULL AND _key ~ '^[0-9a-f]{64}$' THEN
    SELECT * INTO k FROM public.kiosks x WHERE x.device_token_hash = encode(sha256(convert_to(_key, 'UTF8')), 'hex');
  END IF;
  IF k.id IS NULL OR k.status <> 'active' THEN
    RAISE EXCEPTION 'Zariadenie nie je schválené alebo bolo zrušené' USING ERRCODE = '28000';
  END IF;
  RETURN k;
END $$;

CREATE OR REPLACE FUNCTION public.kiosk_touch(_id uuid) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = '' AS $$
  UPDATE public.kiosks k SET last_seen_at = now() WHERE k.id = _id AND (k.last_seen_at IS NULL OR k.last_seen_at < now() - interval '1 minute')
$$;

-- ===================================================================================================== 5. funkcie pre kiosk (neprihlásený klient)
-- Párovanie. Opakovateľné: ten istý kľúč dostane vždy ten istý kiosk, kiosk si stav pýta opakovaným volaním, kým ho správca neschváli.
CREATE OR REPLACE FUNCTION public.kiosk_register(_key text, _name_hint text DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE k public.kiosks; h text; new_code text; tries int := 0;
BEGIN
  IF _key IS NULL OR _key !~ '^[0-9a-f]{64}$' THEN RAISE EXCEPTION 'Neplatný kľúč zariadenia' USING ERRCODE = '28000'; END IF;
  h := encode(sha256(convert_to(_key, 'UTF8')), 'hex');
  PERFORM pg_advisory_xact_lock(hashtextextended('kiosk_pairing', 0));
  DELETE FROM public.kiosks x WHERE x.status = 'pending' AND x.pairing_expires_at < now() - interval '1 hour';
  SELECT * INTO k FROM public.kiosks x WHERE x.device_token_hash = h FOR UPDATE;
  IF k.id IS NULL THEN
    IF (SELECT count(*) FROM public.kiosks x WHERE x.status = 'pending') >= 20 THEN
      RAISE EXCEPTION 'Príliš veľa čakajúcich kioskov. Skúste to o niekoľko minút.';
    END IF;
  END IF;
  IF k.id IS NULL OR (k.status = 'pending' AND k.pairing_expires_at < now()) THEN
    LOOP
      new_code := public.new_pairing_code();
      EXIT WHEN NOT EXISTS (SELECT 1 FROM public.kiosks x WHERE x.status = 'pending' AND x.pairing_code = new_code);
      tries := tries + 1;
      IF tries > 20 THEN RAISE EXCEPTION 'Párovací kód sa nepodarilo vytvoriť, skúste to znova.'; END IF;
    END LOOP;
    IF k.id IS NULL THEN
      INSERT INTO public.kiosks (device_token_hash, name_hint, status, pairing_code, pairing_expires_at)
      VALUES (h, left(btrim(_name_hint), 60), 'pending', new_code, now() + interval '10 minutes') RETURNING * INTO k;
    ELSE
      UPDATE public.kiosks x SET pairing_code = new_code, pairing_expires_at = now() + interval '10 minutes' WHERE x.id = k.id RETURNING * INTO k;
    END IF;
  END IF;
  RETURN jsonb_build_object('kiosk_id', k.id, 'status', k.status,
    'pairing_code', CASE WHEN k.status = 'pending' THEN k.pairing_code END,
    'pairing_expires_at', CASE WHEN k.status = 'pending' THEN to_char(k.pairing_expires_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') END);
END $$;

-- Čas servera, kľúč organizácie a zoznam kariet (odtlačok a osobné číslo, bez mien). Kiosk si z toho zostaví zoznam pre prácu bez siete.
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

-- Priloženie karty (kiosk je pripojený). Známa karta: osobné číslo a posledné razenie dňa. Neznáma karta: kód pre správcu.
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

-- Razenie z kiosku, bezpečne opakovateľné (client_uuid). Obchodné odmietnutia sa vracajú ako výsledok (kiosk ich nesmie opakovať), chyba
-- (výnimka) znamená „skúsiť neskôr“: zlý kľúč, zámok počas prenosu organizácie, výpadok. Výsledky: ok, duplicate, bad_request, bad_code,
-- bad_time, unknown_card, card_not_valid, closed_month.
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

-- Kiosk PIN: nastaví ho držiteľ karty, len ak ešte žiadny nemá (zmenu urobí správca cez kiosk_pin_reset). PIN má 4 až 8 číslic.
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

-- ===================================================================================================== 6. funkcie pre správcu
-- Schválenie kiosku podľa kódu z jeho obrazovky. Neplatný kód vráti NULL (a započíta sa do limitu pokusov), aby sa zápis o pokuse nestratil.
CREATE OR REPLACE FUNCTION public.kiosk_approve(_code text, _label text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE org uuid := public.kiosk_admin_org(); lbl text := btrim(_label); n int; k public.kiosks;
BEGIN
  IF lbl IS NULL OR length(lbl) NOT BETWEEN 1 AND 60 THEN RAISE EXCEPTION 'Názov kiosku musí mať 1 až 60 znakov'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('kiosk_pairing', 0));
  IF (SELECT count(*) FROM public.audit_log a WHERE a.actor = auth.uid() AND a.action = 'kiosk.approve_failed' AND a.at > now() - interval '1 hour') >= 10 THEN
    RAISE EXCEPTION 'Príliš veľa neúspešných pokusov. Skúste to o hodinu.';
  END IF;
  SELECT count(*) INTO n FROM public.kiosks x WHERE x.status = 'pending' AND x.pairing_code = btrim(_code) AND x.pairing_expires_at > now();
  IF n <> 1 THEN
    INSERT INTO public.audit_log (actor, action, target, details) VALUES (auth.uid(), 'kiosk.approve_failed', NULL, jsonb_build_object('matches', n));
    RETURN NULL;
  END IF;
  IF (SELECT count(*) FROM public.kiosks x WHERE x.organization_id = org AND x.status = 'active') >= 10 THEN
    RAISE EXCEPTION 'Organizácia má už 10 aktívnych kioskov. Zrušte nepoužívaný kiosk.';
  END IF;
  UPDATE public.kiosks x SET organization_id = org, status = 'active', label = lbl, approved_by = auth.uid(), approved_at = now(),
         pairing_code = NULL, pairing_expires_at = NULL
   WHERE x.status = 'pending' AND x.pairing_code = btrim(_code) AND x.pairing_expires_at > now() RETURNING * INTO k;
  INSERT INTO public.organization_card_keys (organization_id, card_key) VALUES (org, encode(extensions.gen_random_bytes(32), 'hex'))
  ON CONFLICT (organization_id) DO NOTHING;
  INSERT INTO public.audit_log (actor, action, target, details) VALUES (auth.uid(), 'kiosk.approved', k.id::text, jsonb_build_object('label', lbl));
  RETURN k.id;
END $$;

CREATE OR REPLACE FUNCTION public.kiosk_revoke(_id uuid, _reason text DEFAULT NULL) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE org uuid := public.kiosk_admin_org(); k public.kiosks;
BEGIN
  SELECT * INTO k FROM public.kiosks x WHERE x.id = _id AND x.organization_id = org FOR UPDATE;
  IF k.id IS NULL OR k.status <> 'active' THEN RAISE EXCEPTION 'Kiosk neexistuje alebo už nie je aktívny'; END IF;
  UPDATE public.kiosks x SET status = 'revoked', revoked_by = auth.uid(), revoked_at = now(), revoke_reason = left(_reason, 200) WHERE x.id = k.id;
  DELETE FROM public.card_claims c WHERE c.kiosk_id = k.id AND c.status = 'open';
  INSERT INTO public.audit_log (actor, action, target, details) VALUES (auth.uid(), 'kiosk.revoked', k.id::text, jsonb_build_object('label', k.label, 'reason', left(_reason, 200)));
END $$;

-- Priradenie karty zamestnancovi podľa kódu, ktorý ukázal kiosk. Zamestnanec musí mať osobné číslo; najviac 2 aktívne karty na zamestnanca.
CREATE OR REPLACE FUNCTION public.card_assign(_code text, _user uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE org uuid := public.kiosk_admin_org(); cl public.card_claims; card_id uuid; target_sap text;
BEGIN
  SELECT p.sap_id INTO target_sap FROM public.profiles p WHERE p.id = _user AND p.organization_id = org;
  IF NOT FOUND THEN RAISE EXCEPTION 'Zamestnanec neexistuje v tejto organizácii'; END IF;
  IF target_sap IS NULL THEN RAISE EXCEPTION 'Zamestnanec nemá osobné číslo'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('employee_cards:' || _user::text, 0));
  SELECT * INTO cl FROM public.card_claims c
   WHERE c.organization_id = org AND c.code = btrim(_code) AND c.status = 'open' AND c.expires_at > now() FOR UPDATE;
  IF cl.id IS NULL THEN RAISE EXCEPTION 'Kód neplatí alebo vypršal. Priložte kartu na kiosku znova.'; END IF;
  IF (SELECT count(*) FROM public.employee_cards c WHERE c.user_id = _user AND c.status = 'active') >= 2 THEN
    RAISE EXCEPTION 'Zamestnanec má už dve aktívne karty. Najprv jednu zrušte.';
  END IF;
  IF EXISTS (SELECT 1 FROM public.employee_cards c WHERE c.organization_id = org AND c.card_fp = cl.card_fp AND c.status = 'active') THEN
    RAISE EXCEPTION 'Táto karta je už priradená.';
  END IF;
  INSERT INTO public.employee_cards (organization_id, user_id, card_fp, assigned_by) VALUES (org, _user, cl.card_fp, auth.uid()) RETURNING id INTO card_id;
  UPDATE public.card_claims c SET status = 'assigned', assigned_to = _user, assigned_at = now() WHERE c.id = cl.id;
  INSERT INTO public.audit_log (actor, action, target, details) VALUES (auth.uid(), 'card.assigned', _user::text, jsonb_build_object('card_id', card_id, 'kiosk_id', cl.kiosk_id));
  RETURN card_id;
END $$;

CREATE OR REPLACE FUNCTION public.card_revoke(_card_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE org uuid := public.kiosk_admin_org(); c public.employee_cards;
BEGIN
  SELECT * INTO c FROM public.employee_cards x WHERE x.id = _card_id AND x.organization_id = org FOR UPDATE;
  IF c.id IS NULL OR c.status <> 'active' THEN RAISE EXCEPTION 'Karta neexistuje alebo je už zrušená'; END IF;
  UPDATE public.employee_cards x SET status = 'revoked', revoked_by = auth.uid(), revoked_at = now() WHERE x.id = c.id;
  INSERT INTO public.audit_log (actor, action, target, details) VALUES (auth.uid(), 'card.revoked', c.user_id::text, jsonb_build_object('card_id', c.id));
END $$;

-- Zabudnutý PIN: správca ho zruší a zamestnanec si na kiosku nastaví nový.
CREATE OR REPLACE FUNCTION public.kiosk_pin_reset(_user uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE org uuid := public.kiosk_admin_org(); n int;
BEGIN
  DELETE FROM public.kiosk_pins x WHERE x.user_id = _user AND x.organization_id = org;
  GET DIAGNOSTICS n = ROW_COUNT;
  IF n = 0 THEN RAISE EXCEPTION 'Zamestnanec nemá nastavený kiosk PIN'; END IF;
  INSERT INTO public.audit_log (actor, action, target, details) VALUES (auth.uid(), 'kiosk.pin_reset', _user::text, '{}'::jsonb);
END $$;

-- Práva na funkcie: pomocné nikto, kiosk_* pre kiosk aj prihláseného (kiosk môže bežať v prehliadači s prihlásením), správcovské len prihlásení.
REVOKE ALL ON FUNCTION public.kiosk_admin_org(), public.kiosk_by_key(text), public.kiosk_touch(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.kiosk_register(text, text), public.kiosk_sync(text), public.kiosk_tap(text, text),
  public.kiosk_punch(text, text, text, text, uuid, timestamptz), public.kiosk_pin_set(text, text, text),
  public.kiosk_approve(text, text), public.kiosk_revoke(uuid, text), public.card_assign(text, uuid), public.card_revoke(uuid),
  public.kiosk_pin_reset(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.kiosk_register(text, text), public.kiosk_sync(text), public.kiosk_tap(text, text),
  public.kiosk_punch(text, text, text, text, uuid, timestamptz), public.kiosk_pin_set(text, text, text) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.kiosk_approve(text, text), public.kiosk_revoke(uuid, text), public.card_assign(text, uuid),
  public.card_revoke(uuid), public.kiosk_pin_reset(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.kiosk_admin_org(), public.kiosk_by_key(text), public.kiosk_touch(uuid) TO service_role;

-- ===================================================================================================== 7. prenos organizácie
-- Zoznam prenášaných tabuliek: nové tabuľky kiosku idú s organizáciou (kľúč organizácie sa prenesie, inak by karty po presune prestali platiť;
-- kioskom stačí zmeniť adresu servera). Poradie = poradie vkladania: kiosky pred razeniami a nároky pred kioskmi.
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


-- Odkazy pri importe: nový druh „kiosk“ (odkaz na kiosk toho istého súboru) pre punches.kiosk_id a card_claims.kiosk_id.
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


-- Kontrola importu pozná druh odkazu „kiosk“: jediná zmena je riadok s priradením druhu k tabuľke (funkcia sa inak nemení).
DO $patch$
DECLARE def text; old text := 'WHEN ''device'' THEN ''public.devices'' WHEN ''punch''';
  new text := 'WHEN ''device'' THEN ''public.devices'' WHEN ''kiosk'' THEN ''public.kiosks'' WHEN ''punch''';
BEGIN
  def := pg_get_functiondef('public.org_import_check(uuid)'::regprocedure);
  IF position(new IN def) > 0 THEN RETURN; END IF;
  IF position(old IN def) = 0 OR position(old IN substr(def, position(old IN def) + 1)) > 0 THEN
    RAISE EXCEPTION '0024: kontrola importu org_import_check má inú podobu, než sa očakávalo. Prenos organizácie by kiosky neprijal. Pošlite výpis jej definície.';
  END IF;
  EXECUTE replace(def, old, new);
END
$patch$;

-- Kontrola „údaje sa od exportu zmenili“: kiosk si pri každej synchronizácii a razení sám zapíše last_seen_at, rovnako ako zariadenia.
CREATE OR REPLACE FUNCTION org_transfer.drift_cols() RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
  SELECT jsonb_object_agg(s.rel, (SELECT jsonb_agg(a.attname::text ORDER BY a.attnum)
                                  FROM pg_attribute a
                                  WHERE a.attrelid = s.rel::regclass AND a.attnum > 0 AND NOT a.attisdropped
                                    AND NOT ((s.rel = 'public.devices' AND a.attname IN ('last_seen_at', 'pairing_code', 'pairing_expires_at'))
                                          OR (s.rel = 'public.kiosks' AND a.attname = 'last_seen_at')
                                          OR (s.rel = 'public.organizations' AND a.attname = 'is_test'))))
  FROM org_transfer.spec() s WHERE s.rel <> 'public.audit_log'
$$;


NOTIFY pgrst, 'reload schema';

-- Kontrola po spustení (každý riadok má vrátiť true):
--   SELECT cardinality(org_transfer.uncovered_tables()) = 0 AND cardinality(org_transfer.import_unclassified()) = 0;
--   SELECT NOT has_function_privilege('anon', 'public.kiosk_approve(text, text)', 'EXECUTE') AND has_function_privilege('anon', 'public.kiosk_punch(text, text, text, text, uuid, timestamptz)', 'EXECUTE');
--   SELECT NOT has_table_privilege('anon', 'public.employee_cards', 'SELECT') AND NOT has_table_privilege('authenticated', 'public.organization_card_keys', 'SELECT');
--   SELECT position('dochs.kiosk_id' IN prosrc) > 0 FROM pg_proc WHERE oid = 'public.punches_chain()'::regprocedure;
