-- 0037: schvaľovanie žiadostí vedúcim a zástupcom na kiosku (rozhodnuté 28. 12. 2026: vždy karta + kiosk PIN).
--
-- Prečo: vedúci bez mobilu alebo bez aplikácie dnes nemá kde schváliť opravu ani zneplatnenie razenia.
--
-- Čo sa mení (šesť nových funkcií, z nich dve interné; žiadna nová tabuľka, stĺpec ani politika; existujúce funkcie sa nemenia):
--   * kiosk_approval_info(kľúč, odtlačok): po priložení karty povie, či má držiteľ tím, či má PIN a koľko žiadostí čaká. Bez PIN-u len počet, nič o žiadostiach.
--   * kiosk_approval_login(kľúč, odtlačok, PIN): karta + PIN vydajú „schvaľovaciu vstupenku“ na 5 minút. Zlý PIN sa počíta do rovnakého zámku ako prihlásenie PIN-om
--     (5 a 10 chýb = 15 minút, 15 chýb = do zrušenia správcom) aj do limitu kiosku (10 chýb za 10 minút). PIN tu nezávisí od voľby „razenie z aplikácie“ ani „prihlásenie PIN-om“.
--   * kiosk_approval_list(kľúč, odtlačok, vstupenka): čakajúce opravy a zneplatnenia tímu (najviac 50): osobné číslo, druh, čas a dôvod.
--   * kiosk_approval_decide(kľúč, odtlačok, vstupenka, druh, žiadosť, áno/nie): rozhodnutie urobia existujúce decide_correction a decide_punch_void, takže pravidlá (0032),
--     zápis razenia aj audit sú tie isté ako v aplikácii.
--   * kiosk_logins.method dostane hodnotu „approval“ (rozšírené obmedzenie CHECK). Vstupenka má hneď vyplnené used_at, preto sa ňou nedá raziť ani podať žiadosť.
--
-- Kto smie: len priamy vedúci zamestnanca alebo zástupca toho vedúceho. Správca z titulu svojej roly na kiosku NEschvaľuje, ani ako záloha (na to má aplikáciu), a nikto
-- neschvaľuje vlastnú žiadosť: na kiosku to platí aj pri vypnutom prísnom schvaľovaní. Každé volanie znova overí kiosk, kartu a vstupenku; zrušená karta alebo kiosk ju ukončí.
--
-- Ako volá existujúce funkcie: decide_* zisťujú volajúceho cez auth.uid(), kiosk ale prihlásenie nemá. kiosk_approval_decide preto PO overení nastaví identitu vedúceho len
-- v rámci transakcie (request.jwt.claim.sub), overí, že ju auth.uid() naozaj vracia, a po rozhodnutí vráti pôvodnú hodnotu. Klient identitu nikdy neposiela.
--
-- Vplyv na punches: schválená oprava vloží razenie a schválené zneplatnenie nastaví voided_at presne ako dnes z aplikácie. profiles, hash reťaz, export, contract/ a access/ bez zmeny.
-- Do audit_log pribudne kiosk.approval_login a kiosk.approval_decided (kiosk, druh, identifikátor), nikdy PIN, dôvod ani osobné číslo.
--
-- Predpoklady: 0027, 0028, 0030, 0032. Nezávisí od 0033 až 0036. Opakovateľná. PRED SPUSTENÍM: záloha. Návrat: 0037_spat_zachranny.sql.
-- Prenos organizácie: pred prenosom treba 0037 na oboch serveroch (vstupenka „approval“ by inak neprešla kontrolou cieľa).
-- Spúšťa sa cez psql (-1) alebo v SQL editore, nikdy nie na Lovable Cloud bez súhlasu vlastníka.
DO $predpoklady$
BEGIN
  IF to_regclass('public.kiosk_logins') IS NULL OR to_regprocedure('public.kiosk_identify(public.kiosks,text,uuid)') IS NULL
     OR NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'profiles' AND column_name = 'deactivated_at') THEN
    RAISE EXCEPTION 'Migrácia 0037 potrebuje migrácie 0027, 0028 a 0030 (kiosk PIN, deaktivácia účtu). Nič sa nezmenilo.';
  END IF;
  IF to_regprocedure('public.approval_basis(uuid)') IS NULL OR pg_get_functiondef('public.decide_correction(uuid,boolean)'::regprocedure) NOT LIKE '%can_approve_for%'
     OR pg_get_functiondef('public.decide_punch_void(uuid,boolean)'::regprocedure) NOT LIKE '%can_approve_for%' THEN
    RAISE EXCEPTION 'Migrácia 0037 potrebuje migráciu 0032 (zástupca a pravidlá schvaľovania). Nič sa nezmenilo.';
  END IF;
