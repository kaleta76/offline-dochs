-- Účty VED1 a A1 založené ručne (ako v Správe → Prístup zamestnancov); ZAS1 chýba. Pre režim vytvor=0.
SELECT t.mk_user('d3000000-0000-4000-8000-000000000011', 'skus.ved1@test', jsonb_build_object('invite_code',
  (SELECT code FROM public.organization_invites WHERE organization_id = (SELECT organization_id FROM public.profiles WHERE id = 'd1000000-0000-4000-8000-000000000001')), 'sap_id', '9000011'));
SELECT t.mk_user('d3000000-0000-4000-8000-000000000013', 'skus.a1@test', jsonb_build_object('invite_code',
  (SELECT code FROM public.organization_invites WHERE organization_id = (SELECT organization_id FROM public.profiles WHERE id = 'd1000000-0000-4000-8000-000000000001')), 'sap_id', '9000013'));
