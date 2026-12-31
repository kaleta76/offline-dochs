-- Príprava pred 0043: odtlačky funkcií, čisté žiadosti. A7 vedúci (A10, A3), A8 jeho zástupca, A2 vedúci (A6), A1 správca, B1 správca inej organizácie. Vymyslené údaje.
CREATE TABLE t.stav43 AS SELECT p.oid::regprocedure::text AS k, pg_get_functiondef(p.oid) AS def, coalesce(p.proacl::text, '') AS acl
  FROM pg_proc p WHERE p.pronamespace IN ('public'::regnamespace, 'org_transfer'::regnamespace) AND p.prokind = 'f';
DELETE FROM public.corrections WHERE status = 'pending'; DELETE FROM public.punch_void_requests WHERE status = 'pending'; DELETE FROM public.absence_requests;
UPDATE public.profiles SET deputy_id = 'a8000000-0000-4000-8000-000000000008' WHERE id = 'a7000000-0000-4000-8000-000000000007';
UPDATE public.organizations SET strict_approval = false;
DELETE FROM public.employee_cards WHERE user_id IN ('a7000000-0000-4000-8000-000000000007', 'a8000000-0000-4000-8000-000000000008', 'a2000000-0000-4000-8000-000000000002') OR card_fp IN (t.fp('43-7'), t.fp('43-2'));
INSERT INTO public.employee_cards (organization_id, user_id, card_fp, assigned_by)
SELECT p.organization_id, p.id, x.fp, 'a1000000-0000-4000-8000-000000000001' FROM public.profiles p
  JOIN (VALUES ('a7000000-0000-4000-8000-000000000007'::uuid, t.fp('43-7')), ('a2000000-0000-4000-8000-000000000002'::uuid, t.fp('43-2'))) x(id, fp) ON x.id = p.id;
CREATE FUNCTION t.pc(who uuid) RETURNS int LANGUAGE plpgsql AS $$ DECLARE r int; BEGIN PERFORM set_config('request.jwt.claim.sub', who::text, true);
  SET LOCAL ROLE authenticated; r := public.my_approval_count(); RESET ROLE; RETURN r; END $$;
