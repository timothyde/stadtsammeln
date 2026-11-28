-- Vorzeitig beenden nur für laufende Challenges (unterlagen/web.md, „Challenges verwalten“).
-- Bisher setzte admin_end_challenge auch Entwürfe und geplante Challenges auf beendet. Liegt der
-- Start in der Zukunft, käme das Ende vor den Start und check (ends_at > starts_at) schlüge fehl.
-- Geplante Challenges werden abgesagt, also über delete_challenge gelöscht.
-- Maßgeblich ist der Status: Eine geplante Challenge, deren Startzeit gerade erreicht ist, läuft
-- erst, wenn game.tick sie umstellt (höchstens eine Minute später), wie überall sonst auch.

create or replace function public.admin_end_challenge(p_challenge uuid)
returns jsonb
language plpgsql
security definer
set search_path = game, extensions, pg_temp
as $$
declare
  v_ch game.challenge;
  r record;
begin
  if not game.is_admin(auth.uid()) then
    raise exception 'Nur für Admins.' using errcode = '42501';
  end if;
  select * into v_ch from game.challenge where id = p_challenge for update;
  if not found then
    raise exception 'Challenge nicht gefunden.' using errcode = 'P0002';
  end if;
  if v_ch.status = 'ended' then
    raise exception 'Die Challenge ist schon beendet.' using errcode = 'P0001', hint = 'not_running';
  end if;
  if v_ch.status <> 'running' then
    raise exception 'Die Challenge hat noch nicht begonnen. Vor dem Start wird sie abgesagt, also gelöscht.'
      using errcode = 'P0001', hint = 'not_running';
  end if;

  update game.challenge set ends_at = least(ends_at, now()), status = 'ended'
  where id = p_challenge;
  for r in select id from game.round where challenge_id = p_challenge and status = 'running' loop
    perform game.close_round(r.id, 'challenge_end');
  end loop;
  return (select jsonb_build_object('id', id, 'status', status, 'ends_at', ends_at)
          from game.challenge where id = p_challenge);
end
$$;

revoke execute on function public.admin_end_challenge(uuid) from public, anon;
grant execute on function public.admin_end_challenge(uuid) to authenticated;
