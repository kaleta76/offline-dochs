-- 0032: schvaľovanie opráv a zneplatnení: zástupca vedúceho, prepínač „prísne schvaľovanie“ pre organizáciu a záložné schvaľovanie správcom.
--
-- Čo sa mení (jadro práv schvaľovania z návrhu `claude/navrh-kiosk-a-mobil-10-12-2026.md`, časti 3, 5 a 8; zvyšok je v ďalších migráciách):
--   * profiles.deputy_id: zástupca vedúceho (jeden na vedúceho). Zástupca VIDÍ tím svojho vedúceho (can_see) a SMIE schvaľovať jeho opravy, zneplatnenia, potvrdenie
--     neoverených razení a uzávierku mesiaca. Nezískava právo zapínať automatické schvaľovanie opráv (is_manager_of sa NEMENÍ), nespravuje zariadenia ani nemá Správu.
--     Nastavuje ho len správca funkciou set_deputy; stĺpec nemá pre klienta právo zápisu.
--   * organizations.strict_approval (predvolene false): prepínač organizácie. VYPNUTÝ = všetko funguje ako doteraz (vedúci aj správca schvaľujú komukoľvek v organizácii,
--     správca aj vlastné žiadosti), len pribúda zástupca. ZAPNUTÝ = platí návrh: schvaľuje priamy vedúci alebo jeho zástupca; nikto neschvaľuje vlastnú žiadosť;
--     správca smie schvaľovať len ako záloha, keď vedúci ani zástupca zamestnanca nemajú ako (pozri approvers_unavailable). Zapína ho správca funkciou set_strict_approval
--     až keď má každý zamestnanec vedúceho (stav: approval_setup_summary).
--   * Nové funkcie: is_deputy_of, approval_basis (na akom základe smie volajúci rozhodnúť: manager, deputy, admin, admin_fallback alebo NULL), can_approve_for,
--     approvers_unavailable, set_deputy, set_strict_approval, approval_setup_summary, approval_exceptions (výpis záložných rozhodnutí správcu pre kontrolu pred mesačným prenosom).
--   * Existujúce funkcie dostanú po dvoch malých úpravách (kontrola oprávnenia cez can_approve_for a značka „as“ v audit_log): decide_correction, decide_punch_void,
--     confirm_unverified_punch; can_see dostane zástupcu. Úpravy sa robia náhradou presne určeného textu v AKTUÁLNEJ definícii funkcie (nie jej prepísaním), takže
--     ostatné zmeny, ktoré by funkcia medzitým dostala, ostanú; ak text nesedí, migrácia skončí chybou a nič nezmení.
--   * Politika „closures insert“ na month_closures: uzávierku mesiaca robí ten, kto smie schvaľovať zamestnanca (can_approve_for), nie len vedúci alebo správca.
--   * Prenos organizácie: stĺpec deputy_id je odkaz na zamestnanca v tej istej tabuľke, preto sa pridá do zoznamu stĺpcov, ktoré sa dopĺňajú až po vložení všetkých riadkov
--     (org_transfer.spec(), null_cols) a medzi odkazy na zamestnancov (org_transfer.import_refs()). Úprava je náhrada jedného textu v aktuálnej definícii.
--
-- Čo sa NEMENÍ: is_manager_of, has_role, device_manager_ok (schvaľovanie a rušenie zariadení ostáva ako doteraz), set_correction_auto_approval a request_correction (súkromný balík 0013:
-- automatické schvaľovanie zapína len priamy vedúci), tabuľky razení a hash reťaz, kontrakt, Access, kiosk.
--
-- Poradie nasadenia: najprv táto migrácia, potom klient (Správa: zástupca a prepínač; Môj tím pre zástupcu). Starý klient funguje bez zmeny: prepínač je vypnutý.
-- Bezpečnosť funkcií: SECURITY DEFINER s prázdnym search_path, ACL: pomocné funkcie (is_deputy_of, approval_basis, approvers_unavailable) len serverová rola,
-- ostatné prihlásení a serverová rola, nikdy anon. Do audit_log ide len identifikátor a základ rozhodnutia, nikdy dôvod, čas razenia ani osobné číslo.
--
-- Predpoklady: 0003 (zariadenia), 0006 (zneplatnenie), 0016 až 0021 (prenos organizácie), 0024 (karty), 0030 (deaktivácia účtu). Nezávisí od 0031.
-- Počas prebiehajúceho prenosu organizácie (export) sa migrácia odmietne (mení tabuľky organizations a profiles). Opakovateľná.
-- PRED SPUSTENÍM: záloha (docs/ZALOHA-DATABAZY.md). Návrat: docs/migracie/0032_spat_zachranny.sql (vráti funkcie, politiku a zoznamy prenosu; zmaže stĺpce
-- deputy_id a strict_approval, teda zástupcov a prepínač; audit ostane).
-- Spúšťa sa v SQL editore alebo cez psql, nikdy nie na Lovable Cloud bez súhlasu vlastníka.

