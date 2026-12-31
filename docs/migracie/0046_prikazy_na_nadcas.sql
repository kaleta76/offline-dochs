-- 0046: aplikácia a kiosk vedia, na ktoré dni má zamestnanec príkaz na nadčas (súbor dochs_closures.json, kontrakt 1.9.0). Rozhodnuté 29. 12. 2026.
--
-- Prečo: záväzné je HR. Nadčas s príkazom sa neorezáva oknom práce, bez príkazu je to bežná práca. Aplikácia príkazy doteraz nepoznala a ukazovala viac hodín.
-- Ako: HR Access (2.27.0) pridá do súboru dni s platným príkazom. Mesiac ich vráti v kľúči „hr“ ako „overtime_orders“ a „orders_at“ (čas súboru, ktorý ich niesol).
--   Za mesiace súboru je zoznam úplný a nahradí predošlý, takže zrušený príkaz zmizne; starší súbor sa nepoužije.
--
-- Čo sa mení:
--   * nová tabuľka hr_overtime_orders (RLS zapnuté, žiadne priame práva), stĺpce hr_imports.orders_from a orders_to,
--   * nová interná funkcia hr_import_orders; import_hr_data pozná časť overtime_orders; hr_month_data vracia dva nové kľúče (staršia aplikácia ich ignoruje),
--   * org_transfer.spec() a import_refs() poznajú novú tabuľku.
--
-- Vplyv: punches, profiles, hash reťaz, export razení ani access/ sa nemenia. Súbor nesie len osobné číslo a deň, nikdy číslo spisu ani dôvod.
-- Riziká: deň s príkazom vidí len ten, kto smie vidieť mesiac zamestnanca. Súbor nie je podpísaný, prijatie je v audite (počty, bez osobných čísel).
--
-- Predpoklady: 0045. Opakovateľná. Po opätovnom spustení 0040 alebo 0045 treba 0046 spustiť znova. PRED SPUSTENÍM: záloha (docs/ZALOHA-DATABAZY.md), neprebieha export organizácie.
-- Poradie: migrácia, aplikácia, HR Access 2.27.0. Návrat: 0046_spat_zachranny.sql (pred návratom 0045). Pred prenosom organizácie treba 0046 na oboch serveroch.
-- Spúšťa sa cez psql (-1) alebo v SQL editore, nikdy nie na Lovable Cloud bez súhlasu vlastníka.

DO $predpoklady$
BEGIN
  IF to_regclass('public.hr_client_punches') IS NULL OR to_regprocedure('public.hr_import_client(jsonb,uuid,text)') IS NULL OR to_regprocedure('public.import_hr_data(jsonb,boolean)') IS NULL THEN
    RAISE EXCEPTION 'Migrácia 0046 potrebuje migráciu 0045. Nič sa nezmenilo.';
  END IF;
  IF EXISTS (SELECT 1 FROM org_transfer.transfers t WHERE t.state IN ('ready', 'exported')) THEN
    RAISE EXCEPTION 'Prebieha prenos organizácie (export). Dokončite alebo zrušte ho a migráciu 0046 spustite znova. Nič sa nezmenilo.';
  END IF;
END
$predpoklady$;

