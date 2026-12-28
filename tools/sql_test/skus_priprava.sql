-- Príprava na skúšku skriptu skusobna-struktura.sql (tools/server): napodobenina prihlasovacej služby je doplnená o stĺpce skutočného GoTrue (kvôli
-- INSERT do auth.users a auth.identities tak, ako ho robí skript) a sú založené organizácie. Spúšťa sa cez tools/sql_test/skusobna_struktura.sh po migráciách
-- (schéma t s pomocnými funkciami t.ok a t.must_fail vzniká v 0024_priprava.sql). Údaje sú vymyslené (osobné čísla 9000001 a ďalej), žiadne reálne.

-- 1. Stĺpce skutočného GoTrue. Textové tokeny majú v skutočnosti NULL v databáze, ktorú GoTrue pri čítaní nezvláda: preto tu NOT NULL bez predvolenej hodnoty
--    (INSERT bez nich musí zlyhať, čo overuje, že skript vypĺňa všetky).
ALTER TABLE auth.users
  ADD COLUMN IF NOT EXISTS instance_id uuid, ADD COLUMN IF NOT EXISTS aud varchar(255), ADD COLUMN IF NOT EXISTS role varchar(255),
  ADD COLUMN IF NOT EXISTS encrypted_password varchar(255), ADD COLUMN IF NOT EXISTS email_confirmed_at timestamptz, ADD COLUMN IF NOT EXISTS updated_at timestamptz,
  ADD COLUMN IF NOT EXISTS is_sso_user boolean NOT NULL DEFAULT false, ADD COLUMN IF NOT EXISTS is_anonymous boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS confirmation_token varchar(255), ADD COLUMN IF NOT EXISTS recovery_token varchar(255),
  ADD COLUMN IF NOT EXISTS email_change_token_new varchar(255), ADD COLUMN IF NOT EXISTS email_change varchar(255),
  ADD COLUMN IF NOT EXISTS email_change_token_current varchar(255), ADD COLUMN IF NOT EXISTS phone_change varchar(255),
  ADD COLUMN IF NOT EXISTS phone_change_token varchar(255), ADD COLUMN IF NOT EXISTS reauthentication_token varchar(255),
  ADD COLUMN IF NOT EXISTS banned_until timestamptz;
-- generovaný stĺpec ako v skutočnej databáze (skript ho nesmie zapisovať)
ALTER TABLE auth.users ADD COLUMN confirmed_at timestamptz GENERATED ALWAYS AS (email_confirmed_at) STORED;
-- v skutočnom GoTrue je e-mail jedinečný
CREATE UNIQUE INDEX users_email_uq ON auth.users (lower(email)) WHERE email IS NOT NULL;
ALTER TABLE auth.identities
  ADD COLUMN IF NOT EXISTS provider_id text NOT NULL, ADD COLUMN IF NOT EXISTS identity_data jsonb NOT NULL, ADD COLUMN IF NOT EXISTS provider text NOT NULL,
  ADD COLUMN IF NOT EXISTS last_sign_in_at timestamptz, ADD COLUMN IF NOT EXISTS created_at timestamptz, ADD COLUMN IF NOT EXISTS updated_at timestamptz;
ALTER TABLE auth.identities ADD COLUMN email text GENERATED ALWAYS AS (lower(identity_data ->> 'email')) STORED;
CREATE UNIQUE INDEX identities_uq ON auth.identities (provider_id, provider);

-- 2. Organizácie. S = testovacia (správca a jeden iný zamestnanec mimo zoznamu), O = ostrá (nie je testovacia), D = testovacia s dvoma správcami.
INSERT INTO auth.users (id, email, raw_user_meta_data) VALUES
  ('d1000000-0000-4000-8000-000000000001', 's1@test', '{"organization_name":"SKUS TEST","sap_id":"9000001"}'),
  ('e1000000-0000-4000-8000-000000000001', 'o1@test', '{"organization_name":"SKUS OSTRA","sap_id":"9000001"}'),
  ('f1000000-0000-4000-8000-000000000001', 'd1@test', '{"organization_name":"SKUS DVA","sap_id":"9000001"}');
SELECT code AS inv_s FROM public.organization_invites WHERE organization_id = (SELECT organization_id FROM public.profiles WHERE id = 'd1000000-0000-4000-8000-000000000001') \gset
INSERT INTO auth.users (id, email, raw_user_meta_data) VALUES
  ('d2000000-0000-4000-8000-000000000002', 's5@test', jsonb_build_object('invite_code', :'inv_s', 'sap_id', '9000005'));
UPDATE public.organizations SET is_test = true WHERE name IN ('SKUS TEST', 'SKUS DVA');
-- druhý správca v organizácii D
INSERT INTO auth.users (id, email, raw_user_meta_data)
  SELECT 'f2000000-0000-4000-8000-000000000002', 'd2@test', jsonb_build_object('invite_code', code, 'sap_id', '9000002') FROM public.organization_invites
   WHERE organization_id = (SELECT organization_id FROM public.profiles WHERE id = 'f1000000-0000-4000-8000-000000000001');
