-- Chore Score core schema (blueprint sections 07 to 11, 21 to 24).
--
-- Rules of the road:
--   * Every tenant row carries household_id. Clients can only SELECT, through row level security.
--   * Every write goes through a SECURITY DEFINER function in this file, which checks the caller's membership,
--     role, record version and idempotency key, and writes the ledger in the same transaction.
--   * point_events is append-only. Balances are computed from it; nothing edits or deletes a ledger row.
--   * Errors are raised as 'CODE: message' so both clients can map them (UNAUTHENTICATED, FORBIDDEN,
--     NOT_FOUND, VALIDATION, CONFLICT, INSUFFICIENT_POINTS, EXPIRED, RATE_LIMITED).

create schema if not exists private;
revoke all on schema private from public;

-- ---------------------------------------------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------------------------------------------

create table public.households (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(name) between 1 and 60),
  mode text not null check (mode in ('family', 'couple', 'individual')),
  time_zone text not null,
  adults_can_approve boolean not null default false,
  self_approval_allowed boolean not null default false,
  enabled_packs text[] not null default '{}',
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create table public.memberships (
  id uuid primary key default gen_random_uuid(),
  household_id uuid not null references public.households(id),
  -- Null for a managed child profile that hasn't paired a device yet.
  profile_id uuid references auth.users(id) on delete set null,
  display_name text not null check (char_length(display_name) between 1 and 40),
  role text not null check (role in ('owner', 'coAdmin', 'adult', 'child')),
  age_band text check (age_band in ('under8', 'age8to12', 'teen')),
  avatar_symbol text not null default 'person.fill',
  consent_recorded_at timestamptz,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  check (role <> 'child' or (age_band is not null and consent_recorded_at is not null))
);
create unique index memberships_one_per_person on public.memberships (household_id, profile_id)
  where profile_id is not null and is_active;
create index memberships_profile on public.memberships (profile_id) where is_active;

create table public.guardian_links (
  guardian_membership_id uuid not null references public.memberships(id),
  child_membership_id uuid not null references public.memberships(id),
  created_at timestamptz not null default now(),
  primary key (guardian_membership_id, child_membership_id)
);

create table public.invitations (
  id uuid primary key default gen_random_uuid(),
  household_id uuid not null references public.households(id),
  email text not null,
  role text not null check (role in ('coAdmin', 'adult')),
  token_hash text not null unique,
  created_by uuid not null references public.memberships(id),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  accepted_at timestamptz,
  revoked_at timestamptz
);
create unique index invitations_one_open_per_email on public.invitations (household_id, email)
  where accepted_at is null and revoked_at is null;

create table private.child_pairing_codes (
  code_hash text primary key,
  child_membership_id uuid not null references public.memberships(id),
  created_by uuid not null references public.memberships(id),
  expires_at timestamptz not null,
  used_at timestamptz
);

create table public.task_templates (
  id uuid primary key default gen_random_uuid(),
  household_id uuid not null references public.households(id),
  title text not null check (char_length(title) between 1 and 80),
  details text not null default '',
  category text not null,
  default_points int not null check (default_points between 1 and 5000),
  checklist text[] not null default '{}',
  approval_policy text not null default 'requiresApproval' check (approval_policy in ('requiresApproval', 'autoApprove')),
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);
create index task_templates_household on public.task_templates (household_id);

create table public.task_assignments (
  id uuid primary key default gen_random_uuid(),
  household_id uuid not null references public.households(id),
  template_id uuid not null references public.task_templates(id),
  assignee_id uuid not null references public.memberships(id),
  recurrence text not null check (recurrence in ('once', 'daily', 'weekly')),
  start_date date not null,
  end_date date,
  points_override int check (points_override between 1 and 5000),
  is_active boolean not null default true,
  created_by uuid not null references public.memberships(id),
  created_at timestamptz not null default now()
);
create index task_assignments_household on public.task_assignments (household_id) where is_active;

