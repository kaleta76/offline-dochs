-- Razenie s kódom ERRAND (kód je už v údajoch): návratový skript 0033 sa musí odmietnuť. Spúšťa sa cez tools/sql_test/0033.sh po 0033.
INSERT INTO public.punches (client_uuid, user_id, code, direction, client_time, source) VALUES
  ('c0000000-0000-4000-8000-000000000009', 'a2000000-0000-4000-8000-000000000002', 'ERRAND', 'OUT', now() - interval '1 hour', 'terminal');
