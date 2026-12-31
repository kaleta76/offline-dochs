-- Návrat migrácie 0046 (príkazy na nadčas). Opakovateľný.
-- Zmaže dni s príkazom nahraté z HR (dajú sa nahrať znova) a vráti funkcie do podoby po 0045. Razenia, uzávierky, neprítomnosti ani razenia z klienta sa nemenia.
-- Pred návratom vráťte HR Access na verziu pred 2.27.0, inak server súbor s príkazmi odmietne. Aplikácia bez kľúča ukáže, že HR príkazy ešte neposlalo. Návrat 0045 je možný až po tomto návrate.
-- PRED SPUSTENÍM: záloha; neprebieha export organizácie.
DO $predpoklady$
BEGIN
  IF EXISTS (SELECT 1 FROM org_transfer.transfers t WHERE t.state IN ('ready', 'exported')) THEN
    RAISE EXCEPTION 'Prebieha prenos organizácie (export). Dokončite alebo zrušte ho a návrat spustite znova. Nič sa nezmenilo.';
  END IF;
END
$predpoklady$;

CREATE OR REPLACE FUNCTION pg_temp.zamen_raz(def text, old text, new text, nazov text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE pocet int := (length(def) - length(replace(def, old, ''))) / length(old);
BEGIN
  IF pocet <> 1 THEN
    RAISE EXCEPTION 'Návrat 0046: % má inú podobu, než sa očakávalo (hľadaný text je % ×, nie raz). Nič sa nezmenilo. Pošlite výpis definície funkcie.', nazov, pocet;
  END IF;
  RETURN replace(def, old, new);
END $$;

DO $spat$
DECLARE def text;
BEGIN
  def := pg_get_functiondef('public.import_hr_data(jsonb,boolean)'::regprocedure);
  IF position('hr_import_orders' IN def) > 0 THEN
    def := pg_temp.zamen_raz(def, $t$ARRAY['generated_at', 'absences', 'client_punches', 'overtime_orders'], 'súbor')$t$,
      $t$ARRAY['generated_at', 'absences', 'client_punches'], 'súbor')$t$, 'import_hr_data');
    def := pg_temp.zamen_raz(def, $t$THEN ARRAY['client_punches'] ELSE '{}'::text[] END || CASE WHEN _doc ? 'overtime_orders' THEN ARRAY['overtime_order_days'] ELSE '{}'::text[] END, '{}', 'counts')$t$,
      $t$THEN ARRAY['client_punches'] ELSE '{}'::text[] END, '{}', 'counts')$t$, 'import_hr_data');
    def := pg_temp.zamen_raz(def, $t$res jsonb; cl jsonb; oo jsonb;$t$,
      $t$res jsonb; cl jsonb;$t$, 'import_hr_data');
    def := pg_temp.zamen_raz(def, $t$    cl := public.hr_import_client(_doc, org, ver);
    oo := public.hr_import_orders(_doc, org, ver);$t$,
      $t$    cl := public.hr_import_client(_doc, org, ver);$t$, 'import_hr_data');
    def := pg_temp.zamen_raz(def, $t$jsonb_array_elements_text(cl -> 'unknown') UNION SELECT jsonb_array_elements_text(oo -> 'unknown')) u(x)$t$,
      $t$jsonb_array_elements_text(cl -> 'unknown')) u(x)$t$, 'import_hr_data');
    def := pg_temp.zamen_raz(def, $t$'client_punches', cl - 'unknown', 'overtime_orders', oo - 'unknown', 'unknown_count'$t$,
      $t$'client_punches', cl - 'unknown', 'unknown_count'$t$, 'import_hr_data');
    def := pg_temp.zamen_raz(def, $t$client_from, client_to, orders_from, orders_to, closures, absence_days, imported_by)$t$,
      $t$client_from, client_to, closures, absence_days, imported_by)$t$, 'import_hr_data');
    def := pg_temp.zamen_raz(def, $t$((cl ->> 'to' || '-01')::date + interval '1 month' - interval '1 day')::date END,
      CASE WHEN NOT (oo ->> 'older')::boolean THEN (oo ->> 'from' || '-01')::date END, CASE WHEN NOT (oo ->> 'older')::boolean THEN ((oo ->> 'to' || '-01')::date + interval '1 month' - interval '1 day')::date END,$t$,
      $t$((cl ->> 'to' || '-01')::date + interval '1 month' - interval '1 day')::date END,$t$, 'import_hr_data');
    EXECUTE def;
  END IF;
  def := pg_get_functiondef('org_transfer.spec()'::regprocedure);
  EXECUTE replace(def, ',(38, ''public.hr_overtime_orders'', NULL, ''user_id = ANY({M})'', ''user_id, day'', ''rows'', ''{}'', ''{}'') ', '');
  def := pg_get_functiondef('org_transfer.import_refs()'::regprocedure);
  EXECUTE replace(def, ', (''public.hr_overtime_orders'', ''user_id'', ''owner'')', '');
