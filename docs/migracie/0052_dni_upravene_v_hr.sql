-- 0052: dni upravené v HR sa po dávke ukážu zamestnancovi celé a zamestnanec môže požiadať o zneplatnenie razenia z klienta v Accesse (kontrakt 1.12.0).
-- Rozhodnuté 30. 12. 2026.
--
-- Prečo: opravu urobenú v HR Accesse aplikácia doteraz ukázala až po uzávierke mesiaca a chybné razenie z klienta sa dalo zrušiť len v HR.
-- Ako: HR Access (2.35.0) pošle deň, ktorý ručne upravil, celý: razenia, čísla dňa a razenia aplikácie, ktoré zrušil. Mesiac ho vráti v kľúči „hr“ ako „hr_days“.
--   Za mesiace súboru je zoznam úplný a nahradí predošlý; starší súbor sa nepoužije. Žiadosť o zneplatnenie razenia z klienta rozhodne vedúci
--   a schválená ide v dávke do HR (client_voids.csv). Razenie sa počíta, kým ho HR nezruší.
--
-- Čo sa mení:
--   * nové tabuľky hr_days a client_punch_voids (RLS zapnuté; žiadosti číta ten, kto smie vidieť zamestnanca, zapisujú len funkcie), stĺpce hr_imports.days_from a days_to,
--   * nové funkcie request_client_punch_void, decide_client_punch_void, client_void_export a interné hr_import_days, client_voids_settle,
--   * import_hr_data, hr_batch_accept, hr_month_data, my_approval_count a approval_setup_summary poznajú nové údaje; org_transfer.spec() a import_refs() nové tabuľky.
--
-- Vplyv: punches, profiles, hash reťaz ani export razení sa nemenia. Razenie aplikácie, ktoré HR zrušila, sa nezneplatní, len sa ukáže, že neplatí.
-- Riziká: dôvod žiadosti vidí zamestnanec, jeho vedúci, zástupca a správca; do HR ani do auditu nejde. Súbor nesie len osobné číslo.
--
-- Predpoklady: 0050. Opakovateľná. Po opätovnom spustení 0040, 0045 alebo 0046 treba 0052 spustiť znova. PRED SPUSTENÍM: záloha (docs/ZALOHA-DATABAZY.md), neprebieha export organizácie.
-- Poradie: migrácia, aplikácia, HR Access 2.35.0 (staršia HR dávku so schváleným zneplatnením odmietne). Návrat: 0052_spat_zachranny.sql (pred návratom 0050 a starších).
-- Pred prenosom organizácie treba 0052 na oboch serveroch. Spúšťa sa cez psql (-1) alebo v SQL editore, nikdy nie na Lovable Cloud bez súhlasu vlastníka.

DO $predpoklady$
BEGIN
  IF to_regprocedure('public.no_attendance_days(uuid,date,date)') IS NULL OR to_regprocedure('public.hr_import_orders(jsonb,uuid,text)') IS NULL OR to_regclass('public.hr_batches') IS NULL
     OR to_regprocedure('public.can_approve_for(uuid)') IS NULL THEN
    RAISE EXCEPTION 'Migrácia 0052 potrebuje migráciu 0050. Nič sa nezmenilo.';
  END IF;
  IF EXISTS (SELECT 1 FROM org_transfer.transfers t WHERE t.state IN ('ready', 'exported')) THEN
    RAISE EXCEPTION 'Prebieha prenos organizácie (export). Dokončite alebo zrušte ho a migráciu 0052 spustite znova. Nič sa nezmenilo.';
  END IF;
END
$predpoklady$;

