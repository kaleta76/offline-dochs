-- Príprava pred 0042: odtlačky funkcií a práv, volania ako prihlásený používateľ a ako kiosk. A7 je vedúci zamestnanca A10. Vymyslené údaje.
CREATE TABLE t.stav42 AS SELECT p.oid::regprocedure::text AS k, pg_get_functiondef(p.oid) AS def, coalesce(p.proacl::text, '') AS acl
  FROM pg_proc p WHERE p.pronamespace IN ('public'::regnamespace, 'org_transfer'::regnamespace) AND p.prokind = 'f';
UPDATE public.profiles SET daily_fund = 7.5;
DELETE FROM public.absence_requests WHERE user_id = 'aa000000-0000-4000-8000-000000000010';
DELETE FROM public.employee_cards WHERE card_fp = t.fp('A10-k');
INSERT INTO public.employee_cards (organization_id, user_id, card_fp, assigned_by)
SELECT p.organization_id, p.id, t.fp('A10-k'), 'a1000000-0000-4000-8000-000000000001' FROM public.profiles p WHERE p.id = 'aa000000-0000-4000-8000-000000000010';
CREATE FUNCTION t.rq(who uuid, c text, a date, b date, h int DEFAULT NULL, u uuid DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql AS $$ DECLARE r jsonb; BEGIN PERFORM set_config('request.jwt.claim.sub', who::text, true); SET LOCAL ROLE authenticated; r := public.absence_request(c, a, b, h, u); RESET ROLE; RETURN r; END $$;
CREATE FUNCTION t.cn(who uuid, i uuid, d date DEFAULT NULL) RETURNS text LANGUAGE plpgsql AS $$ DECLARE r jsonb; BEGIN PERFORM set_config('request.jwt.claim.sub', who::text, true); SET LOCAL ROLE authenticated; r := public.absence_cancel(i, d); RESET ROLE; RETURN r ->> 'result'; END $$;
CREATE FUNCTION t.ex(who uuid, i uuid, d date) RETURNS text LANGUAGE plpgsql AS $$ DECLARE r jsonb; BEGIN PERFORM set_config('request.jwt.claim.sub', who::text, true); SET LOCAL ROLE authenticated; r := public.absence_extend(i, d); RESET ROLE; RETURN r ->> 'result'; END $$;
CREATE FUNCTION t.ka(fp text, op text, p jsonb DEFAULT '{}') RETURNS jsonb LANGUAGE plpgsql AS $$ DECLARE r jsonb; BEGIN PERFORM set_config('request.jwt.claim.sub', '', true); SET LOCAL ROLE anon; r := public.kiosk_absence(repeat('1', 64), fp, NULL, op, p); RESET ROLE; RETURN r; END $$;