END
$spat$;

CREATE OR REPLACE FUNCTION public.hr_month_data(_uid uuid, _m date) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE m date := date_trunc('month', _m)::date; c public.hr_closures; ab jsonb; outs jsonb; pu jsonb;
BEGIN
  IF _uid IS NULL THEN RETURN NULL; END IF;
  SELECT * INTO c FROM public.hr_closures x WHERE x.user_id = _uid AND x.closed AND x.year = extract(year FROM m)::int AND x.month = extract(month FROM m)::int;
  SELECT jsonb_agg(jsonb_build_object('day', to_char(a.day, 'YYYY-MM-DD'), 'items', a.items) ORDER BY a.day) INTO ab
    FROM public.hr_absences a WHERE a.user_id = _uid AND a.day >= m AND a.day < (m + interval '1 month')::date;
  SELECT jsonb_agg(jsonb_build_object('at', to_char(k.at AT TIME ZONE 'Europe/Bratislava' AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'), 'code', k.code, 'direction', k.direction)
      ORDER BY k.at, k.code, k.direction) INTO pu
    FROM public.hr_client_punches k WHERE k.user_id = _uid AND k.at >= m AND k.at < (m + interval '1 month');
  IF c.user_id IS NULL AND ab IS NULL AND pu IS NULL THEN RETURN NULL; END IF;
  IF c.user_id IS NOT NULL THEN
    SELECT COALESCE(jsonb_agg(p.id ORDER BY p.client_time, p.id), '[]'::jsonb) INTO outs FROM public.punches p
     WHERE p.user_id = _uid AND p.voided_at IS NULL AND p.client_time >= m::timestamp AT TIME ZONE 'Europe/Bratislava'
       AND p.client_time < (m + interval '1 month')::timestamp AT TIME ZONE 'Europe/Bratislava' AND NOT p.client_uuid::text = ANY (c.counted);
  END IF;
  RETURN jsonb_build_object('absences', COALESCE(ab, '[]'::jsonb), 'punches', COALESCE(pu, '[]'::jsonb),
    'closure', CASE WHEN c.user_id IS NULL THEN NULL ELSE jsonb_build_object('changed_at', to_char(c.changed_at, 'YYYY-MM-DD"T"HH24:MI:SS'), 'report_code', c.report_code,
      'worked_min', c.worked_min, 'expected_min', c.expected_min, 'balance_min', c.balance_min, 'days', c.days, 'outside', outs) END);
END $$;

DROP FUNCTION IF EXISTS public.hr_import_orders(jsonb, uuid, text);
DROP TABLE IF EXISTS public.hr_overtime_orders;
ALTER TABLE public.hr_imports DROP COLUMN IF EXISTS orders_from, DROP COLUMN IF EXISTS orders_to;

NOTIFY pgrst, 'reload schema';
