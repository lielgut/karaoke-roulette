-- Surprise requests: a phone can queue "a random song I'll sing". No song is stored; the host's slot machine
-- picks it when the entry comes up, so nobody (the requester included) knows it until then.

alter table public.queue drop constraint queue_check;
alter table public.queue drop constraint queue_kind_check;
alter table public.queue add constraint queue_kind_check check (kind in ('song', 'surprise', 'random'));
alter table public.queue add constraint queue_check check (case kind
  when 'song' then requester_id is not null and song_id is not null
  when 'surprise' then requester_id is not null and song_id is null and title is null
  else requester_id is null end);

-- A null song id means a surprise request
create or replace function public.check_request(p_song_id text, p_title text, p_size int, p_partners jsonb) returns void
language plpgsql immutable set search_path = '' as $$
begin
  if p_song_id is not null and p_song_id !~ '^[A-Za-z0-9_-]{11}$' then raise exception 'bad_song'; end if;
  if char_length(coalesce(p_title, '')) > 200 then raise exception 'bad_title'; end if;
  if p_size is null or p_size not between 1 and 3 then raise exception 'bad_size'; end if;
  if jsonb_typeof(p_partners) <> 'array' or jsonb_array_length(p_partners) > p_size - 1 then raise exception 'bad_partners'; end if;
  if exists (select 1 from jsonb_array_elements(p_partners) e
             where jsonb_typeof(e) <> 'object' or char_length(coalesce(e->>'name', '')) not between 1 and 40) then
    raise exception 'bad_partners';
  end if;
end;
$$;

create or replace function public.add_to_queue(p_room uuid, p_song_id text, p_title text, p_size int, p_partners jsonb)
returns public.queue language plpgsql security definer set search_path = '' as $$
declare me public.players; r public.rooms; waiting int; s int; q public.queue;
begin
  perform public.check_request(p_song_id, p_title, p_size, p_partners);
  select * into me from public.players where room_id = p_room and user_id = auth.uid() and left_at is null;
  if not found then raise exception 'not_in_room'; end if;
  select * into r from public.rooms where id = p_room;
  if r.closed_at is not null then raise exception 'room_closed'; end if;
  if p_song_id is not null and exists (select 1 from public.queue where room_id = p_room and song_id = p_song_id and status = 'waiting') then
    raise exception 'already_queued';
  end if;
  select count(*) into waiting from public.queue where requester_id = me.id and status = 'waiting';
  if waiting >= 10 then raise exception 'too_many'; end if;
  s := coalesce((r.sung ->> me.id::text)::int, 0) + waiting;
  insert into public.queue (room_id, kind, requester_id, song_id, title, size, partners, score, rank)
  values (p_room, case when p_song_id is null then 'surprise' else 'song' end, me.id, p_song_id,
          case when p_song_id is null then null else btrim(p_title) end, p_size, p_partners, s, public.fair_rank(p_room, s))
  returning * into q;
  return q;
end;
$$;

create or replace function public.edit_queue_entry(p_id uuid, p_song_id text, p_title text, p_size int, p_partners jsonb)
returns public.queue language plpgsql security definer set search_path = '' as $$
declare q public.queue;
begin
  perform public.check_request(p_song_id, p_title, p_size, p_partners);
  select q2.* into q from public.queue q2 join public.players p on p.id = q2.requester_id
    where q2.id = p_id and p.user_id = auth.uid() and q2.status = 'waiting';
  if not found then raise exception 'not_yours'; end if;
  if p_song_id is not null and exists (select 1 from public.queue where room_id = q.room_id and song_id = p_song_id and status = 'waiting' and id <> p_id) then
    raise exception 'already_queued';
  end if;
  update public.queue set kind = case when p_song_id is null then 'surprise' else 'song' end, song_id = p_song_id,
    title = case when p_song_id is null then null else btrim(p_title) end, size = p_size, partners = p_partners
    where id = p_id returning * into q;
  return q;
end;
$$;

-- Others can ask to join a surprise request too
create or replace function public.set_interest(p_queue uuid, p_on boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare q public.queue; me public.players;
begin
  select * into q from public.queue where id = p_queue and status = 'waiting' and kind in ('song', 'surprise');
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
