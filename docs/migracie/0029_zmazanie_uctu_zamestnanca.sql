-- 0029: zmazanie účtu zamestnanca, ktorý nemá žiadne razenie.
--
-- Správca môže v Správe natrvalo zmazať účet zamestnanca, ktorý v systéme ešte nič nezapísal (napríklad omylom založený účet alebo
-- účet človeka, ktorý nenastúpil). Zamestnanca s razeniami zmazať NEJDE: ten sa bude ukončovať (samostatná migrácia 0030), aby
-- ostali jeho razenia, opravy a uzávierky.
--
-- Čo táto migrácia pridáva (nič nemení na existujúcich funkciách, tabuľkách ani oprávneniach):
--   * public.employee_delete_summary(_user uuid)           – pre správcu: či sa účet dá zmazať, prečo nie, čo sa zmaže a čo napísať na potvrdenie,
--   * public.employee_delete(_user uuid, _confirm text)    – zmaže účet (profil, prihlasovací účet, karty, PIN, zariadenia, čakajúce a zamietnuté
--                                                            žiadosti o opravu, žiadosti o osobné číslo, voľbu notifikácií),
--   * public.employee_delete_check(_user uuid)             – interná kontrola pre obe (bez práva pre klientov).
--
-- Kto smie: prihlásený správca, len zamestnanca vlastnej organizácie. Zmazať sa NEDÁ:
--   self                 vlastný účet,
--   admin_role           účet s rolou správcu (najprv sa rola odoberie, aby sa nikdy nezmazal posledný správca),
--   has_team             účet, ktorý je vedúcim iných zamestnancov (najprv sa im prepíše vedúci),
--   has_punches          účet s razením,
--   has_void_requests    účet so žiadosťou o zneplatnenie razenia,
--   has_closures         účet s uzávierkou mesiaca (aj jej odtlačkom),
--   has_approved_corrections  účet so schválenou opravou (z nej vzniklo razenie),
--   transfer_active      organizácia sa práve prenáša na iný server (export alebo čakanie na potvrdenie).
-- Potvrdenie: správca musí napísať osobné číslo zamestnanca (ak ho nemá, prvých 8 znakov identifikátora účtu).
--
-- Čo ostáva: záznamy auditu (audit_log). Staršie záznamy o účte (zmeny profilu, rolí, kariet) obsahujú identifikátor účtu a osobné číslo SAP, nikdy meno
-- ani e-mail; história zmien sa zámerne nemaže. Zmazanie zapíše do auditu `employee.deleted` len s identifikátorom a počtami zmazaných vecí (osobné číslo ani
-- meno sa tam nezapisuje). Ďalej ostáva plán zo Accessu podľa osobného čísla (nepatrí k účtu) a odkazy „kto schválil“ v cudzích záznamoch (identifikátor bez účtu).
--
-- Zmazanie je NEVRATNÉ (vráti ho len obnova zálohy). Všetko prebehne v jednej transakcii: pri chybe sa nezmení nič.
-- Pred spustením urobte zálohu: docs/ZALOHA-DATABAZY.md. Návrat: docs/migracie/0029_spat_zachranny.sql (odstráni tieto funkcie, zmazané účty nevráti).

DO $$
BEGIN
  IF to_regprocedure('public.has_role(uuid,public.app_role)') IS NULL OR to_regprocedure('public.my_organization()') IS NULL
     OR to_regprocedure('public.purge_organization(uuid)') IS NULL OR to_regclass('org_transfer.transfers') IS NULL THEN
    RAISE EXCEPTION 'Migrácia 0029 potrebuje migrácie 0002, 0007 a 0016 (chýba funkcia alebo schéma organizácie/prenosu). Nič sa nezmenilo.';
  END IF;
  IF to_regclass('public.employee_cards') IS NULL OR to_regclass('public.month_closure_snapshots') IS NULL
     OR to_regclass('public.correction_auto_approvals') IS NULL OR to_regclass('public.punch_void_requests') IS NULL THEN
    RAISE EXCEPTION 'Migrácia 0029 potrebuje migrácie 0022 a 0024 (chýbajú tabuľky kariet alebo uzávierok). Nič sa nezmenilo.';
  END IF;
