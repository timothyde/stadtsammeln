-- Fristen der Web-App (unterlagen/web.md, „Speicherfristen“), täglich per pg_cron um 3:20 Uhr UTC.
--
-- Entwürfe 30 Tage nach der letzten Änderung, abgelehnte, zurückgezogene und abgesagte Anfragen
-- nach 90 Tagen. Freigegebene: 6 Monate nach dem Ende der Challenge ohne Verweis auf das Konto
-- (Kontaktdaten weg, die Challenge bleibt). Veranstalterkonten: 12 Monate nach der letzten
-- Anmeldung eine Erinnerung, 30 Tage später gelöscht, wenn sich niemand angemeldet hat. Konten,
-- die ihre Löschung beantragt haben, sobald ihre Challenge vorbei ist. admin_log nach 12 Monaten,
-- verschickte Mails nach 30 Tagen.

create or replace function game.web_retention()
returns jsonb
language plpgsql
security definer
set search_path = game, extensions, pg_temp
as $$
declare
  v_drafts integer;
  v_closed integer;
  v_anon integer;
  v_reminded integer := 0;
  v_deleted integer := 0;
  v_log integer;
  v_mails integer;
  u record;
begin
  delete from game.challenge_request where status = 'draft' and updated_at < now() - interval '30 days';
  get diagnostics v_drafts = row_count;

  delete from game.challenge_request
  where status in ('rejected', 'withdrawn', 'cancelled')
    and coalesce(decided_at, closed_at, updated_at) < now() - interval '90 days';
  get diagnostics v_closed = row_count;

  update game.challenge_request r
  set user_id = null, description = null, anonymized_at = now()
  where r.status = 'created' and r.anonymized_at is null
    and coalesce((select c.ends_at from game.challenge c where c.id = r.challenge_id), r.challenge_ends_at, r.ends_at)
        < now() - interval '6 months';
  get diagnostics v_anon = row_count;

  -- Beantragte Löschungen, sobald nichts mehr läuft.
  for u in
    select o.user_id from game.organizer o
    where o.delete_after is not null and o.delete_after < now()
      and not exists (select 1 from game.challenge_request r join game.challenge c on c.id = r.challenge_id
                      where r.user_id = o.user_id and r.status = 'created' and c.status <> 'ended')
  loop
    perform game.purge_organizer(u.user_id);
    v_deleted := v_deleted + 1;
  end loop;

  -- Erinnerung nach 12 Monaten ohne Anmeldung, nicht an Admins und nicht, solange etwas läuft.
  for u in
    select o.user_id, au.email from game.organizer o
    join auth.users au on au.id = o.user_id
    where o.reminded_at is null and o.delete_after is null
      and coalesce(au.last_sign_in_at, au.created_at) < now() - interval '12 months'
      and not game.is_admin(o.user_id)
      and not exists (select 1 from game.challenge_request r
                      left join game.challenge c on c.id = r.challenge_id
                      where r.user_id = o.user_id
                        and (r.status in ('submitted', 'in_review', 'approved')
                             or (r.status = 'created' and c.status <> 'ended')))
  loop
    update game.organizer set reminded_at = now() where user_id = u.user_id;
    perform game.queue_mail('organizer_reminder', u.user_id, null, null,
                            jsonb_build_object('delete_on', (now() + interval '30 days')::date));
    v_reminded := v_reminded + 1;
  end loop;

  -- Wer sich nach der Erinnerung angemeldet hat, bleibt; die Erinnerung gilt dann nicht mehr.
  update game.organizer o set reminded_at = null
  from auth.users au
  where au.id = o.user_id and o.reminded_at is not null and au.last_sign_in_at > o.reminded_at;

  for u in
    select o.user_id from game.organizer o
    where o.reminded_at is not null and o.reminded_at < now() - interval '30 days'
      and not game.is_admin(o.user_id)
  loop
    perform game.purge_organizer(u.user_id);
    v_deleted := v_deleted + 1;
  end loop;

  delete from game.admin_log where at < now() - interval '12 months';
  get diagnostics v_log = row_count;

  delete from game.mail_outbox
  where (sent_at is not null and sent_at < now() - interval '30 days')
     or (sent_at is null and attempts >= 5 and created_at < now() - interval '30 days');
  get diagnostics v_mails = row_count;

  return jsonb_build_object('drafts', v_drafts, 'closed', v_closed, 'anonymized', v_anon,
                            'reminded', v_reminded, 'accounts_deleted', v_deleted,
                            'log', v_log, 'mails', v_mails);
end
$$;

revoke execute on function game.web_retention() from public, anon, authenticated;

select cron.unschedule('stadtsammeln-web-fristen') where exists (select 1 from cron.job where jobname = 'stadtsammeln-web-fristen');
select cron.schedule('stadtsammeln-web-fristen', '20 3 * * *', 'select game.web_retention()');
