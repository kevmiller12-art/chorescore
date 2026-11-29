-- Chore Score operations (blueprint section 23). The only way clients change data.
-- Every function: authenticate, check membership and role, validate, check version, idempotency, then write.

-- ---------------------------------------------------------------------------------------------------------
-- Households, membership, invitations, child profiles
-- ---------------------------------------------------------------------------------------------------------

create function public.create_household(p_name text, p_mode text, p_time_zone text, p_owner_name text,
                                        p_include_starters boolean default true)
returns uuid language plpgsql security definer set search_path = '' as $$
declare h uuid; m uuid; v_name text := btrim(p_name); v_owner text := btrim(p_owner_name);
begin
  if auth.uid() is null then perform private.fail('UNAUTHENTICATED', 'Please sign in again.'); end if;
  if coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false) then
    perform private.fail('FORBIDDEN', 'Sign in with Apple or email to create a board.');
  end if;
  if v_name is null or char_length(v_name) not between 1 and 60 then perform private.fail('VALIDATION', 'Give your board a name.'); end if;
  if v_owner is null or char_length(v_owner) not between 1 and 40 then perform private.fail('VALIDATION', 'Add your name.'); end if;
  if p_mode not in ('family', 'couple', 'individual') then perform private.fail('VALIDATION', 'Choose a board type.'); end if;
  if not exists (select 1 from pg_catalog.pg_timezone_names where pg_timezone_names.name = p_time_zone) then
    perform private.fail('VALIDATION', 'Choose a valid time zone.');
  end if;
  if (select count(*) from public.memberships where profile_id = auth.uid() and is_active) >= 10 then
    perform private.fail('RATE_LIMITED', 'You''re on a lot of boards already.');
  end if;
  insert into public.households (name, mode, time_zone, self_approval_allowed)
  values (v_name, p_mode, p_time_zone, p_mode = 'individual') returning id into h;
  insert into public.memberships (household_id, profile_id, display_name, role, avatar_symbol)
  values (h, auth.uid(), v_owner, 'owner', 'star.circle.fill') returning id into m;
  if p_include_starters then perform private.seed_starters(h, p_mode); end if;
  perform private.audit(h, m, 'household.create', h::text);
  return h;
end $$;

create function public.update_approval_settings(p_household uuid, p_adults_can_approve boolean, p_self_approval_allowed boolean)
returns void language plpgsql security definer set search_path = '' as $$
declare me public.memberships := private.me(p_household);
begin
  if me.role <> 'owner' then perform private.fail('FORBIDDEN', 'Only the board owner can change approval rules.'); end if;
  update public.households set adults_can_approve = p_adults_can_approve, self_approval_allowed = p_self_approval_allowed
   where id = p_household;
  perform private.audit(p_household, me.id, 'household.approval_settings', p_household::text);
end $$;

-- Returns the raw invite token once. Only its hash is stored.
create function public.create_invitation(p_household uuid, p_email text, p_role text)
returns text language plpgsql security definer set search_path = '' as $$
declare me public.memberships := private.me(p_household); token text; v_email text := lower(btrim(p_email));
begin
  if not private.is_admin(me.role) then perform private.fail('FORBIDDEN', 'Only admins can invite people.'); end if;
  if p_role not in ('adult', 'coAdmin') then perform private.fail('VALIDATION', 'Invitations are for adults. Add children as managed profiles.'); end if;
  if v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' or char_length(v_email) > 254 then perform private.fail('VALIDATION', 'Enter a valid email address.'); end if;
  if (select count(*) from public.invitations where household_id = p_household and created_at > now() - interval '1 day') >= 20 then
    perform private.fail('RATE_LIMITED', 'That''s a lot of invites today. Try again tomorrow.');
  end if;
  -- Let an expired invite for the same email be replaced.
  update public.invitations set revoked_at = now()
   where household_id = p_household and invitations.email = v_email
     and accepted_at is null and revoked_at is null and expires_at <= now();
  if exists (select 1 from public.invitations where household_id = p_household and invitations.email = v_email
               and accepted_at is null and revoked_at is null) then
    perform private.fail('CONFLICT', 'There''s already an open invite for that email.');
  end if;
  token := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
  insert into public.invitations (household_id, email, role, token_hash, created_by, expires_at)
  values (p_household, v_email, p_role, encode(sha256(convert_to(token, 'utf8')), 'hex'), me.id, now() + interval '7 days');
  perform private.audit(p_household, me.id, 'invitation.create', v_email);
  return token;
end $$;

