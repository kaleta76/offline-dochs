-- 0042: PN, ktorú za zamestnanca zapíše alebo predĺži vedúci, sa rovno berie ako vzatá na vedomie. Rozhodnuté 28. 12. 2026.
--
-- Doteraz: vedúci zapísal PN za zamestnanca v Môj tím a tú istú PN potom musel ešte potvrdiť tlačidlom „Beriem na vedomie“.
-- Po novom: absence_create a absence_prolong pri zápise iným človekom než zamestnancom vyplnia ack_by a ack_at. PN, ktorú zapíše alebo predĺži zamestnanec sám
-- (v aplikácii alebo na kiosku), čaká na vedomie ako doteraz.
--
-- Vplyv: mení sa jeden príkaz v každej z dvoch funkcií. Existujúce záznamy, tabuľky, práva, punches, profiles, export, hash reťaz, contract/ ani access/ sa nemenia.
-- Aplikáciu netreba meniť. Kto PN zapísal, ostáva v created_by a v audit_log (absence.requested, absence.prolonged).
-- Riziká: ak má zamestnanec viac schvaľovateľov, ostatní PN zapísanú jedným z nich medzi úlohami neuvidia; v mesiaci zamestnanca ju vidia.
-- Predpoklady: 0039 (0040 a 0041 môžu byť pred aj po). Opakovateľná. Po opätovnom spustení 0039 treba 0042 spustiť znova. PRED SPUSTENÍM: záloha.
-- Návrat: 0042_spat_zachranny.sql. Spúšťa sa cez psql (-1) alebo v SQL editore, nikdy nie na Lovable Cloud bez súhlasu vlastníka.
DO $uprava$
DECLARE z record; def text; pocet int;
BEGIN
  IF to_regprocedure('public.absence_create(uuid,uuid,uuid,text,date,date,int,text)') IS NULL OR to_regprocedure('public.absence_prolong(uuid,uuid,uuid,date)') IS NULL THEN
    RAISE EXCEPTION 'Migrácia 0042 potrebuje migráciu 0039. Nič sa nezmenilo.';
  END IF;
  FOR z IN SELECT * FROM (VALUES
    ('public.absence_create(uuid,uuid,uuid,text,date,date,int,text)', 'needs_approval, status, created_by)', 'needs_approval, status, created_by, ack_by, ack_at)'),
    ('public.absence_create(uuid,uuid,uuid,text,date,date,int,text)', 'ty.needs_approval, st, _actor) RETURNING',
     'ty.needs_approval, st, _actor, CASE WHEN st = ''approved'' AND _actor <> _uid THEN _actor END, CASE WHEN st = ''approved'' AND _actor <> _uid THEN now() END) RETURNING'),
    ('public.absence_prolong(uuid,uuid,uuid,date)', 'ack_by = NULL, ack_at = NULL', 'ack_by = CASE WHEN _actor <> _uid THEN _actor END, ack_at = CASE WHEN _actor <> _uid THEN now() END')
  ) v(f, stare, nove) LOOP
    def := pg_get_functiondef(z.f::regprocedure);
    CONTINUE WHEN position(z.nove IN def) > 0;
    pocet := (length(def) - length(replace(def, z.stare, ''))) / length(z.stare);
    IF pocet <> 1 THEN
      RAISE EXCEPTION 'Migrácia 0042: % má inú podobu, než sa očakávalo (hľadaný text je % ×, nie raz). Nič sa nezmenilo.', z.f, pocet;
    END IF;
    EXECUTE replace(def, z.stare, z.nove);
  END LOOP;
END
$uprava$;

NOTIFY pgrst, 'reload schema';