DO $predpoklady$
DECLARE pol text;
BEGIN
  IF to_regprocedure('public.decide_correction(uuid,boolean)') IS NULL OR to_regprocedure('public.decide_punch_void(uuid,boolean)') IS NULL
     OR to_regprocedure('public.confirm_unverified_punch(bigint)') IS NULL OR to_regprocedure('public.can_see(uuid)') IS NULL
     OR to_regprocedure('public.is_manager_of(uuid)') IS NULL OR to_regprocedure('public.has_role(uuid,public.app_role)') IS NULL
     OR to_regprocedure('public.same_organization(uuid)') IS NULL OR to_regprocedure('public.my_organization()') IS NULL
     OR to_regclass('public.devices') IS NULL OR to_regclass('public.month_closures') IS NULL OR to_regclass('public.punch_void_requests') IS NULL THEN
    RAISE EXCEPTION 'Migrácia 0032 potrebuje základ a migrácie 0003 a 0006 (schvaľovacie funkcie). Nič sa nezmenilo.';
  END IF;
  IF to_regclass('public.employee_cards') IS NULL THEN
    RAISE EXCEPTION 'Migrácia 0032 potrebuje migráciu 0024 (karty zamestnancov). Nič sa nezmenilo.';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'profiles' AND column_name = 'deactivated_at') THEN
    RAISE EXCEPTION 'Migrácia 0032 potrebuje migráciu 0030 (deaktivácia účtu). Nič sa nezmenilo.';
  END IF;
  IF to_regprocedure('org_transfer.spec()') IS NULL OR to_regprocedure('org_transfer.import_refs()') IS NULL OR to_regclass('org_transfer.transfers') IS NULL THEN
    RAISE EXCEPTION 'Migrácia 0032 potrebuje migrácie 0016, 0017 a 0021 (prenos organizácie). Nič sa nezmenilo.';
  END IF;
  IF EXISTS (SELECT 1 FROM org_transfer.transfers t WHERE t.state IN ('ready', 'exported')) THEN
    RAISE EXCEPTION 'Prebieha prenos organizácie (export). Dokončite alebo zrušte ho a migráciu 0032 spustite znova. Nič sa nezmenilo.';
  END IF;
  SELECT p.with_check INTO pol FROM pg_policies p WHERE p.schemaname = 'public' AND p.tablename = 'month_closures' AND p.policyname = 'closures insert';
  IF pol IS NULL OR NOT (pol LIKE '%can_approve_for%' OR (pol LIKE '%closed_by%' AND pol LIKE '%is_manager_of%' AND pol LIKE '%has_role%')) THEN
    RAISE EXCEPTION 'Migrácia 0032: politika „closures insert“ má inú podobu, než sa očakávalo. Nič sa nezmenilo. Pošlite výpis jej definície.';
  END IF;
END
$predpoklady$;

