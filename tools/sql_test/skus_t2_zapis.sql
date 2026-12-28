-- Po zápise (zapis=1) na čistej testovacej organizácii.
SELECT id AS org FROM public.organizations WHERE name = 'SKUS TEST' \gset
SELECT t.p('9000014') AS a2, t.p('9000001') AS adm, t.p('9000012') AS zas1, t.p('9000013') AS a1, t.p('9000022') AS b1, t.p('9000023') AS b2, t.p('9000011') AS ved1, t.p('9000021') AS ved2 \gset
SELECT t.ok((SELECT count(*) FROM public.profiles WHERE organization_id = :'org' AND sap_id ~ '^90000(1[1-5]|2[1-3]|31)$') = 9, 'zápis: vzniklo 9 účtov zo zoznamu (bez druhého správcu)');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.profiles WHERE organization_id = :'org' AND sap_id = '9000041'), 'zápis: druhý správca nevznikol, kým sa nepýta');
-- tvar účtov ako pri „len kiosk“: čaká na PIN, žiadny PIN ani heslo, ktoré by niekto poznal
SELECT t.ok((SELECT count(*) FROM auth.users u JOIN public.profiles p ON p.id = u.id WHERE p.organization_id = :'org'
              AND u.raw_app_meta_data ->> 'skusobna_struktura' = '1' AND (u.raw_app_meta_data ->> 'onboarding_pending')::boolean
              AND NOT u.raw_app_meta_data ? 'pin_hash' AND NOT u.raw_app_meta_data ? 'pin_salt'
              AND u.email = p.sap_id || '.' || :'org' || '@accounts.invalid' AND u.aud = 'authenticated' AND u.role = 'authenticated'
              AND u.email_confirmed_at IS NOT NULL AND u.encrypted_password LIKE '$2%' AND length(u.encrypted_password) = 60
              AND u.confirmation_token = '' AND u.recovery_token = '' AND u.email_change = '' AND u.phone_change_token = '' AND u.reauthentication_token = ''
              AND u.instance_id = '00000000-0000-0000-0000-000000000000') = 9, 'zápis: účty majú tvar kioskových účtov (čaká na PIN, token stĺpce prázdne, heslo náhodné)');
SELECT t.ok((SELECT count(DISTINCT u.encrypted_password) FROM auth.users u JOIN public.profiles p ON p.id = u.id WHERE p.organization_id = :'org' AND u.raw_app_meta_data ->> 'skusobna_struktura' = '1') = 9,
            'zápis: každý účet má iné náhodné heslo');
SELECT t.ok((SELECT count(*) FROM auth.identities i JOIN public.profiles p ON p.id = i.user_id WHERE p.organization_id = :'org' AND i.provider = 'email' AND i.provider_id = p.id::text
              AND i.identity_data ->> 'sub' = p.id::text AND (i.identity_data ->> 'email_verified')::boolean AND i.email LIKE '%@accounts.invalid') = 9, 'zápis: každý účet má identitu „email“');
-- roly
SELECT t.ok(t.roles('9000011') = 'employee,manager' AND t.roles('9000021') = 'employee,manager', 'zápis: vedúci majú rolu manažér');
SELECT t.ok(t.roles('9000012') = 'employee' AND t.roles('9000013') = 'employee' AND t.roles('9000022') = 'employee' AND t.roles('9000031') = 'employee', 'zápis: ostatní sú len zamestnanci');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.user_roles r JOIN public.profiles p ON p.id = r.user_id WHERE p.organization_id = :'org' AND p.sap_id ~ '^90000(1[1-5]|2[1-3]|31)$' AND r.role = 'admin'), 'zápis: nikto zo zoznamu nie je správca');
SELECT t.ok(t.roles('9000001') = 'admin,employee,manager', 'zápis: pôvodný správca ostal správcom');
-- štruktúra
SELECT t.ok(t.mgr('9000013') = '9000011' AND t.mgr('9000014') = '9000011' AND t.mgr('9000015') = '9000011', 'zápis: A1 až A3 majú vedúceho VED1');
SELECT t.ok(t.mgr('9000022') = '9000021' AND t.mgr('9000023') = '9000021', 'zápis: B1 a B2 majú vedúceho VED2');
SELECT t.ok(t.mgr('9000011') IS NULL AND t.mgr('9000012') IS NULL AND t.mgr('9000021') IS NULL AND t.mgr('9000031') IS NULL, 'zápis: VED1, ZAS1, VED2 a S1 nemajú vedúceho');
SELECT t.ok((SELECT department FROM public.profiles WHERE id = :'ved1') = 'Budova A' AND (SELECT department FROM public.profiles WHERE id = :'ved2') = 'Budova B'
            AND (SELECT department FROM public.profiles WHERE id = t.p('9000031')) IS NULL, 'zápis: oddelenia sú nastavené');
