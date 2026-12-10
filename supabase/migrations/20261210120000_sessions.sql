-- Karaoke Roulette: live sessions that phones join by QR code.
-- Everyone (host and phones) signs in anonymously; rows are tied to auth.uid().

create table public.rooms (
  id uuid primary key default gen_random_uuid(),
  code text not null unique check (code ~ '^[A-Z2-9]{4,8}$'),
  host_id uuid not null default auth.uid() references auth.users on delete cascade,
  round jsonb,                                   -- current pick: {song:{id,title}, performers:[{id,name}], at}
  sung jsonb not null default '{}'::jsonb,       -- player id -> times performed in this session
  created_at timestamptz not null default now(),
  closed_at timestamptz
);

create table public.players (
  id uuid primary key default gen_random_uuid(),
  room_id uuid not null references public.rooms on delete cascade,
  user_id uuid not null default auth.uid() references auth.users on delete cascade,
  name text not null check (char_length(btrim(name)) between 1 and 30),
  avatar text not null check (char_length(avatar) between 1 and 16),
  joined_at timestamptz not null default now(),
  left_at timestamptz,
  unique (room_id, user_id)
);
create index players_room_idx on public.players (room_id);

-- Helpers (security definer so policies on the two tables don't recurse into each other)
create function public.is_room_host(r uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.rooms where id = r and host_id = auth.uid());
$$;
create function public.is_room_member(r uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.players where room_id = r and user_id = auth.uid());
$$;

alter table public.rooms enable row level security;
alter table public.players enable row level security;

create policy "host or member reads room" on public.rooms for select to authenticated
  using (host_id = auth.uid() or public.is_room_member(id));
create policy "host creates room" on public.rooms for insert to authenticated
  with check (host_id = auth.uid());
create policy "host updates room" on public.rooms for update to authenticated
  using (host_id = auth.uid()) with check (host_id = auth.uid());

create policy "self or host reads player" on public.players for select to authenticated
  using (user_id = auth.uid() or public.is_room_host(room_id));
create policy "self or host updates player" on public.players for update to authenticated
  using (user_id = auth.uid() or public.is_room_host(room_id));

-- Players may only change their name, avatar and whether they left; joining goes through join_room()
revoke insert, update, delete on public.players from anon, authenticated;
grant update (name, avatar, left_at) on public.players to authenticated;
revoke delete on public.rooms from anon, authenticated;
revoke all on public.rooms, public.players from anon;

-- Look up a room by its code; returns the room and, if this phone joined before, its player row
create function public.find_room(p_code text)
returns table (room_id uuid, closed boolean, player_id uuid, name text, avatar text, left_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select r.id, r.closed_at is not null, p.id, p.name, p.avatar, p.left_at
  from public.rooms r
  left join public.players p on p.room_id = r.id and p.user_id = auth.uid()
  where r.code = upper(btrim(p_code)) and auth.uid() is not null;
$$;

-- Join (or rejoin) a room; idempotent per phone
create function public.join_room(p_code text, p_name text, p_avatar text)
returns public.players
language plpgsql security definer set search_path = '' as $$
declare r public.rooms; p public.players;
begin
  if auth.uid() is null then raise exception 'not signed in'; end if;
  select * into r from public.rooms where code = upper(btrim(p_code));
  if not found then raise exception 'room_not_found'; end if;
  if r.closed_at is not null then raise exception 'room_closed'; end if;
  insert into public.players (room_id, user_id, name, avatar)
  values (r.id, auth.uid(), btrim(p_name), p_avatar)
  on conflict (room_id, user_id) do update
    set name = excluded.name, avatar = excluded.avatar, left_at = null
  returning * into p;
  return p;
end;
$$;

revoke execute on function public.find_room(text), public.join_room(text, text, text),
  public.is_room_host(uuid), public.is_room_member(uuid) from public, anon;
grant execute on function public.find_room(text), public.join_room(text, text, text),
  public.is_room_host(uuid), public.is_room_member(uuid) to authenticated;

alter publication supabase_realtime add table public.rooms, public.players;
