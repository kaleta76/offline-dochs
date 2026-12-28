-- Testy migrácie 0032 (zástupca vedúceho, prepínač prísneho schvaľovania, záložné schvaľovanie správcom); spúšťa sa až po nej (tools/sql_test/0032.sh).
-- Zlyhanie ukončí test chybou "TEST ZLYHAL". Údaje sú vymyslené (osobné čísla 9000001 až 9000099), žiadne reálne.
\set A1 'a1000000-0000-4000-8000-000000000001'
\set A2 'a2000000-0000-4000-8000-000000000002'
\set A3 'a3000000-0000-4000-8000-000000000003'
\set A6 'a6000000-0000-4000-8000-000000000006'
\set A7 'a7000000-0000-4000-8000-000000000007'
\set A8 'a8000000-0000-4000-8000-000000000008'
\set A9 'a9000000-0000-4000-8000-000000000009'
\set A10 'aa000000-0000-4000-8000-000000000010'
\set N1 'c1000000-0000-4000-8000-000000000021'
\set B1 'b1000000-0000-4000-8000-000000000001'
\set B2 'b2000000-0000-4000-8000-000000000002'
\set B3 'b3000000-0000-4000-8000-000000000003'
SELECT organization_id AS org_a FROM public.profiles WHERE id = :'A1' \gset
SELECT organization_id AS org_b FROM public.profiles WHERE id = :'B1' \gset

-- Pomocné volania ako prihlásený používateľ `who` (NULL = bez identity). Rola sa po volaní vracia pri skončení príkazu.
CREATE FUNCTION t.setu(who uuid, r text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN PERFORM set_config('request.jwt.claim.sub', coalesce(who::text, ''), true); EXECUTE 'SET LOCAL ROLE ' || quote_ident(r); END $$;
CREATE FUNCTION t.run_as(who uuid, q text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN PERFORM t.setu(who, 'authenticated'); EXECUTE q; END $$;
CREATE FUNCTION t.cnt(who uuid, q text) RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE n bigint; BEGIN PERFORM t.setu(who, 'authenticated'); EXECUTE q INTO n; RETURN n; END $$;
CREATE FUNCTION t.basis(who uuid, emp uuid) RETURNS text LANGUAGE plpgsql AS $$
BEGIN PERFORM t.setu(who, 'service_role'); RETURN public.approval_basis(emp); END $$;
CREATE FUNCTION t.can(who uuid, emp uuid) RETURNS boolean LANGUAGE plpgsql AS $$
BEGIN PERFORM t.setu(who, 'authenticated'); RETURN public.can_approve_for(emp); END $$;
CREATE FUNCTION t.sd(who uuid, mgr uuid, dep uuid) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM t.setu(who, 'authenticated'); RETURN public.set_deputy(mgr, dep); END $$;
CREATE FUNCTION t.ss(who uuid, on_ boolean) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM t.setu(who, 'authenticated'); RETURN public.set_strict_approval(on_); END $$;
CREATE FUNCTION t.sm(who uuid) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM t.setu(who, 'authenticated'); RETURN public.approval_setup_summary(); END $$;
CREATE FUNCTION t.exc(who uuid, from_ timestamptz) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE r jsonb;
BEGIN PERFORM t.setu(who, 'authenticated');
  SELECT coalesce(jsonb_agg(to_jsonb(e)), '[]'::jsonb) INTO r FROM public.approval_exceptions(from_) e; RETURN r; END $$;
CREATE FUNCTION t.dec(who uuid, cid uuid, ap boolean) RETURNS void LANGUAGE plpgsql AS $$
BEGIN PERFORM t.setu(who, 'authenticated'); PERFORM public.decide_correction(cid, ap); END $$;
CREATE FUNCTION t.decv(who uuid, vid uuid, ap boolean) RETURNS void LANGUAGE plpgsql AS $$
BEGIN PERFORM t.setu(who, 'authenticated'); PERFORM public.decide_punch_void(vid, ap); END $$;
CREATE FUNCTION t.conf(who uuid, pid bigint) RETURNS void LANGUAGE plpgsql AS $$
BEGIN PERFORM t.setu(who, 'authenticated'); PERFORM public.confirm_unverified_punch(pid); END $$;
CREATE FUNCTION t.empdel(who uuid, target uuid, confirm text) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN PERFORM t.setu(who, 'authenticated'); RETURN public.employee_delete(target, confirm); END $$;
CREATE FUNCTION t.close_(who uuid, emp uuid) RETURNS void LANGUAGE plpgsql AS $$
BEGIN PERFORM t.setu(who, 'authenticated'); INSERT INTO public.month_closures (user_id, year, month, closed_by) VALUES (emp, 2020, 1, who); END $$;
-- nové údaje (ako správca databázy): čakajúca žiadosť o opravu, neoverené razenie, žiadosť o zneplatnenie
CREATE SEQUENCE t.seq32;
CREATE FUNCTION t.mkcorr(u uuid) RETURNS uuid LANGUAGE sql AS $$
  INSERT INTO public.corrections (user_id, code, direction, at_time, reason) VALUES (u, 'WORK', 'OUT', now() - (nextval('t.seq32') || ' minutes')::interval - interval '2 days', 'Test žiadosti') RETURNING id $$;
CREATE FUNCTION t.mkpunch(u uuid) RETURNS bigint LANGUAGE sql AS $$
  INSERT INTO public.punches (client_uuid, user_id, code, direction, client_time)
  VALUES (gen_random_uuid(), u, 'WORK', 'IN', now() - (nextval('t.seq32') || ' minutes')::interval - interval '5 days') RETURNING id $$;
CREATE FUNCTION t.mkvoid(u uuid) RETURNS uuid LANGUAGE sql AS $$
  INSERT INTO public.punch_void_requests (punch_id, user_id, requested_by, reason) VALUES (t.mkpunch(u), u, u, 'Test zneplatnenia') RETURNING id $$;
CREATE FUNCTION t.last_as(act text, tgt text) RETURNS text LANGUAGE sql AS $$
  SELECT a.details ->> 'as' FROM public.audit_log a WHERE a.action = act AND a.target = tgt ORDER BY a.id DESC LIMIT 1 $$;
CREATE FUNCTION t.mkdev(u uuid, st text, tag text) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.devices (user_id, organization_id, device_token_hash, status, approved_by, approved_at)
  VALUES (u, (SELECT organization_id FROM public.profiles WHERE id = u), encode(sha256(convert_to(tag, 'UTF8')), 'hex'), st, NULL, now()) $$;
CREATE FUNCTION t.mkcard(u uuid, tag text) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.employee_cards (organization_id, user_id, card_fp, status) VALUES ((SELECT organization_id FROM public.profiles WHERE id = u), u, encode(sha256(convert_to(tag, 'UTF8')), 'hex'), 'active') $$;

-- ===== 1. stav po migrácii (spustenej dvakrát)
SELECT t.ok((SELECT count(*) = 8 FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND proname IN ('is_deputy_of', 'approval_basis', 'approvers_unavailable', 'can_approve_for',
            'set_deputy', 'set_strict_approval', 'approval_setup_summary', 'approval_exceptions')), 'osem nových funkcií je na mieste');
SELECT t.ok((SELECT count(*) FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND prokind IN ('f', 'p')) = (SELECT count(*) FROM t.stav32 WHERE k LIKE 'fdef:%' AND k NOT LIKE 'fdef:org_transfer.%') + 8,
            'v schéme public pribudlo presne osem funkcií');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.organizations WHERE strict_approval) AND NOT EXISTS (SELECT 1 FROM public.profiles WHERE deputy_id IS NOT NULL),
            'prepínač je všade vypnutý a nikto nemá zástupcu (správanie ako pred migráciou)');
