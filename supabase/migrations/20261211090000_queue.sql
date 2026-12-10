-- Song queue: phones request songs; new requests get a fair slot (fewer performances + fewer waiting requests = earlier).
-- The host can reorder, remove, add random rounds and mark entries as performed.

alter table public.rooms add column table_players jsonb not null default '[]'::jsonb; -- [{name, id, avatar}] published by the host

create table public.queue (
  id uuid primary key default gen_random_uuid(),
  room_id uuid not null references public.rooms on delete cascade,
  kind text not null default 'song' check (kind in ('song', 'random')),
  requester_id uuid references public.players on delete cascade,
  song_id text check (song_id ~ '^[A-Za-z0-9_-]{11}$'),
  title text check (char_length(title) <= 200),
  size int not null default 3 check (size between 1 and 3),
  partners jsonb not null default '[]'::jsonb,   -- chosen co-singers [{name, id}]; remaining slots are random
  score int not null default 0,                  -- fairness score when added
  rank double precision not null,                -- queue order (ascending)
  status text not null default 'waiting' check (status in ('waiting', 'done', 'removed')),
  created_at timestamptz not null default now(),
  check ((kind = 'song') = (requester_id is not null and song_id is not null))
);
create index queue_room_idx on public.queue (room_id, status, rank);

alter table public.queue enable row level security;
create policy "host or member reads queue" on public.queue for select to authenticated
  using (public.is_room_host(room_id) or public.is_room_member(room_id));
create policy "host updates queue" on public.queue for update to authenticated
  using (public.is_room_host(room_id)) with check (public.is_room_host(room_id));
revoke all on public.queue from anon;
revoke insert, update, delete on public.queue from authenticated;
grant update (rank, status) on public.queue to authenticated;

-- Rank for a new entry with score s: right after the last waiting entry whose score is <= s
create function public.fair_rank(p_room uuid, s int) returns double precision
language plpgsql stable security definer set search_path = '' as $$
declare after_rank double precision; next_rank double precision;
begin
  select rank into after_rank from public.queue
    where room_id = p_room and status = 'waiting' and score <= s order by rank desc limit 1;
  if after_rank is null then
    select min(rank) into next_rank from public.queue where room_id = p_room and status = 'waiting';
    return coalesce(next_rank - 1, 0);
  end if;
  select min(rank) into next_rank from public.queue where room_id = p_room and status = 'waiting' and rank > after_rank;
  return case when next_rank is null then after_rank + 1 else (after_rank + next_rank) / 2 end;
end;
$$;

create function public.check_request(p_song_id text, p_title text, p_size int, p_partners jsonb) returns void
language plpgsql immutable set search_path = '' as $$
begin
  if p_song_id !~ '^[A-Za-z0-9_-]{11}$' then raise exception 'bad_song'; end if;
  if char_length(coalesce(p_title, '')) > 200 then raise exception 'bad_title'; end if;
  if p_size not between 1 and 3 then raise exception 'bad_size'; end if;
  if jsonb_typeof(p_partners) <> 'array' or jsonb_array_length(p_partners) > p_size - 1 then raise exception 'bad_partners'; end if;
  if exists (select 1 from jsonb_array_elements(p_partners) e
             where jsonb_typeof(e) <> 'object' or char_length(coalesce(e->>'name', '')) not between 1 and 40) then
    raise exception 'bad_partners';
  end if;
end;
$$;

create function public.add_to_queue(p_room uuid, p_song_id text, p_title text, p_size int, p_partners jsonb)
returns public.queue language plpgsql security definer set search_path = '' as $$
declare me public.players; r public.rooms; waiting int; s int; q public.queue;
begin
  perform public.check_request(p_song_id, p_title, p_size, p_partners);
  select * into me from public.players where room_id = p_room and user_id = auth.uid() and left_at is null;
  if not found then raise exception 'not_in_room'; end if;
  select * into r from public.rooms where id = p_room;
  if r.closed_at is not null then raise exception 'room_closed'; end if;
  if exists (select 1 from public.queue where room_id = p_room and song_id = p_song_id and status = 'waiting') then
    raise exception 'already_queued';
  end if;
  select count(*) into waiting from public.queue where requester_id = me.id and status = 'waiting';
  if waiting >= 10 then raise exception 'too_many'; end if;
  s := coalesce((r.sung ->> me.id::text)::int, 0) + waiting;
  insert into public.queue (room_id, kind, requester_id, song_id, title, size, partners, score, rank)
  values (p_room, 'song', me.id, p_song_id, btrim(p_title), p_size, p_partners, s, public.fair_rank(p_room, s))
  returning * into q;
  return q;
end;
$$;

create function public.edit_queue_entry(p_id uuid, p_song_id text, p_title text, p_size int, p_partners jsonb)
returns public.queue language plpgsql security definer set search_path = '' as $$
declare q public.queue;
begin
  perform public.check_request(p_song_id, p_title, p_size, p_partners);
  select q2.* into q from public.queue q2 join public.players p on p.id = q2.requester_id
    where q2.id = p_id and p.user_id = auth.uid() and q2.status = 'waiting';
  if not found then raise exception 'not_yours'; end if;
  if exists (select 1 from public.queue where room_id = q.room_id and song_id = p_song_id and status = 'waiting' and id <> p_id) then
    raise exception 'already_queued';
  end if;
  update public.queue set song_id = p_song_id, title = btrim(p_title), size = p_size, partners = p_partners
    where id = p_id returning * into q;
  return q;
end;
$$;

create function public.remove_queue_entry(p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  update public.queue q set status = 'removed'
    from public.players p
    where q.id = p_id and p.id = q.requester_id and p.user_id = auth.uid() and q.status = 'waiting';
  if not found then raise exception 'not_yours'; end if;
end;
$$;

create function public.add_random(p_room uuid) returns public.queue
language plpgsql security definer set search_path = '' as $$
declare q public.queue; s int; last_rank double precision;
begin
  if not public.is_room_host(p_room) then raise exception 'not_host'; end if;
  select coalesce(max(score), 0), max(rank) into s, last_rank from public.queue where room_id = p_room and status = 'waiting';
  insert into public.queue (room_id, kind, score, rank)
  values (p_room, 'random', s, coalesce(last_rank + 1, 0)) returning * into q;
  return q;
end;
$$;

-- When a player leaves (or is removed), drop their waiting requests
create function public.drop_requests_on_leave() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.left_at is not null and old.left_at is null then
    update public.queue set status = 'removed' where requester_id = new.id and status = 'waiting';
  end if;
  return new;
end;
$$;
create trigger players_left_drop_requests after update of left_at on public.players
  for each row execute function public.drop_requests_on_leave();

revoke execute on function public.fair_rank(uuid, int), public.check_request(text, text, int, jsonb),
  public.drop_requests_on_leave() from public, anon, authenticated;
revoke execute on function public.add_to_queue(uuid, text, text, int, jsonb), public.edit_queue_entry(uuid, text, text, int, jsonb),
  public.remove_queue_entry(uuid), public.add_random(uuid) from public, anon;
grant execute on function public.add_to_queue(uuid, text, text, int, jsonb), public.edit_queue_entry(uuid, text, text, int, jsonb),
  public.remove_queue_entry(uuid), public.add_random(uuid) to authenticated;

alter publication supabase_realtime add table public.queue;