-- Pomocná náhrada textu v definícii funkcie: pôvodný text musí byť v definícii presne raz, inak je to chyba (nič sa nezmení).
CREATE OR REPLACE FUNCTION pg_temp.zamen_raz(def text, old text, new text, nazov text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE pocet int := (length(def) - length(replace(def, old, ''))) / length(old);
BEGIN
  IF pocet <> 1 THEN
    RAISE EXCEPTION 'Migrácia 0032: % má inú podobu, než sa očakávalo (hľadaný text je % ×, nie raz). Nič sa nezmenilo. Pošlite výpis definície funkcie.', nazov, pocet;
  END IF;
  RETURN replace(def, old, new);
END $$;

-- ===================================================================================================== 1. stĺpce
ALTER TABLE public.organizations ADD COLUMN IF NOT EXISTS strict_approval boolean NOT NULL DEFAULT false;
COMMENT ON COLUMN public.organizations.strict_approval IS 'Migrácia 0032: false = schvaľovanie ako doteraz (aj správca); true = schvaľuje priamy vedúci alebo zástupca, nikto vlastné, správca len ako záloha. Mení ho len set_strict_approval.';

ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS deputy_id uuid REFERENCES public.profiles(id) ON DELETE SET NULL;
COMMENT ON COLUMN public.profiles.deputy_id IS 'Migrácia 0032: zástupca vedúceho (pri profile vedúceho). Mení ho len set_deputy.';
DO $obmedzenie$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'profiles_deputy_not_self' AND conrelid = 'public.profiles'::regclass) THEN
    ALTER TABLE public.profiles ADD CONSTRAINT profiles_deputy_not_self CHECK (deputy_id IS NULL OR deputy_id <> id);
  END IF;
END
$obmedzenie$;
CREATE INDEX IF NOT EXISTS profiles_deputy_idx ON public.profiles (deputy_id) WHERE deputy_id IS NOT NULL;
-- Čítať sa smie (rovnako ako manager_id), zapisovať nie: zástupcu určuje len set_deputy.
GRANT SELECT (deputy_id) ON public.profiles TO authenticated;