SELECT t.ok((SELECT data_type = 'boolean' AND is_nullable = 'NO' AND column_default = 'false' FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'organizations' AND column_name = 'strict_approval')
        AND (SELECT data_type = 'uuid' AND is_nullable = 'YES' FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'profiles' AND column_name = 'deputy_id'), 'stĺpce majú správny typ a predvolenú hodnotu');
SELECT t.ok((SELECT c.confdeltype = 'n' FROM pg_constraint c WHERE c.conrelid = 'public.profiles'::regclass AND c.contype = 'f'
              AND c.conkey = ARRAY[(SELECT attnum FROM pg_attribute WHERE attrelid = 'public.profiles'::regclass AND attname = 'deputy_id')]), 'zmazanie zástupcu nastaví deputy_id na NULL (ON DELETE SET NULL)');
SELECT t.must_fail(format('UPDATE public.profiles SET deputy_id = id WHERE id = %L', :'A7'), '%profiles_deputy_not_self%');

-- ===== 2. práva
SELECT t.ok(NOT has_function_privilege('anon', 'public.can_approve_for(uuid)', 'EXECUTE') AND NOT has_function_privilege('anon', 'public.set_deputy(uuid, uuid)', 'EXECUTE')
        AND NOT has_function_privilege('anon', 'public.set_strict_approval(boolean)', 'EXECUTE') AND NOT has_function_privilege('anon', 'public.approval_setup_summary()', 'EXECUTE')
        AND NOT has_function_privilege('anon', 'public.approval_exceptions(timestamptz, timestamptz)', 'EXECUTE')
        AND NOT has_function_privilege('anon', 'public.approval_basis(uuid)', 'EXECUTE') AND NOT has_function_privilege('anon', 'public.is_deputy_of(uuid)', 'EXECUTE')
        AND NOT has_function_privilege('anon', 'public.approvers_unavailable(uuid)', 'EXECUTE'), 'anon nesmie volať žiadnu z nových funkcií');
SELECT t.ok(has_function_privilege('authenticated', 'public.can_approve_for(uuid)', 'EXECUTE') AND has_function_privilege('authenticated', 'public.set_deputy(uuid, uuid)', 'EXECUTE')
        AND has_function_privilege('authenticated', 'public.set_strict_approval(boolean)', 'EXECUTE') AND has_function_privilege('authenticated', 'public.approval_setup_summary()', 'EXECUTE')
        AND has_function_privilege('authenticated', 'public.approval_exceptions(timestamptz, timestamptz)', 'EXECUTE')
        AND NOT has_function_privilege('authenticated', 'public.approval_basis(uuid)', 'EXECUTE') AND NOT has_function_privilege('authenticated', 'public.is_deputy_of(uuid)', 'EXECUTE')
        AND NOT has_function_privilege('authenticated', 'public.approvers_unavailable(uuid)', 'EXECUTE')
        AND has_function_privilege('service_role', 'public.approval_basis(uuid)', 'EXECUTE'), 'prihlásení volajú len päť verejných funkcií, pomocné sú len pre serverovú rolu');
SELECT t.must_fail(format('SELECT t.run_as(%L, %L)', :'A1', format('SELECT public.approval_basis(%L)', :'A10')), '%permission denied%');
SELECT t.ok(has_column_privilege('authenticated', 'public.profiles', 'deputy_id', 'SELECT') AND NOT has_column_privilege('authenticated', 'public.profiles', 'deputy_id', 'UPDATE')
        AND NOT has_column_privilege('anon', 'public.profiles', 'deputy_id', 'SELECT'),
            'deputy_id sa smie čítať, ale nie meniť (ani správca cez klienta; vkladať profily klient nesmie pre politiky RLS)');
SELECT t.must_fail(format('SELECT t.run_as(%L, %L)', :'A1', format('UPDATE public.profiles SET deputy_id = %L WHERE id = %L', :'A8', :'A7')), '%permission denied%');
-- prepínač sa cez klienta zapísať nedá: v skutočnej databáze nemá tabuľka organizations právo UPDATE (chyba), napodobenina ho má, ale politika RLS na UPDATE neexistuje (0 riadkov)
SELECT t.run_as(:'A7', format('UPDATE public.organizations SET strict_approval = true WHERE id = %L', :'org_a'));
SELECT t.run_as(:'A1', format('UPDATE public.organizations SET strict_approval = true WHERE id = %L', :'org_a'));
SELECT t.run_as(:'A1', 'SELECT deputy_id FROM public.profiles');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.organizations WHERE strict_approval) AND NOT EXISTS (SELECT 1 FROM pg_policies WHERE tablename = 'organizations' AND cmd IN ('UPDATE', 'ALL')),
            'prepínač sa cez klienta nezmenil (správca ani vedúci ho nezapíše priamo)');

-- ===== 3. set_deputy
SELECT t.must_fail(format('SELECT t.sd(%L, %L, %L)', :'A7', :'A7', :'A8'), '%Nemáte oprávnenie%');
SELECT t.must_fail(format('SELECT t.sd(%L, %L, %L)', :'A8', :'A7', :'A8'), '%Nemáte oprávnenie%');
SELECT t.must_fail(format('SELECT t.sd(%L, %L, %L)', :'A10', :'A7', :'A8'), '%Nemáte oprávnenie%');
SELECT t.must_fail(format('SELECT t.sd(NULL, %L, %L)', :'A7', :'A8'), '%Prihlásenie je potrebné%');
SELECT t.must_fail(format('SELECT t.sd(%L, NULL, %L)', :'A1', :'A8'), '%Neplatná požiadavka%');
SELECT t.must_fail(format('SELECT t.sd(%L, %L, %L)', :'A1', :'A10', :'A8'), '%nie je vedúci%');
SELECT t.must_fail(format('SELECT t.sd(%L, %L, %L)', :'A1', :'A7', :'A7'), '%svojím zástupcom%');
SELECT t.must_fail(format('SELECT t.sd(%L, %L, %L)', :'A1', :'A7', :'B2'), '%Zástupca neexistuje alebo je neaktívny%');
SELECT t.must_fail(format('SELECT t.sd(%L, %L, %L)', :'A1', :'A7', gen_random_uuid()), '%Zástupca neexistuje alebo je neaktívny%');
SELECT t.must_fail(format('SELECT t.sd(%L, %L, %L)', :'B1', :'A7', :'A8'), '%Vedúci neexistuje%');
SELECT t.must_fail(format('SELECT t.sd(%L, %L, %L)', :'A1', gen_random_uuid(), :'A8'), '%Vedúci neexistuje%');
UPDATE public.profiles SET deactivated_at = now() WHERE id = :'N1';
SELECT t.must_fail(format('SELECT t.sd(%L, %L, %L)', :'A1', :'A7', :'N1'), '%Zástupca neexistuje alebo je neaktívny%');
UPDATE public.profiles SET deactivated_at = NULL WHERE id = :'N1';
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.profiles WHERE deputy_id IS NOT NULL) AND NOT EXISTS (SELECT 1 FROM public.audit_log WHERE action LIKE 'approval.%'), 'odmietnuté pokusy nič nezmenili ani nezapísali do auditu');
SELECT t.sd(:'A1', :'A7', :'A8') ->> 'changed' AS c1 \gset
SELECT t.sd(:'A1', :'A7', :'A8') ->> 'changed' AS c2 \gset
SELECT t.ok(:'c1' = 'true' AND :'c2' = 'false' AND (SELECT deputy_id = :'A8' FROM public.profiles WHERE id = :'A7')
        AND (SELECT count(*) = 1 FROM public.audit_log WHERE action = 'approval.deputy_set' AND target = :'A7' AND actor = :'A1' AND details = jsonb_build_object('deputy_id', :'A8')),
            'správca nastaví zástupcu; opakovanie nič nezmení a nezapíše sa druhýkrát');