-- ===================================================================================================== 1. tabuľky
CREATE TABLE IF NOT EXISTS public.hr_days (
  user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  day date NOT NULL,
  worked_min int NOT NULL, expected_min int NOT NULL, balance_min int NOT NULL, overtime_min int NOT NULL,
  punches jsonb NOT NULL,                 -- [{time, interruption, phase, origin, external_id}] ako v súbore
  rejected text[] NOT NULL DEFAULT '{}',  -- client_uuid razení aplikácie, ktoré HR zrušila
  PRIMARY KEY (user_id, day)
);
COMMENT ON TABLE public.hr_days IS 'Migrácia 0052: dni ručne upravené v HR Accesse, celé tak, ako tam platia. Zapisuje import_hr_data, číta hr_month_data.';
CREATE TABLE IF NOT EXISTS public.client_punch_voids (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  at timestamp NOT NULL,                  -- miestny čas razenia, ako v hr_client_punches
  code text NOT NULL, direction text NOT NULL CHECK (direction IN ('IN', 'OUT')),
  requested_by uuid NOT NULL,
  reason text NOT NULL CHECK (length(btrim(reason)) BETWEEN 3 AND 500),
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'approved', 'rejected', 'settled')),   -- settled = HR razenie vybavila skôr, než vedúci rozhodol
  decided_by uuid, decided_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS client_punch_void_one_open ON public.client_punch_voids (user_id, at, code, direction) WHERE status IN ('pending', 'approved');
COMMENT ON TABLE public.client_punch_voids IS 'Migrácia 0052: žiadosti o zneplatnenie razenia z klienta v Accesse. Schválené idú v dávke do HR.';
ALTER TABLE public.hr_days ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.client_punch_voids ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.hr_days, public.client_punch_voids FROM PUBLIC, anon, authenticated;
GRANT ALL ON public.hr_days, public.client_punch_voids TO service_role;
GRANT SELECT ON public.client_punch_voids TO authenticated;
DROP POLICY IF EXISTS client_punch_void_read ON public.client_punch_voids;
CREATE POLICY client_punch_void_read ON public.client_punch_voids FOR SELECT TO authenticated USING (public.can_see(user_id));
ALTER TABLE public.hr_imports ADD COLUMN IF NOT EXISTS days_from date, ADD COLUMN IF NOT EXISTS days_to date;   -- NULL = súbor upravené dni nemal alebo bol starší

