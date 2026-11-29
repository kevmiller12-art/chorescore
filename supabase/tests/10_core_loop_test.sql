-- Backend acceptance tests (blueprint sections 07 to 11, 24 and 27), run as real `authenticated` sessions.
-- Run with: scripts/test-backend.sh   (plain PostgreSQL 15+, uses 00_local_supabase_shim.sql)
\set ON_ERROR_STOP 1
\set QUIET 1

create schema test;
grant usage on schema test to authenticated;

create function test.login(p_sub uuid, p_email text default null, p_anon boolean default false) returns void
language sql as $$
  select set_config('request.jwt.claims',
                    json_build_object('sub', p_sub, 'email', p_email, 'is_anonymous', p_anon)::text, false)
$$;

create function test.eq(actual anycompatible, expected anycompatible, label text) returns void language plpgsql as $$
begin
  if actual is distinct from expected then
    raise exception 'FAILED %: expected %, got %', label, expected, actual;
  end if;
  raise notice 'ok - %', label;
end $$;

create function test.fails(stmt text, code text, label text) returns void language plpgsql as $$
declare succeeded boolean := false;
begin
  begin
    execute stmt;
    succeeded := true;
  exception when others then
    if sqlerrm not like code || '%' then
      raise exception 'FAILED %: expected %, got: %', label, code, sqlerrm;
    end if;
  end;
  if succeeded then raise exception 'FAILED %: expected %, but it succeeded', label, code; end if;
  raise notice 'ok - %', label;
end $$;

grant execute on all functions in schema test to authenticated;

-- People (synthetic only)
insert into auth.users (id, email, is_anonymous) values
  ('00000000-0000-0000-0000-00000000a1ec', 'alex@example.com', false),
  ('00000000-0000-0000-0000-0000000000d0', 'jordan@example.com', false),
  ('00000000-0000-0000-0000-0000000000ff', 'stranger@example.com', false),
  ('00000000-0000-0000-0000-00000000005a', null, true),
  ('00000000-0000-0000-0000-0000000000a0', 'morgan@example.com', false);
\set alex '00000000-0000-0000-0000-00000000a1ec'
\set jordan '00000000-0000-0000-0000-0000000000d0'
\set stranger '00000000-0000-0000-0000-0000000000ff'
\set samdevice '00000000-0000-0000-0000-00000000005a'
\set morgan '00000000-0000-0000-0000-0000000000a0'

set role authenticated;

-- ===== Board setup and membership (section 07) =====
select test.login(:'alex', 'alex@example.com');
select public.create_household('Miller Test Family', 'family', 'America/Chicago', 'Alex') as fam \gset
select test.eq((select count(*) from public.task_templates where household_id = :'fam')::int > 5, true, 'starter tasks are copied into the new board');
select test.eq((select role from public.memberships where household_id = :'fam' and profile_id = :'alex'), 'owner', 'creator is owner');
select id as alex_m from public.memberships where household_id = :'fam' and profile_id = :'alex' \gset

select public.create_invitation(:'fam', 'Jordan@Example.com', 'coAdmin') as token \gset
select test.fails(format('select public.create_invitation(%L, %L, %L)', :'fam', 'jordan@example.com', 'adult'), 'CONFLICT', 'one open invite per email');
select test.fails(format('select public.create_invitation(%L, %L, %L)', :'fam', 'kid@example.com', 'child'), 'VALIDATION', 'children are never invited by email');

select test.login(:'stranger', 'stranger@example.com');
select test.fails(format('select public.accept_invitation(%L, %L)', :'token', 'Stranger'), 'FORBIDDEN', 'forwarded invite is refused for a different email');
select test.eq((select count(*) from public.households)::int, 0, 'outsider sees no boards');

select test.login(:'jordan', 'jordan@example.com');
select test.eq(public.accept_invitation(:'token', 'Jordan'), :'fam'::uuid, 'invited adult joins');
select test.fails(format('select public.accept_invitation(%L, %L)', :'token', 'Jordan'), 'CONFLICT', 'invite is single use');
select id as jordan_m from public.memberships where household_id = :'fam' and profile_id = :'jordan' \gset

select test.login(:'alex', 'alex@example.com');
select test.fails(format('select public.add_child_profile(%L, %L, %L, false)', :'fam', 'Sam', 'age8to12'), 'VALIDATION', 'child profile needs guardian consent');
select public.add_child_profile(:'fam', 'Sam', 'age8to12', true) as sam_m \gset
select public.create_child_pairing_code(:'sam_m') as code \gset