SELECT t.sd(:'A1', :'A7', NULL) ->> 'changed' AS c3 \gset
SELECT t.sd(:'A1', :'A7', NULL) ->> 'changed' AS c4 \gset
SELECT t.ok(:'c3' = 'true' AND :'c4' = 'false' AND (SELECT deputy_id IS NULL FROM public.profiles WHERE id = :'A7')
        AND (SELECT count(*) = 1 FROM public.audit_log WHERE action = 'approval.deputy_removed' AND target = :'A7'), 'zrušenie zástupcu sa zapíše raz');
SELECT t.sd(:'A9', :'A7', :'A8') ->> 'changed' AS c5 \gset
SELECT t.ok(:'c5' = 'true' AND (SELECT count(*) = 2 FROM public.audit_log WHERE action = 'approval.deputy_set' AND target = :'A7') AND (SELECT count(*) = 1 FROM public.profiles WHERE deputy_id IS NOT NULL),
            'aj druhý správca môže nastaviť zástupcu; zástupca je len jeden');
-- zástupca môže byť aj z tímu vedúceho (A6 zástupcom A2); nesmie schvaľovať vlastné žiadosti
SELECT t.sd(:'A9', :'A2', :'A6') ->> 'changed' AS c6 \gset
SELECT t.ok(:'c6' = 'true' AND t.basis(:'A6', :'A6') IS NULL, 'zástupca z tímu nemôže rozhodnúť o vlastnej žiadosti');
SELECT t.sd(:'A9', :'A2', NULL);
SELECT t.ok((SELECT count(*) FROM public.profiles WHERE deputy_id IS NOT NULL) = 1, 'zástupca A2 je zrušený, ostáva len zástupca A7');
-- zmazanie účtu zástupcu (0029): vedúcemu sa zástupca vynuluje a nič nezostane visieť; potom sa vráti zástupca A8
SELECT code AS inv_a FROM public.organization_invites WHERE organization_id = :'org_a' \gset
INSERT INTO auth.users (id, email, raw_user_meta_data) VALUES ('c2000000-0000-4000-8000-000000000022', 'x@test', jsonb_build_object('invite_code', :'inv_a', 'sap_id', '9000022'));
SELECT t.sd(:'A1', :'A7', 'c2000000-0000-4000-8000-000000000022') ->> 'changed' AS cx \gset
SELECT t.ok(:'cx' = 'true' AND (SELECT deputy_id = 'c2000000-0000-4000-8000-000000000022' FROM public.profiles WHERE id = :'A7'), 'zástupca (dočasný účet) je nastavený');
SELECT t.empdel(:'A1', 'c2000000-0000-4000-8000-000000000022', '9000022') ->> 'deleted' AS dx \gset
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = 'c2000000-0000-4000-8000-000000000022') AND NOT EXISTS (SELECT 1 FROM auth.users WHERE id = 'c2000000-0000-4000-8000-000000000022')
        AND (SELECT deputy_id IS NULL FROM public.profiles WHERE id = :'A7'), 'po zmazaní účtu zástupcu má vedúci deputy_id NULL (a zmazanie prešlo)');
SELECT t.sd(:'A1', :'A7', :'A8') ->> 'changed' AS cy \gset
SELECT t.ok(:'cy' = 'true' AND (SELECT deputy_id = :'A8' FROM public.profiles WHERE id = :'A7'), 'zástupca A8 je vrátený');

-- ===== 4. základ rozhodnutia: prepínač vypnutý (správanie ako doteraz + zástupca)
SELECT t.ok(t.basis(:'A7', :'A10') = 'manager' AND t.basis(:'A7', :'A3') = 'manager', 'vedúci schvaľuje svoj tím ako vedúci');
SELECT t.ok(t.basis(:'A7', :'A6') IS NULL AND t.basis(:'A2', :'A10') IS NULL, 'vedúci neschvaľuje cudzí tím');
SELECT t.ok(t.basis(:'A2', :'A6') = 'manager', 'druhý vedúci schvaľuje svoj tím');
SELECT t.ok(t.basis(:'A8', :'A10') = 'deputy' AND t.basis(:'A8', :'A3') = 'deputy', 'zástupca schvaľuje tím svojho vedúceho');
SELECT t.ok(t.basis(:'A8', :'A7') IS NULL AND t.basis(:'A8', :'A8') IS NULL AND t.basis(:'A8', :'A6') IS NULL AND t.basis(:'A8', :'A1') IS NULL,
            'zástupca neschvaľuje vedúceho, seba ani cudzí tím');
SELECT t.ok(t.basis(:'A1', :'A10') = 'admin' AND t.basis(:'A1', :'A1') = 'admin' AND t.basis(:'A9', :'A7') = 'admin' AND t.basis(:'A1', :'N1') = 'admin',
            'pri vypnutom prepínači správca schvaľuje komukoľvek v organizácii, aj seba (ako doteraz)');
SELECT t.ok(t.basis(:'A10', :'A3') IS NULL AND t.basis(:'A10', :'A10') IS NULL AND t.basis(:'A3', :'A10') IS NULL, 'zamestnanec neschvaľuje nikoho, ani seba');
SELECT t.ok(t.basis(:'B1', :'A10') IS NULL AND t.basis(:'A1', :'B2') IS NULL AND t.basis(:'B1', :'B2') = 'admin', 'cudzia organizácia: žiadne právo');
SELECT t.ok(t.basis(NULL, :'A10') IS NULL AND t.basis(:'A1', NULL) IS NULL AND t.basis(:'A1', gen_random_uuid()) IS NULL, 'bez prihlásenia, bez zamestnanca alebo s neznámym zamestnancom nie je právo');
SELECT t.ok(t.can(:'A8', :'A10') AND NOT t.can(:'A8', :'A7') AND t.can(:'A1', :'A10') AND NOT t.can(:'B1', :'A10'), 'can_approve_for zodpovedá základu rozhodnutia');

-- žiadosti o opravu: zástupca, vedúci, správca; ostatní nie
SELECT t.mkcorr(:'A10') AS c1 \gset
SELECT t.mkcorr(:'A7') AS c2 \gset
SELECT t.mkcorr(:'A10') AS c3 \gset
SELECT t.mkcorr(:'A6') AS c4 \gset
SELECT t.dec(:'A8', :'c1', true);
SELECT t.ok((SELECT status = 'approved' AND decided_by = :'A8' FROM public.corrections WHERE id = :'c1') AND t.last_as('correction_approved', :'A10') = 'deputy'
        AND EXISTS (SELECT 1 FROM public.punches WHERE user_id = :'A10' AND source = 'correction' AND device = 'schválil ' || :'A8'), 'zástupca schválil opravu zamestnanca; razenie vzniklo a audit nesie základ „deputy“');
