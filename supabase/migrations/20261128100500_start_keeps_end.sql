-- Challenge starten: das Ende bleibt, wenn es noch kommt (z. B. Kurztest bis 12 Uhr).
-- Liegt es schon zurück, gilt Start + duration_seconds aus den Regeln.
-- p_ends_at setzt das Ende ausdrücklich.

drop function if exists public.admin_start_challenge(uuid, timestamptz);

create function public.admin_start_challenge(p_challenge uuid, p_at timestamptz default null,
                                             p_ends_at timestamptz default null)
returns jsonb
language plpgsql
security definer
set search_path = game, extensions, pg_temp
as $$
declare
  v_at timestamptz := coalesce(p_at, now());
  v_ch game.challenge;
  v_end timestamptz;
begin
  if not game.is_admin(auth.uid()) then
    raise exception 'Nur für Admins.' using errcode = '42501';
  end if;
  select * into v_ch from game.challenge where id = p_challenge for update;
  if not found then
    raise exception 'Challenge nicht gefunden.' using errcode = 'P0002';
  end if;
  if v_ch.status not in ('draft', 'scheduled') then
    raise exception 'Die Challenge läuft schon oder ist vorbei.' using errcode = 'P0001', hint = 'already_started';
  end if;

  v_end := coalesce(p_ends_at,
                    case when v_ch.ends_at > v_at then v_ch.ends_at end,
                    v_at + game.secs(v_ch.rules, 'duration_seconds'));
  if v_end <= v_at then
    raise exception 'Das Ende muss nach dem Start liegen.' using errcode = '22023', hint = 'end_before_start';
  end if;

  update game.challenge
  set starts_at = v_at,
      ends_at = v_end,
      status = case when v_at <= now() then 'running' else 'scheduled' end
  where id = p_challenge;

  update game.tile_state
  set pot_base = (v_ch.rules ->> 'pot_start')::numeric, pot_since = v_at,
      public_pot_base = (v_ch.rules ->> 'pot_start')::numeric, public_pot_since = v_at
  where challenge_id = p_challenge and last_scored_at is null;

  return (select jsonb_build_object('id', id, 'status', status, 'starts_at', starts_at, 'ends_at', ends_at,
                                    'invite_code', invite_code)
          from game.challenge where id = p_challenge);
end
$$;

revoke execute on function public.admin_start_challenge(uuid, timestamptz, timestamptz) from public, anon;
grant execute on function public.admin_start_challenge(uuid, timestamptz, timestamptz) to authenticated;
