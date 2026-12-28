-- Testy migrácie 0043 (tools/sql_test/0043.sh).
\set A1 'a1000000-0000-4000-8000-000000000001'
\set A2 'a2000000-0000-4000-8000-000000000002'
\set A3 'a3000000-0000-4000-8000-000000000003'
\set A6 'a6000000-0000-4000-8000-000000000006'
\set A7 'a7000000-0000-4000-8000-000000000007'
\set A8 'a8000000-0000-4000-8000-000000000008'
\set A10 'aa000000-0000-4000-8000-000000000010'
\set B1 'b1000000-0000-4000-8000-000000000001'
CREATE FUNCTION t.vs() RETURNS text LANGUAGE sql VOLATILE AS $$ SELECT concat_ws(',', t.pc('a7000000-0000-4000-8000-000000000007'), t.pc('a8000000-0000-4000-8000-000000000008'), t.pc('a2000000-0000-4000-8000-000000000002'), t.pc('a1000000-0000-4000-8000-000000000001'), t.pc('aa000000-0000-4000-8000-000000000010'), t.pc('b1000000-0000-4000-8000-000000000001')) $$;
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav43 s LEFT JOIN pg_proc p ON p.oid::regprocedure::text = s.k WHERE p.oid IS NULL OR s.acl <> coalesce(p.proacl::text, '')
  OR s.def IS DISTINCT FROM CASE WHEN p.prokind = 'f' THEN pg_get_functiondef(p.oid) END), 'doterajšie funkcie ani práva sa nezmenili');
SELECT t.ok(t.vs() = '0,0,0,0,0,0', 'bez žiadostí je všade 0');
SET ROLE anon; SELECT t.must_fail('SELECT public.my_approval_count()', '%permission denied%'); RESET ROLE;

INSERT INTO public.corrections (user_id, code, direction, at_time, reason) VALUES (:'A10', 'WORK', 'IN', now() - interval '1 day', 'skúška'), (:'A3', 'WORK', 'IN', now() - interval '1 day', 'skúška'), (:'A6', 'WORK', 'IN', now() - interval '1 day', 'skúška');
SELECT t.ok(t.vs() = '2,2,1,0,0,0', 'vedúci a zástupca vidia len svoj tím, správca nie cudzie žiadosti, zamestnanec a iná organizácia 0');
INSERT INTO public.absence_requests (user_id, code, date_from, date_to, needs_approval, status, cancel_from, ack_at, created_by) VALUES
  (:'A10', 'LEAVE', current_date + 10, current_date + 11, true, 'pending', NULL, NULL, :'A10'),
  (:'A10', 'LEAVE', current_date + 20, current_date + 21, true, 'approved', current_date + 21, NULL, :'A10'),
  (:'A10', 'SICK', current_date + 30, current_date + 30, false, 'approved', NULL, NULL, :'A10'),
  (:'A10', 'SICK', current_date + 31, current_date + 31, false, 'approved', NULL, now(), :'A10'),
  (:'A10', 'LEAVE', current_date + 40, current_date + 41, true, 'approved', NULL, NULL, :'A10'),
  (:'A10', 'LEAVE', current_date + 50, current_date + 51, true, 'rejected', NULL, NULL, :'A10');
SELECT t.ok(t.vs() = '5,5,1,0,0,0', 'dovolenka na schválenie, žiadosť o zrušenie a PN na vedomie sa počítajú, vybavené nie');
UPDATE public.organizations SET strict_approval = true;
SELECT t.ok(t.vs() = '5,5,1,0,0,0', 'prísne schvaľovanie: rovnako');
UPDATE public.employee_cards SET status = 'revoked', revoked_at = now() WHERE card_fp = t.fp('43-2');
UPDATE public.devices SET status = 'revoked' WHERE user_id = :'A2';
SELECT t.ok(t.pc(:'A1') = 1, 'vedúci nemá ako schvaľovať: žiadosť vidí správca (prísne)');
UPDATE public.organizations SET strict_approval = false;
SELECT t.ok(t.pc(:'A1') = 1 AND t.pc(:'A2') = 1, 'to isté bez prísneho schvaľovania');