SELECT t.must_fail(format('SELECT t.dec(%L, %L, true)', :'A8', :'c2'), '%Nemáte oprávnenie%');
SELECT t.must_fail(format('SELECT t.dec(%L, %L, true)', :'A7', :'c2'), '%Nemáte oprávnenie%');
SELECT t.must_fail(format('SELECT t.dec(%L, %L, true)', :'A10', :'c3'), '%Nemáte oprávnenie%');
SELECT t.must_fail(format('SELECT t.dec(%L, %L, true)', :'A2', :'c3'), '%Nemáte oprávnenie%');
SELECT t.must_fail(format('SELECT t.dec(%L, %L, true)', :'B1', :'c3'), '%Nemáte oprávnenie%');
SELECT t.must_fail(format('SELECT t.dec(%L, %L, true)', :'A8', :'c4'), '%Nemáte oprávnenie%');
SELECT t.ok((SELECT count(*) = 3 FROM public.corrections WHERE status = 'pending' AND id IN (:'c2', :'c3', :'c4')), 'odmietnuté pokusy nič nezmenili');
SELECT t.dec(:'A7', :'c3', false);
SELECT t.ok((SELECT status = 'rejected' AND decided_by = :'A7' FROM public.corrections WHERE id = :'c3') AND t.last_as('correction_rejected', :'A10') = 'manager', 'vedúci zamietol opravu (základ „manager“)');
SELECT t.dec(:'A1', :'c2', true);
SELECT t.ok((SELECT status = 'approved' FROM public.corrections WHERE id = :'c2') AND t.last_as('correction_approved', :'A7') = 'admin', 'správca schválil opravu vedúceho (základ „admin“)');
SELECT t.dec(:'A2', :'c4', true);
SELECT t.ok((SELECT status = 'approved' FROM public.corrections WHERE id = :'c4') AND t.last_as('correction_approved', :'A6') = 'manager', 'druhý vedúci schválil opravu svojho zamestnanca');
-- audit opravy ostáva rovnaký ako predtým a pribudlo len pole „as“
SELECT t.ok((SELECT details ? 'user_id' AND details ? 'status' AND details ? 'as' FROM public.audit_log WHERE action = 'correction_approved' AND target = :'A10' ORDER BY id DESC LIMIT 1), 'audit opravy nesie pôvodné polia a nové pole „as“');

-- zneplatnenie razenia
SELECT t.mkvoid(:'A10') AS v1 \gset
SELECT t.mkvoid(:'A3') AS v2 \gset
SELECT t.mkvoid(:'A6') AS v3 \gset
SELECT t.decv(:'A8', :'v1', true);
SELECT t.ok((SELECT status = 'approved' AND decided_by = :'A8' FROM public.punch_void_requests WHERE id = :'v1')
        AND (SELECT voided_at IS NOT NULL FROM public.punches WHERE void_request_id = :'v1') AND t.last_as('void_approved', :'A10') = 'deputy', 'zástupca schválil zneplatnenie (základ „deputy“)');
SELECT t.must_fail(format('SELECT t.decv(%L, %L, true)', :'A2', :'v2'), '%Nemáte oprávnenie%');
SELECT t.must_fail(format('SELECT t.decv(%L, %L, true)', :'A8', :'v3'), '%Nemáte oprávnenie%');
SELECT t.must_fail(format('SELECT t.decv(%L, %L, true)', :'A3', :'v2'), '%Nemáte oprávnenie%');
SELECT t.decv(:'A7', :'v2', false);
SELECT t.ok((SELECT status = 'rejected' FROM public.punch_void_requests WHERE id = :'v2') AND t.last_as('void_rejected', :'A3') = 'manager', 'vedúci zamietol zneplatnenie (základ „manager“)');
SELECT t.decv(:'A1', :'v3', false);
SELECT t.ok(t.last_as('void_rejected', :'A6') = 'admin', 'správca rozhodol o zneplatnení (základ „admin“)');
SELECT t.ok((SELECT details ? 'request_id' AND details ? 'punch_id' AND details ? 'as' AND NOT details ? 'reason' FROM public.audit_log WHERE action = 'void_approved' AND target = :'A10' ORDER BY id DESC LIMIT 1),
            'audit zneplatnenia nesie pôvodné polia a základ, bez dôvodu');

-- potvrdenie neoverených razení
SELECT t.mkpunch(:'A3') AS p1 \gset
SELECT t.mkpunch(:'A3') AS p2 \gset
SELECT t.mkpunch(:'A7') AS p3 \gset
SELECT t.must_fail(format('SELECT t.conf(%L, %s)', :'A2', :'p1'), '%Nemáte oprávnenie%');
SELECT t.must_fail(format('SELECT t.conf(%L, %s)', :'A3', :'p1'), '%Nemáte oprávnenie%');
SELECT t.must_fail(format('SELECT t.conf(%L, %s)', :'A8', :'p3'), '%Nemáte oprávnenie%');
SELECT t.conf(:'A8', :'p1');
SELECT t.conf(:'A7', :'p2');
SELECT t.conf(:'A1', :'p3');
SELECT t.ok((SELECT count(*) = 3 FROM public.punches WHERE id IN (:'p1', :'p2', :'p3') AND device_verification = 'confirmed')
        AND (SELECT details ->> 'as' = 'deputy' FROM public.audit_log WHERE action = 'punch.device_confirmed' AND target = :'p1'::text)
        AND (SELECT details ->> 'as' = 'manager' FROM public.audit_log WHERE action = 'punch.device_confirmed' AND target = :'p2'::text)
        AND (SELECT details ->> 'as' = 'admin' AND details ? 'user_id' FROM public.audit_log WHERE action = 'punch.device_confirmed' AND target = :'p3'::text),
            'potvrdenie neoverených razení: zástupca, vedúci a správca; audit nesie základ');

-- uzávierka mesiaca (politika „closures insert“)
SELECT t.close_(:'A8', :'A10');
SELECT t.must_fail(format('SELECT t.close_(%L, %L)', :'A8', :'A7'), '%row-level security%');
SELECT t.must_fail(format('SELECT t.close_(%L, %L)', :'A2', :'A10'), '%row-level security%');
SELECT t.must_fail(format('SELECT t.close_(%L, %L)', :'A10', :'A10'), '%row-level security%');
SELECT t.close_(:'A7', :'A3');
SELECT t.close_(:'A1', :'A6');
SELECT t.ok((SELECT count(*) = 3 FROM public.month_closures WHERE year = 2020 AND month = 1), 'zástupca, vedúci aj správca uzavreli mesiac; ostatní nie');
SELECT t.cnt(:'A8', format('WITH d AS (DELETE FROM public.month_closures WHERE user_id = %L RETURNING 1) SELECT count(*) FROM d', :'A10')) AS del_dep \gset
SELECT t.cnt(:'A7', format('WITH d AS (DELETE FROM public.month_closures WHERE user_id = %L RETURNING 1) SELECT count(*) FROM d', :'A3')) AS del_man \gset
SELECT t.ok(:'del_dep' = '0' AND :'del_man' = '0' AND (SELECT count(*) = 3 FROM public.month_closures WHERE year = 2020 AND month = 1), 'vrátiť uzávierku smie naďalej len správca');
SELECT t.cnt(:'A1', format('WITH d AS (DELETE FROM public.month_closures WHERE year = 2020 AND month = 1 RETURNING 1) SELECT count(*) FROM d')) AS del_adm \gset
SELECT t.ok(:'del_adm' = '3', 'správca vrátil uzávierky');