END
$predpoklady$;

ALTER TABLE public.kiosk_logins DROP CONSTRAINT IF EXISTS kiosk_logins_method_check;
ALTER TABLE public.kiosk_logins ADD CONSTRAINT kiosk_logins_method_check CHECK (method IN ('pin', 'phone', 'approval'));

-- Tím, o ktorom smie _uid rozhodovať na kiosku: priami podriadení a tím vedúceho, ktorého zastupuje; nikdy on sám.
CREATE OR REPLACE FUNCTION public.kiosk_approval_team(_org uuid, _uid uuid) RETURNS SETOF uuid
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT e.id FROM public.profiles e JOIN public.profiles m ON m.id = e.manager_id
   WHERE e.organization_id = _org AND m.organization_id = _org AND e.id <> _uid AND (m.id = _uid OR m.deputy_id = _uid)
$$;

-- Zamestnanec podľa karty a schvaľovacej vstupenky; NULL na všetko zlé (iný kiosk, iná karta, vypršaná, obyčajná vstupenka, neaktívny účet).
CREATE OR REPLACE FUNCTION public.kiosk_approver(_k public.kiosks, _fp text, _session uuid) RETURNS uuid
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT l.user_id FROM public.kiosk_logins l
   WHERE l.id = _session AND l.method = 'approval' AND l.kiosk_id = _k.id AND l.organization_id = _k.organization_id AND l.expires_at > now()
     AND l.user_id = public.kiosk_identify(_k, _fp, NULL)
$$;