SELECT t.ok(t.dep('9000011') = '9000012' AND t.dep('9000021') = '9000022' AND t.dep('9000013') IS NULL, 'zápis: zástupcovia sú nastavení len pri vedúcich');
-- štruktúra naozaj funguje pre schvaľovanie: zástupca VED1 zastupuje A1, nie B2; zástupca VED2 (člen jeho tímu) zastupuje B2, nie seba
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'zas1', false);
SELECT t.ok(public.can_approve_for(:'a1') AND NOT public.can_approve_for(:'b2'), 'zápis: ZAS1 zastupuje tím VED1, nie tím VED2');
SELECT set_config('request.jwt.claim.sub', :'a2', false);
SELECT t.ok(NOT public.can_approve_for(:'a1') AND NOT public.can_approve_for(:'b2'), 'zápis: obyčajný zamestnanec nikoho neschvaľuje');
SELECT set_config('request.jwt.claim.sub', :'ved1', false);
SELECT t.ok(public.can_approve_for(:'a1') AND NOT public.can_approve_for(:'b2'), 'zápis: VED1 schvaľuje svoj tím, nie cudzí');
SELECT set_config('request.jwt.claim.sub', :'b1', false);
SELECT t.ok(public.can_approve_for(:'b2') AND NOT public.can_approve_for(:'b1') AND NOT public.can_approve_for(:'a1'), 'zápis: B1 zastupuje VED2 pre B2, nie sám seba');
RESET ROLE;
-- audit: ako pri Vydať PIN v Správe, vykonal ho pôvodný správca, bez PIN-ov a kódov
SELECT t.ok((SELECT count(*) FROM public.audit_log WHERE action = 'employee_provisioned' AND actor = :'adm' AND details ->> 'zdroj' = 'skusobna_struktura') = 9, 'zápis: 9 záznamov auditu o založení účtu od pôvodného správcu');
SELECT t.ok((SELECT count(*) FROM public.audit_log WHERE action = 'approval.deputy_set' AND actor = :'adm') = 2, 'zápis: 2 záznamy auditu o nastavení zástupcu (cez set_deputy)');
SELECT t.ok(NOT EXISTS (SELECT 1 FROM public.audit_log WHERE coalesce(details::text, '') || coalesce(target, '') LIKE '%zztajnykodskus%' OR coalesce(details::text, '') LIKE '%$2%'), 'zápis: v audite nie je kód ani heslo');
-- zvyšok databázy je nezmenený a pôvodné účty sa nepoužili
SELECT t.ok(t.snap() = (SELECT v FROM t.skus_stav WHERE k = 'snap'), 'zápis: účty mimo zoznamu a iné organizácie sú nezmenené');
INSERT INTO t.skus_stav SELECT 'plan_users', md5(string_agg(to_jsonb(u)::text, '|' ORDER BY u.id)) FROM auth.users u JOIN public.profiles p ON p.id = u.id WHERE p.organization_id = :'org' AND u.raw_app_meta_data ->> 'skusobna_struktura' = '1';
INSERT INTO t.skus_stav SELECT 'audit_pocet', count(*)::text FROM public.audit_log;
-- ručná zmena na dorovnanie v ďalšom kroku: A1 bez vedúceho a v inom oddelení, VED1 bez roly, VED2 bez zástupcu
UPDATE public.profiles SET manager_id = NULL, department = 'Iné' WHERE id = :'a1';
DELETE FROM public.user_roles WHERE user_id = :'ved1' AND role = 'manager';
UPDATE public.profiles SET deputy_id = NULL WHERE id = :'ved2';