-- viditeľnosť tímu (can_see) a veci, ktoré zástupca získať nesmie
SELECT t.cnt(:'A8', format('SELECT count(*) FROM public.profiles WHERE id = %L', :'A10')) AS see1 \gset
SELECT t.cnt(:'A8', format('SELECT count(*) FROM public.profiles WHERE id = %L', :'A6')) AS see2 \gset
SELECT t.cnt(:'A8', format('SELECT count(*) FROM public.punches WHERE user_id = %L', :'A3')) AS see3 \gset
SELECT t.cnt(:'A8', format('SELECT count(*) FROM public.punches WHERE user_id = %L', :'A2')) AS see4 \gset
SELECT t.cnt(:'A8', format('SELECT count(*) FROM public.corrections WHERE user_id = %L', :'A10')) AS see5 \gset
SELECT t.ok(:'see1' = '1' AND :'see2' = '0' AND :'see3'::int > 0 AND :'see4' = '0' AND :'see5'::int > 0, 'zástupca vidí tím svojho vedúceho, cudzí tím nie');
SELECT t.cnt(:'A8', format('SELECT public.is_manager_of(%L)::int', :'A10')) AS im \gset
SELECT t.cnt(:'A7', format('SELECT public.is_manager_of(%L)::int', :'A10')) AS im2 \gset
SELECT t.ok(:'im' = '0' AND :'im2' = '1', 'is_manager_of ostáva len pre priameho vedúceho (zástupca nezíska automatické schvaľovanie opráv)');
SELECT t.cnt(:'A8', format('SELECT public.device_manager_ok(%L)::int', :'A10')) AS dm1 \gset
SELECT t.cnt(:'A7', format('SELECT public.device_manager_ok(%L)::int', :'A10')) AS dm2 \gset
SELECT t.ok(:'dm1' = '0' AND :'dm2' = '1', 'schvaľovanie zariadení sa 0032 nedotýka (zástupca ho nezíska)');
SELECT t.cnt(:'B1', format('SELECT count(*) FROM public.profiles WHERE id = %L', :'A10')) AS see6 \gset
SELECT t.ok(:'see6' = '0', 'iná organizácia zástupcu ani zamestnanca nevidí');

-- ===== 5. prepínač prísneho schvaľovania a súhrn
SELECT t.must_fail(format('SELECT t.ss(%L, true)', :'A7'), '%Nemáte oprávnenie%');
SELECT t.must_fail(format('SELECT t.ss(%L, true)', :'A8'), '%Nemáte oprávnenie%');
SELECT t.must_fail(format('SELECT t.ss(NULL, true)'), '%Prihlásenie je potrebné%');
SELECT t.must_fail(format('SELECT t.ss(%L, NULL)', :'A1'), '%Neplatná požiadavka%');
SELECT t.must_fail(format('SELECT t.sm(%L)', :'A7'), '%Nemáte oprávnenie%');
SELECT t.must_fail(format('SELECT t.sm(NULL)'), '%Prihlásenie je potrebné%');
SELECT t.must_fail(format('SELECT t.exc(%L, NULL)', :'A7'), '%Nemáte oprávnenie%');
SELECT t.sm(:'A1') AS sum0 \gset
SELECT t.ok((:'sum0'::jsonb ->> 'strict') = 'false'
        AND (:'sum0'::jsonb ->> 'employees')::int = (SELECT count(*) FROM public.profiles WHERE organization_id = :'org_a' AND deactivated_at IS NULL)
        AND (:'sum0'::jsonb ->> 'without_manager')::int = (SELECT count(*) FROM public.profiles WHERE organization_id = :'org_a' AND deactivated_at IS NULL AND manager_id IS NULL)
        AND (:'sum0'::jsonb ->> 'managers')::int = 3 AND (:'sum0'::jsonb ->> 'managers_without_deputy')::int = 2   -- vedúci: zakladateľ A1 (správca s rolou vedúceho), A7 (so zástupcom) a A2
        AND (:'sum0'::jsonb ->> 'pending_corrections')::int = (SELECT count(*) FROM public.corrections c JOIN public.profiles p ON p.id = c.user_id WHERE p.organization_id = :'org_a' AND c.status = 'pending')
        AND (:'sum0'::jsonb ->> 'pending_voids')::int = (SELECT count(*) FROM public.punch_void_requests v JOIN public.profiles p ON p.id = v.user_id WHERE p.organization_id = :'org_a' AND v.status = 'pending'),
            'súhrn pre správcu: stav prepínača, zamestnanci bez vedúceho, vedúci bez zástupcu, čakajúce žiadosti');
SELECT t.sm(:'B1') AS sumb \gset
SELECT t.ok((:'sumb'::jsonb ->> 'managers')::int = 1 AND (:'sumb'::jsonb ->> 'employees')::int = (SELECT count(*) FROM public.profiles WHERE organization_id = :'org_b'), 'súhrn počíta len vlastnú organizáciu');
SELECT t.ss(:'A1', true) AS on1 \gset
SELECT t.ss(:'A1', true) AS on2 \gset
SELECT t.ok((:'on1'::jsonb ->> 'changed') = 'true' AND (:'on2'::jsonb ->> 'changed') = 'false'
        AND (SELECT strict_approval FROM public.organizations WHERE id = :'org_a') AND NOT (SELECT strict_approval FROM public.organizations WHERE id = :'org_b')
        AND (SELECT count(*) = 1 FROM public.audit_log WHERE action = 'approval.strict_on' AND target = :'org_a' AND actor = :'A1' AND details = '{}'::jsonb),
            'správca zapol prísne schvaľovanie len svojej organizácii; zapísalo sa raz');

-- základ rozhodnutia: prepínač zapnutý, A7 aj A8 nemajú zariadenie ani kartu
SELECT t.ok(t.basis(:'A7', :'A10') = 'manager' AND t.basis(:'A8', :'A10') = 'deputy' AND t.basis(:'A2', :'A6') = 'manager', 'vedúci a zástupca schvaľujú aj pri zapnutom prepínači');
SELECT t.ok(t.basis(:'A7', :'A7') IS NULL AND t.basis(:'A8', :'A7') IS NULL AND t.basis(:'A1', :'A1') IS NULL AND t.basis(:'A6', :'A6') IS NULL AND t.basis(:'A9', :'A9') IS NULL,
            'nikto neschvaľuje vlastnú žiadosť (ani správca)');
SELECT t.ok(t.basis(:'A1', :'A10') = 'admin_fallback' AND t.basis(:'A9', :'A3') = 'admin_fallback', 'správca je záloha, keď vedúci aj zástupca nemajú ako schvaľovať');
SELECT t.ok(t.basis(:'A1', :'A6') IS NULL AND t.basis(:'A9', :'A6') IS NULL, 'správca nie je záloha, keď vedúci má aktívne zariadenie');
SELECT t.ok(t.basis(:'A1', :'A7') = 'admin_fallback' AND t.basis(:'A1', :'N1') = 'admin_fallback' AND t.basis(:'A1', :'A2') = 'admin_fallback' AND t.basis(:'A9', :'A1') = 'admin_fallback',
            'zamestnanec bez vedúceho: schváli správca ako záloha (nie sám sebe)');
