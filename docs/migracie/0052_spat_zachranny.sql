-- Návrat migrácie 0052 (dni upravené v HR a zneplatnenie razení z klienta). Opakovateľný.
-- Zmaže dni upravené v HR (dajú sa poslať znova) a VŠETKY žiadosti o zneplatnenie razenia z klienta. Razenia, uzávierky ani ostatné údaje z HR sa nemenia.
-- Pred návratom vráťte aplikáciu a HR Access na verziu pred 2.35.0, inak server súbor s upravenými dňami odmietne. Návrat 0050 a starších je možný až po tomto návrate.
-- PRED SPUSTENÍM: záloha; neprebieha export organizácie.
DO $predpoklady$
BEGIN
  IF to_regclass('org_transfer.transfers') IS NOT NULL AND EXISTS (SELECT 1 FROM org_transfer.transfers t WHERE t.state IN ('ready', 'exported')) THEN
    RAISE EXCEPTION 'Prebieha prenos organizácie (export). Dokončite alebo zrušte ho a návrat spustite znova. Nič sa nezmenilo.';
  END IF;
END
$predpoklady$;

DO $spat$
DECLARE u record; def text;
BEGIN
  -- opačné poradie než v migrácii: premenná sa z deklarácie odstráni až po jej použití
  FOR u IN SELECT * FROM (VALUES
    ('org_transfer.import_refs()', $t$('public.hr_overtime_orders', 'user_id', 'owner')$t$,
     $t$('public.hr_overtime_orders', 'user_id', 'owner'), ('public.hr_days', 'user_id', 'owner'), ('public.client_punch_voids', 'id', 'own'), ('public.client_punch_voids', 'user_id', 'owner'), ('public.client_punch_voids', 'requested_by', 'user_loose'), ('public.client_punch_voids', 'decided_by', 'user_loose')$t$),
    ('org_transfer.spec()', $t$) v(ord, rel, key_col, filter, order_by, mode, digest_exclude, null_cols) ORDER BY ord$t$,
     $t$,(43, 'public.hr_days', NULL, 'user_id = ANY({M})', 'user_id, day', 'rows', '{}', '{}') ,(44, 'public.client_punch_voids', NULL, 'user_id = ANY({M})', 'created_at, id', 'rows', '{}', '{}') ) v(ord, rel, key_col, filter, order_by, mode, digest_exclude, null_cols) ORDER BY ord$t$),
    ('public.approval_setup_summary()', $t$'pending_voids', (SELECT count(*)$t$,
     $t$'pending_voids', (SELECT count(*) FROM public.client_punch_voids w JOIN public.profiles q ON q.id = w.user_id WHERE q.organization_id = org AND w.status = 'pending') + (SELECT count(*)$t$),
    ('public.my_approval_count()', $t$UNION ALL SELECT v.user_id FROM public.punch_void_requests v WHERE v.status = 'pending'$t$,
     $t$UNION ALL SELECT v.user_id FROM public.punch_void_requests v WHERE v.status = 'pending'
            UNION ALL SELECT w.user_id FROM public.client_punch_voids w WHERE w.status = 'pending'$t$),
    ('public.hr_batch_accept(jsonb,text,jsonb,jsonb,boolean,date,boolean)', $t$'client_punches', 'overtime_orders']) a$t$,
     $t$'client_punches', 'overtime_orders', 'hr_days']) a$t$),
    ('public.import_hr_data(jsonb,boolean)', $t$((oo ->> 'to' || '-01')::date + interval '1 month' - interval '1 day')::date END,$t$,
     $t$((oo ->> 'to' || '-01')::date + interval '1 month' - interval '1 day')::date END,
      CASE WHEN NOT (hd ->> 'older')::boolean THEN (hd ->> 'from' || '-01')::date END, CASE WHEN NOT (hd ->> 'older')::boolean THEN ((hd ->> 'to' || '-01')::date + interval '1 month' - interval '1 day')::date END,$t$),
    ('public.import_hr_data(jsonb,boolean)', $t$orders_from, orders_to, closures,$t$,
     $t$orders_from, orders_to, days_from, days_to, closures,$t$),
    ('public.import_hr_data(jsonb,boolean)', $t$'overtime_orders', oo - 'unknown', 'unknown_count'$t$,
     $t$'overtime_orders', oo - 'unknown', 'hr_days', hd - 'unknown', 'unknown_count'$t$),
    ('public.import_hr_data(jsonb,boolean)', $t$jsonb_array_elements_text(oo -> 'unknown')) u(x)$t$,
     $t$jsonb_array_elements_text(oo -> 'unknown') UNION SELECT jsonb_array_elements_text(hd -> 'unknown')) u(x)$t$),
    ('public.import_hr_data(jsonb,boolean)', $t$    oo := public.hr_import_orders(_doc, org, ver);$t$,
     $t$    oo := public.hr_import_orders(_doc, org, ver);
    hd := public.hr_import_days(_doc, org, ver);
    PERFORM public.client_voids_settle(org);$t$),
    ('public.import_hr_data(jsonb,boolean)', $t$cl jsonb; oo jsonb;$t$,
     $t$cl jsonb; oo jsonb; hd jsonb;$t$),
    ('public.import_hr_data(jsonb,boolean)', $t$THEN ARRAY['overtime_order_days'] ELSE '{}'::text[] END, '{}', 'counts')$t$,
     $t$THEN ARRAY['overtime_order_days'] ELSE '{}'::text[] END || CASE WHEN _doc ? 'hr_days' THEN ARRAY['hr_days'] ELSE '{}'::text[] END, '{}', 'counts')$t$),
    ('public.import_hr_data(jsonb,boolean)', $t$'client_punches', 'overtime_orders'], 'súbor')$t$,
     $t$'client_punches', 'overtime_orders', 'hr_days'], 'súbor')$t$)
  ) x(fn, stary, novy) LOOP
    def := pg_get_functiondef(u.fn::regprocedure);
    CONTINUE WHEN position(u.novy IN def) = 0;
    EXECUTE replace(def, u.novy, u.stary);
  END LOOP;
END
$spat$;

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

DROP FUNCTION IF EXISTS public.request_client_punch_void(uuid, timestamptz, text, text, text), public.decide_client_punch_void(uuid, boolean), public.client_void_export(),
  public.hr_import_days(jsonb, uuid, text), public.client_voids_settle(uuid);
DROP TABLE IF EXISTS public.client_punch_voids, public.hr_days;
ALTER TABLE public.hr_imports DROP COLUMN IF EXISTS days_from, DROP COLUMN IF EXISTS days_to;
REVOKE ALL ON FUNCTION public.hr_month_data(uuid, date) FROM PUBLIC, anon, authenticated;
NOTIFY pgrst, 'reload schema';
