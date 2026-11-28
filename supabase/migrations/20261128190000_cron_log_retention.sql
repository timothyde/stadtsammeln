-- Protokoll von pg_cron (cron.job_run_details) nach 7 Tagen löschen, täglich per pg_cron um
-- 3:30 Uhr UTC (nach den Fristen der Web-App um 3:20, vor dem Backup um 3:40).
--
-- pg_cron schreibt für jeden Lauf eine Zeile und räumt selbst nicht auf. stadtsammeln-tick läuft
-- jede Minute, das sind rund 1.440 Zeilen am Tag. In den Zeilen stehen nur Befehl, Status und
-- Rückmeldung („1 row“ oder die Fehlermeldung), keine Standorte. Gebraucht werden sie nur, um
-- nachzusehen, ob und seit wann ein Job scheitert. 7 Tage wie bei Backups und Logs: Das reicht
-- auch, wenn ein Fehler erst nach einem Wochenende auffällt, und hält die Tabelle bei rund 10.000
-- Zeilen. Die Backups sichern die Zeilen nicht, ältere Läufe sind danach also ganz weg.

create or replace function game.cron_log_retention()
returns integer
language plpgsql
set search_path = game, pg_temp
as $$
declare
  v_cutoff timestamptz := now() - interval '7 days';
  v_deleted integer;
begin
  delete from cron.job_run_details d
  where d.start_time < v_cutoff
     -- Läufe, die nie begonnen haben (etwa bei einem Neustart), haben keine Startzeit. runid steigt,
     -- also sind sie älter als die Frist, wenn ein späterer Lauf schon zu alt ist.
     or (d.start_time is null
         and d.runid < (select max(o.runid) from cron.job_run_details o where o.start_time < v_cutoff));
  get diagnostics v_deleted = row_count;
  return v_deleted;
end
$$;

revoke execute on function game.cron_log_retention() from public, anon, authenticated;

select cron.unschedule('stadtsammeln-cron-protokoll') where exists (select 1 from cron.job where jobname = 'stadtsammeln-cron-protokoll');
select cron.schedule('stadtsammeln-cron-protokoll', '30 3 * * *', 'select game.cron_log_retention()');
