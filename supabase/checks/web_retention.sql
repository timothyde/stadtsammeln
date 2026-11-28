-- Prüft die Fristen der Web-App (game.web_retention) in einer Transaktion mit Rollback.
-- Die Konten sind künstlich (example.invalid), Anfragen ohne Fläche.
--
--   lokal:  docker exec -i supabase_db_stadtsammeln psql -U postgres -X -q -f - < supabase/checks/web_retention.sql
--   Cloud:  supabase db query --linked -f supabase/checks/web_retention.sql
--
-- Ergebnis: eine Zeile je Prüfung mit ok = true/false. Nichts bleibt in der Datenbank.

begin;

create temp table _check (n serial, name text, ok boolean, detail text) on commit drop;

do $$
declare
  alt uuid := gen_random_uuid();       -- seit 13 Monaten nicht angemeldet
  erinnert uuid := gen_random_uuid();  -- vor 31 Tagen erinnert, nicht wieder da
  zurueck uuid := gen_random_uuid();   -- erinnert, aber wieder angemeldet
  aktiv uuid := gen_random_uuid();     -- gerade angemeldet
  geht uuid := gen_random_uuid();      -- hat die Löschung beantragt, Frist vorbei
  r_draft_old uuid;
  r_draft_new uuid;
  r_rejected uuid;
  r_created uuid;
  res jsonb;
  n integer;
begin
  insert into auth.users (id, aud, role, email, email_confirmed_at, is_anonymous, created_at, updated_at, last_sign_in_at)
  select u, 'authenticated', 'authenticated', 'pruefung-' || left(u::text, 8) || '@example.invalid', now(), false,
         now() - interval '2 years', now(), s
  from (values (alt, now() - interval '13 months'), (erinnert, now() - interval '14 months'),
               (zurueck, now() - interval '1 day'), (aktiv, now()), (geht, now() - interval '1 day')) as x(u, s);
  insert into game.organizer (user_id, first_name, last_name, street, house_number, postal_code, city, phone,
                              reminded_at, delete_after)
  select u, 'Prüf', 'Konto', 'Teststraße', '1', '99999', 'Prüfstadt', '0000 000000', rem, del
  from (values (alt, null::timestamptz, null::timestamptz),
               (erinnert, now() - interval '31 days', null),
               (zurueck, now() - interval '31 days', null),
               (aktiv, null, null),
               (geht, null, now() - interval '1 day')) as x(u, rem, del);

  insert into game.challenge_request (user_id, status, name, updated_at)
  values (aktiv, 'draft', 'Alter Entwurf', now() - interval '31 days') returning id into r_draft_old;
  insert into game.challenge_request (user_id, status, name, updated_at)
  values (aktiv, 'draft', 'Neuer Entwurf', now() - interval '29 days') returning id into r_draft_new;
  insert into game.challenge_request (user_id, status, name, decided_at, decision_reason)
  values (aktiv, 'rejected', 'Abgelehnt', now() - interval '91 days', 'Prüfung') returning id into r_rejected;
  insert into game.challenge_request (user_id, status, name, description, starts_at, ends_at, challenge_ends_at)
  values (aktiv, 'created', 'Lange vorbei', 'Text der Anfrage', now() - interval '8 months', now() - interval '7 months',
          now() - interval '7 months') returning id into r_created;
  insert into game.admin_log (at, via, action, reason) values (now() - interval '13 months', 'web', 'request_rejected', 'Prüfung');

  res := game.web_retention();
  insert into _check (name, ok, detail) values
    ('Entwürfe nach 30 Tagen weg', not exists (select 1 from game.challenge_request where id = r_draft_old)
       and exists (select 1 from game.challenge_request where id = r_draft_new), null),
    ('Abgelehnte nach 90 Tagen weg', not exists (select 1 from game.challenge_request where id = r_rejected), null),
    ('Angelegte 6 Monate nach Ende ohne Konto', exists (select 1 from game.challenge_request
       where id = r_created and user_id is null and description is null and anonymized_at is not null), null),
    ('Erinnerung nach 12 Monaten', exists (select 1 from game.organizer where user_id = alt and reminded_at is not null)
       and exists (select 1 from game.mail_outbox where to_user = alt and kind = 'organizer_reminder'), null),
    ('Nach Erinnerung und 30 Tagen gelöscht', not exists (select 1 from auth.users where id = erinnert), null),
    ('Wer wieder da ist, bleibt', exists (select 1 from game.organizer where user_id = zurueck and reminded_at is null), null),
    ('Aktive bleiben ohne Erinnerung', exists (select 1 from game.organizer where user_id = aktiv and reminded_at is null), null),
    ('Beantragte Löschung ausgeführt', not exists (select 1 from auth.users where id = geht), null),
    ('admin_log nach 12 Monaten weg', not exists (select 1 from game.admin_log where at < now() - interval '12 months'), null),
    ('Cron-Job eingetragen', exists (select 1 from cron.job where jobname = 'stadtsammeln-web-fristen'), res::text);
end
$$;

select n, name, ok, detail from _check order by n;

rollback;
