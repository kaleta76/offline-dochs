-- 0048: príkazy na nadčas zadané správcom v aplikácii, pre mesiace bez HR Accessu. Schválené 29. 12. 2026.
--
-- Prečo: organizácia, ktorá používa len kiosk a aplikáciu, nemá odkiaľ dostať príkaz na nadčas, takže každý nadčas je bežná práca orezaná oknom.
-- Pravidlo: záväzné je HR. Príkaz z aplikácie platí len v mesiaci, ktorého nastavenia patria aplikácii a za ktorý HR neposlalo vlastný zoznam príkazov.
--
-- Čo sa mení:
--   * nová tabuľka overtime_orders (RLS zapnuté, žiadne priame práva); príkaz sa nemaže, len zruší alebo skráti,
--   * nové funkcie pre správcu: overtime_order_create, overtime_order_cancel, overtime_orders_list, overtime_button_add a interné app_orders_month, app_overtime_days,
--   * settings_for_month a kiosk_month_settings vracajú navyše kľúč „app_orders“ (dni s príkazom, alebo null, keď o príkazoch rozhoduje HR); staršia aplikácia ho ignoruje,
--   * org_transfer.spec() a import_refs() poznajú novú tabuľku.
--
-- Vplyv: bez zadaného príkazu sa čísla nemenia. Uzavretý mesiac sa zmeniť nedá. Razenia, hash reťaz, export razení ani access/ sa nemenia.
-- Riziká: číslo príkazu je voľný text (najviac 40 znakov), vidí ho len správca a nikam sa neposiela. V audite je zamestnanec len ako id, bez čísla príkazu.
--
-- Predpoklady: 0047. Opakovateľná. Po opätovnom spustení 0022, 0031 alebo 0040 treba 0048 spustiť znova. PRED SPUSTENÍM: záloha, neprebieha export organizácie.
-- Poradie: migrácia, potom aplikácia. Návrat: 0048_spat_zachranny.sql (pred návratom 0047). Pred prenosom organizácie treba 0048 na oboch serveroch.
-- Spúšťa sa cez psql (-1) alebo v SQL editore, nikdy nie na Lovable Cloud bez súhlasu vlastníka.

DO $predpoklady$
BEGIN
  IF to_regclass('public.hr_batches') IS NULL OR to_regprocedure('public.month_locked(uuid,timestamptz)') IS NULL THEN
    RAISE EXCEPTION 'Migrácia 0048 potrebuje migráciu 0047. Nič sa nezmenilo.';
  END IF;
  IF EXISTS (SELECT 1 FROM org_transfer.transfers t WHERE t.state IN ('ready', 'exported')) THEN
    RAISE EXCEPTION 'Prebieha prenos organizácie (export). Dokončite alebo zrušte ho a migráciu 0048 spustite znova. Nič sa nezmenilo.';
  END IF;
END
$predpoklady$;