create table public.task_occurrences (
  id uuid primary key default gen_random_uuid(),
  household_id uuid not null references public.households(id),
  assignment_id uuid not null references public.task_assignments(id),
  local_date date not null,
  title text not null,
  details text not null default '',
  category text not null,
  points int not null check (points > 0),
  approval_policy text not null,
  assignee_id uuid not null references public.memberships(id),
  due_at timestamptz not null,
  status text not null default 'assigned'
    check (status in ('assigned', 'submitted', 'approved', 'returned', 'canceled', 'expired')),
  checklist jsonb not null default '[]',
  note text,
  return_reason text,
  submitted_at timestamptz,
  reviewed_at timestamptz,
  reviewer_id uuid references public.memberships(id),
  version int not null default 1,
  unique (assignment_id, local_date)
);
create index task_occurrences_lookup on public.task_occurrences (household_id, assignee_id, status, due_at);

create table public.task_events (
  id uuid primary key default gen_random_uuid(),
  occurrence_id uuid not null references public.task_occurrences(id),
  household_id uuid not null references public.households(id),
  actor_id uuid not null references public.memberships(id),
  status text not null,
  message text,
  created_at timestamptz not null default now()
);
create index task_events_occurrence on public.task_events (occurrence_id, created_at);

create table public.point_events (
  id uuid primary key default gen_random_uuid(),
  household_id uuid not null references public.households(id),
  member_id uuid not null references public.memberships(id),
  event_type text not null check (event_type in ('taskAward', 'bonus', 'adjustment', 'reserve', 'release', 'redeem', 'refund')),
  posted_delta int not null,
  reserved_delta int not null,
  -- e.g. 'award:<occurrence>', 'reserve:<redemption>'. Unique: the backstop against double crediting.
  source_id text not null unique,
  actor_id uuid not null references public.memberships(id),
  memo text not null default '',
  created_at timestamptz not null default now(),
  check (abs(posted_delta) <= 100000 and abs(reserved_delta) <= 100000)
);
create index point_events_member on public.point_events (member_id, created_at desc);

create table public.rewards (
  id uuid primary key default gen_random_uuid(),
  household_id uuid not null references public.households(id),
  name text not null check (char_length(name) between 1 and 80),
  details text not null default '',
  category text not null,
  cost int not null check (cost between 1 and 100000),
  eligible_member_ids uuid[],
  adults_only boolean not null default false,
  quantity_remaining int check (quantity_remaining >= 0),
  fulfillment_notes text not null default '',
  pack text,
  offered_by_member_id uuid references public.memberships(id),
  is_active boolean not null default true,
  version int not null default 1,
  created_at timestamptz not null default now()
);
create index rewards_household on public.rewards (household_id);

create table public.redemptions (
  id uuid primary key default gen_random_uuid(),
  household_id uuid not null references public.households(id),
  reward_id uuid not null references public.rewards(id),
  member_id uuid not null references public.memberships(id),
  reward_name text not null,
  cost_snapshot int not null check (cost_snapshot > 0),
  status text not null check (status in ('requested', 'approved', 'fulfilled', 'declined', 'canceled', 'refunded')),
  requested_at timestamptz not null default now(),
  decided_at timestamptz,
  decider_id uuid references public.memberships(id),
  decision_note text,
  fulfilled_at timestamptz,
  version int not null default 1
);
create index redemptions_household on public.redemptions (household_id, member_id);

create table public.notifications (
  id uuid primary key default gen_random_uuid(),
  member_id uuid not null references public.memberships(id),
  -- Generic copy only: no reward names, balances or private notes (blueprint section 12).
  message text not null,
  created_at timestamptz not null default now(),
  read_at timestamptz
);
create index notifications_member on public.notifications (member_id, created_at desc);

create table public.audit_events (
  id uuid primary key default gen_random_uuid(),
  household_id uuid not null references public.households(id),
  actor_id uuid not null references public.memberships(id),
  action text not null,
  entity_id text not null,
  created_at timestamptz not null default now()
);
create index audit_events_household on public.audit_events (household_id, created_at desc);

create table private.idempotency_requests (
  principal uuid not null,
  operation text not null,
  key text not null,
  request_hash text not null,
  result_id uuid not null,
  created_at timestamptz not null default now(),
  primary key (principal, operation, key)
);

