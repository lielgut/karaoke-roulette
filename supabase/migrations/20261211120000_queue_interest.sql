-- Players can say they'd like to join someone else's queued song that still has random seats.
-- When the song is played, open seats go to interested players (picked at random among them if there are more than seats).

create table public.queue_interest (
  queue_id uuid not null references public.queue on delete cascade,
  player_id uuid not null references public.players on delete cascade,
  room_id uuid not null references public.rooms on delete cascade,
  active boolean not null default true,
  updated_at timestamptz not null default now(),
  primary key (queue_id, player_id)
);
create index queue_interest_room_idx on public.queue_interest (room_id);

alter table public.queue_interest enable row level security;
create policy "host or member reads interest" on public.queue_interest for select to authenticated
  using (public.is_room_host(room_id) or public.is_room_member(room_id));
revoke all on public.queue_interest from anon;
revoke insert, update, delete on public.queue_interest from authenticated;

create function public.set_interest(p_queue uuid, p_on boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare q public.queue; me public.players;
begin
  select * into q from public.queue where id = p_queue and status = 'waiting' and kind = 'song';
  if not found then raise exception 'not_waiting'; end if;
  select * into me from public.players where room_id = q.room_id and user_id = auth.uid() and left_at is null;
  if not found then raise exception 'not_in_room'; end if;
  if p_on then
    if me.id = q.requester_id then raise exception 'own_song'; end if;
    if q.partners @> jsonb_build_array(jsonb_build_object('id', me.id)) then raise exception 'already_singing'; end if;
    if q.size - 1 - jsonb_array_length(q.partners) <= 0 then raise exception 'no_seats'; end if;
  end if;
  insert into public.queue_interest (queue_id, player_id, room_id, active)
  values (q.id, me.id, q.room_id, p_on)
  on conflict (queue_id, player_id) do update set active = excluded.active, updated_at = now();
end;
$$;

revoke execute on function public.set_interest(uuid, boolean) from public, anon;
grant execute on function public.set_interest(uuid, boolean) to authenticated;

alter publication supabase_realtime add table public.queue_interest;