SELECT t.ok(t.basis(:'A7', :'N1') IS NULL AND t.basis(:'A8', :'N1') IS NULL AND t.basis(:'A2', :'A10') IS NULL AND t.basis(:'A8', :'A6') IS NULL, 'cudzí vedúci a zástupca neschvaľujú');
SELECT t.ok(t.basis(:'B1', :'A10') IS NULL AND t.basis(:'A1', :'B2') IS NULL AND t.basis(:'B1', :'B2') = 'admin', 'iná organizácia ostáva v starom režime a bez práva na cudzích');
-- čo znamená „má ako schvaľovať“: aktívne alebo záložné zariadenie alebo aktívna karta neaktívneho účtu sa nepočíta
SELECT t.mkdev(:'A8', 'active', repeat('d', 64));
SELECT t.ok(t.basis(:'A1', :'A10') IS NULL AND t.basis(:'A1', :'A3') IS NULL AND t.basis(:'A1', :'A7') = 'admin_fallback', 'zástupca s aktívnym zariadením: správca už nie je záloha (A7 nemá vedúceho, ostáva záloha)');
UPDATE public.profiles SET deactivated_at = now() WHERE id = :'A8';
SELECT t.ok(t.basis(:'A1', :'A10') = 'admin_fallback', 'neaktívny zástupca sa nepočíta');
UPDATE public.profiles SET deactivated_at = NULL WHERE id = :'A8';
UPDATE public.devices SET status = 'revoked', revoked_at = now() WHERE user_id = :'A8';
SELECT t.ok(t.basis(:'A1', :'A10') = 'admin_fallback', 'zrušené zariadenie sa nepočíta');
SELECT t.mkdev(:'A7', 'pending', repeat('e', 64));
SELECT t.ok(t.basis(:'A1', :'A10') = 'admin_fallback', 'zariadenie čakajúce na schválenie sa nepočíta');
UPDATE public.devices SET status = 'backup' WHERE user_id = :'A7' AND status = 'pending';
SELECT t.ok(t.basis(:'A1', :'A10') IS NULL AND t.basis(:'A1', :'A3') IS NULL, 'záložné zariadenie vedúceho sa počíta');
UPDATE public.profiles SET deactivated_at = now() WHERE id = :'A7';
SELECT t.ok(t.basis(:'A1', :'A10') = 'admin_fallback', 'neaktívny vedúci sa nepočíta, ani keď má zariadenie');
UPDATE public.profiles SET deactivated_at = NULL WHERE id = :'A7';
UPDATE public.devices SET status = 'revoked', revoked_at = now() WHERE user_id = :'A7';
SELECT t.mkcard(:'A7', 'karta-A7');
SELECT t.ok(t.basis(:'A1', :'A10') IS NULL, 'aktívna karta vedúceho sa počíta');
UPDATE public.employee_cards SET status = 'revoked', revoked_at = now() WHERE user_id = :'A7';
SELECT t.ok(t.basis(:'A1', :'A10') = 'admin_fallback' AND t.basis(:'A1', :'A3') = 'admin_fallback', 'zrušená karta sa nepočíta; správca je opäť záloha');

-- rozhodnutia pri zapnutom prepínači
SELECT t.mkcorr(:'A10') AS s1 \gset
SELECT t.mkcorr(:'A6') AS s2 \gset
SELECT t.mkcorr(:'A7') AS s3 \gset
SELECT t.mkcorr(:'A1') AS s4 \gset
SELECT t.mkcorr(:'A10') AS s5 \gset
SELECT t.mkcorr(:'A3') AS s6 \gset
SELECT t.must_fail(format('SELECT t.dec(%L, %L, true)', :'A10', :'s5'), '%Nemáte oprávnenie%');
SELECT t.must_fail(format('SELECT t.dec(%L, %L, true)', :'A7', :'s3'), '%Nemáte oprávnenie%');
SELECT t.must_fail(format('SELECT t.dec(%L, %L, true)', :'A8', :'s3'), '%Nemáte oprávnenie%');
SELECT t.must_fail(format('SELECT t.dec(%L, %L, true)', :'A1', :'s4'), '%Nemáte oprávnenie%');
SELECT t.must_fail(format('SELECT t.dec(%L, %L, true)', :'A1', :'s2'), '%Nemáte oprávnenie%');
SELECT t.dec(:'A1', :'s1', true);
SELECT t.dec(:'A1', :'s3', true);
SELECT t.dec(:'A9', :'s4', true);
SELECT t.dec(:'A2', :'s2', true);
SELECT t.dec(:'A8', :'s5', true);
SELECT t.dec(:'A7', :'s6', false);
SELECT t.ok((SELECT count(*) = 6 FROM public.corrections WHERE id IN (:'s1', :'s2', :'s3', :'s4', :'s5', :'s6') AND status <> 'pending')
        AND t.last_as('correction_approved', :'A10') = 'deputy' AND t.last_as('correction_approved', :'A6') = 'manager'
        AND t.last_as('correction_approved', :'A7') = 'admin_fallback' AND t.last_as('correction_approved', :'A1') = 'admin_fallback'
        AND t.last_as('correction_rejected', :'A3') = 'manager'
        AND (SELECT count(*) = 3 FROM public.audit_log WHERE action = 'correction_approved' AND details ->> 'as' = 'admin_fallback' AND target IN (:'A10', :'A7', :'A1')),
            'opravy pri zapnutom prepínači: správca len ako záloha (značka v audite), vlastné žiadosti nikto, vedúci a zástupca ako vždy');
SELECT t.mkvoid(:'A10') AS sv1 \gset
SELECT t.mkvoid(:'A6') AS sv2 \gset
SELECT t.mkvoid(:'A1') AS sv3 \gset
SELECT t.must_fail(format('SELECT t.decv(%L, %L, true)', :'A1', :'sv2'), '%Nemáte oprávnenie%');
SELECT t.must_fail(format('SELECT t.decv(%L, %L, true)', :'A1', :'sv3'), '%Nemáte oprávnenie%');
SELECT t.must_fail(format('SELECT t.decv(%L, %L, true)', :'A8', :'sv2'), '%Nemáte oprávnenie%');
SELECT t.decv(:'A1', :'sv1', true);
SELECT t.decv(:'A2', :'sv2', false);
SELECT t.decv(:'A9', :'sv3', false);
SELECT t.ok(t.last_as('void_approved', :'A10') = 'admin_fallback' AND t.last_as('void_rejected', :'A6') = 'manager' AND t.last_as('void_rejected', :'A1') = 'admin_fallback', 'zneplatnenia pri zapnutom prepínači rovnako');
SELECT t.mkpunch(:'A3') AS sp1 \gset
SELECT t.mkpunch(:'A6') AS sp2 \gset
SELECT t.mkpunch(:'A7') AS sp3 \gset
SELECT t.must_fail(format('SELECT t.conf(%L, %s)', :'A1', :'sp2'), '%Nemáte oprávnenie%');
SELECT t.must_fail(format('SELECT t.conf(%L, %s)', :'A7', :'sp3'), '%Nemáte oprávnenie%');
SELECT t.conf(:'A1', :'sp1');
SELECT t.conf(:'A2', :'sp2');
SELECT t.conf(:'A9', :'sp3');
SELECT t.ok(t.last_as('punch.device_confirmed', :'sp1') = 'admin_fallback' AND t.last_as('punch.device_confirmed', :'sp2') = 'manager' AND t.last_as('punch.device_confirmed', :'sp3') = 'admin_fallback',
            'potvrdenie neoverených razení pri zapnutom prepínači rovnako');
-- uzávierka mesiaca
SELECT t.close_(:'A1', :'A10');
SELECT t.close_(:'A8', :'A3');
SELECT t.close_(:'A2', :'A6');
SELECT t.must_fail(format('SELECT t.close_(%L, %L)', :'A1', :'A1'), '%row-level security%');
SELECT t.must_fail(format('SELECT t.close_(%L, %L)', :'A1', :'A6'), '%row-level security%');
SELECT t.must_fail(format('SELECT t.close_(%L, %L)', :'A7', :'A7'), '%row-level security%');
SELECT t.ok((SELECT count(*) = 3 FROM public.month_closures WHERE year = 2020 AND month = 1), 'uzávierka pri zapnutom prepínači: zástupca, vedúci a správca ako záloha; vlastnú ani cudzí tím nie');
SELECT t.cnt(:'A1', 'WITH d AS (DELETE FROM public.month_closures WHERE year = 2020 AND month = 1 RETURNING 1) SELECT count(*) FROM d') AS del2 \gset
SELECT t.ok(:'del2' = '3', 'uzávierky vrátené');
-- schvaľovanie zariadení sa prepínačom nemení
SELECT t.cnt(:'A1', format('SELECT public.device_manager_ok(%L)::int', :'A6')) AS dm3 \gset
SELECT t.ok(:'dm3' = '1', 'device_manager_ok sa prepínačom nemení (správca ho má ako doteraz)');