-- ===================================================================================================== 2. pomocné funkcie
-- Je volajúci zástupcom vedúceho zamestnanca _emp? (Nikdy nie sám sebe.)
CREATE OR REPLACE FUNCTION public.is_deputy_of(_emp uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT auth.uid() IS NOT NULL AND _emp IS DISTINCT FROM auth.uid()
     AND EXISTS (SELECT 1 FROM public.profiles e JOIN public.profiles m ON m.id = e.manager_id
                  WHERE e.id = _emp AND m.deputy_id = auth.uid()
                    AND e.organization_id = public.my_organization() AND m.organization_id = e.organization_id) $$;

-- Majú vedúci zamestnanca aj jeho zástupca (každý, ktorý existuje) nejaký spôsob, ako schvaľovať? Spôsob = schválené zariadenie (aktívne alebo záložné) alebo aktívna karta;
-- neaktívny účet ho nemá. Bez vedúceho sú nedostupní vždy. Používa sa len na záložné schvaľovanie správcom.
CREATE OR REPLACE FUNCTION public.approvers_unavailable(_emp uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT NOT EXISTS (
    SELECT 1
      FROM public.profiles e
      JOIN public.profiles m ON m.id = e.manager_id
      JOIN public.profiles x ON x.id IN (m.id, m.deputy_id)
     WHERE e.id = _emp AND e.organization_id = public.my_organization()
       AND x.organization_id = e.organization_id AND x.id <> _emp AND x.deactivated_at IS NULL
       AND (EXISTS (SELECT 1 FROM public.devices d WHERE d.user_id = x.id AND d.status IN ('active', 'backup'))
            OR EXISTS (SELECT 1 FROM public.employee_cards c WHERE c.user_id = x.id AND c.status = 'active'))) $$;

-- Na akom základe smie volajúci rozhodnúť o žiadosti zamestnanca _emp: 'manager', 'deputy', 'admin' (len pri vypnutom prepínači) alebo 'admin_fallback'; inak NULL.
CREATE OR REPLACE FUNCTION public.approval_basis(_emp uuid) RETURNS text
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE uid uuid := auth.uid(); org uuid := public.my_organization(); is_strict boolean; mgr uuid; found_emp boolean;
BEGIN
  IF uid IS NULL OR org IS NULL OR _emp IS NULL THEN RETURN NULL; END IF;
  SELECT e.manager_id, true INTO mgr, found_emp FROM public.profiles e WHERE e.id = _emp AND e.organization_id = org;
  IF found_emp IS NOT TRUE THEN RETURN NULL; END IF;
  SELECT o.strict_approval INTO is_strict FROM public.organizations o WHERE o.id = org;
  IF is_strict IS NOT TRUE THEN
    IF mgr = uid THEN RETURN 'manager'; END IF;
    IF public.is_deputy_of(_emp) THEN RETURN 'deputy'; END IF;
    IF public.has_role(uid, 'admin') THEN RETURN 'admin'; END IF;
    RETURN NULL;
  END IF;
  IF _emp = uid THEN RETURN NULL; END IF;
  IF mgr = uid THEN RETURN 'manager'; END IF;
  IF public.is_deputy_of(_emp) THEN RETURN 'deputy'; END IF;
  IF public.has_role(uid, 'admin') AND public.approvers_unavailable(_emp) THEN RETURN 'admin_fallback'; END IF;
  RETURN NULL;
END $$;

CREATE OR REPLACE FUNCTION public.can_approve_for(_emp uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$ SELECT public.approval_basis(_emp) IS NOT NULL $$;

-- ===================================================================================================== 3. správa: zástupca, prepínač, stav, výpis výnimiek
CREATE OR REPLACE FUNCTION public.set_deputy(_manager uuid, _deputy uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE org uuid := public.my_organization(); m public.profiles; changed boolean;
BEGIN
  IF auth.uid() IS NULL OR org IS NULL THEN RAISE EXCEPTION 'Prihlásenie je potrebné'; END IF;
  IF NOT public.has_role(auth.uid(), 'admin') THEN RAISE EXCEPTION 'Nemáte oprávnenie'; END IF;
  IF _manager IS NULL THEN RAISE EXCEPTION 'Neplatná požiadavka'; END IF;
  IF EXISTS (SELECT 1 FROM org_transfer.transfers t WHERE t.organization_id = org AND t.state IN ('ready', 'exported')) THEN
    RAISE EXCEPTION 'Prebieha prenos organizácie (export). Dokončite alebo zrušte ho a skúste znova.';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtext(org::text));
  SELECT * INTO m FROM public.profiles p WHERE p.id = _manager AND p.organization_id = org FOR UPDATE;
  IF m.id IS NULL THEN RAISE EXCEPTION 'Vedúci neexistuje'; END IF;
  IF NOT public.has_role(_manager, 'manager') THEN RAISE EXCEPTION 'Zamestnanec nie je vedúci'; END IF;
  IF _deputy IS NOT NULL THEN
    IF _deputy = _manager THEN RAISE EXCEPTION 'Vedúci nemôže byť svojím zástupcom'; END IF;
    IF NOT EXISTS (SELECT 1 FROM public.profiles d WHERE d.id = _deputy AND d.organization_id = org AND d.deactivated_at IS NULL) THEN
      RAISE EXCEPTION 'Zástupca neexistuje alebo je neaktívny';
    END IF;
  END IF;
  UPDATE public.profiles p SET deputy_id = _deputy WHERE p.id = _manager AND p.deputy_id IS DISTINCT FROM _deputy;
  changed := FOUND;
  IF changed THEN
    INSERT INTO public.audit_log (actor, action, target, details)
    VALUES (auth.uid(), CASE WHEN _deputy IS NULL THEN 'approval.deputy_removed' ELSE 'approval.deputy_set' END, _manager::text, jsonb_build_object('deputy_id', _deputy));
  END IF;
  RETURN jsonb_build_object('changed', changed);
END $$;

CREATE OR REPLACE FUNCTION public.set_strict_approval(_on boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE org uuid := public.my_organization(); changed boolean;
BEGIN
  IF auth.uid() IS NULL OR org IS NULL THEN RAISE EXCEPTION 'Prihlásenie je potrebné'; END IF;
  IF NOT public.has_role(auth.uid(), 'admin') THEN RAISE EXCEPTION 'Nemáte oprávnenie'; END IF;
  IF _on IS NULL THEN RAISE EXCEPTION 'Neplatná požiadavka'; END IF;
  IF EXISTS (SELECT 1 FROM org_transfer.transfers t WHERE t.organization_id = org AND t.state IN ('ready', 'exported')) THEN
    RAISE EXCEPTION 'Prebieha prenos organizácie (export). Dokončite alebo zrušte ho a skúste znova.';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtext(org::text));
  UPDATE public.organizations o SET strict_approval = _on WHERE o.id = org AND o.strict_approval IS DISTINCT FROM _on;
  changed := FOUND;
  IF changed THEN
    INSERT INTO public.audit_log (actor, action, target, details)
    VALUES (auth.uid(), CASE WHEN _on THEN 'approval.strict_on' ELSE 'approval.strict_off' END, org::text, '{}'::jsonb);
  END IF;
  RETURN jsonb_build_object('strict', _on, 'changed', changed);
END $$;

-- Pre správcu, len čítanie: stav prepínača a počty (aktívni zamestnanci bez vedúceho, vedúci bez zástupcu, čakajúce žiadosti). Nič nemení.
CREATE OR REPLACE FUNCTION public.approval_setup_summary() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE org uuid := public.my_organization();
BEGIN
  IF auth.uid() IS NULL OR org IS NULL THEN RAISE EXCEPTION 'Prihlásenie je potrebné'; END IF;
  IF NOT public.has_role(auth.uid(), 'admin') THEN RAISE EXCEPTION 'Nemáte oprávnenie'; END IF;
  RETURN jsonb_build_object(
    'strict', (SELECT o.strict_approval FROM public.organizations o WHERE o.id = org),
    'employees', (SELECT count(*) FROM public.profiles p WHERE p.organization_id = org AND p.deactivated_at IS NULL),
    'without_manager', (SELECT count(*) FROM public.profiles p WHERE p.organization_id = org AND p.deactivated_at IS NULL AND p.manager_id IS NULL),
    'managers', (SELECT count(DISTINCT r.user_id) FROM public.user_roles r JOIN public.profiles p ON p.id = r.user_id
                  WHERE r.role = 'manager' AND p.organization_id = org AND p.deactivated_at IS NULL),
    'managers_without_deputy', (SELECT count(DISTINCT r.user_id) FROM public.user_roles r JOIN public.profiles p ON p.id = r.user_id
                                 WHERE r.role = 'manager' AND p.organization_id = org AND p.deactivated_at IS NULL AND p.deputy_id IS NULL),
    'pending_corrections', (SELECT count(*) FROM public.corrections c JOIN public.profiles p ON p.id = c.user_id WHERE p.organization_id = org AND c.status = 'pending'),
    'pending_voids', (SELECT count(*) FROM public.punch_void_requests v JOIN public.profiles p ON p.id = v.user_id WHERE p.organization_id = org AND v.status = 'pending'));
END $$;

-- Pre správcu, len čítanie: rozhodnutia, ktoré správca urobil ako ZÁLOHU namiesto vedúceho a zástupcu (opravy, zneplatnenia, potvrdenie neoverených razení), najnovšie prvé,
-- najviac 500. Určené na kontrolu pred mesačným prenosom do HR Accessu. Vracia len identifikátory (žiadne mená, osobné čísla ani dôvody).
CREATE OR REPLACE FUNCTION public.approval_exceptions(_from timestamptz DEFAULT NULL, _to timestamptz DEFAULT NULL)
RETURNS TABLE(at_time timestamptz, kind text, actor_id uuid, employee_id uuid, basis text)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE org uuid := public.my_organization();
BEGIN
  IF auth.uid() IS NULL OR org IS NULL THEN RAISE EXCEPTION 'Prihlásenie je potrebné'; END IF;
  IF NOT public.has_role(auth.uid(), 'admin') THEN RAISE EXCEPTION 'Nemáte oprávnenie'; END IF;
  RETURN QUERY
  SELECT s.at, s.action, s.actor, s.emp, s.basis
    FROM (SELECT a.id, a.at, a.action, a.actor, a.details ->> 'as' AS basis,
                 CASE WHEN a.action = 'punch.device_confirmed' AND (a.details ->> 'user_id') ~ '^[0-9a-f-]{36}$' THEN (a.details ->> 'user_id')::uuid
                      WHEN a.action <> 'punch.device_confirmed' AND a.target ~ '^[0-9a-f-]{36}$' THEN a.target::uuid END AS emp
            FROM public.audit_log a
           WHERE a.action IN ('correction_approved', 'correction_rejected', 'void_approved', 'void_rejected', 'punch.device_confirmed')
             AND a.details ->> 'as' = 'admin_fallback'
             AND (_from IS NULL OR a.at >= _from) AND (_to IS NULL OR a.at < _to)) s
    JOIN public.profiles p ON p.id = s.emp AND p.organization_id = org
   ORDER BY s.at DESC, s.id DESC
   LIMIT 500;
END $$;

-- ===================================================================================================== 4. úpravy existujúcich funkcií (náhrada presného textu v aktuálnej definícii)
DO $uprava$
DECLARE def text;
BEGIN
  -- can_see: zástupca vidí tím svojho vedúceho
  def := pg_get_functiondef('public.can_see(uuid)'::regprocedure);
  IF position('is_deputy_of' IN def) = 0 THEN
    def := pg_temp.zamen_raz(def, 'public.is_manager_of(_emp)', '(public.is_manager_of(_emp) OR public.is_deputy_of(_emp))', 'can_see');
    EXECUTE def;
  END IF;

  -- decide_correction: oprávnenie cez can_approve_for, v audite základ rozhodnutia
  def := pg_get_functiondef('public.decide_correction(uuid,boolean)'::regprocedure);
  IF position('can_approve_for' IN def) = 0 THEN
    def := pg_temp.zamen_raz(def, 'IF NOT(public.same_organization(c.user_id) AND (public.is_manager_of(c.user_id) OR public.has_role(auth.uid(),''admin''))) THEN',
                                  'IF NOT public.can_approve_for(c.user_id) THEN', 'decide_correction (kontrola oprávnenia)');
    def := pg_temp.zamen_raz(def, 'c.user_id::text,to_jsonb(c))',
                                  'c.user_id::text,to_jsonb(c) || jsonb_build_object(''as'',public.approval_basis(c.user_id)))', 'decide_correction (audit)');
    EXECUTE def;
  END IF;

  -- decide_punch_void
  def := pg_get_functiondef('public.decide_punch_void(uuid,boolean)'::regprocedure);
  IF position('can_approve_for' IN def) = 0 THEN
    def := pg_temp.zamen_raz(def, 'IF NOT (public.same_organization(v.user_id) AND (public.is_manager_of(v.user_id) OR public.has_role(auth.uid(), ''admin''))) THEN',
                                  'IF NOT public.can_approve_for(v.user_id) THEN', 'decide_punch_void (kontrola oprávnenia)');
    def := pg_temp.zamen_raz(def, 'jsonb_build_object(''request_id'', v.id, ''punch_id'', v.punch_id))',
                                  'jsonb_build_object(''request_id'', v.id, ''punch_id'', v.punch_id, ''as'', public.approval_basis(v.user_id)))', 'decide_punch_void (audit)');
    EXECUTE def;
  END IF;

  -- confirm_unverified_punch: potvrdenie neoverených razení smie len ten, kto smie schvaľovať zamestnanca (nie správca vo všeobecnosti)
  def := pg_get_functiondef('public.confirm_unverified_punch(bigint)'::regprocedure);
  IF position('can_approve_for' IN def) = 0 THEN
    def := pg_temp.zamen_raz(def, 'IF NOT public.device_manager_ok(p.user_id) THEN', 'IF NOT public.can_approve_for(p.user_id) THEN', 'confirm_unverified_punch (kontrola oprávnenia)');
    def := pg_temp.zamen_raz(def, 'jsonb_build_object(''user_id'', p.user_id));',
                                  'jsonb_build_object(''user_id'', p.user_id, ''as'', public.approval_basis(p.user_id)));', 'confirm_unverified_punch (audit)');
    EXECUTE def;
  END IF;
END
$uprava$;

-- Uzávierka mesiaca: robí ju ten, kto smie schvaľovať zamestnanca (vrátane zástupcu); rušenie uzávierky ostáva správcovi.
ALTER POLICY "closures insert" ON public.month_closures WITH CHECK (closed_by = auth.uid() AND public.can_approve_for(user_id));

-- ===================================================================================================== 5. prenos organizácie
DO $prenos$
DECLARE def text;
BEGIN
  def := pg_get_functiondef('org_transfer.spec()'::regprocedure);
  IF position('{manager_id,deputy_id}' IN def) = 0 THEN
    EXECUTE pg_temp.zamen_raz(def, '''{manager_id}''', '''{manager_id,deputy_id}''', 'org_transfer.spec()');
  END IF;
  def := pg_get_functiondef('org_transfer.import_refs()'::regprocedure);
  IF position('''deputy_id''' IN def) = 0 THEN
    EXECUTE pg_temp.zamen_raz(def, '(''public.profiles'', ''manager_id'', ''user''),', '(''public.profiles'', ''manager_id'', ''user''), (''public.profiles'', ''deputy_id'', ''user''),', 'org_transfer.import_refs()');
  END IF;
END
$prenos$;

-- ===================================================================================================== 6. práva
REVOKE ALL ON FUNCTION public.is_deputy_of(uuid), public.approval_basis(uuid), public.approvers_unavailable(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.is_deputy_of(uuid), public.approval_basis(uuid), public.approvers_unavailable(uuid) TO service_role;
REVOKE ALL ON FUNCTION public.can_approve_for(uuid), public.set_deputy(uuid, uuid), public.set_strict_approval(boolean), public.approval_setup_summary(),
  public.approval_exceptions(timestamptz, timestamptz) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.can_approve_for(uuid), public.set_deputy(uuid, uuid), public.set_strict_approval(boolean), public.approval_setup_summary(),
  public.approval_exceptions(timestamptz, timestamptz) TO authenticated, service_role;

NOTIFY pgrst, 'reload schema';

-- Kontrola po spustení (výsledky majú byť true):
--   SELECT count(*) = 8 FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND proname IN ('is_deputy_of', 'approval_basis', 'approvers_unavailable', 'can_approve_for', 'set_deputy', 'set_strict_approval', 'approval_setup_summary', 'approval_exceptions');
--   SELECT has_function_privilege('authenticated', 'public.can_approve_for(uuid)', 'EXECUTE') AND has_function_privilege('authenticated', 'public.is_deputy_of(uuid)', 'EXECUTE') = false AND has_function_privilege('anon', 'public.can_approve_for(uuid)', 'EXECUTE') = false;
--   SELECT pg_get_functiondef('public.decide_correction(uuid,boolean)'::regprocedure) LIKE '%can_approve_for%' AND pg_get_functiondef('public.decide_punch_void(uuid,boolean)'::regprocedure) LIKE '%can_approve_for%' AND pg_get_functiondef('public.confirm_unverified_punch(bigint)'::regprocedure) LIKE '%can_approve_for%' AND pg_get_functiondef('public.can_see(uuid)'::regprocedure) LIKE '%is_deputy_of%';
--   SELECT bool_and(NOT strict_approval) FROM public.organizations;   -- po nasadení je prepínač všade vypnutý (správanie ako doteraz)
--   SELECT cardinality(org_transfer.uncovered_tables()) = 0 AND cardinality(org_transfer.import_unclassified()) = 0;