select test.login(:'stranger', 'stranger@example.com');
select test.fails(format('select public.redeem_child_pairing_code(%L)', :'code'), 'FORBIDDEN', 'adult accounts cannot take over a child profile');
select test.login(:'samdevice', null, true);
select test.eq(public.redeem_child_pairing_code(:'code'), :'fam'::uuid, 'child device pairs with a one-time code');
select test.fails(format('select public.redeem_child_pairing_code(%L)', :'code'), 'NOT_FOUND', 'pairing code is single use');
select test.fails(format('select public.create_household(%L, %L, %L, %L)', 'Kid board', 'family', 'UTC', 'Sam'), 'FORBIDDEN', 'child device cannot create a board');

-- ===== Task loop (sections 08 and 09) =====
select test.login(:'alex', 'alex@example.com');
select public.save_task_template(:'fam', null, 'Test chore', '', 'household', 100, '{"Step one","Step two"}', 'requiresApproval') as tpl \gset
select public.assign_task(:'fam', :'tpl', :'sam_m', 'once', (now() at time zone 'America/Chicago')::date) as asg \gset
select id as occ, version as v1 from public.list_occurrences(:'fam', (now() at time zone 'America/Chicago')::date, (now() at time zone 'America/Chicago')::date)
 where assignment_id = :'asg' \gset

select test.login(:'samdevice', null, true);
select test.eq((select count(*) from public.task_occurrences where id = :'occ')::int, 1, 'child sees own task');
select test.fails(format('select public.save_task_template(%L, null, %L, %L, %L, 5000, null, %L)', :'fam', 'Free points', '', 'custom', 'autoApprove'), 'FORBIDDEN', 'child cannot create tasks');
select test.fails(format('select public.adjust_points(%L, 1000, %L, %L)', :'sam_m', 'please', 'key-adjust-1'), 'FORBIDDEN', 'child cannot adjust points');
select test.fails(format('select public.submit_task(%L, %s, %L, null, %L)', :'occ', :'v1', '{true,false}', 'key-submit-0'), 'VALIDATION', 'checklist must be finished');
select version as v2 from public.submit_task(:'occ', :'v1', '{true,true}', 'Done!', 'key-submit-1') \gset
select test.eq((public.wallet_summary(:'sam_m') ->> 'pending')::int, 100, 'submitted points are pending');
select test.eq((public.wallet_summary(:'sam_m') ->> 'posted')::int - (public.wallet_summary(:'sam_m') ->> 'reserved')::int, 0, 'pending points are not spendable');
select test.fails(format('select public.review_task(%L, true, null, %s, %L)', :'occ', :'v2', 'key-review-kid'), 'FORBIDDEN', 'child cannot approve own task');
select test.fails(format('insert into public.point_events (household_id, member_id, event_type, posted_delta, reserved_delta, source_id, actor_id) values (%L, %L, %L, 1000, 0, %L, %L)', :'fam', :'sam_m', 'bonus', 'hack', :'sam_m'), 'permission denied', 'clients cannot write the ledger');
select test.fails(format('update public.task_occurrences set status = %L where id = %L', 'approved', :'occ'), 'permission denied', 'clients cannot edit tasks directly');

select test.login(:'alex', 'alex@example.com');
select * from public.review_task(:'occ', true, null, :'v2', 'key-review-1') \gset approved_
select test.eq(:'approved_status', 'approved', 'admin approves');
select * from public.review_task(:'occ', true, null, :'v2', 'key-review-1') \gset retry_
select test.eq(:'retry_status', 'approved', 'retry with the same key returns the same result');
select test.fails(format('select public.review_task(%L, true, null, %s, %L)', :'occ', :'v2', 'key-review-2'), 'CONFLICT', 'second device with a new key gets a conflict');
select test.fails(format('select public.review_task(%L, false, %L, %s, %L)', :'occ', 'x', :'v2', 'key-review-1'), 'VALIDATION', 'reusing a key with a different body is rejected');
select test.eq((select count(*) from public.point_events where source_id = 'award:' || :'occ')::int, 1, 'exactly one credit');
select test.eq((public.wallet_summary(:'sam_m') ->> 'posted')::int, 100, 'approved points are available');
select test.eq((public.wallet_summary(:'sam_m') ->> 'lifetimeEarned')::int, 100, 'lifetime earned counts the award');
select test.eq((public.wallet_summary(:'sam_m') ->> 'pending')::int, 0, 'pending clears after approval');