-- výpis záložných rozhodnutí správcu
SELECT t.exc(:'A1', NULL) AS ex1 \gset
SELECT t.ok(jsonb_array_length(:'ex1'::jsonb) = (SELECT count(*) FROM public.audit_log a WHERE a.details ->> 'as' = 'admin_fallback'
                 AND a.action IN ('correction_approved', 'correction_rejected', 'void_approved', 'void_rejected', 'punch.device_confirmed'))
        AND jsonb_array_length(:'ex1'::jsonb) = 7
        AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(:'ex1'::jsonb) e WHERE e ->> 'basis' <> 'admin_fallback')
        AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(:'ex1'::jsonb) e WHERE (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(e) k) <> ARRAY['actor_id', 'at_time', 'basis', 'employee_id', 'kind'])
        AND (SELECT (:'ex1'::jsonb -> 0 ->> 'at_time')::timestamptz >= (:'ex1'::jsonb -> 6 ->> 'at_time')::timestamptz),
            'výpis: sedem záložných rozhodnutí (3 opravy, 2 zneplatnenia, 2 potvrdenia), len identifikátory, najnovšie prvé');
SELECT t.exc(:'A1', now() + interval '1 day') AS ex2 \gset
SELECT t.exc(:'B1', NULL) AS ex3 \gset
SELECT t.ok(:'ex2'::jsonb = '[]'::jsonb AND :'ex3'::jsonb = '[]'::jsonb, 'výpis: filter podľa času a cudzia organizácia nevrátia nič');
SELECT t.ok(NOT (:'ex1' ~* '("90000[0-9]{2}"|sap|@test)'), 'výpis neobsahuje osobné čísla ani e-maily');

-- vypnutie prepínača vráti staré správanie
SELECT t.ss(:'A1', false) ->> 'changed' AS off1 \gset
SELECT t.basis(:'A1', :'A6') AS ob1 \gset
SELECT t.basis(:'A1', :'A1') AS ob2 \gset
SELECT t.ok(:'off1' = 'true' AND NOT (SELECT strict_approval FROM public.organizations WHERE id = :'org_a') AND :'ob1' = 'admin' AND :'ob2' = 'admin'
        AND (SELECT count(*) = 1 FROM public.audit_log WHERE action = 'approval.strict_off' AND target = :'org_a'), 'po vypnutí prepínača správca schvaľuje komukoľvek ako predtým');

-- ===== 6. prenos organizácie
SELECT t.ok((SELECT null_cols @> ARRAY['manager_id', 'deputy_id'] AND cardinality(null_cols) = 2 FROM org_transfer.spec() WHERE rel = 'public.profiles'), 'prenos: deputy_id sa dopĺňa po vložení všetkých profilov (spolu s manager_id)');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM (SELECT * FROM org_transfer.spec() EXCEPT SELECT * FROM t.spec32) d WHERE d.rel <> 'public.profiles')
        AND NOT EXISTS (SELECT 1 FROM (SELECT * FROM t.spec32 EXCEPT SELECT * FROM org_transfer.spec()) d WHERE d.rel <> 'public.profiles')
        AND (SELECT count(*) FROM org_transfer.spec()) = (SELECT count(*) FROM t.spec32), 'prenos: ostatné riadky spec() sú nezmenené');
SELECT t.ok(EXISTS (SELECT 1 FROM org_transfer.import_refs() WHERE rel = 'public.profiles' AND col = 'deputy_id' AND kind = 'user')
        AND (SELECT count(*) FROM org_transfer.import_refs()) = (SELECT count(*) FROM t.refs32) + 1
        AND NOT EXISTS (SELECT * FROM t.refs32 EXCEPT SELECT * FROM org_transfer.import_refs()), 'prenos: import_refs() má pôvodné riadky a jeden nový (deputy_id je odkaz na zamestnanca)');
SELECT t.ok(cardinality(org_transfer.uncovered_tables()) = 0 AND cardinality(org_transfer.import_unclassified()) = 0, 'prenos organizácie pozná všetko (žiadna nezaradená tabuľka ani stĺpec)');
SELECT t.ok((org_transfer.drift_cols() -> 'public.profiles') = ((SELECT v FROM t.stav32 WHERE k = 'drift')::jsonb -> 'public.profiles' || '"deputy_id"'::jsonb)
        AND ((org_transfer.drift_cols() - 'public.profiles' - 'public.organizations') = ((SELECT v FROM t.stav32 WHERE k = 'drift')::jsonb - 'public.profiles' - 'public.organizations')),
            'prenos: sledované stĺpce profilov pribudol deputy_id a nič iné (okrem prípadného organizations)');
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT (public.org_export_begin(false)) ->> 'transfer_id' AS tid \gset
RESET ROLE;
SELECT t.must_fail(format('SELECT t.sd(%L, %L, NULL)', :'A1', :'A7'), '%Prebieha prenos organizácie%');
SELECT t.must_fail(format('SELECT t.sd(%L, %L, %L)', :'A1', :'A2', :'A3'), '%Prebieha prenos organizácie%');
SELECT t.must_fail(format('SELECT t.ss(%L, true)', :'A1'), '%Prebieha prenos organizácie%');
SELECT t.ok((SELECT deputy_id = :'A8' FROM public.profiles WHERE id = :'A7') AND NOT (SELECT strict_approval FROM public.organizations WHERE id = :'org_a'), 'počas prenosu sa zástupca ani prepínač nemenia');
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.org_export_page(:'tid'::uuid, 'public.profiles', 0, 100) AS pg1 \gset
RESET ROLE;
SELECT t.ok(position('deputy_id' IN :'pg1') > 0 AND position(:'A8' IN :'pg1') > 0, 'export profilov nesie deputy_id');
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.org_transfer_cancel();
RESET ROLE;
SELECT t.sd(:'A1', :'A7', :'A8') ->> 'changed' AS again \gset
SELECT t.ok(:'again' = 'false', 'po zrušení prenosu sa zástupca dá zase meniť (tu nič nemení, už je nastavený)');

-- ===== 7. nič iné sa nezmenilo
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav32 s WHERE s.k LIKE 'fdef:%' AND s.fname NOT IN ('can_see', 'decide_correction', 'decide_punch_void', 'confirm_unverified_punch', 'spec', 'import_refs')
              AND s.v IS DISTINCT FROM (SELECT pg_get_functiondef(p.oid) FROM pg_proc p WHERE p.oid::regprocedure::text = substr(s.k, 6))),
            'všetky ostatné existujúce funkcie (public aj org_transfer) sú presne pôvodné');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav32 s WHERE s.k LIKE 'facl:%' AND s.v IS DISTINCT FROM (SELECT coalesce(p.proacl::text, 'NULL') FROM pg_proc p WHERE p.oid::regprocedure::text = substr(s.k, 6))),
            'práva všetkých existujúcich funkcií (aj upravených) sú pôvodné');
