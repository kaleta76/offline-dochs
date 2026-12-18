-- Začne export prenosu organizácie S (ako správca S), aby sa overilo, že skript počas prenosu odmietne.
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', 'd1000000-0000-4000-8000-000000000001', false);
SELECT public.org_export_begin(false);
RESET ROLE;
