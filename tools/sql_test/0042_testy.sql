-- Testy migrácie 0042 (tools/sql_test/0042.sh).
\set A7 'a7000000-0000-4000-8000-000000000007'
\set A10 'aa000000-0000-4000-8000-000000000010'
SELECT w, w + 7 AS w2, w + 8 AS w3 FROM t.d39 \gset
CREATE FUNCTION t.kto42(i uuid) RETURNS text LANGUAGE sql VOLATILE AS $$ SELECT concat_ws('|', status, coalesce(left(ack_by::text, 2), '-'), (ack_at IS NOT NULL)::text) FROM public.absence_requests WHERE id = i $$;
SELECT t.ok((SELECT string_agg(split_part(s.k, '(', 1), ',' ORDER BY s.k) FROM t.stav42 s JOIN pg_proc p ON p.oid::regprocedure::text = s.k
  WHERE s.def IS DISTINCT FROM CASE WHEN p.prokind = 'f' THEN pg_get_functiondef(p.oid) END) = 'absence_create,absence_prolong', 'zmenili sa len dve funkcie');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav42 s JOIN pg_proc p ON p.oid::regprocedure::text = s.k WHERE s.acl <> coalesce(p.proacl::text, '')), 'práva ostali');

SELECT t.rq(:'A7', 'SICK', :'w', :'w', NULL, :'A10') ->> 'id' AS v \gset
SELECT t.ok(t.kto42(:'v') = 'approved|a7|true', 'PN od vedúceho je hneď vzatá na vedomie');
SELECT t.ok(t.ex(:'A10', :'v', :'w2') = 'ok' AND t.kto42(:'v') = 'approved|-|false', 'keď ju predĺži zamestnanec, čaká na vedomie');
SELECT t.ok(t.ex(:'A7', :'v', :'w3') = 'ok' AND t.kto42(:'v') = 'approved|a7|true', 'keď ju predĺži vedúci, je vzatá na vedomie');
SELECT t.ok(t.cn(:'A7', :'v') = 'ok', 'vedúci PN zruší');
SELECT t.rq(:'A10', 'SICK', :'w', :'w') ->> 'id' AS z \gset
SELECT t.ok(t.kto42(:'z') = 'approved|-|false', 'PN od zamestnanca čaká na vedomie');
SELECT t.ok(t.ka(t.fp('A10-k'), 'request', jsonb_build_object('code', 'SICK', 'from', :'w2', 'to', :'w2')) ->> 'result' = 'ok', 'kiosk zapíše PN');
SELECT t.ok(EXISTS (SELECT 1 FROM public.absence_requests a WHERE a.user_id = :'A10' AND a.date_from = :'w2' AND a.status = 'approved' AND a.ack_at IS NULL), 'PN z kiosku čaká na vedomie');
SELECT t.rq(:'A10', 'LEAVE', :'w3', :'w3') ->> 'id' AS d \gset
SELECT t.ok(t.kto42(:'d') = 'pending|-|false', 'dovolenka čaká na schválenie ako doteraz');
