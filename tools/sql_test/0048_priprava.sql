-- Príprava pred 0048: verzie nastavení (minulý mesiac patrí HR, bežný a ďalšie aplikácii), náhrada settings_terminal_save, odtlačky. Vymyslené údaje.
CREATE OR REPLACE FUNCTION public.settings_terminal_save(_config jsonb, _valid_from date DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$ DECLARE org uuid := public.settings_admin_org(); BEGIN
  INSERT INTO public.settings_versions (organization_id, ord, origin, valid_from, reason, config) SELECT org, max(v.ord) + 1, 'terminal', _valid_from, 'edit', _config FROM public.settings_versions v WHERE v.organization_id = org;
  RETURN '{}'::jsonb; END $$;
DELETE FROM public.settings_versions;
CREATE TABLE t.m48 AS SELECT public.settings_month_now() AS m0, (public.settings_month_now() - interval '1 month')::date AS m1, (public.settings_month_now() + interval '1 month')::date AS p1;
GRANT SELECT ON t.m48 TO PUBLIC;
INSERT INTO public.settings_versions (id, organization_id, ord, origin, valid_from, reason, config)
SELECT gen_random_uuid(), p.organization_id, x.ord, x.origin, x.od, 'import', '{"rules":{},"holidays":[],"interruptions":[{"code":1,"name":"Práca"},{"code":2,"name":"Lekár","terminal_button":true,"terminal_order":4}],"terminal_code_map":[{"code":"WORK","interruption":1},{"code":"DOCTOR","interruption":2}]}'::jsonb
  FROM public.profiles p, t.m48, LATERAL (VALUES (1, 'terminal', '2020-01-01'::date), (2, 'access', m1), (3, 'terminal', m0)) x(ord, origin, od) WHERE p.id = 'a1000000-0000-4000-8000-000000000001';
CREATE TABLE t.stav48 AS SELECT p.oid::regprocedure::text AS k, pg_get_functiondef(p.oid) AS def, coalesce(p.proacl::text, '') AS acl
  FROM pg_proc p WHERE p.pronamespace IN ('public'::regnamespace, 'org_transfer'::regnamespace) AND p.prokind = 'f';