INSERT INTO public.user_roles (user_id, role) VALUES ('f2000000-0000-4000-8000-000000000002', 'admin');
-- pozývací kód organizácie S je známy, aby sa dalo overiť, že sa nikde nevypíše
UPDATE public.organization_invites SET code = 'zztajnykodskus0123456789' WHERE organization_id = (SELECT organization_id FROM public.profiles WHERE id = 'd1000000-0000-4000-8000-000000000001');

-- Zakladanie účtov v teste po zavedení povinných tokenov (rovnako ako ich dopĺňa skript)
-- tokeny existujúcich účtov sa doplnia na prázdny text, až potom sa stĺpce nastavia ako povinné
UPDATE auth.users SET confirmation_token = '', recovery_token = '', email_change_token_new = '', email_change = '', email_change_token_current = '',
  phone_change = '', phone_change_token = '', reauthentication_token = '';
ALTER TABLE auth.users
  ALTER COLUMN confirmation_token SET NOT NULL, ALTER COLUMN recovery_token SET NOT NULL, ALTER COLUMN email_change_token_new SET NOT NULL,
  ALTER COLUMN email_change SET NOT NULL, ALTER COLUMN email_change_token_current SET NOT NULL, ALTER COLUMN phone_change SET NOT NULL,
  ALTER COLUMN phone_change_token SET NOT NULL, ALTER COLUMN reauthentication_token SET NOT NULL;
CREATE FUNCTION t.mk_user(_id uuid, _email text, _meta jsonb) RETURNS void LANGUAGE sql AS $$
  INSERT INTO auth.users (id, email, raw_user_meta_data, confirmation_token, recovery_token, email_change_token_new, email_change, email_change_token_current,
                          phone_change, phone_change_token, reauthentication_token)
  VALUES (_id, _email, _meta, '', '', '', '', '', '', '', '') $$;

-- 3. Odtlačok všetkého okrem účtov zo zoznamu skriptu v organizácii S: skript nesmie zmeniť nič iné (ani v iných organizáciách)
CREATE FUNCTION t.snap() RETURNS text LANGUAGE sql AS $$
  SELECT md5(
    coalesce((SELECT string_agg(to_jsonb(p)::text, '|' ORDER BY p.id) FROM public.profiles p
               WHERE NOT (p.organization_id = (SELECT id FROM public.organizations WHERE name = 'SKUS TEST')
                          AND p.sap_id IN ('9000011','9000012','9000013','9000014','9000015','9000021','9000022','9000023','9000031','9000041'))), '') ||
    coalesce((SELECT string_agg(r.user_id::text || r.role, '|' ORDER BY r.user_id, r.role) FROM public.user_roles r
               WHERE r.user_id IN (SELECT id FROM public.profiles WHERE NOT (organization_id = (SELECT id FROM public.organizations WHERE name = 'SKUS TEST')
                          AND sap_id IN ('9000011','9000012','9000013','9000014','9000015','9000021','9000022','9000023','9000031','9000041')))), '') ||
    coalesce((SELECT string_agg(to_jsonb(u)::text, '|' ORDER BY u.id) FROM auth.users u
               WHERE u.id IN (SELECT id FROM public.profiles WHERE NOT (organization_id = (SELECT id FROM public.organizations WHERE name = 'SKUS TEST')
                          AND sap_id IN ('9000011','9000012','9000013','9000014','9000015','9000021','9000022','9000023','9000031','9000041')))), '') ||
    (SELECT string_agg(o::text, '|' ORDER BY o.id) FROM public.organizations o))
$$;
CREATE TABLE t.skus_stav (k text PRIMARY KEY, v text);
INSERT INTO t.skus_stav VALUES ('snap', t.snap());
SELECT t.ok((SELECT count(*) FROM public.profiles WHERE organization_id IN (SELECT id FROM public.organizations WHERE name LIKE 'SKUS %')) = 5, 'príprava: päť účtov (správca a zamestnanec v S, správca v O, dvaja správcovia v D)');

-- 4. Pomocník: ID účtu z testovacej organizácie S podľa osobného čísla
CREATE FUNCTION t.p(_sap text) RETURNS uuid LANGUAGE sql STABLE AS $$
  SELECT p.id FROM public.profiles p WHERE p.organization_id = (SELECT id FROM public.organizations WHERE name = 'SKUS TEST') AND p.sap_id = _sap $$;
-- Odkaz „vedúceho/zástupcu“ v profile (stĺpec deputy_id vzniká až v migrácii 0032)
CREATE FUNCTION t.dep(_sap text) RETURNS text LANGUAGE sql STABLE AS $$
  SELECT (SELECT d.sap_id FROM public.profiles d WHERE d.id::text = to_jsonb(p) ->> 'deputy_id') FROM public.profiles p WHERE p.id = t.p(_sap) $$;
CREATE FUNCTION t.mgr(_sap text) RETURNS text LANGUAGE sql STABLE AS $$
  SELECT (SELECT m.sap_id FROM public.profiles m WHERE m.id = p.manager_id) FROM public.profiles p WHERE p.id = t.p(_sap) $$;
CREATE FUNCTION t.roles(_sap text) RETURNS text LANGUAGE sql STABLE AS $$
  SELECT string_agg(r.role::text, ',' ORDER BY r.role::text) FROM public.user_roles r WHERE r.user_id = t.p(_sap) $$;