CREATE OR REPLACE FUNCTION pg_temp.zamen_raz(def text, old text, new text, nazov text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE pocet int := (length(def) - length(replace(def, old, ''))) / length(old);
BEGIN
  IF pocet <> 1 THEN
    RAISE EXCEPTION 'Migrácia 0046: % má inú podobu, než sa očakávalo (hľadaný text je % ×, nie raz). Nič sa nezmenilo. Pošlite výpis definície funkcie.', nazov, pocet;
  END IF;
  RETURN replace(def, old, new);
END $$;

-- ===================================================================================================== 1. tabuľka
CREATE TABLE IF NOT EXISTS public.hr_overtime_orders (
  user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  day date NOT NULL,
  PRIMARY KEY (user_id, day)
);
COMMENT ON TABLE public.hr_overtime_orders IS 'Migrácia 0046: dni s platným príkazom na nadčas z HR Accessu. Zapisuje import_hr_data, číta hr_month_data.';
ALTER TABLE public.hr_overtime_orders ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.hr_overtime_orders FROM PUBLIC, anon, authenticated;
GRANT ALL ON public.hr_overtime_orders TO service_role;
ALTER TABLE public.hr_imports ADD COLUMN IF NOT EXISTS orders_from date, ADD COLUMN IF NOT EXISTS orders_to date;   -- NULL = súbor príkazy nemal alebo bol starší

-- ===================================================================================================== 2. čítanie
CREATE OR REPLACE FUNCTION public.hr_month_data(_uid uuid, _m date) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE m date := date_trunc('month', _m)::date; c public.hr_closures; ab jsonb; outs jsonb; pu jsonb; oo jsonb; ov text;
BEGIN
  IF _uid IS NULL THEN RETURN NULL; END IF;
  SELECT * INTO c FROM public.hr_closures x WHERE x.user_id = _uid AND x.closed AND x.year = extract(year FROM m)::int AND x.month = extract(month FROM m)::int;
  SELECT jsonb_agg(jsonb_build_object('day', to_char(a.day, 'YYYY-MM-DD'), 'items', a.items) ORDER BY a.day) INTO ab
    FROM public.hr_absences a WHERE a.user_id = _uid AND a.day >= m AND a.day < (m + interval '1 month')::date;
  SELECT jsonb_agg(jsonb_build_object('at', to_char(k.at AT TIME ZONE 'Europe/Bratislava' AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'), 'code', k.code, 'direction', k.direction)
      ORDER BY k.at, k.code, k.direction) INTO pu
    FROM public.hr_client_punches k WHERE k.user_id = _uid AND k.at >= m AND k.at < (m + interval '1 month');
  SELECT jsonb_agg(to_char(o.day, 'YYYY-MM-DD') ORDER BY o.day) INTO oo
    FROM public.hr_overtime_orders o WHERE o.user_id = _uid AND o.day >= m AND o.day < (m + interval '1 month')::date;
  -- posledný súbor z HR, ktorý príkazy za tento mesiac niesol; bez neho aplikácia nevie, či príkaz chýba, alebo len ešte neprišiel
  SELECT max(h.closures_version) INTO ov FROM public.hr_imports h JOIN public.profiles p ON p.organization_id = h.organization_id
   WHERE p.id = _uid AND m BETWEEN h.orders_from AND h.orders_to;
  IF c.user_id IS NULL AND ab IS NULL AND pu IS NULL AND ov IS NULL THEN RETURN NULL; END IF;
  IF c.user_id IS NOT NULL THEN
    SELECT COALESCE(jsonb_agg(p.id ORDER BY p.client_time, p.id), '[]'::jsonb) INTO outs FROM public.punches p
     WHERE p.user_id = _uid AND p.voided_at IS NULL AND p.client_time >= m::timestamp AT TIME ZONE 'Europe/Bratislava'
       AND p.client_time < (m + interval '1 month')::timestamp AT TIME ZONE 'Europe/Bratislava' AND NOT p.client_uuid::text = ANY (c.counted);
  END IF;
  RETURN jsonb_build_object('absences', COALESCE(ab, '[]'::jsonb), 'punches', COALESCE(pu, '[]'::jsonb),
    'overtime_orders', COALESCE(oo, '[]'::jsonb),
    'orders_at', CASE WHEN ov IS NOT NULL THEN translate(left(ov, 10), '.', '-') || 'T' || substr(ov, 12, 2) || ':' || substr(ov, 14, 2) END,
    'closure', CASE WHEN c.user_id IS NULL THEN NULL ELSE jsonb_build_object('changed_at', to_char(c.changed_at, 'YYYY-MM-DD"T"HH24:MI:SS'), 'report_code', c.report_code,
      'worked_min', c.worked_min, 'expected_min', c.expected_min, 'balance_min', c.balance_min, 'days', c.days, 'outside', outs) END);
END $$;

-- ===================================================================================================== 3. prijatie časti overtime_orders
-- Volá ju len import_hr_data (oprávnenie, zámok aj náhľad rieši ona). NULL = súbor túto časť nemá. Chybný údaj = výnimka, neprijme sa nič.
CREATE OR REPLACE FUNCTION public.hr_import_orders(_doc jsonb, _org uuid, _ver text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  c jsonb := _doc -> 'overtime_orders'; mf text; mt text; fr date; till date; last_ver text; older boolean; fresh boolean; zle bigint;
  n_total int; n_new int := 0; n_removed int := 0; unk jsonb;
BEGIN
  IF NOT _doc ? 'overtime_orders' THEN RETURN NULL; END IF;
  PERFORM public.hr_check_keys(c, ARRAY['from_month', 'to_month', 'days'], '{}', 'časť príkazov na nadčas');
  mf := c ->> 'from_month'; mt := c ->> 'to_month';
  IF COALESCE(mf, '') !~ '^(20[0-9]{2}|2100)-(0[1-9]|1[0-2])$' OR COALESCE(mt, '') !~ '^(20[0-9]{2}|2100)-(0[1-9]|1[0-2])$' OR mf > mt OR jsonb_typeof(c -> 'days') <> 'array' THEN
    RAISE EXCEPTION 'Súbor z HR: neplatný rozsah príkazov na nadčas';
  END IF;
  fr := (mf || '-01')::date; till := ((mt || '-01')::date + interval '1 month' - interval '1 day')::date;

  -- CASE drží poradie kontrol, aby sa neplatný text nikdy nepretypoval
  SELECT min(x.o) INTO zle FROM jsonb_array_elements(c -> 'days') WITH ORDINALITY x(v, o)
   WHERE NOT CASE
     WHEN jsonb_typeof(x.v) <> 'object' THEN false
     WHEN NOT x.v ?& ARRAY['personnel_number', 'date'] OR (SELECT count(*) FROM jsonb_object_keys(x.v)) <> 2 THEN false
     WHEN jsonb_typeof(x.v -> 'personnel_number') <> 'string' OR x.v ->> 'personnel_number' !~ '^[0-9A-Za-z]{1,20}$' THEN false
     WHEN COALESCE(x.v ->> 'date', '') !~ '^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$' THEN false
     WHEN left(x.v ->> 'date', 7) NOT BETWEEN mf AND mt THEN false
     ELSE right(x.v ->> 'date', 2)::int <= extract(day FROM (left(x.v ->> 'date', 7) || '-01')::date + interval '1 month' - interval '1 day')
   END;
  IF zle IS NOT NULL THEN RAISE EXCEPTION 'Súbor z HR: príkaz na nadčas č. % má neplatné údaje', zle; END IF;
  n_total := jsonb_array_length(c -> 'days');
  IF public.hr_int(_doc #> '{counts,overtime_order_days}', 0, 999999999) IS DISTINCT FROM n_total THEN RAISE EXCEPTION 'Súbor z HR nie je úplný (nesedia počty). Vytvorte ho znova.'; END IF;
  IF (SELECT count(DISTINCT x.v) FROM jsonb_array_elements(c -> 'days') x(v)) <> n_total THEN RAISE EXCEPTION 'Súbor z HR: príkaz na nadčas je v súbore dvakrát'; END IF;

  SELECT max(h.closures_version) INTO last_ver FROM public.hr_imports h WHERE h.organization_id = _org AND h.orders_from IS NOT NULL;
  older := COALESCE(last_ver > _ver, false); fresh := COALESCE(last_ver < _ver, true);
  CREATE TEMP TABLE hr_osoby_n ON COMMIT DROP AS SELECT q.pn, public.hr_user(_org, q.pn) AS user_id FROM (SELECT DISTINCT x.v ->> 'personnel_number' AS pn FROM jsonb_array_elements(c -> 'days') x(v)) q;
  CREATE TEMP TABLE hr_prik ON COMMIT DROP AS SELECT DISTINCT o.user_id, (x.v ->> 'date')::date AS day
    FROM jsonb_array_elements(c -> 'days') x(v) JOIN hr_osoby_n o ON o.pn = x.v ->> 'personnel_number' WHERE o.user_id IS NOT NULL;
  SELECT COALESCE(jsonb_agg(o.pn ORDER BY o.pn), '[]'::jsonb) INTO unk FROM hr_osoby_n o WHERE o.user_id IS NULL;
  IF NOT older THEN
    DELETE FROM public.hr_overtime_orders k USING public.profiles p WHERE p.id = k.user_id AND p.organization_id = _org AND k.day BETWEEN fr AND till
      AND NOT EXISTS (SELECT 1 FROM hr_prik r WHERE (r.user_id, r.day) = (k.user_id, k.day));
    GET DIAGNOSTICS n_removed = ROW_COUNT;
    INSERT INTO public.hr_overtime_orders (user_id, day) SELECT r.user_id, r.day FROM hr_prik r ON CONFLICT DO NOTHING;
    GET DIAGNOSTICS n_new = ROW_COUNT;
  END IF;
  DROP TABLE hr_prik; DROP TABLE hr_osoby_n;
  -- fresh = novší súbor než posledný: oplatí sa prijať aj bez zmien, zamestnanec uvidí nový čas údajov
  RETURN jsonb_build_object('from', mf, 'to', mt, 'older', older, 'fresh', fresh, 'new', n_new, 'removed', n_removed, 'total', n_total, 'unknown', unk);
END $$;

DO $uprava$
DECLARE def text; lbl text;
BEGIN
  def := pg_get_functiondef('public.import_hr_data(jsonb,boolean)'::regprocedure);
  IF position('hr_import_orders' IN def) = 0 THEN
    def := pg_temp.zamen_raz(def, $t$ARRAY['generated_at', 'absences', 'client_punches'], 'súbor')$t$,
      $t$ARRAY['generated_at', 'absences', 'client_punches', 'overtime_orders'], 'súbor')$t$, 'import_hr_data');
    def := pg_temp.zamen_raz(def, $t$THEN ARRAY['client_punches'] ELSE '{}'::text[] END, '{}', 'counts')$t$,
      $t$THEN ARRAY['client_punches'] ELSE '{}'::text[] END || CASE WHEN _doc ? 'overtime_orders' THEN ARRAY['overtime_order_days'] ELSE '{}'::text[] END, '{}', 'counts')$t$, 'import_hr_data');
    def := pg_temp.zamen_raz(def, $t$res jsonb; cl jsonb;$t$,
      $t$res jsonb; cl jsonb; oo jsonb;$t$, 'import_hr_data');
    def := pg_temp.zamen_raz(def, $t$    cl := public.hr_import_client(_doc, org, ver);$t$,
      $t$    cl := public.hr_import_client(_doc, org, ver);
    oo := public.hr_import_orders(_doc, org, ver);$t$, 'import_hr_data');
    def := pg_temp.zamen_raz(def, $t$jsonb_array_elements_text(cl -> 'unknown')) u(x)$t$,
      $t$jsonb_array_elements_text(cl -> 'unknown') UNION SELECT jsonb_array_elements_text(oo -> 'unknown')) u(x)$t$, 'import_hr_data');
    def := pg_temp.zamen_raz(def, $t$'client_punches', cl - 'unknown', 'unknown_count'$t$,
      $t$'client_punches', cl - 'unknown', 'overtime_orders', oo - 'unknown', 'unknown_count'$t$, 'import_hr_data');
    def := pg_temp.zamen_raz(def, $t$client_from, client_to, closures, absence_days, imported_by)$t$,
      $t$client_from, client_to, orders_from, orders_to, closures, absence_days, imported_by)$t$, 'import_hr_data');
    def := pg_temp.zamen_raz(def, $t$((cl ->> 'to' || '-01')::date + interval '1 month' - interval '1 day')::date END,$t$,
      $t$((cl ->> 'to' || '-01')::date + interval '1 month' - interval '1 day')::date END,
      CASE WHEN NOT (oo ->> 'older')::boolean THEN (oo ->> 'from' || '-01')::date END, CASE WHEN NOT (oo ->> 'older')::boolean THEN ((oo ->> 'to' || '-01')::date + interval '1 month' - interval '1 day')::date END,$t$, 'import_hr_data');
    EXECUTE def;
  END IF;

  def := pg_get_functiondef('org_transfer.spec()'::regprocedure);
  IF position('hr_overtime_orders' IN def) = 0 THEN
    lbl := ') v(ord, rel, key_col, filter, order_by, mode, digest_exclude, null_cols) ORDER BY ord';
    EXECUTE pg_temp.zamen_raz(def, lbl, ',(38, ''public.hr_overtime_orders'', NULL, ''user_id = ANY({M})'', ''user_id, day'', ''rows'', ''{}'', ''{}'') ' || lbl, 'org_transfer.spec()');
  END IF;
  def := pg_get_functiondef('org_transfer.import_refs()'::regprocedure);
  IF position('hr_overtime_orders' IN def) = 0 THEN
    lbl := '(''public.hr_client_punches'', ''user_id'', ''owner'')';
    EXECUTE pg_temp.zamen_raz(def, lbl, lbl || ', (''public.hr_overtime_orders'', ''user_id'', ''owner'')', 'org_transfer.import_refs()');
  END IF;
END
$uprava$;

-- ===================================================================================================== 4. práva
REVOKE ALL ON FUNCTION public.hr_import_orders(jsonb, uuid, text), public.hr_month_data(uuid, date) FROM PUBLIC, anon, authenticated;

NOTIFY pgrst, 'reload schema';