-- Returned and resubmitted
select public.assign_task(:'fam', :'tpl', :'sam_m', 'once', (now() at time zone 'America/Chicago')::date + 1) as asg2 \gset
select id as occ2 from public.list_occurrences(:'fam', (now() at time zone 'America/Chicago')::date, (now() at time zone 'America/Chicago')::date + 1)
 where assignment_id = :'asg2' \gset
select test.login(:'samdevice', null, true);
select version as r1 from public.submit_task(:'occ2', 1, '{true,true}', null, 'key-submit-2') \gset
select test.login(:'alex', 'alex@example.com');
select test.fails(format('select public.review_task(%L, false, %L, %s, %L)', :'occ2', '   ', :'r1', 'key-return-0'), 'VALIDATION', 'returning needs a reason');
select version as r2, status as r2status from public.review_task(:'occ2', false, 'Missed step two', :'r1', 'key-return-1') \gset
select test.eq(:'r2status', 'returned', 'task returned with feedback');
select test.login(:'samdevice', null, true);
select test.eq((public.wallet_summary(:'sam_m') ->> 'pending')::int, 0, 'returned task leaves pending');
select status as r3status from public.submit_task(:'occ2', :'r2', '{true,true}', 'Fixed', 'key-submit-3') \gset
select test.eq(:'r3status', 'submitted', 'returned task can be resubmitted');
select test.eq((select array_agg(status order by created_at)::text from public.task_events where occurrence_id = :'occ2'), '{submitted,returned,submitted}', 'history is preserved');

-- Recurrence
select test.login(:'alex', 'alex@example.com');
select public.assign_task(:'fam', :'tpl', :'jordan_m', 'daily', (now() at time zone 'America/Chicago')::date) as daily \gset
select count(*) as first_count from public.list_occurrences(:'fam', (now() at time zone 'America/Chicago')::date, (now() at time zone 'America/Chicago')::date + 6) where assignment_id = :'daily' \gset
select count(*) as second_count from public.list_occurrences(:'fam', (now() at time zone 'America/Chicago')::date, (now() at time zone 'America/Chicago')::date + 6) where assignment_id = :'daily' \gset
select test.eq(:first_count, 7, 'daily task makes one occurrence per local day');
select test.eq(:second_count, 7, 'listing again does not duplicate');
select public.assign_task(:'fam', :'tpl', :'jordan_m', 'weekly', (now() at time zone 'America/Chicago')::date) as weekly \gset
select test.eq((select count(*) from public.list_occurrences(:'fam', (now() at time zone 'America/Chicago')::date, (now() at time zone 'America/Chicago')::date + 20) where assignment_id = :'weekly')::int, 3, 'weekly task repeats every 7 days');

-- ===== Rewards (sections 10 and 11) =====
select test.login(:'samdevice', null, true);
select test.eq((select count(*) from public.rewards where adults_only)::int, 0, 'adult rewards never reach child profiles');
select id as gaming, cost as gaming_cost from public.rewards where name = 'Extra 30 minutes gaming' \gset
select id as red1, version as red1v from public.request_redemption(:'gaming', :'gaming_cost', 'key-redeem-1') \gset
select test.eq((public.wallet_summary(:'sam_m') ->> 'reserved')::int, 100, 'request reserves points');
select test.fails(format('select public.request_redemption(%L, %s, %L)', :'gaming', :'gaming_cost', 'key-redeem-2'), 'INSUFFICIENT_POINTS', 'reserved points cannot be spent twice');
select test.fails(format('select public.request_redemption(%L, 99, %L)', :'gaming', 'key-redeem-3'), 'CONFLICT', 'stale cost is a conflict');

