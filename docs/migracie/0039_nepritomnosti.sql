-- 0039: žiadosť o neprítomnosť na celé dni alebo pol dňa (dovolenka, PN a ďalšie celodenné druhy), rozhodnuté 28. 12. 2026.
--
-- Ako to funguje: jedna žiadosť „od – do“ (alebo pol dňa v jeden deň). Druhy určuje HR: prerušenia s príznakmi „žiadosť“ a „celý deň“ z platnej konfigurácie.
--   * Druh so schvaľovaním (dovolenka): čaká na vedúceho alebo zástupcu; po schválení vznikne razenie na každý pracovný deň.
--   * Druh bez schvaľovania (PN na vedomie): platí hneď, vedúci ho len berie na vedomie. Smie ho zadať aj vedúci za zamestnanca.
--   * Koniec sa dá skrátiť (skorší návrat, zrušenie) a pri druhu bez schvaľovania aj predĺžiť. Zrušenie schválenej dovolenky zamestnancom schvaľuje vedúci.
--   * Pracovné dni a denný fond: plán z HR Accessu pre zamestnanca, inak pondelok až piatok bez sviatkov z konfigurácie a fond zamestnanca.
--
-- Čo sa mení:
--   * nová tabuľka absence_requests (RLS: číta ten, kto smie vidieť zamestnanca; zápis len cez funkcie),
--   * nové funkcie: absence_options, absence_preview, absence_request, absence_cancel, absence_extend, absence_ack, decide_absence, decide_absence_cancel
--     (prihlásený používateľ), kiosk_absence (kiosk) a interné absence_types, absence_days, absence_create, absence_apply, absence_void, absence_shorten, absence_prolong,
--   * kiosk_approval_info, kiosk_approval_list a kiosk_approval_decide (0037) poznajú neprítomnosti; org_transfer.spec() a import_refs() novú tabuľku.
--
-- Vplyv na punches: celý deň = jedno razenie (kód druhu, OUT, 08:00) ako doterajšia schválená žiadosť; pol dňa = dvojica OUT a IN toho istého kódu. Zdroj 'correction',
-- do stĺpca device ide „neprítomnosť <id žiadosti>“. Zrušený deň sa zneplatní rovnako ako po schválenej žiadosti o zneplatnenie (punch_void_requests). Vzorec hash reťaze,
-- export, contract/, access/ ani profiles sa nemenia. Do audit_log idú absence.* (druh a dni, bez dôvodu: dôvod sa pri neprítomnosti nezbiera).
--
-- Riziká: spúšťač punches_chain stráži uzavretý mesiac aj tu; žiadosť cez uzavretý mesiac sa odmietne celá. Plán na budúce mesiace nemusí byť v konfigurácii, vtedy sa berie
-- kalendár a sviatky z nej (ak chýba sviatok budúceho roka, deň sa započíta ako pracovný; fond dňa sa pri výpočte berie z plánu, keď príde).
--
-- Predpoklady: 0022, 0031, 0032, 0037. Opakovateľná. PRED SPUSTENÍM: záloha (docs/ZALOHA-DATABAZY.md), neprebieha export organizácie.
-- Poradie: najprv migrácia, potom aplikácia. Návrat: 0039_spat_zachranny.sql. Prenos organizácie: pred prenosom treba 0039 na oboch serveroch.
-- Spúšťa sa cez psql (-1) alebo v SQL editore, nikdy nie na Lovable Cloud bez súhlasu vlastníka.

DO $predpoklady$
BEGIN
  IF to_regprocedure('public.settings_version_for(uuid,date)') IS NULL OR to_regprocedure('public.kiosk_month_plan(uuid,uuid,date)') IS NULL
     OR to_regprocedure('public.can_approve_for(uuid)') IS NULL OR to_regprocedure('public.kiosk_approval_list(text,text,uuid)') IS NULL
     OR to_regprocedure('public.kiosk_identify(public.kiosks,text,uuid)') IS NULL OR to_regclass('public.punch_void_requests') IS NULL THEN
    RAISE EXCEPTION 'Migrácia 0039 potrebuje migrácie 0022, 0031, 0032 a 0037. Nič sa nezmenilo.';
  END IF;
  IF EXISTS (SELECT 1 FROM org_transfer.transfers t WHERE t.state IN ('ready', 'exported')) THEN
    RAISE EXCEPTION 'Prebieha prenos organizácie (export). Dokončite alebo zrušte ho a migráciu 0039 spustite znova. Nič sa nezmenilo.';
  END IF;
END
$predpoklady$;

