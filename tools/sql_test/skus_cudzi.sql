-- Účet s číslom zo zoznamu skriptu, ktorý skript nevytvoril (napr. založený ručne v Správe). Heslo má pôvodné: skript ho nesmie zmeniť.
SELECT t.mk_user('d3000000-0000-4000-8000-000000000013', 'cudzi@test', jsonb_build_object('invite_code',
  (SELECT code FROM public.organization_invites WHERE organization_id = (SELECT organization_id FROM public.profiles WHERE id = 'd1000000-0000-4000-8000-000000000001')), 'sap_id', '9000013'));
UPDATE auth.users SET encrypted_password = 'povodne-heslo-hash', raw_app_meta_data = raw_app_meta_data || '{"onboarding_pending": false}' WHERE id = 'd3000000-0000-4000-8000-000000000013';
INSERT INTO t.skus_stav SELECT 'cudzi', md5(to_jsonb(u)::text) FROM auth.users u WHERE u.id = 'd3000000-0000-4000-8000-000000000013';