-- ---------------------------------------------------------------------------------------------------------
-- Helpers (private, not callable by clients)
-- ---------------------------------------------------------------------------------------------------------

create function private.fail(code text, message text) returns void language plpgsql as $$
begin
  raise exception '%: %', code, message using errcode = 'P0001';
end $$;

create function private.is_admin(role text) returns boolean language sql immutable as $$
  select role in ('owner', 'coAdmin')
$$;

-- The caller's active membership in a household, or an error.
create function private.me(p_household uuid) returns public.memberships
language plpgsql stable security definer set search_path = '' as $$
declare m public.memberships;
begin
  if auth.uid() is null then perform private.fail('UNAUTHENTICATED', 'Please sign in again.'); end if;
  select * into m from public.memberships
   where household_id = p_household and profile_id = auth.uid() and is_active;
  if not found then perform private.fail('NOT_FOUND', 'We couldn''t find that board.'); end if;
  if not exists (select 1 from public.households h where h.id = p_household and h.is_active) then
    perform private.fail('NOT_FOUND', 'We couldn''t find that board.');
  end if;
  return m;
end $$;

-- Membership ids of the caller, for row level security.
create function private.my_memberships() returns setof uuid
language sql stable security definer set search_path = '' as $$
  select id from public.memberships where profile_id = auth.uid() and is_active
$$;

create function private.my_admin_households() returns setof uuid
language sql stable security definer set search_path = '' as $$
  select household_id from public.memberships
   where profile_id = auth.uid() and is_active and role in ('owner', 'coAdmin')
$$;

create function private.my_households() returns setof uuid
language sql stable security definer set search_path = '' as $$
  select household_id from public.memberships where profile_id = auth.uid() and is_active
$$;

-- Section 07 matrix: may `actor` approve something belonging to `assignee`?
create function private.can_review(actor public.memberships, assignee uuid) returns boolean
language plpgsql stable security definer set search_path = '' as $$
declare h public.households;
begin
  if actor.role = 'child' or not actor.is_active then return false; end if;
  select * into h from public.households where id = actor.household_id;
  if actor.id = assignee then return h.self_approval_allowed; end if;
  if private.is_admin(actor.role) then return true; end if;
  return actor.role = 'adult' and h.adults_can_approve;
end $$;

create function private.reward_eligible(r public.rewards, m public.memberships) returns boolean
language plpgsql stable security definer set search_path = '' as $$
declare h public.households;
begin
  if not r.is_active or r.household_id <> m.household_id or not m.is_active then return false; end if;
  if (r.adults_only or r.pack is not null) and m.role = 'child' then return false; end if;
  if r.eligible_member_ids is not null and not (m.id = any(r.eligible_member_ids)) then return false; end if;
  if r.offered_by_member_id = m.id then return false; end if;
  if r.pack is not null then
    select * into h from public.households where id = r.household_id;
    if not (r.pack = any(h.enabled_packs)) then return false; end if;
  end if;
  return true;
end $$;