select test.login(:'jordan', 'jordan@example.com');
select version as red1v2 from public.review_redemption(:'red1', true, null, :'red1v', 'key-rr-1') \gset
select test.eq((public.wallet_summary(:'sam_m') ->> 'posted')::int, 0, 'approval debits the points');
select test.eq((public.wallet_summary(:'sam_m') ->> 'reserved')::int, 0, 'and releases the reservation');
select test.eq((public.wallet_summary(:'sam_m') ->> 'lifetimeEarned')::int, 100, 'spending never lowers lifetime earned');
select version as red1v3 from public.fulfill_redemption(:'red1', :'red1v2', 'key-ff-1') \gset
select test.login(:'alex', 'alex@example.com');
select version as red1v4 from public.refund_redemption(:'red1', 'Rained out', :'red1v3', 'key-rf-1') \gset
select test.fails(format('select public.refund_redemption(%L, %L, %s, %L)', :'red1', 'again', :'red1v4', 'key-rf-2'), 'CONFLICT', 'refund happens once');
select test.eq((public.wallet_summary(:'sam_m') ->> 'posted')::int, 100, 'refund returns the points');

-- Cancel releases once
select test.login(:'samdevice', null, true);
select id as red2, version as red2v from public.request_redemption(:'gaming', :'gaming_cost', 'key-redeem-4') \gset
select version as red2v2 from public.cancel_redemption(:'red2', :'red2v', 'key-cancel-1') \gset
select test.fails(format('select public.cancel_redemption(%L, %s, %L)', :'red2', :'red2v2', 'key-cancel-2'), 'CONFLICT', 'cancel releases once');
select test.eq((select count(*) from public.point_events where source_id = 'release:' || :'red2')::int, 1, 'exactly one release');
select test.eq((public.wallet_summary(:'sam_m') ->> 'reserved')::int, 0, 'nothing left on hold');

-- Couples packs are refused on a family board
select test.login(:'alex', 'alex@example.com');
select test.fails(format('select public.save_reward(%L, null, %L, %L, %L, 100, null, false, null, %L, %L)', :'fam', 'Pack reward', '', 'custom', '', 'couplesAfterDark'), 'FORBIDDEN', 'reward packs are refused outside enabled couple boards');

-- ===== Isolation (section 24) =====
select test.login(:'morgan', 'morgan@example.com');
select public.create_household('Morgan Goals', 'individual', 'UTC', 'Morgan') as solo \gset
select test.eq((select count(*) from public.households)::int, 1, 'each person sees only their own boards');
select test.eq((select count(*) from public.task_occurrences where household_id = :'fam')::int, 0, 'other boards'' tasks are invisible');
select test.eq((select count(*) from public.point_events where household_id = :'fam')::int, 0, 'other boards'' ledgers are invisible');
select test.fails(format('select public.review_task(%L, true, null, 1, %L)', :'occ', 'key-x-0001'), 'NOT_FOUND', 'guessed task id from another board is not found');
select test.fails(format('select public.wallet_summary(%L)', :'sam_m'), 'NOT_FOUND', 'guessed wallet id from another board is not found');
select test.fails(format('select public.list_occurrences(%L, current_date, current_date)', :'fam'), 'NOT_FOUND', 'cannot list another board');

-- Individual boards self-approve automatically
select public.save_task_template(:'solo', null, 'Morning run', '', 'fitness', 50, null, 'autoApprove') as run_tpl \gset
select id as morgan_m from public.memberships where household_id = :'solo' \gset
select public.assign_task(:'solo', :'run_tpl', :'morgan_m', 'once', current_date) as run_asg \gset
select id as run_occ from public.list_occurrences(:'solo', current_date, current_date) where assignment_id = :'run_asg' \gset
select status as run_status from public.submit_task(:'run_occ', 1, '{}', null, 'key-run-1') \gset
select test.eq(:'run_status', 'approved', 'auto-approve posts in the same transaction');
select test.eq((public.wallet_summary(:'morgan_m') ->> 'posted')::int, 50, 'auto-approved points are available');

-- ===== Membership changes =====
select test.login(:'alex', 'alex@example.com');
select public.remove_member(:'jordan_m');
select test.login(:'jordan', 'jordan@example.com');
select test.fails(format('select public.list_occurrences(%L, current_date, current_date)', :'fam'), 'NOT_FOUND', 'removed member loses access immediately');
select test.eq((select count(*) from public.memberships)::int, 0, 'removed member sees no member list');

select test.login(:'morgan', 'morgan@example.com');
select public.leave_all_boards();
select test.eq((select count(*) from public.households)::int, 0, 'deleting the account closes their boards');

reset role;
\echo 'ALL BACKEND TESTS PASSED'