CREATE OR REPLACE FUNCTION pg_temp.zamen_raz(def text, old text, new text, nazov text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE pocet int := (length(def) - length(replace(def, old, ''))) / length(old);
BEGIN
  IF pocet <> 1 THEN
    RAISE EXCEPTION 'Migrácia 0048: % má inú podobu, než sa očakávalo (hľadaný text je % ×, nie raz). Nič sa nezmenilo. Pošlite výpis definície funkcie.', nazov, pocet;
  END IF;
  RETURN replace(def, old, new);
END $$;

-- ===================================================================================================== 1. tabuľka
CREATE TABLE IF NOT EXISTS public.overtime_orders (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  from_day date NOT NULL,
  to_day date NOT NULL,
  number text CHECK (length(number) BETWEEN 1 AND 40),
  created_by uuid, created_at timestamptz NOT NULL DEFAULT now(),
  cancelled_by uuid, cancelled_at timestamptz,
  CHECK (to_day BETWEEN from_day AND from_day + 366)
);
CREATE INDEX IF NOT EXISTS overtime_orders_user ON public.overtime_orders (user_id, from_day) WHERE cancelled_at IS NULL;
CREATE INDEX IF NOT EXISTS overtime_orders_org ON public.overtime_orders (organization_id, from_day);
COMMENT ON TABLE public.overtime_orders IS 'Migrácia 0048: príkazy na nadčas zadané v aplikácii (mesiace bez HR Accessu). Zapisujú len funkcie overtime_order_*.';
ALTER TABLE public.overtime_orders ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.overtime_orders FROM PUBLIC, anon, authenticated;
GRANT ALL ON public.overtime_orders TO service_role;

-- ===================================================================================================== 2. čítanie
-- Rozhoduje o príkazoch v tomto mesiaci aplikácia? Nie, keď mesiac patrí Accessu alebo HR za tento mesiac poslalo vlastný zoznam.
CREATE OR REPLACE FUNCTION public.app_orders_month(_org uuid, _m date) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT COALESCE((SELECT v.origin <> 'access' FROM public.settings_versions v WHERE v.id = public.settings_version_for(_org, _m)), false)
    AND NOT EXISTS (SELECT 1 FROM public.hr_imports h WHERE h.organization_id = _org AND date_trunc('month', _m)::date BETWEEN h.orders_from AND h.orders_to)
$$;
CREATE OR REPLACE FUNCTION public.app_overtime_days(_uid uuid, _m date) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT CASE WHEN public.app_orders_month(p.organization_id, _m) THEN COALESCE((
      SELECT jsonb_agg(to_char(d.day, 'YYYY-MM-DD') ORDER BY d.day) FROM (
        SELECT DISTINCT g::date AS day FROM public.overtime_orders o
          CROSS JOIN LATERAL generate_series(GREATEST(o.from_day, date_trunc('month', _m)::date)::timestamp, LEAST(o.to_day, (date_trunc('month', _m) + interval '1 month' - interval '1 day')::date)::timestamp, interval '1 day') g
         WHERE o.user_id = _uid AND o.cancelled_at IS NULL) d), '[]'::jsonb) END
    FROM public.profiles p WHERE p.id = _uid
$$;

-- ===================================================================================================== 3. správca
CREATE OR REPLACE FUNCTION public.overtime_order_create(_user uuid, _from date, _to date, _number text DEFAULT NULL) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE org uuid := public.settings_admin_org(); m date; nid uuid; num text := NULLIF(btrim(regexp_replace(COALESCE(_number, ''), '[[:cntrl:]]', ' ', 'g')), ''); dnes date := (now() AT TIME ZONE 'Europe/Bratislava')::date;
BEGIN
  IF _from IS NULL OR _to IS NULL OR _to < _from OR _to > _from + 366 THEN RAISE EXCEPTION 'Zadajte platné obdobie, najviac jeden rok'; END IF;
  IF _from < dnes - 366 OR _to > dnes + 366 THEN RAISE EXCEPTION 'Príkaz môže byť najviac rok dozadu a rok dopredu'; END IF;
  IF length(num) > 40 THEN RAISE EXCEPTION 'Číslo príkazu môže mať najviac 40 znakov'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.profiles p WHERE p.id = _user AND p.organization_id = org) THEN RAISE EXCEPTION 'Zamestnanec neexistuje'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('overtime_orders:' || _user::text, 0));
  FOR m IN SELECT g::date FROM generate_series(date_trunc('month', _from::timestamp), date_trunc('month', _to::timestamp), interval '1 month') g LOOP
    IF NOT public.app_orders_month(org, m) THEN RAISE EXCEPTION 'O príkazoch na nadčas za % rozhoduje HR. Zadajte ho v HR Accesse.', to_char(m, 'MM/YYYY'); END IF;
    IF public.month_locked(_user, (m + interval '12 hours') AT TIME ZONE 'Europe/Bratislava') THEN RAISE EXCEPTION 'Mesiac % je uzavretý, príkaz sa doň zadať nedá.', to_char(m, 'MM/YYYY'); END IF;
  END LOOP;
  IF EXISTS (SELECT 1 FROM public.overtime_orders o WHERE o.user_id = _user AND o.cancelled_at IS NULL AND o.from_day <= _to AND o.to_day >= _from) THEN
    RAISE EXCEPTION 'Zamestnanec už má na niektorý z týchto dní príkaz. Najprv ho zrušte.';
  END IF;
  INSERT INTO public.overtime_orders (organization_id, user_id, from_day, to_day, number, created_by) VALUES (org, _user, _from, _to, num, auth.uid()) RETURNING id INTO nid;
  INSERT INTO public.audit_log (actor, action, target, details) VALUES (auth.uid(), 'overtime.order_created', _user::text, jsonb_build_object('order_id', nid, 'from', _from, 'to', _to));
  RETURN nid;
END $$;