END $$;

-- Interná kontrola: prečo sa účet nedá zmazať a čo sa pri zmazaní stratí. Volá ju len správcovská funkcia nižšie (klientovi sa nedáva).
CREATE OR REPLACE FUNCTION public.employee_delete_check(_user uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE
  org uuid := public.my_organization();
  reasons text[] := ARRAY[]::text[];
  n_punch bigint; n_void bigint; n_close bigint; n_snap bigint; n_corr_ok bigint; n_corr_other bigint; n_team bigint;
  n_cards bigint; n_dev bigint; n_req bigint;
BEGIN
  SELECT count(*) INTO n_punch FROM public.punches WHERE user_id = _user;
  SELECT count(*) INTO n_void FROM public.punch_void_requests WHERE user_id = _user;
  SELECT count(*) INTO n_close FROM public.month_closures WHERE user_id = _user;
  SELECT count(*) INTO n_snap FROM public.month_closure_snapshots WHERE user_id = _user;
  SELECT count(*) FILTER (WHERE status = 'approved'), count(*) FILTER (WHERE status <> 'approved') INTO n_corr_ok, n_corr_other
    FROM public.corrections WHERE user_id = _user;
  SELECT count(*) INTO n_team FROM public.profiles WHERE manager_id = _user;
  SELECT count(*) INTO n_cards FROM public.employee_cards WHERE user_id = _user AND status = 'active';
  SELECT count(*) INTO n_dev FROM public.devices WHERE user_id = _user;
  SELECT count(*) INTO n_req FROM public.personnel_requests WHERE user_id = _user;

  IF _user = auth.uid() THEN reasons := array_append(reasons, 'self'); END IF;
  IF public.has_role(_user, 'admin') THEN reasons := array_append(reasons, 'admin_role'); END IF;
  IF n_team > 0 THEN reasons := array_append(reasons, 'has_team'); END IF;
  IF n_punch > 0 THEN reasons := array_append(reasons, 'has_punches'); END IF;
  IF n_void > 0 THEN reasons := array_append(reasons, 'has_void_requests'); END IF;
  IF n_close + n_snap > 0 THEN reasons := array_append(reasons, 'has_closures'); END IF;
  IF n_corr_ok > 0 THEN reasons := array_append(reasons, 'has_approved_corrections'); END IF;
  IF EXISTS (SELECT 1 FROM org_transfer.transfers t WHERE t.organization_id = org AND t.state IN ('ready', 'exported')) THEN
    reasons := array_append(reasons, 'transfer_active');
  END IF;

  RETURN jsonb_build_object(
    'allowed', cardinality(reasons) = 0,
    'reasons', to_jsonb(reasons),
    'counts', jsonb_build_object(
      'punches', n_punch, 'void_requests', n_void, 'closures', n_close + n_snap, 'approved_corrections', n_corr_ok,
      'other_corrections', n_corr_other, 'team', n_team, 'cards', n_cards, 'devices', n_dev, 'requests', n_req));
END $$;

-- Pre správcu: či sa účet dá zmazať (a prečo nie), čo sa zmaže a čo musí napísať na potvrdenie. Nič nemení.
CREATE OR REPLACE FUNCTION public.employee_delete_summary(_user uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE org uuid := public.my_organization(); p public.profiles;
BEGIN
  IF auth.uid() IS NULL OR org IS NULL THEN RAISE EXCEPTION 'Prihlásenie je potrebné'; END IF;
  IF NOT public.has_role(auth.uid(), 'admin') THEN RAISE EXCEPTION 'Nemáte oprávnenie'; END IF;
  SELECT * INTO p FROM public.profiles WHERE id = _user AND organization_id = org;
  IF p.id IS NULL THEN RAISE EXCEPTION 'Zamestnanec neexistuje'; END IF;
  RETURN public.employee_delete_check(_user) || jsonb_build_object('confirm_with', COALESCE(p.sap_id, left(p.id::text, 8)));
END $$;

-- Zmaže účet zamestnanca bez razení. `_confirm` musí byť jeho osobné číslo (alebo prvých 8 znakov identifikátora, ak ho nemá).
CREATE OR REPLACE FUNCTION public.employee_delete(_user uuid, _confirm text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  org uuid := public.my_organization();
  p public.profiles;
  chk jsonb;
  counts jsonb;
BEGIN
  IF auth.uid() IS NULL OR org IS NULL THEN RAISE EXCEPTION 'Prihlásenie je potrebné'; END IF;
  IF NOT public.has_role(auth.uid(), 'admin') THEN RAISE EXCEPTION 'Nemáte oprávnenie'; END IF;
  -- Funkcia patrí vlastníkovi migrácie. Ak by ten nesmel mazať prihlasovacie účty, zlyhá hneď a nič sa nezmení.
  IF NOT has_table_privilege('auth.users', 'DELETE') THEN
    RAISE EXCEPTION 'Databáza nedovoľuje mazať prihlasovacie účty (auth.users). Účet nemožno zmazať.';
  END IF;
  -- Rovnaký zámok ako pri odoberaní roly správcu: operácie nad účtami organizácie nejdú súbežne.
  PERFORM pg_advisory_xact_lock(hashtext(org::text));
  SELECT * INTO p FROM public.profiles WHERE id = _user AND organization_id = org FOR UPDATE;
  IF p.id IS NULL THEN RAISE EXCEPTION 'Zamestnanec neexistuje'; END IF;
  chk := public.employee_delete_check(_user);
  IF NOT (chk ->> 'allowed')::boolean THEN
    RAISE EXCEPTION 'Účet sa nedá zmazať (dôvody: %)', (SELECT string_agg(r, ', ') FROM jsonb_array_elements_text(chk -> 'reasons') r);
  END IF;
  IF btrim(COALESCE(_confirm, '')) <> COALESCE(p.sap_id, left(p.id::text, 8)) THEN
    RAISE EXCEPTION 'Potvrdenie sa nezhoduje s osobným číslom zamestnanca';
  END IF;
  counts := chk -> 'counts';

  -- Tabuľky bez automatického mazania (cudzí kľúč bez CASCADE alebo bez cudzieho kľúča).
  DELETE FROM public.personnel_requests WHERE user_id = _user;
  DELETE FROM public.notification_preferences WHERE user_id = _user;
  DELETE FROM public.corrections WHERE user_id = _user;                  -- len čakajúce a zamietnuté: schválená oprava zmazanie blokuje
  DELETE FROM public.correction_auto_approvals WHERE user_id = _user OR manager_id = _user;
  DELETE FROM public.user_roles WHERE user_id = _user;                   -- rola správcu zmazanie blokuje, takže sa tu maže najviac rola vedúceho
  -- Profil (kaskádou aj zariadenia, karty, PIN, vstupenky kiosku, voľba razenia a odmietnuté razenia z kiosku) a prihlasovací účet.
  DELETE FROM public.profiles WHERE id = _user;
  DELETE FROM auth.users WHERE id = _user;

  INSERT INTO public.audit_log (actor, action, target, details)
  VALUES (auth.uid(), 'employee.deleted', _user::text,
          jsonb_build_object('cards', counts -> 'cards', 'devices', counts -> 'devices', 'corrections', counts -> 'other_corrections',
                             'requests', counts -> 'requests'));
  RETURN jsonb_build_object('deleted', true, 'counts', counts);
END $$;

REVOKE ALL ON FUNCTION public.employee_delete_check(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.employee_delete_summary(uuid), public.employee_delete(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.employee_delete_summary(uuid), public.employee_delete(uuid, text) TO authenticated;

COMMENT ON FUNCTION public.employee_delete(uuid, text) IS 'Zmaže účet zamestnanca bez razení (správca vlastnej organizácie). Nevratné. Migrácia 0029.';

NOTIFY pgrst, 'reload schema';

-- Kontrola po spustení (výsledky majú byť true):
--   SELECT has_function_privilege('anon', 'public.employee_delete(uuid, text)', 'EXECUTE') = false;
--   SELECT has_function_privilege('authenticated', 'public.employee_delete(uuid, text)', 'EXECUTE');
--   SELECT has_function_privilege('authenticated', 'public.employee_delete_check(uuid)', 'EXECUTE') = false;
