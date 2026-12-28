-- 0032 SPÄŤ: ZÁCHRANNÝ skript, ktorý vráti databázu do stavu pred migráciou 0032 (zástupca vedúceho, prepínač prísneho schvaľovania, záložné schvaľovanie správcom).
-- Spúšťajte ho len ak migrácia 0032 niečo pokazila. Skript je opakovateľný (aj na databáze, kde 0032 nikdy nebežala).
--
-- Čo urobí:
--   * vráti politiku „closures insert“ na month_closures do tvaru z 0002 (vedúci alebo správca vlastnej organizácie),
--   * vráti can_see, decide_correction, decide_punch_void a confirm_unverified_punch do tvaru pred 0032 (opačná náhrada presných textov v aktuálnej definícii),
--   * vráti zoznamy prenosu organizácie (org_transfer.spec() a import_refs()) bez stĺpca deputy_id,
--   * zruší osem funkcií, ktoré 0032 pridala (is_deputy_of, approval_basis, approvers_unavailable, can_approve_for, set_deputy, set_strict_approval, approval_setup_summary, approval_exceptions),
--   * zmaže stĺpce profiles.deputy_id a organizations.strict_approval (STRATIA SA nastavení zástupcovia a prepínač; po opätovnom spustení 0032 sa nastavia nanovo).
-- Čo ostane: razenia, žiadosti, uzávierky, zariadenia, karty aj audit (záznamy so značkou „as“ v details ostanú, sú to len údaje).
-- Pozor: ak bol prepínač zapnutý, po návrate môže schvaľovať zase aj správca komukoľvek a vlastné žiadosti (ako pred 0032).
-- Predpoklad: neprebieha prenos organizácie (export); inak skript skončí chybou a nič nezmení.
DO $predpoklad$
BEGIN
  IF to_regclass('org_transfer.transfers') IS NOT NULL AND EXISTS (SELECT 1 FROM org_transfer.transfers t WHERE t.state IN ('ready', 'exported')) THEN
    RAISE EXCEPTION 'Prebieha prenos organizácie (export). Dokončite alebo zrušte ho a návrat spustite znova. Nič sa nezmenilo.';
  END IF;
END
$predpoklad$;