-- upravené funkcie sa líšia od pôvodných presne vymenovanými textami (opačná náhrada vráti pôvodnú definíciu)
SELECT t.ok(replace(pg_get_functiondef('public.can_see(uuid)'::regprocedure), '(public.is_manager_of(_emp) OR public.is_deputy_of(_emp))', 'public.is_manager_of(_emp)')
              = (SELECT v FROM t.stav32 WHERE k = 'fdef:' || 'public.can_see(uuid)'::regprocedure::text), 'can_see: jediná zmena je zástupca');
SELECT t.ok(replace(replace(pg_get_functiondef('public.decide_correction(uuid,boolean)'::regprocedure), 'IF NOT public.can_approve_for(c.user_id) THEN',
                'IF NOT(public.same_organization(c.user_id) AND (public.is_manager_of(c.user_id) OR public.has_role(auth.uid(),''admin''))) THEN'),
                'c.user_id::text,to_jsonb(c) || jsonb_build_object(''as'',public.approval_basis(c.user_id)))', 'c.user_id::text,to_jsonb(c))')
              = (SELECT v FROM t.stav32 WHERE k = 'fdef:' || 'public.decide_correction(uuid,boolean)'::regprocedure::text), 'decide_correction: jediné zmeny sú kontrola oprávnenia a značka v audite');
SELECT t.ok(replace(replace(pg_get_functiondef('public.decide_punch_void(uuid,boolean)'::regprocedure), 'IF NOT public.can_approve_for(v.user_id) THEN',
                'IF NOT (public.same_organization(v.user_id) AND (public.is_manager_of(v.user_id) OR public.has_role(auth.uid(), ''admin''))) THEN'),
                'jsonb_build_object(''request_id'', v.id, ''punch_id'', v.punch_id, ''as'', public.approval_basis(v.user_id)))', 'jsonb_build_object(''request_id'', v.id, ''punch_id'', v.punch_id))')
              = (SELECT v FROM t.stav32 WHERE k = 'fdef:' || 'public.decide_punch_void(uuid,boolean)'::regprocedure::text), 'decide_punch_void: jediné zmeny sú kontrola oprávnenia a značka v audite');
SELECT t.ok(replace(replace(pg_get_functiondef('public.confirm_unverified_punch(bigint)'::regprocedure), 'IF NOT public.can_approve_for(p.user_id) THEN', 'IF NOT public.device_manager_ok(p.user_id) THEN'),
                'jsonb_build_object(''user_id'', p.user_id, ''as'', public.approval_basis(p.user_id)));', 'jsonb_build_object(''user_id'', p.user_id));')
              = (SELECT v FROM t.stav32 WHERE k = 'fdef:' || 'public.confirm_unverified_punch(bigint)'::regprocedure::text), 'confirm_unverified_punch: jediné zmeny sú kontrola oprávnenia a značka v audite');
SELECT t.ok(replace(pg_get_functiondef('org_transfer.spec()'::regprocedure), '''{manager_id,deputy_id}''', '''{manager_id}''') = (SELECT v FROM t.stav32 WHERE k = 'fdef:' || 'org_transfer.spec()'::regprocedure::text)
        AND replace(pg_get_functiondef('org_transfer.import_refs()'::regprocedure), '(''public.profiles'', ''manager_id'', ''user''), (''public.profiles'', ''deputy_id'', ''user''),', '(''public.profiles'', ''manager_id'', ''user''),')
              = (SELECT v FROM t.stav32 WHERE k = 'fdef:' || 'org_transfer.import_refs()'::regprocedure::text), 'spec() a import_refs(): jediné zmeny sú deputy_id');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav32 s WHERE s.k LIKE 'pol:%'
              AND s.v IS DISTINCT FROM (SELECT md5(string_agg(policyname || cmd || coalesce(qual, '') || coalesce(with_check, ''), '|' ORDER BY policyname)) FROM pg_policies
                                         WHERE schemaname = 'public' AND tablename = substr(s.k, 5) AND NOT (tablename = 'month_closures' AND policyname = 'closures insert'))),
            'všetky politiky RLS okrem „closures insert“ sú nezmenené');
SELECT t.ok((SELECT with_check FROM pg_policies WHERE tablename = 'month_closures' AND policyname = 'closures insert') LIKE '%can_approve_for(user_id)%'
        AND (SELECT with_check FROM pg_policies WHERE tablename = 'month_closures' AND policyname = 'closures insert') LIKE '%closed_by = auth.uid()%'
        AND (SELECT with_check FROM pg_policies WHERE tablename = 'month_closures' AND policyname = 'closures insert') NOT LIKE '%is_manager_of%', 'politika „closures insert“: uzávierku robí ten, kto smie schvaľovať');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM t.stav32 s WHERE s.k LIKE 'cols:%' AND s.k NOT IN ('cols:profiles', 'cols:organizations')
              AND s.v IS DISTINCT FROM (SELECT string_agg(column_name || ':' || data_type, ',' ORDER BY ordinal_position) FROM information_schema.columns WHERE table_schema = 'public' AND table_name = substr(s.k, 6)))
        AND (SELECT v FROM t.stav32 WHERE k = 'cols:profiles') || ',deputy_id:uuid' = (SELECT string_agg(column_name || ':' || data_type, ',' ORDER BY ordinal_position) FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'profiles')
        AND (SELECT v FROM t.stav32 WHERE k = 'cols:organizations') || ',strict_approval:boolean' = (SELECT string_agg(column_name || ':' || data_type, ',' ORDER BY ordinal_position) FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'organizations'),
            'stĺpce: pribudli len deputy_id (profiles) a strict_approval (organizations)');
SELECT t.ok((SELECT v FROM t.stav32 WHERE k = 'tables') = (SELECT string_agg(table_name, ',' ORDER BY table_name) FROM information_schema.tables WHERE table_schema = 'public')
        AND (SELECT v FROM t.stav32 WHERE k = 'triggers') = (SELECT md5(string_agg(pg_get_triggerdef(g.oid), '|' ORDER BY g.tgname, g.tgrelid::regclass::text)) FROM pg_trigger g JOIN pg_class c ON c.oid = g.tgrelid
                                                              WHERE NOT g.tgisinternal AND c.relnamespace IN ('public'::regnamespace, 'org_transfer'::regnamespace)),
            'žiadna tabuľka ani spúšťač nepribudli ani nezmizli');
SELECT t.ok((SELECT count(*) = 1 FROM (SELECT grantee, privilege_type, column_name FROM information_schema.column_privileges WHERE table_schema = 'public' AND table_name IN ('profiles', 'organizations')
                                       EXCEPT SELECT * FROM t.colgr32) x WHERE x.grantee = 'authenticated' AND x.privilege_type = 'SELECT' AND x.column_name = 'deputy_id')
        AND NOT EXISTS (SELECT * FROM t.colgr32 EXCEPT SELECT grantee, privilege_type, column_name FROM information_schema.column_privileges WHERE table_schema = 'public' AND table_name IN ('profiles', 'organizations')),
            'práva na stĺpce: pribudlo len čítanie deputy_id pre prihlásených');
SELECT t.ok((SELECT v FROM t.stav32 WHERE k = 'profiles_data') = (SELECT md5(string_agg((to_jsonb(p) - 'deputy_id')::text, '|' ORDER BY p.id)) FROM public.profiles p), 'profily (okrem deputy_id) sú nezmenené');
SELECT t.ok(org_transfer.chain_problems_live(ARRAY[:'A2', :'A3', :'A6', :'A7', :'A8', :'A10', :'B2']::uuid[]) = 0, 'hash reťaze razení sú v poriadku (schvaľovanie ich nepoškodilo)');
