-- Príprava pred 0050: odtlačky funkcií. A7 vedúci (riaditeľ), A8 jeho zástupca aj podriadený, A10 podriadený. Vymyslené údaje.
CREATE TABLE t.stav50 AS SELECT p.oid::regprocedure::text AS k, pg_get_functiondef(p.oid) AS def, coalesce(p.proacl::text, '') AS acl
  FROM pg_proc p WHERE p.pronamespace IN ('public'::regnamespace, 'org_transfer'::regnamespace) AND p.prokind = 'f';
DELETE FROM public.corrections WHERE status = 'pending'; DELETE FROM public.punch_void_requests WHERE status = 'pending'; DELETE FROM public.absence_requests;
UPDATE public.profiles SET deputy_id = 'a8000000-0000-4000-8000-000000000008', manager_id = NULL, deactivated_at = NULL WHERE id = 'a7000000-0000-4000-8000-000000000007';
UPDATE public.profiles SET manager_id = 'a7000000-0000-4000-8000-000000000007', deactivated_at = NULL WHERE id = 'a8000000-0000-4000-8000-000000000008';
UPDATE public.organizations SET strict_approval = true;
DELETE FROM public.user_roles WHERE user_id = 'a8000000-0000-4000-8000-000000000008' AND role = 'admin';