CREATE OR REPLACE FUNCTION public.kiosk_approval_info(_key text, _fp text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE k public.kiosks; uid uuid; team uuid[];
BEGIN
  k := public.kiosk_by_key(_key);
  uid := public.kiosk_identify(k, _fp, NULL);
  IF uid IS NULL THEN RETURN jsonb_build_object('result', 'not_valid'); END IF;
  team := ARRAY(SELECT public.kiosk_approval_team(k.organization_id, uid));
  RETURN jsonb_build_object('result', 'ok', 'approver', cardinality(team) > 0,
    'has_pin', EXISTS (SELECT 1 FROM public.kiosk_pins x WHERE x.user_id = uid),
    'pending', (SELECT count(*) FROM public.corrections c WHERE c.user_id = ANY (team) AND c.status = 'pending')
             + (SELECT count(*) FROM public.punch_void_requests v WHERE v.user_id = ANY (team) AND v.status = 'pending'));
END $$;

-- Výsledky: ok, bad_pin (zlý PIN alebo zámok, nerozlišuje sa), no_pin (držiteľ karty PIN nemá), not_valid (karta alebo držiteľ bez tímu), bad_request.
CREATE OR REPLACE FUNCTION public.kiosk_approval_login(_key text, _fp text, _pin text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE k public.kiosks; uid uuid; p public.kiosk_pins; new_fail int; sid uuid; sexp timestamptz := now() + interval '5 minutes';
BEGIN
  k := public.kiosk_by_key(_key);
  IF _pin IS NULL OR _pin !~ '^[0-9]{6,8}$' THEN RETURN jsonb_build_object('result', 'bad_request'); END IF;
  uid := public.kiosk_identify(k, _fp, NULL);
  IF uid IS NULL OR NOT EXISTS (SELECT 1 FROM public.kiosk_approval_team(k.organization_id, uid)) THEN RETURN jsonb_build_object('result', 'not_valid'); END IF;
  PERFORM public.kiosk_touch(k.id);
  IF public.kiosk_pin_blocked(k.id) THEN RETURN jsonb_build_object('result', 'bad_pin'); END IF;
  SELECT * INTO p FROM public.kiosk_pins x WHERE x.user_id = uid FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('result', 'no_pin'); END IF;
  IF p.fail_n >= 15 OR (p.locked_until IS NOT NULL AND p.locked_until > now()) THEN
    PERFORM extensions.crypt(_pin, extensions.gen_salt('bf', 10));
    PERFORM public.kiosk_pin_failed(k.id);
    RETURN jsonb_build_object('result', 'bad_pin');
  END IF;
  IF extensions.crypt(_pin, p.pin_hash) <> p.pin_hash THEN
    new_fail := p.fail_n + 1;
    UPDATE public.kiosk_pins x
       SET fail_n = new_fail, locked_until = CASE WHEN new_fail >= 15 THEN x.locked_until WHEN new_fail % 5 = 0 THEN now() + interval '15 minutes' ELSE x.locked_until END
     WHERE x.user_id = uid;
    IF new_fail % 5 = 0 THEN
      INSERT INTO public.audit_log (actor, action, target, details)
      VALUES (uid, 'kiosk.pin_locked', uid::text, jsonb_build_object('kiosk_id', k.id, 'failures', new_fail, 'until_reset', new_fail >= 15, 'approval', true));
    END IF;
    PERFORM public.kiosk_pin_failed(k.id);
    RETURN jsonb_build_object('result', 'bad_pin');
  END IF;
  UPDATE public.kiosk_pins x SET fail_n = 0, locked_until = NULL WHERE x.user_id = uid AND (x.fail_n <> 0 OR x.locked_until IS NOT NULL);
  DELETE FROM public.kiosk_logins l WHERE l.created_at < now() - interval '1 day' OR (l.user_id = uid AND l.method = 'approval');
  INSERT INTO public.kiosk_logins (organization_id, kiosk_id, user_id, method, expires_at, used_at) VALUES (k.organization_id, k.id, uid, 'approval', sexp, now()) RETURNING id INTO sid;
  INSERT INTO public.audit_log (actor, action, target, details) VALUES (uid, 'kiosk.approval_login', k.id::text, '{}'::jsonb);
  RETURN jsonb_build_object('result', 'ok', 'session', sid, 'expires_at', to_char(sexp AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'));
END $$;

CREATE OR REPLACE FUNCTION public.kiosk_approval_list(_key text, _fp text, _session uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE k public.kiosks; uid uuid; team uuid[]; items jsonb; total bigint;
BEGIN
  k := public.kiosk_by_key(_key);
  uid := public.kiosk_approver(k, _fp, _session);
  IF uid IS NULL THEN RETURN jsonb_build_object('result', 'expired'); END IF;
  team := ARRAY(SELECT public.kiosk_approval_team(k.organization_id, uid));
  WITH r AS (
    SELECT 'correction'::text AS kind, c.id, c.user_id, c.code, c.direction, c.at_time AS at_t, c.reason FROM public.corrections c WHERE c.user_id = ANY (team) AND c.status = 'pending'
    UNION ALL
    SELECT 'void', v.id, v.user_id, x.code, x.direction, x.client_time, v.reason
      FROM public.punch_void_requests v JOIN public.punches x ON x.id = v.punch_id WHERE v.user_id = ANY (team) AND v.status = 'pending'),
  s AS (SELECT r.*, p.sap_id, row_number() OVER (ORDER BY p.sap_id, r.at_t, r.id) AS n FROM r JOIN public.profiles p ON p.id = r.user_id)
  SELECT (SELECT count(*) FROM s), COALESCE((SELECT jsonb_agg(jsonb_build_object('kind', s.kind, 'id', s.id, 'sap_id', s.sap_id, 'code', s.code, 'direction', s.direction,
           'at_time', to_char(s.at_t AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'), 'reason', left(s.reason, 500)) ORDER BY s.n) FROM s WHERE s.n <= 50), '[]'::jsonb)
    INTO total, items;
  RETURN jsonb_build_object('result', 'ok', 'total', total, 'items', items);
END $$;

-- Výsledky: ok, expired (vstupenka alebo karta neplatí), gone (už vybavená alebo neexistuje), not_allowed (nie je z tímu), closed_month, failed (iné pravidlo databázy), bad_request.
CREATE OR REPLACE FUNCTION public.kiosk_approval_decide(_key text, _fp text, _session uuid, _kind text, _id uuid, _approve boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE k public.kiosks; uid uuid; emp uuid; res text := 'ok'; prev text := COALESCE(current_setting('request.jwt.claim.sub', true), '');
BEGIN
  k := public.kiosk_by_key(_key);
  IF _id IS NULL OR _approve IS NULL OR _kind IS NULL OR _kind NOT IN ('correction', 'void') THEN RETURN jsonb_build_object('result', 'bad_request'); END IF;
  uid := public.kiosk_approver(k, _fp, _session);
  IF uid IS NULL THEN RETURN jsonb_build_object('result', 'expired'); END IF;
  PERFORM public.kiosk_touch(k.id);
  IF _kind = 'correction' THEN SELECT c.user_id INTO emp FROM public.corrections c WHERE c.id = _id;
  ELSE SELECT v.user_id INTO emp FROM public.punch_void_requests v WHERE v.id = _id; END IF;
  -- Cudzia, vlastná aj neexistujúca žiadosť dajú rovnakú odpoveď.
  IF emp IS NULL OR NOT EXISTS (SELECT 1 FROM public.kiosk_approval_team(k.organization_id, uid) t(id) WHERE t.id = emp) THEN RETURN jsonb_build_object('result', 'not_allowed'); END IF;
  BEGIN
    PERFORM set_config('request.jwt.claim.sub', uid::text, true);
    IF auth.uid() IS DISTINCT FROM uid THEN RAISE EXCEPTION 'kiosk_approval_decide: identitu sa nepodarilo nastaviť' USING ERRCODE = 'XX000'; END IF;
    IF _kind = 'correction' THEN PERFORM public.decide_correction(_id, _approve); ELSE PERFORM public.decide_punch_void(_id, _approve); END IF;
    INSERT INTO public.audit_log (actor, action, target, details)
    VALUES (uid, 'kiosk.approval_decided', emp::text, jsonb_build_object('kiosk_id', k.id, 'kind', _kind, 'request_id', _id, 'approved', _approve));
  EXCEPTION WHEN raise_exception THEN
    res := CASE WHEN SQLERRM LIKE 'Žiadosť neexistuje%' THEN 'gone' WHEN SQLERRM LIKE 'Mesiac je uzavretý%' THEN 'closed_month' WHEN SQLERRM LIKE 'Nemáte oprávnenie%' THEN 'not_allowed' ELSE 'failed' END;
  END;
  PERFORM set_config('request.jwt.claim.sub', prev, true);
  RETURN jsonb_build_object('result', res);
END $$;

REVOKE ALL ON FUNCTION public.kiosk_approval_team(uuid, uuid), public.kiosk_approver(public.kiosks, text, uuid), public.kiosk_approval_info(text, text),
  public.kiosk_approval_login(text, text, text), public.kiosk_approval_list(text, text, uuid), public.kiosk_approval_decide(text, text, uuid, text, uuid, boolean) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.kiosk_approval_team(uuid, uuid), public.kiosk_approver(public.kiosks, text, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.kiosk_approval_info(text, text), public.kiosk_approval_login(text, text, text), public.kiosk_approval_list(text, text, uuid),
  public.kiosk_approval_decide(text, text, uuid, text, uuid, boolean) TO anon, authenticated, service_role;

NOTIFY pgrst, 'reload schema';
-- Kontrola po spustení: docs/migracie/0037_kontrola_po.sql (všade t).
