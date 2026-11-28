-- Speicher für Sackfotos und Kachelumrisse, private Realtime-Kanäle, minütlicher Job.

-- Hilfen für die Policies. Sie laufen mit den Rechten der Person, deshalb security definer.
create or replace function game.can_upload_bag(p_name text)
returns boolean
language sql stable
security definer
set search_path = game, pg_temp
as $$
  select exists (
    select 1 from game.round r
    where r.user_id = auth.uid()
      and r.status in ('running', 'awaiting_photo')
      and p_name = r.challenge_id::text || '/' || r.id::text || '.jpg'
  )
$$;

create or replace function game.can_read_tiles(p_name text)
returns boolean
language sql stable
security definer
set search_path = game, pg_temp
as $$
  select exists (
    select 1 from game.team_member m
    where m.user_id = auth.uid() and m.until is null and p_name = m.challenge_id::text || '.geojson'
  )
  or exists (
    select 1 from game.challenge c
    where c.visibility = 'public' and p_name = c.id::text || '.geojson'
  )
  or game.is_admin(auth.uid())
$$;

-- Teamkanal team:<id> nur für Mitglieder, challenge:<id> nur für Teilnehmende.
create or replace function game.can_receive(p_topic text)
returns boolean
language sql stable
security definer
set search_path = game, pg_temp
as $$
  select case
    when p_topic like 'team:%' then exists (
      select 1 from game.team_member m
      where m.user_id = auth.uid() and m.until is null and m.team_id::text = substr(p_topic, 6)
    )
    when p_topic like 'challenge:%' then exists (
      select 1 from game.team_member m
      where m.user_id = auth.uid() and m.until is null and m.challenge_id::text = substr(p_topic, 11)
    )
    else false
  end
$$;

revoke execute on function game.can_upload_bag(text) from public, anon;
revoke execute on function game.can_read_tiles(text) from public, anon;
revoke execute on function game.can_receive(text) from public, anon;
grant execute on function game.can_upload_bag(text) to authenticated;
grant execute on function game.can_read_tiles(text) to authenticated;
grant execute on function game.can_receive(text) to authenticated;

-- Sackfotos: privat, nur JPEG bis 1 MB (die App schickt rund 300 KB).
-- Kachelumrisse: privat, als GeoJSON, geschrieben nur von der Edge Function.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('bags', 'bags', false, 1048576, array['image/jpeg']),
       ('tiles', 'tiles', false, 20971520, array['application/geo+json', 'application/json'])
on conflict (id) do update
set public = excluded.public,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

create policy "Sackfoto nur in den eigenen Pfad"
on storage.objects for insert to authenticated
with check (bucket_id = 'bags' and game.can_upload_bag(name));

create policy "Eigenes Sackfoto sehen"
on storage.objects for select to authenticated
using (bucket_id = 'bags' and owner_id = (select auth.uid())::text);

create policy "Eigenes Sackfoto ersetzen"
on storage.objects for update to authenticated
using (bucket_id = 'bags' and owner_id = (select auth.uid())::text)
with check (bucket_id = 'bags' and game.can_upload_bag(name));

create policy "Kachelumrisse für Teilnehmende"
on storage.objects for select to authenticated
using (bucket_id = 'tiles' and game.can_read_tiles(name));

create policy "Private Kanäle nur für Mitglieder"
on realtime.messages for select to authenticated
using (realtime.messages.extension = 'broadcast' and game.can_receive((select realtime.topic())));

-- Jede Minute: Runden nach Stillstand oder Höchstdauer beenden, Challenges starten
-- und beenden, fremde Wertungen freigeben, Runden ohne Foto nach Mitternacht verwerfen.
select cron.schedule('stadtsammeln-tick', '* * * * *', 'select game.tick()');
