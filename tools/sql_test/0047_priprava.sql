-- Príprava pred 0047: odtlačky funkcií a práv, náhrada settings_import_access (skutočná potrebuje súkromné balíky). Vymyslené údaje.
CREATE OR REPLACE FUNCTION public.settings_import_access(_payload jsonb, _dry_run boolean DEFAULT true, _valid_from date DEFAULT NULL, _confirm boolean DEFAULT false) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$ BEGIN
  IF _payload ->> 'config_version' = 'zla' THEN RAISE EXCEPTION 'Súbor je starší'; END IF;
  RETURN jsonb_build_object('status', CASE WHEN _payload ->> 'config_version' = 'rovnaka' THEN 'unchanged' WHEN _dry_run THEN 'preview' ELSE 'imported' END, 'valid_from', to_char(_valid_from, 'YYYY-MM'), 'confirm', _confirm); END $$;
CREATE TABLE t.stav47 AS SELECT p.oid::regprocedure::text AS k, pg_get_functiondef(p.oid) AS def, coalesce(p.proacl::text, '') AS acl
  FROM pg_proc p WHERE p.pronamespace IN ('public'::regnamespace, 'org_transfer'::regnamespace) AND p.prokind = 'f';
CREATE TABLE t.raz47 AS SELECT * FROM public.punches;