create function public.accept_invitation(p_token text, p_display_name text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare inv public.invitations; m uuid; v_email text := lower(auth.jwt() ->> 'email'); v_name text := btrim(p_display_name);
begin
  if auth.uid() is null then perform private.fail('UNAUTHENTICATED', 'Please sign in again.'); end if;
  select * into inv from public.invitations
   where token_hash = encode(sha256(convert_to(coalesce(p_token, ''), 'utf8')), 'hex') for update;
  if not found or inv.revoked_at is not null then perform private.fail('NOT_FOUND', 'That invite isn''t valid.'); end if;
  if inv.accepted_at is not null then perform private.fail('CONFLICT', 'That invite was already used.'); end if;
  if inv.expires_at <= now() then perform private.fail('EXPIRED', 'That invite has expired. Ask for a new one.'); end if;
  -- Bound to the invited, verified email: a forwarded link doesn't work for anyone else.
  if v_email is null or v_email <> inv.email then
    perform private.fail('FORBIDDEN', 'This invite was sent to a different email address.');
  end if;
  if v_name is null or char_length(v_name) not between 1 and 40 then perform private.fail('VALIDATION', 'Add your name.'); end if;
  if exists (select 1 from public.memberships where household_id = inv.household_id and profile_id = auth.uid() and is_active) then
    perform private.fail('CONFLICT', 'You''re already on this board.');
  end if;
  insert into public.memberships (household_id, profile_id, display_name, role, avatar_symbol)
  values (inv.household_id, auth.uid(), v_name, inv.role, 'bolt.circle.fill') returning id into m;
  update public.invitations set accepted_at = now() where id = inv.id;
  perform private.audit(inv.household_id, m, 'invitation.accept', inv.id::text);
  return inv.household_id;
end $$;

create function public.revoke_invitation(p_invitation uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare inv public.invitations; me public.memberships;
begin
  select * into inv from public.invitations where id = p_invitation;
  if not found then perform private.fail('NOT_FOUND', 'We couldn''t find that invite.'); end if;
  me := private.me(inv.household_id);
  if not private.is_admin(me.role) then perform private.fail('FORBIDDEN', 'Only admins can manage invites.'); end if;
  update public.invitations set revoked_at = now() where id = inv.id and revoked_at is null;
  perform private.audit(inv.household_id, me.id, 'invitation.revoke', inv.id::text);
end $$;

create function public.add_child_profile(p_household uuid, p_display_name text, p_age_band text, p_guardian_consent boolean)
returns uuid language plpgsql security definer set search_path = '' as $$
declare me public.memberships := private.me(p_household); h public.households; c uuid; v_name text := btrim(p_display_name);
begin
  select * into h from public.households where id = p_household;
  if not private.is_admin(me.role) or h.mode <> 'family' then
    perform private.fail('FORBIDDEN', 'Only a parent or guardian on a family board can add child profiles.');
  end if;
  if not coalesce(p_guardian_consent, false) then perform private.fail('VALIDATION', 'A parent or guardian needs to give consent first.'); end if;
  if v_name is null or char_length(v_name) not between 1 and 24 then perform private.fail('VALIDATION', 'Use a first name or nickname, up to 24 characters.'); end if;
  if p_age_band not in ('under8', 'age8to12', 'teen') then perform private.fail('VALIDATION', 'Choose an age range.'); end if;
  insert into public.memberships (household_id, display_name, role, age_band, consent_recorded_at, avatar_symbol)
  values (p_household, v_name, 'child', p_age_band, now(), 'face.smiling') returning id into c;
  insert into public.guardian_links (guardian_membership_id, child_membership_id) values (me.id, c);
  perform private.audit(p_household, me.id, 'member.child_create', c::text);
  return c;
end $$;

-- A guardian creates a short-lived code; the child's device signs in anonymously and redeems it.
create function public.create_child_pairing_code(p_child uuid)
returns text language plpgsql security definer set search_path = '' as $$
declare child public.memberships; me public.memberships; code text;
begin
  select * into child from public.memberships where id = p_child and role = 'child' and is_active;
  if not found then perform private.fail('NOT_FOUND', 'We couldn''t find that profile.'); end if;
  me := private.me(child.household_id);
  if not exists (select 1 from public.guardian_links where guardian_membership_id = me.id and child_membership_id = child.id)
     and me.role <> 'owner' then
    perform private.fail('FORBIDDEN', 'Only a guardian can connect a child''s device.');
  end if;
  code := lpad(((('x' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 12))::bit(48)::bigint) % 100000000)::text, 8, '0');
  insert into private.child_pairing_codes (code_hash, child_membership_id, created_by, expires_at)
  values (encode(sha256(convert_to(code, 'utf8')), 'hex'), child.id, me.id, now() + interval '15 minutes');
  perform private.audit(child.household_id, me.id, 'member.child_pairing_code', child.id::text);
  return code;
end $$;

create function public.redeem_child_pairing_code(p_code text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare pc private.child_pairing_codes; child public.memberships;
begin
  if auth.uid() is null then perform private.fail('UNAUTHENTICATED', 'Please sign in again.'); end if;
  if not coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false) then
    perform private.fail('FORBIDDEN', 'Child devices connect with a code, not an adult account.');
  end if;
  select * into pc from private.child_pairing_codes
   where code_hash = encode(sha256(convert_to(coalesce(p_code, ''), 'utf8')), 'hex') for update;
  if not found or pc.used_at is not null then perform private.fail('NOT_FOUND', 'That code isn''t valid.'); end if;
  if pc.expires_at <= now() then perform private.fail('EXPIRED', 'That code has expired. Ask for a new one.'); end if;
  select * into child from public.memberships where id = pc.child_membership_id and is_active for update;
  if not found then perform private.fail('NOT_FOUND', 'That code isn''t valid.'); end if;
  if exists (select 1 from public.memberships where profile_id = auth.uid() and is_active) then
    perform private.fail('CONFLICT', 'This device is already connected.');
  end if;
  -- One device per child profile: pairing again moves the profile to the new device.
  update public.memberships set profile_id = auth.uid() where id = child.id;
  update private.child_pairing_codes set used_at = now() where code_hash = pc.code_hash;
  perform private.audit(child.household_id, pc.created_by, 'member.child_paired', child.id::text);
  return child.household_id;
end $$;

create function public.remove_member(p_member uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare target public.memberships; me public.memberships;
begin
  select * into target from public.memberships where id = p_member and is_active;
  if not found then perform private.fail('NOT_FOUND', 'We couldn''t find that member.'); end if;
  me := private.me(target.household_id);
  if not private.is_admin(me.role) then perform private.fail('FORBIDDEN', 'Only admins can remove members.'); end if;
  if target.role = 'owner' then perform private.fail('FORBIDDEN', 'Transfer ownership before removing the owner.'); end if;
  if target.id = me.id then perform private.fail('VALIDATION', 'You can''t remove yourself here.'); end if;
  if me.role = 'coAdmin' and target.role = 'coAdmin' then perform private.fail('FORBIDDEN', 'Only the owner can remove a co-admin.'); end if;
  update public.memberships set is_active = false where id = target.id;
  update public.task_occurrences set status = 'canceled', version = version + 1
   where assignee_id = target.id and status in ('assigned', 'returned', 'submitted');
  update public.task_assignments set is_active = false where assignee_id = target.id;
  -- Release any reward points still on hold.
  perform private.release_reservation(r, me.id) from public.redemptions r where r.member_id = target.id and r.status = 'requested';
  update public.redemptions set status = 'canceled', decided_at = now(), decider_id = me.id, version = version + 1
   where member_id = target.id and status = 'requested';
  perform private.audit(target.household_id, me.id, 'member.remove', target.id::text);
end $$;

-- ---------------------------------------------------------------------------------------------------------
-- Tasks
-- ---------------------------------------------------------------------------------------------------------

create function public.save_task_template(p_household uuid, p_id uuid, p_title text, p_details text, p_category text,
                                          p_points int, p_checklist text[], p_approval_policy text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare me public.memberships := private.me(p_household); v_id uuid; v_title text := btrim(p_title);
        v_checklist text[] := array(select btrim(x) from unnest(coalesce(p_checklist, '{}')) x where btrim(x) <> '');
begin
  if not private.is_admin(me.role) then perform private.fail('FORBIDDEN', 'Only admins can create or edit tasks.'); end if;
  if v_title is null or char_length(v_title) not between 1 and 80 then perform private.fail('VALIDATION', 'Give the task a short title.'); end if;
  if p_points is null or p_points not between 1 and 5000 then perform private.fail('VALIDATION', 'Points must be between 1 and 5,000.'); end if;
  if p_approval_policy not in ('requiresApproval', 'autoApprove') then perform private.fail('VALIDATION', 'Choose an approval rule.'); end if;
  if cardinality(v_checklist) > 20 then perform private.fail('VALIDATION', 'Keep the checklist to 20 steps.'); end if;
  if p_id is null then
    insert into public.task_templates (household_id, title, details, category, default_points, checklist, approval_policy)
    values (p_household, v_title, coalesce(p_details, ''), p_category, p_points, v_checklist, p_approval_policy) returning task_templates.id into v_id;
  else
    update public.task_templates set title = v_title, details = coalesce(p_details, ''), category = p_category,
           default_points = p_points, checklist = v_checklist, approval_policy = p_approval_policy
     where task_templates.id = p_id and household_id = p_household returning task_templates.id into v_id;
    if v_id is null then perform private.fail('NOT_FOUND', 'We couldn''t find that task.'); end if;
  end if;
  perform private.audit(p_household, me.id, 'task_template.save', v_id::text);
  return v_id;
end $$;

create function public.assign_task(p_household uuid, p_template uuid, p_assignee uuid, p_recurrence text,
                                   p_start_date date, p_points_override int default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare me public.memberships := private.me(p_household); a uuid;
begin
  if not private.is_admin(me.role) then perform private.fail('FORBIDDEN', 'Only admins can assign tasks.'); end if;
  if not exists (select 1 from public.task_templates where id = p_template and household_id = p_household and is_active) then
    perform private.fail('NOT_FOUND', 'We couldn''t find that task.');
  end if;
  if not exists (select 1 from public.memberships where id = p_assignee and household_id = p_household and is_active) then
    perform private.fail('NOT_FOUND', 'We couldn''t find that member.');
  end if;
  if p_recurrence not in ('once', 'daily', 'weekly') then perform private.fail('VALIDATION', 'Choose how often it repeats.'); end if;
  if p_points_override is not null and p_points_override not between 1 and 5000 then
    perform private.fail('VALIDATION', 'Points must be between 1 and 5,000.');
  end if;
  insert into public.task_assignments (household_id, template_id, assignee_id, recurrence, start_date, points_override, created_by)
  values (p_household, p_template, p_assignee, p_recurrence, p_start_date, p_points_override, me.id) returning id into a;
  perform private.materialize(p_household, p_start_date, p_start_date);
  if p_assignee <> me.id then perform private.notify(p_assignee, 'You have a new task on the board.'); end if;
  perform private.audit(p_household, me.id, 'task.assign', a::text);
  return a;
end $$;

-- Materializes the window, then returns what the caller may see (admins: everything; others: their own).
create function public.list_occurrences(p_household uuid, p_from date, p_to date)
returns setof public.task_occurrences language plpgsql security definer set search_path = '' as $$
declare me public.memberships := private.me(p_household);
begin
  perform private.materialize(p_household, p_from, p_to);
  return query
    select o.* from public.task_occurrences o
     where o.household_id = p_household
       and (private.is_admin(me.role) or o.assignee_id = me.id)
       and (o.status in ('submitted', 'returned') or o.local_date between p_from and p_to)
     order by o.due_at, o.title;
end $$;

create function public.submit_task(p_occurrence uuid, p_expected_version int, p_checklist_done boolean[], p_note text,
                                   p_idempotency_key text)
returns public.task_occurrences language plpgsql security definer set search_path = '' as $$
declare o public.task_occurrences; me public.memberships; prev uuid; v_note text := nullif(btrim(p_note), '');
        h text := p_occurrence || '|' || p_expected_version || '|' || coalesce(p_checklist_done::text, '') || '|' || coalesce(p_note, '');
begin
  prev := private.replay('submit_task', p_idempotency_key, h);
  if prev is not null then return private.visible_occurrence(prev, false); end if;
  o := private.visible_occurrence(p_occurrence, true);
  me := private.me(o.household_id);
  if o.assignee_id <> me.id then perform private.fail('FORBIDDEN', 'Only the assigned member can submit this task.'); end if;
  if o.status not in ('assigned', 'returned') then perform private.fail('CONFLICT', 'This task can''t be submitted right now.'); end if;
  if o.version <> p_expected_version then perform private.fail('CONFLICT', 'This task changed. Refresh and try again.'); end if;
  if char_length(v_note) > 280 then perform private.fail('VALIDATION', 'Keep the note under 280 characters.'); end if;
  if coalesce(cardinality(p_checklist_done), 0) <> jsonb_array_length(o.checklist) then
    perform private.fail('VALIDATION', 'The checklist doesn''t match this task.');
  end if;
  if false = any(coalesce(p_checklist_done, '{}')) then perform private.fail('VALIDATION', 'Finish the checklist before submitting.'); end if;

  update public.task_occurrences
     set status = 'submitted', submitted_at = now(), note = v_note, return_reason = null, version = version + 1,
         checklist = (select coalesce(jsonb_agg(jsonb_set(item, '{done}', 'true') order by ord), '[]')
                        from jsonb_array_elements(o.checklist) with ordinality as x(item, ord))
   where id = o.id returning * into o;
  perform private.log_task(o, me.id, v_note);

  if o.approval_policy = 'autoApprove' then
    o := private.approve_occurrence(o, me, true);
  else
    perform private.notify(r.id, 'A task is ready for review.')
       from public.memberships r
      where r.household_id = o.household_id and r.is_active and r.id <> o.assignee_id and private.can_review(r, o.assignee_id);
  end if;
  perform private.remember('submit_task', p_idempotency_key, h, o.id);
  return o;
end $$;

create function public.review_task(p_occurrence uuid, p_approve boolean, p_reason text, p_expected_version int,
                                   p_idempotency_key text)
returns public.task_occurrences language plpgsql security definer set search_path = '' as $$
declare o public.task_occurrences; me public.memberships; prev uuid; reason text := nullif(btrim(p_reason), '');
        h text := p_occurrence || '|' || p_approve || '|' || coalesce(p_reason, '') || '|' || p_expected_version;
begin
  prev := private.replay('review_task', p_idempotency_key, h);
  if prev is not null then return private.visible_occurrence(prev, false); end if;
  o := private.visible_occurrence(p_occurrence, true);
  me := private.me(o.household_id);
  if not private.can_review(me, o.assignee_id) then
    perform private.fail('FORBIDDEN', case when me.id = o.assignee_id then 'Someone else needs to approve your task.'
                                           else 'You can''t review this task.' end);
  end if;
  if o.status <> 'submitted' then perform private.fail('CONFLICT', 'This task was already reviewed.'); end if;
  if o.version <> p_expected_version then perform private.fail('CONFLICT', 'This task changed. Refresh and try again.'); end if;

  if p_approve then
    o := private.approve_occurrence(o, me, false);
  else
    if reason is null or char_length(reason) > 280 then perform private.fail('VALIDATION', 'Add a short, helpful reason.'); end if;
    update public.task_occurrences
       set status = 'returned', return_reason = reason, reviewed_at = now(), reviewer_id = me.id, version = version + 1,
           checklist = (select coalesce(jsonb_agg(jsonb_set(item, '{done}', 'false') order by ord), '[]')
                          from jsonb_array_elements(o.checklist) with ordinality as x(item, ord))
     where id = o.id returning * into o;
    perform private.log_task(o, me.id, reason);
    perform private.notify(o.assignee_id, 'Almost there. Check the feedback and try again.');
    perform private.audit(o.household_id, me.id, 'task.return', o.id::text);
  end if;
  perform private.remember('review_task', p_idempotency_key, h, o.id);
  return o;
end $$;

create function public.cancel_task(p_occurrence uuid, p_expected_version int)
returns public.task_occurrences language plpgsql security definer set search_path = '' as $$
declare o public.task_occurrences; me public.memberships;
begin
  o := private.visible_occurrence(p_occurrence, true);
  me := private.me(o.household_id);
  if not private.is_admin(me.role) then perform private.fail('FORBIDDEN', 'Only admins can cancel tasks.'); end if;
  if o.status not in ('assigned', 'returned') then perform private.fail('CONFLICT', 'Only open tasks can be canceled.'); end if;
  if o.version <> p_expected_version then perform private.fail('CONFLICT', 'This task changed. Refresh and try again.'); end if;
  update public.task_occurrences set status = 'canceled', version = version + 1 where id = o.id returning * into o;
  perform private.log_task(o, me.id, null);
  perform private.audit(o.household_id, me.id, 'task.cancel', o.id::text);
  return o;
end $$;

-- ---------------------------------------------------------------------------------------------------------
-- Wallet
-- ---------------------------------------------------------------------------------------------------------

create function public.wallet_summary(p_member uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare target public.memberships; me public.memberships;
begin
  select * into target from public.memberships where id = p_member;
  if not found then perform private.fail('NOT_FOUND', 'We couldn''t find that wallet.'); end if;
  select * into me from public.memberships where household_id = target.household_id and profile_id = auth.uid() and is_active;
  if not found then perform private.fail('NOT_FOUND', 'We couldn''t find that wallet.'); end if;
  if me.id <> target.id and not private.is_admin(me.role) then perform private.fail('FORBIDDEN', 'You can only see your own wallet.'); end if;
  return private.summary(target.id);
end $$;

create function public.adjust_points(p_member uuid, p_delta int, p_reason text, p_idempotency_key text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare target public.memberships; me public.memberships; prev uuid; s jsonb; e uuid := gen_random_uuid();
        reason text := nullif(btrim(p_reason), ''); h text := p_member || '|' || p_delta || '|' || coalesce(p_reason, '');
begin
  prev := private.replay('adjust_points', p_idempotency_key, h);
  if prev is not null then return private.summary(p_member); end if;
  select * into target from public.memberships where id = p_member and is_active;
  if not found then perform private.fail('NOT_FOUND', 'We couldn''t find that member.'); end if;
  me := private.me(target.household_id);
  if not private.is_admin(me.role) then perform private.fail('FORBIDDEN', 'Only admins can adjust points.'); end if;
  if p_delta is null or p_delta = 0 or abs(p_delta) > 10000 then perform private.fail('VALIDATION', 'Adjustments must be between 1 and 10,000 points.'); end if;
  if reason is null then perform private.fail('VALIDATION', 'Add a reason for the adjustment.'); end if;
  perform private.lock_wallet(target.id);
  s := private.summary(target.id);
  if (s->>'posted')::int - (s->>'reserved')::int + p_delta < 0 then
    perform private.fail('INSUFFICIENT_POINTS', 'That would take the balance below what''s available.');
  end if;
  perform private.append_point_event(target.household_id, target.id, 'adjustment', p_delta, 0, 'adjust:' || e, me.id, reason);
  perform private.audit(target.household_id, me.id, 'points.adjust', target.id::text);
  perform private.remember('adjust_points', p_idempotency_key, h, e);
  return private.summary(target.id);
end $$;

-- ---------------------------------------------------------------------------------------------------------
-- Rewards and redemptions
-- ---------------------------------------------------------------------------------------------------------

create function public.save_reward(p_household uuid, p_id uuid, p_name text, p_details text, p_category text, p_cost int,
                                   p_eligible_member_ids uuid[], p_adults_only boolean, p_quantity int,
                                   p_fulfillment_notes text, p_pack text default null, p_offered_by uuid default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare me public.memberships := private.me(p_household); h public.households; v_id uuid; v_name text := btrim(p_name);
        v_adults_only boolean := coalesce(p_adults_only, false);
begin
  if not private.is_admin(me.role) then perform private.fail('FORBIDDEN', 'Only admins can create or edit rewards.'); end if;
  if v_name is null or char_length(v_name) not between 1 and 80 then perform private.fail('VALIDATION', 'Give the reward a short name.'); end if;
  if p_cost is null or p_cost not between 1 and 100000 then perform private.fail('VALIDATION', 'Cost must be between 1 and 100,000 points.'); end if;
  if p_quantity is not null and p_quantity < 0 then perform private.fail('VALIDATION', 'Quantity can''t be negative.'); end if;
  if p_pack is not null then
    select * into h from public.households where households.id = p_household;
    if h.mode <> 'couple' or not (p_pack = any(h.enabled_packs)) then
      perform private.fail('FORBIDDEN', 'That reward pack isn''t available on this board.');
    end if;
    v_adults_only := true;
  end if;
  if p_offered_by is not null and not exists (select 1 from public.memberships where memberships.id = p_offered_by
       and household_id = p_household and is_active and role <> 'child') then
    perform private.fail('VALIDATION', 'Only an adult on this board can offer a partner reward.');
  end if;
  if p_eligible_member_ids is not null and exists (select 1 from unnest(p_eligible_member_ids) x
       where not exists (select 1 from public.memberships where memberships.id = x and household_id = p_household)) then
    perform private.fail('VALIDATION', 'Choose members from this board.');
  end if;
  if p_id is null then
    insert into public.rewards (household_id, name, details, category, cost, eligible_member_ids, adults_only,
                                quantity_remaining, fulfillment_notes, pack, offered_by_member_id)
    values (p_household, v_name, coalesce(p_details, ''), p_category, p_cost, p_eligible_member_ids, v_adults_only, p_quantity,
            coalesce(p_fulfillment_notes, ''), p_pack, p_offered_by) returning rewards.id into v_id;
  else
    update public.rewards set name = v_name, details = coalesce(p_details, ''), category = p_category, cost = p_cost,
           eligible_member_ids = p_eligible_member_ids, adults_only = v_adults_only, quantity_remaining = p_quantity,
           fulfillment_notes = coalesce(p_fulfillment_notes, ''), pack = p_pack, offered_by_member_id = p_offered_by,
           version = version + 1
     where rewards.id = p_id and household_id = p_household returning rewards.id into v_id;
    if v_id is null then perform private.fail('NOT_FOUND', 'We couldn''t find that reward.'); end if;
  end if;
  perform private.audit(p_household, me.id, 'reward.save', v_id::text);
  return v_id;
end $$;

create function public.archive_reward(p_reward uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare r public.rewards; me public.memberships;
begin
  select * into r from public.rewards where id = p_reward;
  if not found then perform private.fail('NOT_FOUND', 'We couldn''t find that reward.'); end if;
  me := private.me(r.household_id);
  if not private.is_admin(me.role) then perform private.fail('FORBIDDEN', 'Only admins can remove rewards.'); end if;
  update public.rewards set is_active = false, version = version + 1 where id = r.id;
  perform private.audit(r.household_id, me.id, 'reward.archive', r.id::text);
end $$;

create function public.request_redemption(p_reward uuid, p_expected_cost int, p_idempotency_key text)
returns public.redemptions language plpgsql security definer set search_path = '' as $$
declare r public.rewards; me public.memberships; red public.redemptions; prev uuid; s jsonb;
        h text := p_reward || '|' || p_expected_cost;
begin
  prev := private.replay('request_redemption', p_idempotency_key, h);
  if prev is not null then return private.visible_redemption(prev); end if;
  select * into r from public.rewards where id = p_reward for update;
  if not found then perform private.fail('NOT_FOUND', 'We couldn''t find that reward.'); end if;
  select * into me from public.memberships where household_id = r.household_id and profile_id = auth.uid() and is_active;
  if not found then perform private.fail('NOT_FOUND', 'We couldn''t find that reward.'); end if;
  if not private.reward_eligible(r, me) then perform private.fail('FORBIDDEN', 'This reward isn''t available to you.'); end if;
  if r.cost <> p_expected_cost then perform private.fail('CONFLICT', format('The cost of this reward changed to %s points.', r.cost)); end if;
  if r.quantity_remaining is not null and r.quantity_remaining <= 0 then perform private.fail('CONFLICT', 'This reward is all claimed for now.'); end if;

  perform private.lock_wallet(me.id);
  s := private.summary(me.id);
  if (s->>'posted')::int - (s->>'reserved')::int < r.cost then
    perform private.fail('INSUFFICIENT_POINTS', format('You need %s more points for this one. Keep going.',
                                                       r.cost - ((s->>'posted')::int - (s->>'reserved')::int)));
  end if;
  insert into public.redemptions (household_id, reward_id, member_id, reward_name, cost_snapshot, status)
  values (r.household_id, r.id, me.id, r.name, r.cost, 'requested') returning * into red;
  update public.rewards set quantity_remaining = quantity_remaining - 1 where id = r.id and quantity_remaining is not null;
  perform private.append_point_event(r.household_id, me.id, 'reserve', 0, r.cost, 'reserve:' || red.id, me.id, r.name);
  -- Partner offers go to the partner who offered them; everything else to the usual reviewers.
  if r.offered_by_member_id is not null then
    perform private.notify(r.offered_by_member_id, 'A reward request is waiting for you.');
  else
    perform private.notify(m.id, 'A reward request is waiting for you.')
       from public.memberships m
      where m.household_id = r.household_id and m.is_active and m.id <> me.id and private.can_review(m, me.id);
  end if;
  perform private.audit(r.household_id, me.id, 'redemption.request', red.id::text);
  perform private.remember('request_redemption', p_idempotency_key, h, red.id);
  return red;
end $$;

create function private.can_decide_redemption(me public.memberships, red public.redemptions) returns boolean
language plpgsql stable security definer set search_path = '' as $$
declare offered_by uuid;
begin
  select offered_by_member_id into offered_by from public.rewards where id = red.reward_id;
  if offered_by is not null then return me.id = offered_by and me.id <> red.member_id; end if;
  return private.can_review(me, red.member_id);
end $$;

create function public.review_redemption(p_redemption uuid, p_approve boolean, p_note text, p_expected_version int,
                                         p_idempotency_key text)
returns public.redemptions language plpgsql security definer set search_path = '' as $$
declare red public.redemptions; me public.memberships; prev uuid;
        h text := p_redemption || '|' || p_approve || '|' || p_expected_version || '|' || coalesce(p_note, '');
begin
  prev := private.replay('review_redemption', p_idempotency_key, h);
  if prev is not null then return private.visible_redemption(prev); end if;
  red := private.visible_redemption(p_redemption);
  me := private.me(red.household_id);
  if not private.can_decide_redemption(me, red) then perform private.fail('FORBIDDEN', 'You can''t review this request.'); end if;
  if red.status <> 'requested' then perform private.fail('CONFLICT', 'This request was already decided.'); end if;
  if red.version <> p_expected_version then perform private.fail('CONFLICT', 'This request changed. Refresh and try again.'); end if;
  perform private.lock_wallet(red.member_id);
  if p_approve then
    -- Debit and release the reservation in one event.
    perform private.append_point_event(red.household_id, red.member_id, 'redeem', -red.cost_snapshot, -red.cost_snapshot,
                                       'redeem:' || red.id, me.id, red.reward_name);
    perform private.notify(red.member_id, 'You earned it. Go enjoy it.');
  else
    perform private.release_reservation(red, me.id);
    perform private.notify(red.member_id, 'Your reward request was declined. Your points are back.');
  end if;
  update public.redemptions
     set status = case when p_approve then 'approved' else 'declined' end, decided_at = now(), decider_id = me.id,
         decision_note = nullif(btrim(p_note), ''), version = version + 1
   where id = red.id returning * into red;
  perform private.audit(red.household_id, me.id, case when p_approve then 'redemption.approve' else 'redemption.decline' end, red.id::text);
  perform private.remember('review_redemption', p_idempotency_key, h, red.id);
  return red;
end $$;

create function public.cancel_redemption(p_redemption uuid, p_expected_version int, p_idempotency_key text)
returns public.redemptions language plpgsql security definer set search_path = '' as $$
declare red public.redemptions; me public.memberships; prev uuid; h text := p_redemption || '|' || p_expected_version;
begin
  prev := private.replay('cancel_redemption', p_idempotency_key, h);
  if prev is not null then return private.visible_redemption(prev); end if;
  red := private.visible_redemption(p_redemption);
  me := private.me(red.household_id);
  if red.member_id <> me.id and not private.is_admin(me.role) then perform private.fail('FORBIDDEN', 'You can''t cancel this request.'); end if;
  if red.status <> 'requested' then perform private.fail('CONFLICT', 'Only pending requests can be canceled.'); end if;
  if red.version <> p_expected_version then perform private.fail('CONFLICT', 'This request changed. Refresh and try again.'); end if;
  perform private.lock_wallet(red.member_id);
  perform private.release_reservation(red, me.id);
  update public.redemptions set status = 'canceled', decided_at = now(), decider_id = me.id, version = version + 1
   where id = red.id returning * into red;
  perform private.audit(red.household_id, me.id, 'redemption.cancel', red.id::text);
  perform private.remember('cancel_redemption', p_idempotency_key, h, red.id);
  return red;
end $$;

create function public.fulfill_redemption(p_redemption uuid, p_expected_version int, p_idempotency_key text)
returns public.redemptions language plpgsql security definer set search_path = '' as $$
declare red public.redemptions; me public.memberships; prev uuid; h text := p_redemption || '|' || p_expected_version;
begin
  prev := private.replay('fulfill_redemption', p_idempotency_key, h);
  if prev is not null then return private.visible_redemption(prev); end if;
  red := private.visible_redemption(p_redemption);
  me := private.me(red.household_id);
  if not private.can_decide_redemption(me, red) then perform private.fail('FORBIDDEN', 'You can''t mark this reward fulfilled.'); end if;
  if red.status <> 'approved' then perform private.fail('CONFLICT', 'Only approved rewards can be marked fulfilled.'); end if;
  if red.version <> p_expected_version then perform private.fail('CONFLICT', 'This request changed. Refresh and try again.'); end if;
  update public.redemptions set status = 'fulfilled', fulfilled_at = now(), version = version + 1
   where id = red.id returning * into red;
  perform private.notify(red.member_id, 'Hard work pays off.');
  perform private.audit(red.household_id, me.id, 'redemption.fulfill', red.id::text);
  perform private.remember('fulfill_redemption', p_idempotency_key, h, red.id);
  return red;
end $$;

create function public.refund_redemption(p_redemption uuid, p_reason text, p_expected_version int, p_idempotency_key text)
returns public.redemptions language plpgsql security definer set search_path = '' as $$
declare red public.redemptions; me public.memberships; prev uuid; reason text := nullif(btrim(p_reason), '');
        h text := p_redemption || '|' || p_expected_version || '|' || coalesce(p_reason, '');
begin
  prev := private.replay('refund_redemption', p_idempotency_key, h);
  if prev is not null then return private.visible_redemption(prev); end if;
  red := private.visible_redemption(p_redemption);
  me := private.me(red.household_id);
  if not private.is_admin(me.role) then perform private.fail('FORBIDDEN', 'Only admins can refund rewards.'); end if;
  if red.status not in ('approved', 'fulfilled') then perform private.fail('CONFLICT', 'Only approved rewards can be refunded.'); end if;
  if red.version <> p_expected_version then perform private.fail('CONFLICT', 'This request changed. Refresh and try again.'); end if;
  if reason is null then perform private.fail('VALIDATION', 'Add a reason for the refund.'); end if;
  perform private.lock_wallet(red.member_id);
  perform private.append_point_event(red.household_id, red.member_id, 'refund', red.cost_snapshot, 0, 'refund:' || red.id, me.id, reason);
  update public.redemptions set status = 'refunded', version = version + 1 where id = red.id returning * into red;
  perform private.notify(red.member_id, 'Your reward was refunded. Your points are back.');
  perform private.audit(red.household_id, me.id, 'redemption.refund', red.id::text);
  perform private.remember('refund_redemption', p_idempotency_key, h, red.id);
  return red;
end $$;

-- ---------------------------------------------------------------------------------------------------------
-- Inbox and account
-- ---------------------------------------------------------------------------------------------------------

create function public.mark_notifications_read()
returns void language sql security definer set search_path = '' as $$
  update public.notifications set read_at = now()
   where read_at is null and member_id in (select id from public.memberships where profile_id = auth.uid())
$$;

-- Leaves every board. An owner's board is closed for everyone (matches the demo; production review pending).
-- The auth account itself is deleted by the delete-account edge function after this succeeds.
create function public.leave_all_boards()
returns void language plpgsql security definer set search_path = '' as $$
declare m public.memberships;
begin
  if auth.uid() is null then perform private.fail('UNAUTHENTICATED', 'Please sign in again.'); end if;
  for m in select * from public.memberships where profile_id = auth.uid() and is_active loop
    if m.role = 'owner' then
      update public.households set is_active = false where id = m.household_id;
      update public.memberships set is_active = false where household_id = m.household_id;
    end if;
    update public.memberships set is_active = false, display_name = 'Former member', profile_id = null where id = m.id;
    perform private.audit(m.household_id, m.id, 'account.delete', m.id::text);
  end loop;
end $$;

-- ---------------------------------------------------------------------------------------------------------
-- Grants: clients may call the public operations above and nothing in private.
-- ---------------------------------------------------------------------------------------------------------

revoke execute on all functions in schema private from public, anon, authenticated;
revoke execute on all functions in schema public from public, anon, authenticated;
grant usage on schema private to authenticated;
-- Needed by row level security policies only.
grant execute on function private.my_memberships(), private.my_households(), private.my_admin_households(),
                          private.reward_eligible(public.rewards, public.memberships), private.is_admin(text)
  to authenticated;
grant execute on all functions in schema public to authenticated;