CREATE OR REPLACE FUNCTION pg_temp.zamen_raz(def text, old text, new text, nazov text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE pocet int := (length(def) - length(replace(def, old, ''))) / length(old);
BEGIN
  IF pocet <> 1 THEN
    RAISE EXCEPTION 'Migrácia 0039: % má inú podobu, než sa očakávalo (hľadaný text je % ×, nie raz). Nič sa nezmenilo. Pošlite výpis definície funkcie.', nazov, pocet;
  END IF;
  RETURN replace(def, old, new);
END $$;

-- ===================================================================================================== 1. tabuľka
CREATE TABLE IF NOT EXISTS public.absence_requests (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  code text NOT NULL,
  date_from date NOT NULL,
  date_to date NOT NULL,
  -- pol dňa: začiatok v minútach od polnoci a dĺžka v minútach (polovica denného fondu); NULL = celé dni
  half_start_min int CHECK (half_start_min BETWEEN 0 AND 1439),
  half_min int CHECK (half_min BETWEEN 1 AND 720),
  needs_approval boolean NOT NULL,
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'approved', 'rejected', 'cancelled')),
  -- žiadosť o zrušenie schválenej neprítomnosti od tohto dňa do konca; čaká na vedúceho
  cancel_from date,
  created_by uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  decided_by uuid,
  decided_at timestamptz,
  ack_by uuid,
  ack_at timestamptz,
  CHECK (date_to >= date_from),
  CHECK ((half_start_min IS NULL) = (half_min IS NULL)),
  CHECK (half_start_min IS NULL OR (date_from = date_to AND half_start_min + half_min < 1440)),
  CHECK (cancel_from IS NULL OR (status = 'approved' AND cancel_from BETWEEN date_from AND date_to))
);
COMMENT ON TABLE public.absence_requests IS 'Migrácia 0039: žiadosti o neprítomnosť na celé dni alebo pol dňa. Zapisujú len funkcie absence_* a decide_absence*.';
CREATE INDEX IF NOT EXISTS absence_requests_user ON public.absence_requests (user_id, date_from);
CREATE INDEX IF NOT EXISTS absence_requests_open ON public.absence_requests (user_id)
  WHERE status = 'pending' OR cancel_from IS NOT NULL OR (status = 'approved' AND NOT needs_approval AND ack_at IS NULL);
ALTER TABLE public.absence_requests ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.absence_requests FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.absence_requests TO authenticated;
GRANT ALL ON public.absence_requests TO service_role;
DROP POLICY IF EXISTS absence_read ON public.absence_requests;
CREATE POLICY absence_read ON public.absence_requests FOR SELECT TO authenticated USING (public.can_see(user_id));

