-- Prüft das Aufräumen des Protokolls von pg_cron (game.cron_log_retention, Migration
-- 20261128190000_cron_log_retention.sql) in einer Transaktion mit Rollback. Die Läufe sind
-- erfunden (Befehl „Prüfung cron_log“), echte Zeilen in cron.job_run_details sind danach unverändert.
--
--   lokal:   docker exec -i supabase_db_stadtsammeln psql -U postgres -X -q -f - < supabase/checks/cron_log.sql
--   Server:  ssh stadtsammeln 'docker exec -i stadtsammeln-db-1 psql -U postgres -d postgres -X -q -f -' < supabase/checks/cron_log.sql
--
-- Ergebnis: eine Zeile je Prüfung mit ok = true/false. Nichts bleibt in der Datenbank.

begin;

create temp table _check (n serial, name text, ok boolean, detail text) on commit drop;

do $$
declare
  j cron.job;
  r_ohne_alt bigint;   -- nie begonnen, vor einem zu alten Lauf
  r_alt bigint;        -- vor 8 Tagen
  r_frisch bigint;     -- vor 6 Tagen
  r_ohne_neu bigint;   -- nie begonnen, nach allen zu alten Läufen
  v_deleted integer;
begin
  select * into j from cron.job where jobname = 'stadtsammeln-cron-protokoll';
  -- Die Sequenz von pg_cron darf postgres nicht nutzen. Die erfundenen Läufe bekommen deshalb
  -- Nummern weit über den echten, in der Reihenfolge, in der pg_cron sie vergeben hätte.
  select coalesce(max(runid), 0) + 1000000000 into r_ohne_alt from cron.job_run_details;
  r_alt := r_ohne_alt + 1;
  r_frisch := r_ohne_alt + 2;
  r_ohne_neu := r_ohne_alt + 3;

  insert into cron.job_run_details (runid, jobid, database, username, command, status, return_message, start_time, end_time)
  values (r_ohne_alt, j.jobid, 'postgres', current_user, 'Prüfung cron_log', 'failed', 'server restarted', null, null),
         (r_alt, j.jobid, 'postgres', current_user, 'Prüfung cron_log', 'succeeded', '1 row',
          now() - interval '8 days', now() - interval '8 days' + interval '1 second'),
         (r_frisch, j.jobid, 'postgres', current_user, 'Prüfung cron_log', 'succeeded', '1 row',
          now() - interval '6 days', now() - interval '6 days' + interval '1 second'),
         (r_ohne_neu, j.jobid, 'postgres', current_user, 'Prüfung cron_log', 'starting', null, null, null);

  -- Genau der Befehl, den pg_cron ausführt.
  if j.jobid is not null then
    execute j.command into v_deleted;
  end if;

  insert into _check (name, ok, detail) values
    ('Cron-Job täglich um 3:30 UTC', j.jobid is not null and j.active and j.schedule = '30 3 * * *'
       and j.command = 'select game.cron_log_retention()', j.schedule || ' ' || j.command),
    ('Läufe älter als 7 Tage weg', not exists (select 1 from cron.job_run_details where runid = r_alt), v_deleted || ' gelöscht'),
    ('Läufe jünger als 7 Tage bleiben', exists (select 1 from cron.job_run_details where runid = r_frisch), null),
    ('Nie begonnen und vor einem zu alten Lauf: weg', not exists (select 1 from cron.job_run_details where runid = r_ohne_alt), null),
    ('Nie begonnen und danach: bleibt', exists (select 1 from cron.job_run_details where runid = r_ohne_neu), null),
    ('Nichts älter als 7 Tage übrig', not exists (select 1 from cron.job_run_details
       where start_time < now() - interval '7 days'), null),
    ('Nicht für anon und authenticated',
       not has_function_privilege('anon', 'game.cron_log_retention()', 'execute')
       and not has_function_privilege('authenticated', 'game.cron_log_retention()', 'execute'), null);
end
$$;

select n, name, ok, detail from _check order by n;

rollback;
