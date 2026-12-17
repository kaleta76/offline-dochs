-- Začne export prenosu organizácie A (ako správca A1), aby sa overilo, že migrácia 0030 počas prenosu odmietne. Spúšťa sa cez tools/sql_test/0030.sh.
\set A1 'a1000000-0000-4000-8000-000000000001'
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', :'A1', false);
SELECT public.org_export_begin(false);
RESET ROLE;