-- ===================================================================================================== 2. čítanie
CREATE OR REPLACE FUNCTION public.hr_month_data(_uid uuid, _m date) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE m date := date_trunc('month', _m)::date; c public.hr_closures; ab jsonb; outs jsonb; pu jsonb; oo jsonb; ov text; hd jsonb;
BEGIN
  IF _uid IS NULL THEN RETURN NULL; END IF;
  SELECT * INTO c FROM public.hr_closures x WHERE x.user_id = _uid AND x.closed AND x.year = extract(year FROM m)::int AND x.month = extract(month FROM m)::int;
  SELECT jsonb_agg(jsonb_build_object('day', to_char(a.day, 'YYYY-MM-DD'), 'items', a.items) ORDER BY a.day) INTO ab
    FROM public.hr_absences a WHERE a.user_id = _uid AND a.day >= m AND a.day < (m + interval '1 month')::date;
  SELECT jsonb_agg(jsonb_build_object('at', to_char(k.at AT TIME ZONE 'Europe/Bratislava' AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'), 'code', k.code, 'direction', k.direction,
      'void', (SELECT v.status FROM public.client_punch_voids v WHERE (v.user_id, v.at, v.code, v.direction) = (k.user_id, k.at, k.code, k.direction) AND v.status IN ('pending', 'approved')))
      ORDER BY k.at, k.code, k.direction) INTO pu
    FROM public.hr_client_punches k WHERE k.user_id = _uid AND k.at >= m AND k.at < (m + interval '1 month');
  SELECT jsonb_agg(to_char(o.day, 'YYYY-MM-DD') ORDER BY o.day) INTO oo
    FROM public.hr_overtime_orders o WHERE o.user_id = _uid AND o.day >= m AND o.day < (m + interval '1 month')::date;
  SELECT jsonb_agg(jsonb_build_object('day', to_char(d.day, 'YYYY-MM-DD'), 'worked_min', d.worked_min, 'expected_min', d.expected_min, 'balance_min', d.balance_min, 'overtime_min', d.overtime_min,
      'punches', (SELECT COALESCE(jsonb_agg((x.v - 'external_id') || jsonb_build_object('punch_id', p.id) ORDER BY x.o), '[]'::jsonb)
          FROM jsonb_array_elements(d.punches) WITH ORDINALITY x(v, o) LEFT JOIN public.punches p ON p.user_id = _uid AND p.client_uuid::text = lower(x.v ->> 'external_id')),
      'rejected', (SELECT COALESCE(jsonb_agg(p.id ORDER BY p.id), '[]'::jsonb) FROM public.punches p WHERE p.user_id = _uid AND p.client_uuid::text = ANY (d.rejected))) ORDER BY d.day) INTO hd
    FROM public.hr_days d WHERE d.user_id = _uid AND d.day >= m AND d.day < (m + interval '1 month')::date;
  -- posledný súbor z HR, ktorý príkazy za tento mesiac niesol; bez neho aplikácia nevie, či príkaz chýba, alebo len ešte neprišiel
  SELECT max(h.closures_version) INTO ov FROM public.hr_imports h JOIN public.profiles p ON p.organization_id = h.organization_id
   WHERE p.id = _uid AND m BETWEEN h.orders_from AND h.orders_to;
  IF c.user_id IS NULL AND ab IS NULL AND pu IS NULL AND ov IS NULL AND hd IS NULL THEN RETURN NULL; END IF;
  IF c.user_id IS NOT NULL THEN
    SELECT COALESCE(jsonb_agg(p.id ORDER BY p.client_time, p.id), '[]'::jsonb) INTO outs FROM public.punches p
     WHERE p.user_id = _uid AND p.voided_at IS NULL AND p.client_time >= m::timestamp AT TIME ZONE 'Europe/Bratislava'
       AND p.client_time < (m + interval '1 month')::timestamp AT TIME ZONE 'Europe/Bratislava' AND NOT p.client_uuid::text = ANY (c.counted);
  END IF;
  RETURN jsonb_build_object('absences', COALESCE(ab, '[]'::jsonb), 'punches', COALESCE(pu, '[]'::jsonb),
    'overtime_orders', COALESCE(oo, '[]'::jsonb), 'hr_days', COALESCE(hd, '[]'::jsonb),
    'orders_at', CASE WHEN ov IS NOT NULL THEN translate(left(ov, 10), '.', '-') || 'T' || substr(ov, 12, 2) || ':' || substr(ov, 14, 2) END,
    'closure', CASE WHEN c.user_id IS NULL THEN NULL ELSE jsonb_build_object('changed_at', to_char(c.changed_at, 'YYYY-MM-DD"T"HH24:MI:SS'), 'report_code', c.report_code,
      'worked_min', c.worked_min, 'expected_min', c.expected_min, 'balance_min', c.balance_min, 'days', c.days, 'outside', outs) END);
END $$;

-- ===================================================================================================== 3. prijatie časti hr_days
-- Volá ju len import_hr_data (oprávnenie, zámok aj náhľad rieši ona). NULL = súbor túto časť nemá. Chybný údaj = výnimka, neprijme sa nič.
CREATE OR REPLACE FUNCTION public.hr_import_days(_doc jsonb, _org uuid, _ver text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  c jsonb := _doc -> 'hr_days'; mf text; mt text; fr date; till date; last_ver text; older boolean; d jsonb; p jsonb; i int := 0; prev text; ok boolean; uid uuid; pn text; dt date;
  u text := '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'; rej text[]; n_total int; n_new int := 0; n_changed int := 0; n_removed int := 0; unk text[] := '{}';
  seen_u uuid[] := '{}'; seen_d date[] := '{}'; old public.hr_days;
BEGIN
  IF NOT _doc ? 'hr_days' THEN RETURN NULL; END IF;
  PERFORM public.hr_check_keys(c, ARRAY['from_month', 'to_month', 'days'], '{}', 'časť upravených dní');
  mf := c ->> 'from_month'; mt := c ->> 'to_month';
  IF COALESCE(mf, '') !~ '^(20[0-9]{2}|2100)-(0[1-9]|1[0-2])$' OR COALESCE(mt, '') !~ '^(20[0-9]{2}|2100)-(0[1-9]|1[0-2])$' OR mf > mt OR jsonb_typeof(c -> 'days') <> 'array' THEN
    RAISE EXCEPTION 'Súbor z HR: neplatný rozsah upravených dní';
  END IF;
  fr := (mf || '-01')::date; till := ((mt || '-01')::date + interval '1 month' - interval '1 day')::date;
  n_total := jsonb_array_length(c -> 'days');
  IF public.hr_int(_doc #> '{counts,hr_days}', 0, 999999999) IS DISTINCT FROM n_total THEN RAISE EXCEPTION 'Súbor z HR nie je úplný (nesedia počty). Vytvorte ho znova.'; END IF;
  IF (SELECT count(DISTINCT (x.v ->> 'personnel_number', x.v ->> 'date')) FROM jsonb_array_elements(c -> 'days') x(v)) <> n_total THEN RAISE EXCEPTION 'Súbor z HR: upravený deň je v súbore dvakrát'; END IF;
  SELECT max(h.closures_version) INTO last_ver FROM public.hr_imports h WHERE h.organization_id = _org AND h.days_from IS NOT NULL;
  older := COALESCE(last_ver > _ver, false);

  FOR d IN SELECT x.v FROM jsonb_array_elements(c -> 'days') WITH ORDINALITY x(v, o) ORDER BY x.o LOOP
    i := i + 1;
    PERFORM public.hr_check_keys(d, ARRAY['personnel_number', 'date', 'worked_min', 'expected_min', 'balance_min', 'overtime_min', 'punches', 'rejected'], '{}', 'upravený deň č. ' || i);
    pn := d ->> 'personnel_number';
    ok := COALESCE(jsonb_typeof(d -> 'personnel_number') = 'string' AND pn ~ '^[0-9A-Za-z]{1,20}$' AND d ->> 'date' ~ '^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$'
      AND public.hr_int(d -> 'worked_min', 0, 2880) IS NOT NULL AND public.hr_int(d -> 'expected_min', 0, 1440) IS NOT NULL AND public.hr_int(d -> 'balance_min', -1440, 2880) IS NOT NULL
      AND public.hr_int(d -> 'overtime_min', 0, 1440) IS NOT NULL AND jsonb_typeof(d -> 'punches') = 'array' AND jsonb_typeof(d -> 'rejected') = 'array', false);
    IF ok THEN ok := left(d ->> 'date', 7) BETWEEN mf AND mt AND right(d ->> 'date', 2)::int <= extract(day FROM (left(d ->> 'date', 7) || '-01')::date + interval '1 month' - interval '1 day')
      AND jsonb_array_length(d -> 'punches') <= 200 AND jsonb_array_length(d -> 'rejected') <= 200; END IF;
    IF ok THEN
      prev := '';
      FOR p IN SELECT x.v FROM jsonb_array_elements(d -> 'punches') WITH ORDINALITY x(v, o) ORDER BY x.o LOOP
        ok := ok AND COALESCE(jsonb_typeof(p) = 'object' AND (SELECT count(*) FROM jsonb_object_keys(p)) = CASE WHEN p ->> 'origin' = 'TERMINAL' THEN 5 ELSE 4 END
          AND p ->> 'time' ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' AND p ->> 'time' >= prev AND public.hr_int(p -> 'interruption', 1, 9999) IS NOT NULL AND p ->> 'phase' IN ('START', 'END')
          AND p ->> 'origin' IN ('TERMINAL', 'CLIENT', 'HR') AND (p ->> 'origin' <> 'TERMINAL' OR p ->> 'external_id' ~ u), false);
        EXIT WHEN NOT ok;
        prev := p ->> 'time';
      END LOOP;
    END IF;
    IF ok THEN
      SELECT COALESCE(array_agg(lower(x) ORDER BY lower(x)), '{}') INTO rej FROM jsonb_array_elements_text(d -> 'rejected') x;
      ok := NOT EXISTS (SELECT 1 FROM unnest(rej) x WHERE x IS NULL OR x !~ u) AND (SELECT count(*) = count(DISTINCT y.x) FROM (SELECT unnest(rej) AS x
        UNION ALL SELECT lower(z.v ->> 'external_id') FROM jsonb_array_elements(d -> 'punches') z(v) WHERE z.v ? 'external_id') y);
    END IF;
    IF NOT ok THEN RAISE EXCEPTION 'Súbor z HR: upravený deň č. % má neplatné údaje', i; END IF;

    uid := public.hr_user(_org, pn); dt := (d ->> 'date')::date;
    IF uid IS NULL THEN IF NOT pn = ANY (unk) THEN unk := unk || pn; END IF; CONTINUE; END IF;
    seen_u := seen_u || uid; seen_d := seen_d || dt;
    CONTINUE WHEN older;
    SELECT * INTO old FROM public.hr_days x WHERE x.user_id = uid AND x.day = dt;
    IF old.user_id IS NULL THEN n_new := n_new + 1;
    ELSIF (old.worked_min, old.expected_min, old.balance_min, old.overtime_min, old.punches, old.rejected)
      IS DISTINCT FROM ((d ->> 'worked_min')::int, (d ->> 'expected_min')::int, (d ->> 'balance_min')::int, (d ->> 'overtime_min')::int, d -> 'punches', rej) THEN n_changed := n_changed + 1;
    ELSE CONTINUE; END IF;
    INSERT INTO public.hr_days (user_id, day, worked_min, expected_min, balance_min, overtime_min, punches, rejected)
    VALUES (uid, dt, (d ->> 'worked_min')::int, (d ->> 'expected_min')::int, (d ->> 'balance_min')::int, (d ->> 'overtime_min')::int, d -> 'punches', rej)
    ON CONFLICT (user_id, day) DO UPDATE SET worked_min = EXCLUDED.worked_min, expected_min = EXCLUDED.expected_min, balance_min = EXCLUDED.balance_min, overtime_min = EXCLUDED.overtime_min,
      punches = EXCLUDED.punches, rejected = EXCLUDED.rejected;
  END LOOP;
  IF NOT older THEN
    DELETE FROM public.hr_days k USING public.profiles f WHERE f.id = k.user_id AND f.organization_id = _org AND k.day BETWEEN fr AND till
      AND NOT EXISTS (SELECT 1 FROM unnest(seen_u, seen_d) s(a, b) WHERE s.a = k.user_id AND s.b = k.day);
    GET DIAGNOSTICS n_removed = ROW_COUNT;
  END IF;
  RETURN jsonb_build_object('from', mf, 'to', mt, 'older', older, 'new', n_new, 'changed', n_changed, 'removed', n_removed, 'total', n_total, 'unknown', to_jsonb(unk));
END $$;

-- Čakajúca žiadosť, ktorú už netreba: HR razenie zrušila alebo deň upravila. Volá ju len import_hr_data.
CREATE OR REPLACE FUNCTION public.client_voids_settle(_org uuid) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = '' AS $$
  UPDATE public.client_punch_voids v SET status = 'settled', decided_at = now() FROM public.profiles f
   WHERE f.id = v.user_id AND f.organization_id = _org AND v.status = 'pending'
     AND (EXISTS (SELECT 1 FROM public.hr_days d WHERE d.user_id = v.user_id AND d.day = v.at::date)
       OR NOT EXISTS (SELECT 1 FROM public.hr_client_punches k WHERE (k.user_id, k.at, k.code, k.direction) = (v.user_id, v.at, v.code, v.direction)))
$$;

-- ===================================================================================================== 4. žiadosť o zneplatnenie razenia z klienta
CREATE OR REPLACE FUNCTION public.request_client_punch_void(_user uuid, _at timestamptz, _code text, _direction text, _reason text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE r text := btrim(COALESCE(_reason, '')); loc timestamp := _at AT TIME ZONE 'Europe/Bratislava'; rid uuid;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Prihlásenie je potrebné'; END IF;
  IF length(r) < 3 OR length(r) > 500 THEN RAISE EXCEPTION 'Dôvod musí mať 3 až 500 znakov'; END IF;
  IF _user IS NULL OR public.can_see(_user) IS NOT TRUE THEN RAISE EXCEPTION 'Nemáte oprávnenie'; END IF;
  IF EXISTS (SELECT 1 FROM org_transfer.transfers t JOIN public.profiles p ON p.organization_id = t.organization_id WHERE p.id = _user AND t.state IN ('ready', 'exported')) THEN
    RAISE EXCEPTION 'Organizácia sa práve presúva na iný server. Skúste neskôr.';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.hr_client_punches k WHERE (k.user_id, k.at, k.code, k.direction) = (_user, loc, _code, _direction)) THEN RAISE EXCEPTION 'Razenie neexistuje'; END IF;
  IF public.month_locked(_user, _at) THEN RAISE EXCEPTION 'Mesiac je uzavretý'; END IF;
  IF EXISTS (SELECT 1 FROM public.hr_days d WHERE d.user_id = _user AND d.day = loc::date) THEN RAISE EXCEPTION 'Tento deň upravilo HR. Ďalšiu zmenu nahláste HR.'; END IF;
  BEGIN
    INSERT INTO public.client_punch_voids (user_id, at, code, direction, requested_by, reason) VALUES (_user, loc, _code, _direction, auth.uid(), r) RETURNING id INTO rid;
  EXCEPTION WHEN unique_violation THEN RAISE EXCEPTION 'Na toto razenie už žiadosť existuje';
  END;
  INSERT INTO public.audit_log (actor, action, target, details) VALUES (auth.uid(), 'void_requested', _user::text, jsonb_build_object('request_id', rid, 'client', true));
  RETURN rid;
END $$;

CREATE OR REPLACE FUNCTION public.decide_client_punch_void(_id uuid, _approve boolean) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE v public.client_punch_voids;
BEGIN
  IF _approve IS NULL THEN RAISE EXCEPTION 'Neplatná požiadavka'; END IF;
  SELECT * INTO v FROM public.client_punch_voids x WHERE x.id = _id FOR UPDATE;
  IF v.id IS NULL OR v.status <> 'pending' THEN RAISE EXCEPTION 'Žiadosť neexistuje alebo je vybavená'; END IF;
  IF public.can_approve_for(v.user_id) IS NOT TRUE THEN RAISE EXCEPTION 'Nemáte oprávnenie'; END IF;
  IF EXISTS (SELECT 1 FROM org_transfer.transfers t JOIN public.profiles p ON p.organization_id = t.organization_id WHERE p.id = v.user_id AND t.state IN ('ready', 'exported')) THEN
    RAISE EXCEPTION 'Organizácia sa práve presúva na iný server. Skúste neskôr.';
  END IF;
  IF _approve AND public.month_locked(v.user_id, v.at AT TIME ZONE 'Europe/Bratislava') THEN RAISE EXCEPTION 'Mesiac je uzavretý'; END IF;
  UPDATE public.client_punch_voids x SET status = CASE WHEN _approve THEN 'approved' ELSE 'rejected' END, decided_by = auth.uid(), decided_at = now() WHERE x.id = v.id;
  INSERT INTO public.audit_log (actor, action, target, details) VALUES (auth.uid(), CASE WHEN _approve THEN 'void_approved' ELSE 'void_rejected' END, v.user_id::text,
    jsonb_build_object('request_id', v.id, 'client', true, 'as', public.approval_basis(v.user_id)));
END $$;

-- Schválené zneplatnenia, ktoré HR ešte neurobila (razenie stále uvádza a deň sama neupravila). Pre dávku do HR, len správca.
CREATE OR REPLACE FUNCTION public.client_void_export() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE org uuid := public.settings_admin_org();
BEGIN
  RETURN (SELECT COALESCE(jsonb_agg(jsonb_build_object('organization_id', org, 'personnel_number', f.sap_id, 'at', to_char(v.at, 'YYYY-MM-DD HH24:MI:SS'), 'code', v.code, 'direction', v.direction,
      'voided_at', public.hr_utc(v.decided_at)) ORDER BY v.at, f.sap_id, v.code, v.direction), '[]'::jsonb)
    FROM public.client_punch_voids v JOIN public.profiles f ON f.id = v.user_id
    JOIN public.hr_client_punches k ON (k.user_id, k.at, k.code, k.direction) = (v.user_id, v.at, v.code, v.direction)
   WHERE f.organization_id = org AND v.status = 'approved' AND f.sap_id ~ '^[0-9A-Za-z]{1,20}$' AND NOT EXISTS (SELECT 1 FROM public.hr_days d WHERE d.user_id = v.user_id AND d.day = v.at::date));
END $$;

-- ===================================================================================================== 5. úpravy existujúcich funkcií: v každej sa nahradí presne jedno miesto; iná podoba migráciu zastaví
DO $uprava$
DECLARE u record; def text; pocet int;
BEGIN
  FOR u IN SELECT * FROM (VALUES
    ('public.import_hr_data(jsonb,boolean)', $t$'client_punches', 'overtime_orders'], 'súbor')$t$,
     $t$'client_punches', 'overtime_orders', 'hr_days'], 'súbor')$t$),
    ('public.import_hr_data(jsonb,boolean)', $t$THEN ARRAY['overtime_order_days'] ELSE '{}'::text[] END, '{}', 'counts')$t$,
     $t$THEN ARRAY['overtime_order_days'] ELSE '{}'::text[] END || CASE WHEN _doc ? 'hr_days' THEN ARRAY['hr_days'] ELSE '{}'::text[] END, '{}', 'counts')$t$),
    ('public.import_hr_data(jsonb,boolean)', $t$cl jsonb; oo jsonb;$t$,
     $t$cl jsonb; oo jsonb; hd jsonb;$t$),
    ('public.import_hr_data(jsonb,boolean)', $t$    oo := public.hr_import_orders(_doc, org, ver);$t$,
     $t$    oo := public.hr_import_orders(_doc, org, ver);
    hd := public.hr_import_days(_doc, org, ver);
    PERFORM public.client_voids_settle(org);$t$),
    ('public.import_hr_data(jsonb,boolean)', $t$jsonb_array_elements_text(oo -> 'unknown')) u(x)$t$,
     $t$jsonb_array_elements_text(oo -> 'unknown') UNION SELECT jsonb_array_elements_text(hd -> 'unknown')) u(x)$t$),
    ('public.import_hr_data(jsonb,boolean)', $t$'overtime_orders', oo - 'unknown', 'unknown_count'$t$,
     $t$'overtime_orders', oo - 'unknown', 'hr_days', hd - 'unknown', 'unknown_count'$t$),
    ('public.import_hr_data(jsonb,boolean)', $t$orders_from, orders_to, closures,$t$,
     $t$orders_from, orders_to, days_from, days_to, closures,$t$),
    ('public.import_hr_data(jsonb,boolean)', $t$((oo ->> 'to' || '-01')::date + interval '1 month' - interval '1 day')::date END,$t$,
     $t$((oo ->> 'to' || '-01')::date + interval '1 month' - interval '1 day')::date END,
      CASE WHEN NOT (hd ->> 'older')::boolean THEN (hd ->> 'from' || '-01')::date END, CASE WHEN NOT (hd ->> 'older')::boolean THEN ((hd ->> 'to' || '-01')::date + interval '1 month' - interval '1 day')::date END,$t$),
    ('public.hr_batch_accept(jsonb,text,jsonb,jsonb,boolean,date,boolean)', $t$'client_punches', 'overtime_orders']) a$t$,
     $t$'client_punches', 'overtime_orders', 'hr_days']) a$t$),
    ('public.my_approval_count()', $t$UNION ALL SELECT v.user_id FROM public.punch_void_requests v WHERE v.status = 'pending'$t$,
     $t$UNION ALL SELECT v.user_id FROM public.punch_void_requests v WHERE v.status = 'pending'
            UNION ALL SELECT w.user_id FROM public.client_punch_voids w WHERE w.status = 'pending'$t$),
    ('public.approval_setup_summary()', $t$'pending_voids', (SELECT count(*)$t$,
     $t$'pending_voids', (SELECT count(*) FROM public.client_punch_voids w JOIN public.profiles q ON q.id = w.user_id WHERE q.organization_id = org AND w.status = 'pending') + (SELECT count(*)$t$),
    ('org_transfer.spec()', $t$) v(ord, rel, key_col, filter, order_by, mode, digest_exclude, null_cols) ORDER BY ord$t$,
     $t$,(43, 'public.hr_days', NULL, 'user_id = ANY({M})', 'user_id, day', 'rows', '{}', '{}') ,(44, 'public.client_punch_voids', NULL, 'user_id = ANY({M})', 'created_at, id', 'rows', '{}', '{}') ) v(ord, rel, key_col, filter, order_by, mode, digest_exclude, null_cols) ORDER BY ord$t$),
    ('org_transfer.import_refs()', $t$('public.hr_overtime_orders', 'user_id', 'owner')$t$,
     $t$('public.hr_overtime_orders', 'user_id', 'owner'), ('public.hr_days', 'user_id', 'owner'), ('public.client_punch_voids', 'id', 'own'), ('public.client_punch_voids', 'user_id', 'owner'), ('public.client_punch_voids', 'requested_by', 'user_loose'), ('public.client_punch_voids', 'decided_by', 'user_loose')$t$)
  ) x(fn, stary, novy) LOOP
    def := pg_get_functiondef(u.fn::regprocedure);
    CONTINUE WHEN position(u.novy IN def) > 0;
    pocet := (length(def) - length(replace(def, u.stary, ''))) / length(u.stary);
    IF pocet <> 1 THEN
      RAISE EXCEPTION 'Migrácia 0052: % má inú podobu, než sa očakávalo (hľadaný text je % ×, nie raz). Nič sa nezmenilo. Pošlite výpis definície funkcie.', u.fn, pocet;
    END IF;
    EXECUTE replace(def, u.stary, u.novy);
  END LOOP;
END
$uprava$;

-- ===================================================================================================== 6. práva
REVOKE ALL ON FUNCTION public.hr_import_days(jsonb, uuid, text), public.client_voids_settle(uuid), public.hr_month_data(uuid, date) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.request_client_punch_void(uuid, timestamptz, text, text, text), public.decide_client_punch_void(uuid, boolean), public.client_void_export() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.request_client_punch_void(uuid, timestamptz, text, text, text), public.decide_client_punch_void(uuid, boolean), public.client_void_export() TO authenticated, service_role;

NOTIFY pgrst, 'reload schema';