-- Zruší príkaz. Dni v uzavretých mesiacoch ostanú (mesiac je z nich spočítaný), príkaz sa vtedy len skráti. Vráti cancelled alebo shortened.
CREATE OR REPLACE FUNCTION public.overtime_order_cancel(_id uuid) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE org uuid := public.settings_admin_org(); o public.overtime_orders; do_ date; res text;
BEGIN
  SELECT * INTO o FROM public.overtime_orders x WHERE x.id = _id AND x.organization_id = org FOR UPDATE;
  IF o.id IS NULL THEN RAISE EXCEPTION 'Príkaz neexistuje'; END IF;
  IF o.cancelled_at IS NOT NULL THEN RETURN 'cancelled'; END IF;
  SELECT max((g + interval '1 month' - interval '1 day')::date) INTO do_
    FROM generate_series(date_trunc('month', o.from_day::timestamp), date_trunc('month', o.to_day::timestamp), interval '1 month') g
   WHERE public.month_locked(o.user_id, (g + interval '12 hours') AT TIME ZONE 'Europe/Bratislava');
  IF do_ >= o.to_day THEN RAISE EXCEPTION 'Mesiac je uzavretý, príkaz sa už zrušiť nedá.'; END IF;
  IF do_ IS NULL THEN
    UPDATE public.overtime_orders x SET cancelled_at = now(), cancelled_by = auth.uid() WHERE x.id = _id; res := 'cancelled';
  ELSE
    UPDATE public.overtime_orders x SET to_day = do_ WHERE x.id = _id; res := 'shortened';
  END IF;
  INSERT INTO public.audit_log (actor, action, target, details) VALUES (auth.uid(), 'overtime.order_' || res, o.user_id::text, jsonb_build_object('order_id', o.id, 'from', o.from_day, 'to', o.to_day, 'new_to', do_));
  RETURN res;
END $$;

-- Je v nastaveniach tlačidlo Nadčas (prerušenie č. 3 s kódom)? Bez neho nemá zamestnanec ako nadčas označiť.
CREATE OR REPLACE FUNCTION public.overtime_button_present(_config jsonb) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = '' AS $$
  SELECT EXISTS (SELECT 1 FROM jsonb_array_elements(_config -> 'interruptions') i(v) WHERE i.v ->> 'code' = '3' AND i.v -> 'terminal_button' = 'true'::jsonb)
     AND EXISTS (SELECT 1 FROM jsonb_array_elements(_config -> 'terminal_code_map') c(v) WHERE c.v ->> 'interruption' = '3')
$$;

CREATE OR REPLACE FUNCTION public.overtime_orders_list(_month date) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE org uuid := public.settings_admin_org(); m date := date_trunc('month', _month)::date;
BEGIN
  IF m IS NULL THEN RAISE EXCEPTION 'Zadajte mesiac'; END IF;
  RETURN jsonb_build_object('month', to_char(m, 'YYYY-MM'), 'allowed', public.app_orders_month(org, m),
    'button', COALESCE((SELECT public.overtime_button_present(v.config) FROM public.settings_versions v WHERE v.id = public.settings_version_for(org, m)), false),
    'orders', COALESCE((SELECT jsonb_agg(jsonb_build_object('id', o.id, 'user_id', o.user_id, 'from', o.from_day, 'to', o.to_day, 'number', o.number, 'created_at', o.created_at, 'cancelled_at', o.cancelled_at)
        ORDER BY o.cancelled_at IS NOT NULL, o.from_day, o.created_at, o.id)
      FROM public.overtime_orders o WHERE o.organization_id = org AND o.from_day < (m + interval '1 month')::date AND o.to_day >= m), '[]'::jsonb));
END $$;