CREATE OR REPLACE FUNCTION pg_temp.zamen_raz(def text, old text, new text, nazov text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE pocet int := (length(def) - length(replace(def, old, ''))) / length(old);
BEGIN
  IF pocet <> 1 THEN
    RAISE EXCEPTION 'Návrat 0032: % má inú podobu, než sa očakávalo (hľadaný text je % ×, nie raz). Nič sa nezmenilo. Pošlite výpis definície funkcie.', nazov, pocet;
  END IF;
  RETURN replace(def, old, new);
END $$;

-- 1. politika uzávierky späť na tvar z 0002
ALTER POLICY "closures insert" ON public.month_closures
  WITH CHECK (closed_by = auth.uid() AND public.same_organization(user_id) AND (public.is_manager_of(user_id) OR public.has_role(auth.uid(), 'admin')));

-- 2. funkcie späť (len ak ich 0032 upravila)
DO $uprava$
DECLARE def text;
BEGIN
  IF to_regprocedure('public.can_see(uuid)') IS NOT NULL THEN
    def := pg_get_functiondef('public.can_see(uuid)'::regprocedure);
    IF position('is_deputy_of' IN def) > 0 THEN
      EXECUTE pg_temp.zamen_raz(def, '(public.is_manager_of(_emp) OR public.is_deputy_of(_emp))', 'public.is_manager_of(_emp)', 'can_see');
    END IF;
  END IF;

  IF to_regprocedure('public.decide_correction(uuid,boolean)') IS NOT NULL THEN
    def := pg_get_functiondef('public.decide_correction(uuid,boolean)'::regprocedure);
    IF position('can_approve_for' IN def) > 0 THEN
      def := pg_temp.zamen_raz(def, 'IF NOT public.can_approve_for(c.user_id) THEN',
                                    'IF NOT(public.same_organization(c.user_id) AND (public.is_manager_of(c.user_id) OR public.has_role(auth.uid(),''admin''))) THEN', 'decide_correction (kontrola oprávnenia)');
      def := pg_temp.zamen_raz(def, 'c.user_id::text,to_jsonb(c) || jsonb_build_object(''as'',public.approval_basis(c.user_id)))',
                                    'c.user_id::text,to_jsonb(c))', 'decide_correction (audit)');
      EXECUTE def;
    END IF;
  END IF;

  IF to_regprocedure('public.decide_punch_void(uuid,boolean)') IS NOT NULL THEN
    def := pg_get_functiondef('public.decide_punch_void(uuid,boolean)'::regprocedure);
    IF position('can_approve_for' IN def) > 0 THEN
      def := pg_temp.zamen_raz(def, 'IF NOT public.can_approve_for(v.user_id) THEN',
                                    'IF NOT (public.same_organization(v.user_id) AND (public.is_manager_of(v.user_id) OR public.has_role(auth.uid(), ''admin''))) THEN', 'decide_punch_void (kontrola oprávnenia)');
      def := pg_temp.zamen_raz(def, 'jsonb_build_object(''request_id'', v.id, ''punch_id'', v.punch_id, ''as'', public.approval_basis(v.user_id)))',
                                    'jsonb_build_object(''request_id'', v.id, ''punch_id'', v.punch_id))', 'decide_punch_void (audit)');
      EXECUTE def;
    END IF;
  END IF;

  IF to_regprocedure('public.confirm_unverified_punch(bigint)') IS NOT NULL THEN
    def := pg_get_functiondef('public.confirm_unverified_punch(bigint)'::regprocedure);
    IF position('can_approve_for' IN def) > 0 THEN
      def := pg_temp.zamen_raz(def, 'IF NOT public.can_approve_for(p.user_id) THEN', 'IF NOT public.device_manager_ok(p.user_id) THEN', 'confirm_unverified_punch (kontrola oprávnenia)');
      def := pg_temp.zamen_raz(def, 'jsonb_build_object(''user_id'', p.user_id, ''as'', public.approval_basis(p.user_id)));',
                                    'jsonb_build_object(''user_id'', p.user_id));', 'confirm_unverified_punch (audit)');
      EXECUTE def;
    END IF;
  END IF;
END
$uprava$;

-- 3. prenos organizácie späť (zoznamy bez deputy_id)
DO $prenos$
DECLARE def text;
BEGIN
  IF to_regprocedure('org_transfer.spec()') IS NOT NULL THEN
    def := pg_get_functiondef('org_transfer.spec()'::regprocedure);
    IF position('{manager_id,deputy_id}' IN def) > 0 THEN
      EXECUTE pg_temp.zamen_raz(def, '''{manager_id,deputy_id}''', '''{manager_id}''', 'org_transfer.spec()');
    END IF;
  END IF;
  IF to_regprocedure('org_transfer.import_refs()') IS NOT NULL THEN
    def := pg_get_functiondef('org_transfer.import_refs()'::regprocedure);
    IF position('''deputy_id''' IN def) > 0 THEN
      EXECUTE pg_temp.zamen_raz(def, '(''public.profiles'', ''manager_id'', ''user''), (''public.profiles'', ''deputy_id'', ''user''),', '(''public.profiles'', ''manager_id'', ''user''),', 'org_transfer.import_refs()');
    END IF;
  END IF;
END
$prenos$;

-- 4. nové funkcie preč (najprv tie, ktoré závisia od iných)
DROP FUNCTION IF EXISTS public.can_approve_for(uuid);
DROP FUNCTION IF EXISTS public.approval_basis(uuid);
DROP FUNCTION IF EXISTS public.approvers_unavailable(uuid);
DROP FUNCTION IF EXISTS public.is_deputy_of(uuid);
DROP FUNCTION IF EXISTS public.set_deputy(uuid, uuid);
DROP FUNCTION IF EXISTS public.set_strict_approval(boolean);
DROP FUNCTION IF EXISTS public.approval_setup_summary();
DROP FUNCTION IF EXISTS public.approval_exceptions(timestamptz, timestamptz);

-- 5. stĺpce preč
DROP INDEX IF EXISTS public.profiles_deputy_idx;
ALTER TABLE public.profiles DROP CONSTRAINT IF EXISTS profiles_deputy_not_self;
ALTER TABLE public.profiles DROP COLUMN IF EXISTS deputy_id;
ALTER TABLE public.organizations DROP COLUMN IF EXISTS strict_approval;

NOTIFY pgrst, 'reload schema';