-- ===================================================================================================== 2. interné funkcie
-- Druhy celodennej neprítomnosti platné v daný deň: príznaky „žiadosť“ a „celý deň“, práve jeden kód terminálu, kód je v číselníku.
-- Chýbajúci príznak schvaľovania: z Accessu „nie“ (Access vypisuje len zapnuté), v nastavení bez Accessu sa schvaľuje všetko okrem PN (SICK).
CREATE OR REPLACE FUNCTION public.absence_types(_org uuid, _day date) RETURNS TABLE(code text, label text, needs_approval boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  WITH v AS (SELECT x.config, x.origin FROM public.settings_versions x WHERE x.id = public.settings_version_for(_org, _day) AND x.organization_id = _org),
  i AS (SELECT e.value AS j, v.origin, v.config FROM v, jsonb_array_elements(CASE WHEN jsonb_typeof(v.config -> 'interruptions') = 'array' THEN v.config -> 'interruptions' ELSE '[]'::jsonb END) e
         WHERE e.value -> 'full_day_only' = 'true'::jsonb AND e.value -> 'terminal_request' = 'true'::jsonb),
  m AS (SELECT i.j, i.origin, (SELECT array_agg(c.value ->> 'code') FROM jsonb_array_elements(i.config -> 'terminal_code_map') c WHERE c.value -> 'interruption' = i.j -> 'code') AS codes FROM i)
  SELECT m.codes[1], left(COALESCE(m.j ->> 'name', m.codes[1]), 60),
         CASE WHEN jsonb_typeof(m.j -> 'needs_approval') = 'boolean' THEN (m.j ->> 'needs_approval')::boolean ELSE m.origin <> 'access' AND m.codes[1] <> 'SICK' END
    FROM m WHERE cardinality(m.codes) = 1 AND m.codes[1] <> 'WORK' AND EXISTS (SELECT 1 FROM public.absence_codes a WHERE a.code = m.codes[1])
   ORDER BY (m.j ->> 'code')::int
$$;

-- Pracovné dni zamestnanca v rozsahu a ich denný fond v minútach.
CREATE OR REPLACE FUNCTION public.absence_days(_org uuid, _uid uuid, _from date, _to date) RETURNS TABLE(day date, fund_min int)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE m date; pl jsonb; cfg jsonb; fund int; d date; n int; hol date[];
BEGIN
  IF _from IS NULL OR _to IS NULL OR _to < _from OR _to - _from > 400 THEN RETURN; END IF;
  SELECT round(p.daily_fund * 60)::int INTO fund FROM public.profiles p WHERE p.id = _uid AND p.organization_id = _org;
  m := date_trunc('month', _from)::date;
  WHILE m <= _to LOOP
    pl := public.kiosk_month_plan(_org, _uid, m);
    IF pl IS NULL THEN
      SELECT x.config INTO cfg FROM public.settings_versions x WHERE x.id = public.settings_version_for(_org, m) AND x.organization_id = _org;
      hol := ARRAY(SELECT (h.value ->> 'date')::date FROM jsonb_array_elements(CASE WHEN jsonb_typeof(cfg -> 'holidays') = 'array' THEN cfg -> 'holidays' ELSE '[]'::jsonb END) h
                    WHERE h.value ->> 'date' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$');
    END IF;
    FOR d IN SELECT g::date FROM generate_series(greatest(m, _from)::timestamp, least((m + interval '1 month' - interval '1 day')::date, _to)::timestamp, interval '1 day') g LOOP
      IF pl IS NOT NULL THEN n := COALESCE((pl -> 'expected_min' ->> (extract(day FROM d)::int - 1))::int, 0);
      ELSE n := CASE WHEN extract(isodow FROM d) < 6 AND NOT d = ANY (hol) THEN COALESCE(fund, 450) ELSE 0 END; END IF;
      IF n > 0 THEN day := d; fund_min := n; RETURN NEXT; END IF;
    END LOOP;
    m := (m + interval '1 month')::date;
  END LOOP;
END $$;

-- Vytvorí chýbajúce razenia žiadosti pre pracovné dni v rozsahu (celý deň jedno, pol dňa dvojica). Uzavretý mesiac odmietne spúšťač punches_chain.
CREATE OR REPLACE FUNCTION public.absence_apply(_id uuid, _from date, _to date) RETURNS int
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE r public.absence_requests; org uuid; tag text := 'neprítomnosť ' || _id; d record; t0 timestamptz; n int := 0;
BEGIN
  SELECT * INTO r FROM public.absence_requests a WHERE a.id = _id;
  SELECT p.organization_id INTO org FROM public.profiles p WHERE p.id = r.user_id;
  FOR d IN SELECT x.day FROM public.absence_days(org, r.user_id, _from, _to) x ORDER BY x.day LOOP
    t0 := (d.day + make_interval(mins => COALESCE(r.half_start_min, 480))) AT TIME ZONE 'Europe/Bratislava';
    CONTINUE WHEN EXISTS (SELECT 1 FROM public.punches p WHERE p.user_id = r.user_id AND p.device = tag AND p.client_time = t0 AND p.voided_at IS NULL);
    INSERT INTO public.punches (client_uuid, user_id, code, direction, client_time, source, device) VALUES (gen_random_uuid(), r.user_id, r.code, 'OUT', t0, 'correction', tag);
    IF r.half_min IS NOT NULL THEN
      INSERT INTO public.punches (client_uuid, user_id, code, direction, client_time, source, device)
      VALUES (gen_random_uuid(), r.user_id, r.code, 'IN', (d.day + make_interval(mins => r.half_start_min + r.half_min)) AT TIME ZONE 'Europe/Bratislava', 'correction', tag);
    END IF;
    n := n + 1;
  END LOOP;
  RETURN n;
END $$;

-- Zneplatní razenia žiadosti od daného dňa: rovnaká stopa ako po schválenej žiadosti o zneplatnenie, takže ich prevezme aj export zneplatnení.
CREATE OR REPLACE FUNCTION public.absence_void(_id uuid, _from date, _actor uuid) RETURNS int
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE r public.absence_requests; p record; vid uuid; n int := 0;
BEGIN
  SELECT * INTO r FROM public.absence_requests a WHERE a.id = _id;
  FOR p IN SELECT x.id, x.client_time FROM public.punches x
            WHERE x.user_id = r.user_id AND x.device = 'neprítomnosť ' || _id AND x.source = 'correction' AND x.voided_at IS NULL
              AND x.client_time >= _from::timestamp AT TIME ZONE 'Europe/Bratislava' ORDER BY x.id FOR UPDATE LOOP
    IF public.is_closed(r.user_id, p.client_time) THEN RAISE EXCEPTION 'Mesiac je uzavretý'; END IF;
    UPDATE public.punch_void_requests v SET status = 'approved', decided_by = _actor, decided_at = now() WHERE v.punch_id = p.id AND v.status = 'pending' RETURNING v.id INTO vid;
    IF vid IS NULL THEN
      INSERT INTO public.punch_void_requests (punch_id, user_id, requested_by, reason, status, decided_by, decided_at)
      VALUES (p.id, r.user_id, _actor, 'Zrušená neprítomnosť', 'approved', _actor, now()) RETURNING id INTO vid;
    END IF;
    UPDATE public.punches x SET voided_at = now(), void_request_id = vid WHERE x.id = p.id;
    vid := NULL;
    n := n + 1;
  END LOOP;
  RETURN n;
END $$;

-- Prekrýva sa rozsah s inou platnou alebo čakajúcou žiadosťou, alebo s celodenným razením z doterajšej žiadosti o opravu? Dve polovice dňa sa smú len dotýkať.
CREATE OR REPLACE FUNCTION public.absence_overlap(_org uuid, _uid uuid, _from date, _to date, _start int, _len int, _skip uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT EXISTS (SELECT 1 FROM public.absence_requests a
                  WHERE a.user_id = _uid AND a.id IS DISTINCT FROM _skip AND a.status IN ('pending', 'approved') AND a.date_from <= _to AND a.date_to >= _from
                    AND (_start IS NULL OR a.half_start_min IS NULL OR (a.half_start_min < _start + _len AND _start < a.half_start_min + a.half_min)))
      OR EXISTS (SELECT 1 FROM public.punches p
                  WHERE p.user_id = _uid AND p.voided_at IS NULL AND COALESCE(p.device, '') NOT LIKE 'neprítomnosť %'
                    AND p.code IN (SELECT t.code FROM public.absence_types(_org, _from) t)
                    AND p.client_time >= _from::timestamp AT TIME ZONE 'Europe/Bratislava' AND p.client_time < (_to + 1)::timestamp AT TIME ZONE 'Europe/Bratislava')
$$;

-- Spoločné vytvorenie žiadosti pre aplikáciu aj kiosk; oprávnenie overil volajúci. Výsledky: ok, bad_request, bad_code, bad_range, no_workdays, overlap, closed_month, too_old, too_many, transfer.
CREATE OR REPLACE FUNCTION public.absence_create(_org uuid, _uid uuid, _actor uuid, _code text, _from date, _to date, _half_start int, _via text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  today date := (now() AT TIME ZONE 'Europe/Bratislava')::date; oldest date; dl int; ty record; n int; fund int; half int; rid uuid; st text;
BEGIN
  IF _code IS NULL OR _from IS NULL OR _to IS NULL OR _to < _from OR (_half_start IS NOT NULL AND (_from <> _to OR _half_start NOT BETWEEN 0 AND 1439)) THEN
    RETURN jsonb_build_object('result', 'bad_request');
  END IF;
  IF _to > today + 366 OR _to - _from > 366 THEN RETURN jsonb_build_object('result', 'bad_range'); END IF;
  IF EXISTS (SELECT 1 FROM org_transfer.transfers t WHERE t.organization_id = _org AND t.state IN ('ready', 'exported')) THEN RETURN jsonb_build_object('result', 'transfer'); END IF;
  PERFORM pg_advisory_xact_lock(hashtext('absence:' || _uid::text));
  -- dozadu: aktuálny a predchádzajúci mesiac; predchádzajúci len do dňa correction_deadline_day (0 alebo chýba = bez lehoty)
  SELECT CASE WHEN x.config #>> '{rules,correction_deadline_day}' ~ '^[0-9]{1,2}$' THEN (x.config #>> '{rules,correction_deadline_day}')::int ELSE 0 END INTO dl
    FROM public.settings_versions x WHERE x.id = public.settings_version_for(_org, today);
  oldest := date_trunc('month', today)::date;
  IF COALESCE(dl, 0) = 0 OR extract(day FROM today) <= dl THEN oldest := (oldest - interval '1 month')::date; END IF;
  IF _from < oldest THEN RETURN jsonb_build_object('result', 'too_old'); END IF;
  SELECT * INTO ty FROM public.absence_types(_org, _from) t WHERE t.code = _code;
  IF ty.code IS NULL THEN RETURN jsonb_build_object('result', 'bad_code'); END IF;
  IF (SELECT count(*) FROM public.absence_requests a WHERE a.user_id = _uid AND a.status = 'pending') >= 20 THEN RETURN jsonb_build_object('result', 'too_many'); END IF;
  SELECT count(*), max(d.fund_min) INTO n, fund FROM public.absence_days(_org, _uid, _from, _to) d;
  IF n = 0 THEN RETURN jsonb_build_object('result', 'no_workdays'); END IF;
  IF _half_start IS NOT NULL THEN
    half := fund / 2;
    IF half < 1 OR _half_start + half >= 1440 THEN RETURN jsonb_build_object('result', 'bad_request'); END IF;
  END IF;
  IF public.absence_overlap(_org, _uid, _from, _to, _half_start, half, NULL) THEN RETURN jsonb_build_object('result', 'overlap'); END IF;
  IF EXISTS (SELECT 1 FROM public.absence_days(_org, _uid, _from, _to) d WHERE public.is_closed(_uid, d.day::timestamp AT TIME ZONE 'Europe/Bratislava')) THEN
    RETURN jsonb_build_object('result', 'closed_month');
  END IF;
  st := CASE WHEN ty.needs_approval THEN 'pending' ELSE 'approved' END;
  INSERT INTO public.absence_requests (user_id, code, date_from, date_to, half_start_min, half_min, needs_approval, status, created_by)
  VALUES (_uid, _code, _from, _to, _half_start, half, ty.needs_approval, st, _actor) RETURNING id INTO rid;
  INSERT INTO public.audit_log (actor, action, target, details)
  VALUES (_actor, 'absence.requested', _uid::text, jsonb_build_object('request_id', rid, 'code', _code, 'from', _from, 'to', _to, 'half_start_min', _half_start, 'status', st, 'via', _via));
  IF st = 'approved' THEN PERFORM public.absence_apply(rid, _from, _to); END IF;
  RETURN jsonb_build_object('result', 'ok', 'id', rid, 'status', st, 'days', n);
END $$;

-- Skrátenie od daného dňa (vrátane) do konca; od prvého dňa je to zrušenie celej žiadosti.
CREATE OR REPLACE FUNCTION public.absence_shorten(_id uuid, _from date, _actor uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE r public.absence_requests; n int;
BEGIN
  SELECT * INTO r FROM public.absence_requests a WHERE a.id = _id FOR UPDATE;
  n := public.absence_void(_id, _from, _actor);
  IF _from <= r.date_from THEN UPDATE public.absence_requests a SET status = 'cancelled', cancel_from = NULL WHERE a.id = _id;
  ELSE UPDATE public.absence_requests a SET date_to = _from - 1, cancel_from = NULL WHERE a.id = _id; END IF;
  INSERT INTO public.audit_log (actor, action, target, details)
  VALUES (_actor, 'absence.shortened', r.user_id::text, jsonb_build_object('request_id', _id, 'code', r.code, 'was_from', r.date_from, 'was_to', r.date_to, 'cancelled_from', _from, 'punches', n));
END $$;

-- Zrušenie alebo skrátenie. _own = zamestnanec sám (pri druhu so schvaľovaním po schválení vznikne len žiadosť). Výsledky: ok, waiting, gone, bad_request, closed_month, transfer.
CREATE OR REPLACE FUNCTION public.absence_cancel_core(_id uuid, _uid uuid, _actor uuid, _from date, _own boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE r public.absence_requests; f date;
BEGIN
  SELECT * INTO r FROM public.absence_requests a WHERE a.id = _id AND a.user_id = _uid FOR UPDATE;
  IF r.id IS NULL OR r.status NOT IN ('pending', 'approved') THEN RETURN jsonb_build_object('result', 'gone'); END IF;
  f := COALESCE(_from, r.date_from);
  IF f < r.date_from OR f > r.date_to THEN RETURN jsonb_build_object('result', 'bad_request'); END IF;
  IF EXISTS (SELECT 1 FROM org_transfer.transfers t JOIN public.profiles p ON p.organization_id = t.organization_id WHERE p.id = _uid AND t.state IN ('ready', 'exported')) THEN
    RETURN jsonb_build_object('result', 'transfer');
  END IF;
  IF EXISTS (SELECT 1 FROM public.punches p WHERE p.user_id = _uid AND p.device = 'neprítomnosť ' || _id AND p.voided_at IS NULL
              AND p.client_time >= f::timestamp AT TIME ZONE 'Europe/Bratislava' AND public.is_closed(_uid, p.client_time)) THEN RETURN jsonb_build_object('result', 'closed_month'); END IF;
  IF r.status = 'approved' AND r.needs_approval AND _own THEN
    UPDATE public.absence_requests a SET cancel_from = f WHERE a.id = _id;
    INSERT INTO public.audit_log (actor, action, target, details) VALUES (_actor, 'absence.cancel_requested', _uid::text, jsonb_build_object('request_id', _id, 'code', r.code, 'from', f));
    RETURN jsonb_build_object('result', 'waiting');
  END IF;
  PERFORM public.absence_shorten(_id, f, _actor);
  RETURN jsonb_build_object('result', 'ok');
END $$;

-- Predĺženie druhu bez schvaľovania (PN). Vedúci ho potom znova berie na vedomie. Výsledky: ok, gone, bad_request, bad_range, overlap, closed_month, transfer.
CREATE OR REPLACE FUNCTION public.absence_prolong(_id uuid, _uid uuid, _actor uuid, _to date) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE r public.absence_requests; org uuid; n int;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtext('absence:' || _uid::text));
  SELECT * INTO r FROM public.absence_requests a WHERE a.id = _id AND a.user_id = _uid FOR UPDATE;
  IF r.id IS NULL OR r.status <> 'approved' THEN RETURN jsonb_build_object('result', 'gone'); END IF;
  IF r.needs_approval OR r.half_min IS NOT NULL OR _to IS NULL OR _to <= r.date_to THEN RETURN jsonb_build_object('result', 'bad_request'); END IF;
  IF _to > (now() AT TIME ZONE 'Europe/Bratislava')::date + 366 OR _to - r.date_from > 366 THEN RETURN jsonb_build_object('result', 'bad_range'); END IF;
  SELECT p.organization_id INTO org FROM public.profiles p WHERE p.id = _uid;
  IF EXISTS (SELECT 1 FROM org_transfer.transfers t WHERE t.organization_id = org AND t.state IN ('ready', 'exported')) THEN RETURN jsonb_build_object('result', 'transfer'); END IF;
  IF public.absence_overlap(org, _uid, r.date_to + 1, _to, NULL, NULL, _id) THEN RETURN jsonb_build_object('result', 'overlap'); END IF;
  IF EXISTS (SELECT 1 FROM public.absence_days(org, _uid, r.date_to + 1, _to) d WHERE public.is_closed(_uid, d.day::timestamp AT TIME ZONE 'Europe/Bratislava')) THEN
    RETURN jsonb_build_object('result', 'closed_month');
  END IF;
  UPDATE public.absence_requests a SET date_to = _to, ack_by = NULL, ack_at = NULL WHERE a.id = _id;
  n := public.absence_apply(_id, r.date_to + 1, _to);
  INSERT INTO public.audit_log (actor, action, target, details)
  VALUES (_actor, 'absence.prolonged', _uid::text, jsonb_build_object('request_id', _id, 'code', r.code, 'was_to', r.date_to, 'to', _to, 'days', n));
  RETURN jsonb_build_object('result', 'ok', 'days', n);
END $$;

-- Prehľad dní pred odoslaním: počet pracovných dní, minúty a dni, v ktorých už je iné razenie.
CREATE OR REPLACE FUNCTION public.absence_preview_core(_org uuid, _uid uuid, _from date, _to date) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT jsonb_build_object('result', 'ok', 'days', count(*), 'fund_min', COALESCE(max(d.fund_min), 0), 'total_min', COALESCE(sum(d.fund_min), 0),
           'with_punches', count(*) FILTER (WHERE EXISTS (SELECT 1 FROM public.punches p WHERE p.user_id = _uid AND p.voided_at IS NULL
              AND p.client_time >= d.day::timestamp AT TIME ZONE 'Europe/Bratislava' AND p.client_time < (d.day + 1)::timestamp AT TIME ZONE 'Europe/Bratislava')))
    FROM public.absence_days(_org, _uid, _from, _to) d
$$;

-- ===================================================================================================== 3. funkcie pre aplikáciu
-- Za koho sa koná: NULL alebo vlastné id = sám za seba; inak musí volajúci smieť schvaľovať zamestnanca. Neaktívny účet nie.
CREATE OR REPLACE FUNCTION public.absence_target(_user uuid) RETURNS uuid
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE uid uuid := COALESCE(_user, auth.uid());
BEGIN
  IF auth.uid() IS NULL OR public.my_organization() IS NULL THEN RAISE EXCEPTION 'Prihlásenie je potrebné'; END IF;
  IF uid <> auth.uid() AND NOT public.can_approve_for(uid) THEN RAISE EXCEPTION 'Nemáte oprávnenie'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.profiles p WHERE p.id = uid AND p.organization_id = public.my_organization() AND p.deactivated_at IS NULL) THEN RAISE EXCEPTION 'Nemáte oprávnenie'; END IF;
  RETURN uid;
END $$;

-- Ponuka druhov. Za iného zamestnanca len druhy bez schvaľovania (PN).
CREATE OR REPLACE FUNCTION public.absence_options(_user uuid DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE uid uuid := public.absence_target(_user);
BEGIN
  RETURN COALESCE((SELECT jsonb_agg(jsonb_build_object('code', t.code, 'label', t.label, 'needs_approval', t.needs_approval))
                     FROM public.absence_types(public.my_organization(), (now() AT TIME ZONE 'Europe/Bratislava')::date) t
                    WHERE uid = auth.uid() OR NOT t.needs_approval), '[]'::jsonb);
END $$;

CREATE OR REPLACE FUNCTION public.absence_preview(_from date, _to date, _user uuid DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
BEGIN RETURN public.absence_preview_core(public.my_organization(), public.absence_target(_user), _from, _to); END $$;

CREATE OR REPLACE FUNCTION public.absence_request(_code text, _from date, _to date, _half_start int DEFAULT NULL, _user uuid DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE uid uuid := public.absence_target(_user); org uuid := public.my_organization();
BEGIN
  IF uid <> auth.uid() AND COALESCE((SELECT t.needs_approval FROM public.absence_types(org, _from) t WHERE t.code = _code), true) THEN RETURN jsonb_build_object('result', 'bad_code'); END IF;
  RETURN public.absence_create(org, uid, auth.uid(), _code, _from, _to, _half_start, 'app');
END $$;

-- Zrušenie alebo skrátenie od dňa _from (NULL = celá). Zamestnanec vlastnú, vedúci svojho zamestnanca.
CREATE OR REPLACE FUNCTION public.absence_cancel(_id uuid, _from date DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE uid uuid := public.absence_target((SELECT a.user_id FROM public.absence_requests a WHERE a.id = _id));
BEGIN RETURN public.absence_cancel_core(_id, uid, auth.uid(), _from, uid = auth.uid()); END $$;

CREATE OR REPLACE FUNCTION public.absence_extend(_id uuid, _to date) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE uid uuid := public.absence_target((SELECT a.user_id FROM public.absence_requests a WHERE a.id = _id));
BEGIN RETURN public.absence_prolong(_id, uid, auth.uid(), _to); END $$;

-- Rozhodnutie o žiadosti (rovnaké pravidlá ako decide_correction). Chyby sú výnimky s textami, ktoré pozná aj kiosk_approval_decide.
CREATE OR REPLACE FUNCTION public.decide_absence(_id uuid, _approve boolean) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE r public.absence_requests; n int := 0;
BEGIN
  IF auth.uid() IS NULL OR _approve IS NULL THEN RAISE EXCEPTION 'Neplatná požiadavka'; END IF;
  SELECT * INTO r FROM public.absence_requests a WHERE a.id = _id FOR UPDATE;
  IF r.id IS NULL OR r.status <> 'pending' THEN RAISE EXCEPTION 'Žiadosť neexistuje alebo je vybavená'; END IF;
  IF NOT public.can_approve_for(r.user_id) THEN RAISE EXCEPTION 'Nemáte oprávnenie'; END IF;
  UPDATE public.absence_requests a SET status = CASE WHEN _approve THEN 'approved' ELSE 'rejected' END, decided_by = auth.uid(), decided_at = now() WHERE a.id = _id;
  IF _approve THEN n := public.absence_apply(_id, r.date_from, r.date_to); END IF;
  INSERT INTO public.audit_log (actor, action, target, details)
  VALUES (auth.uid(), CASE WHEN _approve THEN 'absence.approved' ELSE 'absence.rejected' END, r.user_id::text,
          jsonb_build_object('request_id', _id, 'code', r.code, 'from', r.date_from, 'to', r.date_to, 'days', n, 'as', public.approval_basis(r.user_id)));
END $$;

-- Rozhodnutie o zrušení schválenej neprítomnosti; zamietnutie ju nechá v platnosti.
CREATE OR REPLACE FUNCTION public.decide_absence_cancel(_id uuid, _approve boolean) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE r public.absence_requests;
BEGIN
  IF auth.uid() IS NULL OR _approve IS NULL THEN RAISE EXCEPTION 'Neplatná požiadavka'; END IF;
  SELECT * INTO r FROM public.absence_requests a WHERE a.id = _id FOR UPDATE;
  IF r.id IS NULL OR r.cancel_from IS NULL THEN RAISE EXCEPTION 'Žiadosť neexistuje alebo je vybavená'; END IF;
  IF NOT public.can_approve_for(r.user_id) THEN RAISE EXCEPTION 'Nemáte oprávnenie'; END IF;
  INSERT INTO public.audit_log (actor, action, target, details)
  VALUES (auth.uid(), CASE WHEN _approve THEN 'absence.cancel_approved' ELSE 'absence.cancel_rejected' END, r.user_id::text,
          jsonb_build_object('request_id', _id, 'code', r.code, 'from', r.cancel_from, 'as', public.approval_basis(r.user_id)));
  IF _approve THEN PERFORM public.absence_shorten(_id, r.cancel_from, auth.uid());
  ELSE UPDATE public.absence_requests a SET cancel_from = NULL WHERE a.id = _id; END IF;
END $$;

-- Vedúci berie na vedomie druh bez schvaľovania.
CREATE OR REPLACE FUNCTION public.absence_ack(_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE r public.absence_requests;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Prihlásenie je potrebné'; END IF;
  SELECT * INTO r FROM public.absence_requests a WHERE a.id = _id FOR UPDATE;
  IF r.id IS NULL OR r.status <> 'approved' OR r.needs_approval OR r.ack_at IS NOT NULL THEN RAISE EXCEPTION 'Žiadosť neexistuje alebo je vybavená'; END IF;
  IF NOT public.can_approve_for(r.user_id) THEN RAISE EXCEPTION 'Nemáte oprávnenie'; END IF;
  UPDATE public.absence_requests a SET ack_by = auth.uid(), ack_at = now() WHERE a.id = _id;
  INSERT INTO public.audit_log (actor, action, target, details)
  VALUES (auth.uid(), 'absence.acknowledged', r.user_id::text, jsonb_build_object('request_id', _id, 'code', r.code, 'to', r.date_to, 'as', public.approval_basis(r.user_id)));
END $$;

-- ===================================================================================================== 4. kiosk
-- Jedna funkcia pre zamestnanca identifikovaného kartou alebo vstupenkou. _op: info, preview, request, cancel, extend. Výsledok not_valid = karta alebo vstupenka neplatí.
CREATE OR REPLACE FUNCTION public.kiosk_absence(_key text, _fp text, _login_id uuid, _op text, _p jsonb DEFAULT '{}'::jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE k public.kiosks; uid uuid; org uuid; today date := (now() AT TIME ZONE 'Europe/Bratislava')::date; d1 date; d2 date; hs int; rid uuid;
BEGIN
  k := public.kiosk_by_key(_key);
  uid := public.kiosk_identify(k, _fp, _login_id);
  IF uid IS NULL OR NOT EXISTS (SELECT 1 FROM public.profiles p WHERE p.id = uid AND p.deactivated_at IS NULL) THEN RETURN jsonb_build_object('result', 'not_valid'); END IF;
  org := k.organization_id;
  PERFORM public.kiosk_touch(k.id);
  BEGIN
    d1 := (_p ->> 'from')::date; d2 := (_p ->> 'to')::date; hs := (_p ->> 'half_start')::int; rid := (_p ->> 'id')::uuid;
  EXCEPTION WHEN others THEN RETURN jsonb_build_object('result', 'bad_request');
  END;
  IF _op = 'info' THEN
    RETURN jsonb_build_object('result', 'ok',
      'types', COALESCE((SELECT jsonb_agg(jsonb_build_object('code', t.code, 'label', t.label, 'needs_approval', t.needs_approval)) FROM public.absence_types(org, today) t), '[]'::jsonb),
      'items', COALESCE((SELECT jsonb_agg(x.j) FROM (
        SELECT jsonb_build_object('id', a.id, 'code', a.code, 'from', a.date_from, 'to', a.date_to, 'half_start_min', a.half_start_min, 'half_min', a.half_min,
                 'needs_approval', a.needs_approval, 'status', a.status, 'cancel_from', a.cancel_from) AS j
          FROM public.absence_requests a WHERE a.user_id = uid AND a.status <> 'cancelled' AND a.date_to >= today - 31 ORDER BY a.date_from DESC, a.id LIMIT 20) x), '[]'::jsonb));
  ELSIF _op = 'preview' THEN RETURN public.absence_preview_core(org, uid, d1, d2);
  ELSIF _op = 'request' THEN RETURN public.absence_create(org, uid, uid, _p ->> 'code', d1, d2, hs, 'kiosk');
  ELSIF _op = 'cancel' THEN RETURN public.absence_cancel_core(rid, uid, uid, d1, true);
  ELSIF _op = 'extend' THEN RETURN public.absence_prolong(rid, uid, uid, d2);
  END IF;
  RETURN jsonb_build_object('result', 'bad_request');
END $$;

DO $uprava$
DECLARE def text; lbl text;
BEGIN
  def := pg_get_functiondef('public.kiosk_approval_info(text,text)'::regprocedure);
  IF position('absence_requests' IN def) = 0 THEN
    lbl := '(SELECT count(*) FROM public.punch_void_requests v WHERE v.user_id = ANY (team) AND v.status = ''pending'')';
    EXECUTE pg_temp.zamen_raz(def, lbl, lbl || ' + (SELECT count(*) FROM public.absence_requests a WHERE a.user_id = ANY (team) AND (a.status = ''pending'' OR a.cancel_from IS NOT NULL OR (a.status = ''approved'' AND NOT a.needs_approval AND a.ack_at IS NULL)))', 'kiosk_approval_info');
  END IF;

  def := pg_get_functiondef('public.kiosk_approval_list(text,text,uuid)'::regprocedure);
  IF position('absence_requests' IN def) = 0 THEN
    lbl := 'WHERE v.user_id = ANY (team) AND v.status = ''pending'')';
    def := pg_temp.zamen_raz(def, lbl, 'WHERE v.user_id = ANY (team) AND v.status = ''pending'' UNION ALL SELECT CASE WHEN a.status = ''pending'' THEN ''absence'' WHEN a.cancel_from IS NOT NULL THEN ''absence_cancel'' ELSE ''absence_ack'' END, a.id, a.user_id, a.code, ''OUT'', (COALESCE(a.cancel_from, a.date_from) + interval ''8 hours'') AT TIME ZONE ''Europe/Bratislava'', '''' FROM public.absence_requests a WHERE a.user_id = ANY (team) AND (a.status = ''pending'' OR a.cancel_from IS NOT NULL OR (a.status = ''approved'' AND NOT a.needs_approval AND a.ack_at IS NULL)))', 'kiosk_approval_list (zoznam)');
    def := pg_temp.zamen_raz(def, '''reason'', left(s.reason, 500))', '''reason'', left(s.reason, 500)) || COALESCE((SELECT jsonb_build_object(''date_from'', COALESCE(a.cancel_from, a.date_from), ''date_to'', a.date_to, ''half_start_min'', a.half_start_min, ''half_min'', a.half_min) FROM public.absence_requests a WHERE a.id = s.id AND s.kind LIKE ''absence%''), ''{}''::jsonb)', 'kiosk_approval_list (dni)');
    EXECUTE def;
  END IF;

  def := pg_get_functiondef('public.kiosk_approval_decide(text,text,uuid,text,uuid,boolean)'::regprocedure);
  IF position('absence' IN def) = 0 THEN
    def := pg_temp.zamen_raz(def, 'NOT IN (''correction'', ''void'')', 'NOT IN (''correction'', ''void'', ''absence'', ''absence_cancel'', ''absence_ack'')', 'kiosk_approval_decide (druhy)');
    def := pg_temp.zamen_raz(def, 'ELSE SELECT v.user_id INTO emp', 'ELSIF _kind LIKE ''absence%'' THEN SELECT a.user_id INTO emp FROM public.absence_requests a WHERE a.id = _id; ELSE SELECT v.user_id INTO emp', 'kiosk_approval_decide (zamestnanec)');
    def := pg_temp.zamen_raz(def, 'ELSE PERFORM public.decide_punch_void(_id, _approve);', 'ELSIF _kind = ''absence'' THEN PERFORM public.decide_absence(_id, _approve); ELSIF _kind = ''absence_cancel'' THEN PERFORM public.decide_absence_cancel(_id, _approve); ELSIF _kind = ''absence_ack'' THEN PERFORM public.absence_ack(_id); ELSE PERFORM public.decide_punch_void(_id, _approve);', 'kiosk_approval_decide (rozhodnutie)');
    EXECUTE def;
  END IF;

  def := pg_get_functiondef('org_transfer.spec()'::regprocedure);
  IF position('absence_requests' IN def) = 0 THEN
    lbl := ') v(ord, rel, key_col, filter, order_by, mode, digest_exclude, null_cols) ORDER BY ord';
    EXECUTE pg_temp.zamen_raz(def, lbl, ',(33, ''public.absence_requests'', NULL, ''user_id = ANY({M})'', ''created_at, id'', ''rows'', ''{}'', ''{}'') ' || lbl, 'org_transfer.spec()');
  END IF;
  def := pg_get_functiondef('org_transfer.import_refs()'::regprocedure);
  IF position('absence_requests' IN def) = 0 THEN
    lbl := '(''public.kiosk_offline_rejects'', ''client_uuid'', ''own'')';
    EXECUTE pg_temp.zamen_raz(def, lbl, lbl || ', (''public.absence_requests'', ''id'', ''own''), (''public.absence_requests'', ''user_id'', ''owner''), (''public.absence_requests'', ''created_by'', ''user_loose''), (''public.absence_requests'', ''decided_by'', ''user_loose''), (''public.absence_requests'', ''ack_by'', ''user_loose'')', 'org_transfer.import_refs()');
  END IF;
END
$uprava$;

-- ===================================================================================================== 5. práva
REVOKE ALL ON FUNCTION public.absence_types(uuid, date), public.absence_days(uuid, uuid, date, date), public.absence_apply(uuid, date, date), public.absence_void(uuid, date, uuid),
  public.absence_overlap(uuid, uuid, date, date, int, int, uuid), public.absence_create(uuid, uuid, uuid, text, date, date, int, text), public.absence_shorten(uuid, date, uuid),
  public.absence_cancel_core(uuid, uuid, uuid, date, boolean), public.absence_prolong(uuid, uuid, uuid, date), public.absence_preview_core(uuid, uuid, date, date), public.absence_target(uuid),
  public.absence_options(uuid), public.absence_preview(date, date, uuid), public.absence_request(text, date, date, int, uuid), public.absence_cancel(uuid, date), public.absence_extend(uuid, date),
  public.decide_absence(uuid, boolean), public.decide_absence_cancel(uuid, boolean), public.absence_ack(uuid), public.kiosk_absence(text, text, uuid, text, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.absence_options(uuid), public.absence_preview(date, date, uuid), public.absence_request(text, date, date, int, uuid), public.absence_cancel(uuid, date),
  public.absence_extend(uuid, date), public.decide_absence(uuid, boolean), public.decide_absence_cancel(uuid, boolean), public.absence_ack(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.kiosk_absence(text, text, uuid, text, jsonb) TO anon, authenticated, service_role;

NOTIFY pgrst, 'reload schema';