-- Pridá tlačidlo Nadčas do nastavení aplikácie ako novú verziu od zvoleného mesiaca (settings_terminal_save overí model aj to, že mesiac nepatrí Accessu).
CREATE OR REPLACE FUNCTION public.overtime_button_add(_valid_from date DEFAULT NULL) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE org uuid := public.settings_admin_org(); m date := date_trunc('month', COALESCE(_valid_from, public.settings_month_now()))::date; cfg jsonb; ints jsonb; kod text; ord int;
BEGIN
  SELECT v.config INTO cfg FROM public.settings_versions v WHERE v.id = public.settings_version_for(org, m) AND v.origin <> 'access';
  IF cfg IS NULL THEN RAISE EXCEPTION 'Mesiac % patrí HR Accessu. Tlačidlo zapnite v HR.', to_char(m, 'MM/YYYY'); END IF;
  IF public.overtime_button_present(cfg) THEN RETURN; END IF;
  ints := cfg -> 'interruptions';
  SELECT c.v ->> 'code' INTO kod FROM jsonb_array_elements(cfg -> 'terminal_code_map') c(v) WHERE c.v ->> 'interruption' = '3' LIMIT 1;
  SELECT COALESCE(max((i.v ->> 'terminal_order')::int), 0) + 1 INTO ord FROM jsonb_array_elements(ints) i(v) WHERE i.v -> 'terminal_button' = 'true'::jsonb;
  IF kod IS NULL THEN
    kod := 'PRER3';   -- rovnaký kód, aký dáva prerušeniu č. 3 HR Access
    cfg := jsonb_set(cfg, '{terminal_code_map}', (cfg -> 'terminal_code_map') || jsonb_build_object('code', kod, 'interruption', 3));
  END IF;
  IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(ints) i(v) WHERE i.v ->> 'code' = '3') THEN
    ints := ints || jsonb_build_object('code', 3, 'name', 'Nadčas', 'short_name', 'NADCAS', 'start_punch_code', 104, 'end_punch_code', 105, 'is_work', false, 'is_lunch', false, 'auto_end_of_shift', false, 'calc', 'COUNTED');
  END IF;
  SELECT jsonb_agg(CASE WHEN i.v ->> 'code' = '3' THEN i.v || jsonb_build_object('terminal_button', true, 'terminal_label', 'Nadčas', 'terminal_order', ord) ELSE i.v END ORDER BY (i.v ->> 'code')::int) INTO ints
    FROM jsonb_array_elements(ints) i(v);
  -- kód musí byť v číselníkoch, inak by databáza razenie odmietla (0034 to robí len pre verzie z Accessu)
  INSERT INTO public.absence_codes (code, sap_code, name, calc_type, counts, limit_days, sort)
  VALUES (kod, kod, kod, 'REAL', false, NULL, (SELECT COALESCE(max(a.sort), 0) + 1 FROM public.absence_codes a)) ON CONFLICT (code) DO NOTHING;
  INSERT INTO public.organization_codes (organization_id, code, sap_code, name, calc_type, counts, limit_days, sort)
  SELECT org, a.code, a.sap_code, 'Nadčas', 'REAL_DOPOCET', true, a.limit_days, a.sort FROM public.absence_codes a WHERE a.code = kod ON CONFLICT (organization_id, code) DO NOTHING;
  PERFORM public.settings_terminal_save(jsonb_set(cfg, '{interruptions}', ints), m);
END $$;

-- ===================================================================================================== 4. doterajšie funkcie
DO $uprava$
DECLARE def text; lbl text;
BEGIN
  def := pg_get_functiondef('public.settings_for_month(date,uuid)'::regprocedure);
  IF position('app_overtime_days' IN def) = 0 THEN
    EXECUTE pg_temp.zamen_raz(def, '''hr'', public.hr_month_data(_user, m), ', '''hr'', public.hr_month_data(_user, m), ''app_orders'', public.app_overtime_days(_user, m), ', 'settings_for_month');
  END IF;
  def := pg_get_functiondef('public.kiosk_month_settings(uuid,uuid,date)'::regprocedure);
  IF position('app_overtime_days' IN def) = 0 THEN
    EXECUTE pg_temp.zamen_raz(def, '''hr'', public.hr_month_data(_uid, m), ', '''hr'', public.hr_month_data(_uid, m), ''app_orders'', public.app_overtime_days(_uid, m), ', 'kiosk_month_settings');
  END IF;
  def := pg_get_functiondef('org_transfer.spec()'::regprocedure);
  IF position('''public.overtime_orders''' IN def) = 0 THEN
    lbl := ') v(ord, rel, key_col, filter, order_by, mode, digest_exclude, null_cols) ORDER BY ord';
    EXECUTE pg_temp.zamen_raz(def, lbl, ',(41, ''public.overtime_orders'', NULL, ''organization_id = $1'', ''created_at, id'', ''rows'', ''{}'', ''{}'') ' || lbl, 'org_transfer.spec()');
  END IF;
  def := pg_get_functiondef('org_transfer.import_refs()'::regprocedure);
  IF position('''public.overtime_orders''' IN def) = 0 THEN
    lbl := '(''public.hr_batches'', ''created_by'', ''user_loose'')';
    EXECUTE pg_temp.zamen_raz(def, lbl, lbl || ', (''public.overtime_orders'', ''id'', ''own''), (''public.overtime_orders'', ''organization_id'', ''org''), (''public.overtime_orders'', ''user_id'', ''owner''), (''public.overtime_orders'', ''created_by'', ''user_loose''), (''public.overtime_orders'', ''cancelled_by'', ''user_loose'')', 'org_transfer.import_refs()');
  END IF;
END
$uprava$;

-- ===================================================================================================== 5. práva
REVOKE ALL ON FUNCTION public.app_orders_month(uuid, date), public.app_overtime_days(uuid, date), public.overtime_button_present(jsonb), public.overtime_order_create(uuid, date, date, text), public.overtime_order_cancel(uuid),
  public.overtime_orders_list(date), public.overtime_button_add(date) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.overtime_order_create(uuid, date, date, text), public.overtime_order_cancel(uuid), public.overtime_orders_list(date), public.overtime_button_add(date) TO authenticated, service_role;

NOTIFY pgrst, 'reload schema';