-- Idempotency: returns the earlier result for a retried key, rejects a reused key with a different body.
create function private.replay(p_operation text, p_key text, p_hash text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare r private.idempotency_requests;
begin
  if p_key is null or char_length(p_key) < 8 or char_length(p_key) > 100 then
    perform private.fail('VALIDATION', 'Missing request key.');
  end if;
  -- Serializes concurrent retries of the same request.
  perform pg_advisory_xact_lock(hashtextextended(auth.uid()::text || '|' || p_operation || '|' || p_key, 0));
  select * into r from private.idempotency_requests
   where principal = auth.uid() and operation = p_operation and key = p_key;
  if not found then return null; end if;
  if r.request_hash <> p_hash then
    perform private.fail('VALIDATION', 'This request key was already used for a different request.');
  end if;
  return r.result_id;
end $$;

create function private.remember(p_operation text, p_key text, p_hash text, p_result uuid) returns void
language sql security definer set search_path = '' as $$
  insert into private.idempotency_requests (principal, operation, key, request_hash, result_id)
  values (auth.uid(), p_operation, p_key, p_hash, p_result)
  on conflict do nothing
$$;

-- Serializes all balance-changing work for one member.
create function private.lock_wallet(p_member uuid) returns void language sql as $$
  select pg_advisory_xact_lock(hashtextextended('wallet|' || p_member::text, 0))
$$;

create function private.summary(p_member uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'posted', coalesce(sum(e.posted_delta), 0),
    'reserved', coalesce(sum(e.reserved_delta), 0),
    'pending', (select coalesce(sum(o.points), 0) from public.task_occurrences o
                 where o.assignee_id = p_member and o.status = 'submitted'),
    'lifetimeEarned', coalesce(sum(e.posted_delta) filter (where e.event_type in ('taskAward', 'bonus')), 0),
    'earnedThisWeek', coalesce(sum(e.posted_delta) filter (where e.event_type in ('taskAward', 'bonus')
                                                          and e.created_at >= now() - interval '7 days'), 0))
  from public.point_events e where e.member_id = p_member
$$;

-- Appends a ledger row and re-checks the wallet invariants inside the same transaction.
create function private.append_point_event(p_household uuid, p_member uuid, p_type text, p_posted int, p_reserved int,
                                           p_source text, p_actor uuid, p_memo text) returns void
language plpgsql security definer set search_path = '' as $$
declare s jsonb;
begin
  insert into public.point_events (household_id, member_id, event_type, posted_delta, reserved_delta, source_id, actor_id, memo)
  values (p_household, p_member, p_type, p_posted, p_reserved, p_source, p_actor, coalesce(p_memo, ''));
  s := private.summary(p_member);
  if (s->>'reserved')::int < 0 or (s->>'posted')::int - (s->>'reserved')::int < 0 then
    perform private.fail('CONFLICT', 'That would make the balance negative.');
  end if;
end $$;

create function private.notify(p_member uuid, p_message text) returns void language sql security definer set search_path = '' as $$
  insert into public.notifications (member_id, message) values (p_member, p_message)
$$;

create function private.audit(p_household uuid, p_actor uuid, p_action text, p_entity text) returns void
language sql security definer set search_path = '' as $$
  insert into public.audit_events (household_id, actor_id, action, entity_id) values (p_household, p_actor, p_action, p_entity)
$$;

create function private.log_task(p_occ public.task_occurrences, p_actor uuid, p_message text) returns void
language sql security definer set search_path = '' as $$
  insert into public.task_events (occurrence_id, household_id, actor_id, status, message)
  values (p_occ.id, p_occ.household_id, p_actor, p_occ.status, p_message)
$$;

-- Creates occurrences for each local date in [p_from, p_to] covered by the household's active assignments.
-- Unique (assignment_id, local_date) means repeated calls never duplicate.
create function private.materialize(p_household uuid, p_from date, p_to date) returns void
language plpgsql security definer set search_path = '' as $$
declare tz text;
begin
  if p_to < p_from or p_to - p_from > 62 then perform private.fail('VALIDATION', 'Choose a shorter date range.'); end if;
  select time_zone into tz from public.households where id = p_household;
  insert into public.task_occurrences (household_id, assignment_id, local_date, title, details, category, points,
                                       approval_policy, assignee_id, due_at, checklist)
  select a.household_id, a.id, d::date, t.title, t.details, t.category, coalesce(a.points_override, t.default_points),
         t.approval_policy, a.assignee_id,
         ((d::date + 1)::timestamp - interval '1 minute') at time zone tz,
         coalesce((select jsonb_agg(jsonb_build_object('id', i - 1, 'title', t.checklist[i], 'done', false) order by i)
                     from generate_subscripts(t.checklist, 1) i), '[]'::jsonb)
    from public.task_assignments a
    join public.task_templates t on t.id = a.template_id
    cross join generate_series(greatest(p_from, a.start_date)::timestamp, p_to::timestamp, interval '1 day') d
   where a.household_id = p_household and a.is_active
     and (a.end_date is null or d::date <= a.end_date)
     and case a.recurrence
           when 'once' then d::date = a.start_date
           when 'daily' then true
           when 'weekly' then extract(isodow from d) = extract(isodow from a.start_date)
         end
  on conflict (assignment_id, local_date) do nothing;
end $$;

create function private.approve_occurrence(p_occ public.task_occurrences, p_reviewer public.memberships, p_automatic boolean)
returns public.task_occurrences
language plpgsql security definer set search_path = '' as $$
declare o public.task_occurrences;
begin
  perform private.lock_wallet(p_occ.assignee_id);
  update public.task_occurrences
     set status = 'approved', reviewed_at = now(), reviewer_id = p_reviewer.id, version = version + 1
   where id = p_occ.id
  returning * into o;
  -- source_id is unique, so a second award for the same occurrence fails the whole transaction.
  perform private.append_point_event(o.household_id, o.assignee_id, 'taskAward', o.points, 0, 'award:' || o.id,
                                     p_reviewer.id, o.title);
  perform private.log_task(o, p_reviewer.id, case when p_automatic then 'Approved automatically' end);
  perform private.notify(o.assignee_id, 'Boom! Points in the bank.');
  perform private.audit(o.household_id, p_reviewer.id, case when p_automatic then 'task.auto_approve' else 'task.approve' end, o.id::text);
  return o;
end $$;

create function private.release_reservation(r public.redemptions, p_actor uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform private.append_point_event(r.household_id, r.member_id, 'release', 0, -r.cost_snapshot,
                                     'release:' || r.id, p_actor, r.reward_name);
  update public.rewards set quantity_remaining = quantity_remaining + 1
   where id = r.reward_id and quantity_remaining is not null;
end $$;

create function private.visible_occurrence(p_id uuid, p_lock boolean) returns public.task_occurrences
language plpgsql security definer set search_path = '' as $$
declare o public.task_occurrences; m public.memberships;
begin
  if p_lock then
    select * into o from public.task_occurrences where id = p_id for update;
  else
    select * into o from public.task_occurrences where id = p_id;
  end if;
  if not found then perform private.fail('NOT_FOUND', 'We couldn''t find that task.'); end if;
  select * into m from public.memberships where household_id = o.household_id and profile_id = auth.uid() and is_active;
  -- Other households and other members' tasks look exactly like missing ones.
  if not found or not (private.is_admin(m.role) or o.assignee_id = m.id) then
    perform private.fail('NOT_FOUND', 'We couldn''t find that task.');
  end if;
  return o;
end $$;

create function private.visible_redemption(p_id uuid) returns public.redemptions
language plpgsql security definer set search_path = '' as $$
declare r public.redemptions; m public.memberships;
begin
  select * into r from public.redemptions where id = p_id for update;
  if not found then perform private.fail('NOT_FOUND', 'We couldn''t find that request.'); end if;
  select * into m from public.memberships where household_id = r.household_id and profile_id = auth.uid() and is_active;
  if not found or not (private.is_admin(m.role) or r.member_id = m.id) then
    perform private.fail('NOT_FOUND', 'We couldn''t find that request.');
  end if;
  return r;
end $$;

create function private.seed_starters(p_household uuid, p_mode text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.task_templates (household_id, title, category, default_points, checklist) values
    (p_household, 'Take out the trash', 'household', 25, '{"Kitchen bin","Bathroom bins","Bins to the curb"}'),
    (p_household, 'Make your bed', 'household', 10, '{}'),
    (p_household, 'Do the dishes', 'cleaning', 30, '{"Load or wash","Wipe the counters"}'),
    (p_household, 'Feed the pets', 'pets', 25, '{}'),
    (p_household, 'Clean the bathroom', 'cleaning', 75, '{"Sink and mirror","Toilet","Floor"}'),
    (p_household, 'Read a book chapter', 'personal', 50, '{}'),
    (p_household, 'Workout', 'fitness', 50, '{}'),
    (p_household, 'Wash the car', 'automotive', 100, '{"Rinse","Soap and scrub","Dry","Vacuum inside"}'),
    (p_household, 'Mow the lawn', 'outdoor', 150, '{}'),
    (p_household, 'Garage clean-out', 'homeImprovement', 300, '{}');
  if p_mode = 'family' then
    insert into public.task_templates (household_id, title, category, default_points) values
      (p_household, 'Homework time', 'academics', 30);
    insert into public.rewards (household_id, name, category, cost, fulfillment_notes) values
      (p_household, 'Extra 30 minutes gaming', 'gaming', 100, 'Use it on any weekend day.'),
      (p_household, 'Extra hour phone time', 'screenTime', 200, ''),
      (p_household, 'Choose family dinner', 'familyTime', 300, 'Pick any night this week.'),
      (p_household, 'Family entertainment outing', 'experiences', 5000, '');
  end if;
  insert into public.rewards (household_id, name, category, cost) values
    (p_household, 'Afternoon hobby time', 'hobbies', 500),
    (p_household, 'New video game', 'gaming', 3500);
  insert into public.rewards (household_id, name, details, category, cost, adults_only) values
    (p_household, 'Spa or nail appointment', '', 'wellness', 1500, true),
    (p_household, 'Golf or night out with friends', 'A few hours out, on a day you agree on together.', 'sports', 3000, true),
    (p_household, 'Weekend getaway', '', 'travel', 10000, true);
end $$;

-- ---------------------------------------------------------------------------------------------------------
-- Row level security: clients read through these policies and never write tables directly.
-- ---------------------------------------------------------------------------------------------------------

alter table public.households enable row level security;
alter table public.memberships enable row level security;
alter table public.guardian_links enable row level security;
alter table public.invitations enable row level security;
alter table public.task_templates enable row level security;
alter table public.task_assignments enable row level security;
alter table public.task_occurrences enable row level security;
alter table public.task_events enable row level security;
alter table public.point_events enable row level security;
alter table public.rewards enable row level security;
alter table public.redemptions enable row level security;
alter table public.notifications enable row level security;
alter table public.audit_events enable row level security;

create policy households_read on public.households for select to authenticated
  using (is_active and id in (select private.my_households()));
create policy memberships_read on public.memberships for select to authenticated
  using (household_id in (select private.my_households()));
create policy guardian_links_read on public.guardian_links for select to authenticated
  using (guardian_membership_id in (select private.my_memberships()) or child_membership_id in (select private.my_memberships()));
create policy invitations_read on public.invitations for select to authenticated
  using (household_id in (select private.my_admin_households()));
create policy templates_read on public.task_templates for select to authenticated
  using (household_id in (select private.my_households()));
create policy assignments_read on public.task_assignments for select to authenticated
  using (household_id in (select private.my_admin_households()) or assignee_id in (select private.my_memberships()));
create policy occurrences_read on public.task_occurrences for select to authenticated
  using (household_id in (select private.my_admin_households()) or assignee_id in (select private.my_memberships()));
create policy task_events_read on public.task_events for select to authenticated
  using (occurrence_id in (select id from public.task_occurrences));
create policy point_events_read on public.point_events for select to authenticated
  using (household_id in (select private.my_admin_households()) or member_id in (select private.my_memberships()));
create policy rewards_read on public.rewards for select to authenticated
  using (household_id in (select private.my_admin_households())
         or exists (select 1 from public.memberships m
                     where m.household_id = rewards.household_id and m.profile_id = auth.uid() and m.is_active
                       and (private.reward_eligible(rewards, m) or rewards.offered_by_member_id = m.id)));
create policy redemptions_read on public.redemptions for select to authenticated
  using (household_id in (select private.my_admin_households()) or member_id in (select private.my_memberships()));
create policy notifications_read on public.notifications for select to authenticated
  using (member_id in (select private.my_memberships()));
create policy audit_read on public.audit_events for select to authenticated
  using (household_id in (select private.my_admin_households()));

revoke all on all tables in schema public from anon, authenticated;
grant select on all tables in schema public to authenticated;
revoke all on all tables in schema private from anon, authenticated;
grant usage on schema public to anon, authenticated;
