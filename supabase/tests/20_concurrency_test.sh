#!/usr/bin/env bash
# Two devices at once (blueprint section 27): 8 simultaneous reward requests and 8 simultaneous approvals,
# each on its own database connection. Expects no overspend and exactly one credit.
# Runs after 10_core_loop_test.sql against the same database ($1).
set -euo pipefail
DB="$1"
q() { psql -X -q -t -A -v ON_ERROR_STOP=1 -d "$DB" -c "$1"; }
as_user() { # $1 = sub, $2 = sql
  psql -X -q -t -A -d "$DB" -c "set role authenticated; select set_config('request.jwt.claims', '{\"sub\":\"$1\",\"email\":\"alex@example.com\"}', false);" -c "$2" 2>&1 | tail -1
}
ALEX=00000000-0000-0000-0000-00000000a1ec
FAM=$(q "select id from public.households where name = 'Miller Test Family'")
ALEXM=$(q "select id from public.memberships where household_id = '$FAM' and role = 'owner'")
REWARD=$(q "select id from public.rewards where household_id = '$FAM' and name = 'Afternoon hobby time'")
# Give Alex exactly enough for one request.
q "insert into public.point_events (household_id, member_id, event_type, posted_delta, reserved_delta, source_id, actor_id, memo)
   select '$FAM', '$ALEXM', 'bonus', 500 - coalesce(sum(posted_delta - reserved_delta), 0), 0, 'test:topup', '$ALEXM', 'test'
   from public.point_events where member_id = '$ALEXM'" >/dev/null

for i in $(seq 1 8); do
  as_user $ALEX "select status from public.request_redemption('$REWARD', 500, 'concurrent-req-$i')" > /tmp/cs_req_$i.out &
done
wait
ok=$(cat /tmp/cs_req_*.out | grep -c '^requested$' || true)
avail=$(q "select (private.summary('$ALEXM')->>'posted')::int - (private.summary('$ALEXM')->>'reserved')::int")
[ "$ok" = "1" ] && [ "$avail" = "0" ] || { echo "FAILED concurrent requests: $ok succeeded, available $avail"; cat /tmp/cs_req_*.out; exit 1; }
echo "ok - 8 simultaneous reward requests: exactly 1 succeeded, no overspend"

# 8 simultaneous approvals of the same submission, each with its own key.
TPL=$(q "select id from public.task_templates where household_id = '$FAM' and title = 'Make your bed'")
as_user $ALEX "select public.assign_task('$FAM', '$TPL', '$ALEXM', 'once', current_date + 3)" >/dev/null
OCC=$(as_user $ALEX "select id from public.list_occurrences('$FAM', current_date + 3, current_date + 3) where title = 'Make your bed'")
q "update public.households set self_approval_allowed = true where id = '$FAM'" >/dev/null
V=$(as_user $ALEX "select version from public.submit_task('$OCC', 1, '{}', null, 'concurrent-submit')")
for i in $(seq 1 8); do
  as_user $ALEX "select status from public.review_task('$OCC', true, null, $V, 'concurrent-approve-$i')" > /tmp/cs_apr_$i.out &
done
wait
awards=$(q "select count(*) from public.point_events where source_id = 'award:$OCC'")
ok=$(cat /tmp/cs_apr_*.out | grep -c '^approved$' || true)
[ "$awards" = "1" ] && [ "$ok" = "1" ] || { echo "FAILED concurrent approvals: $ok succeeded, $awards awards"; cat /tmp/cs_apr_*.out; exit 1; }
echo "ok - 8 simultaneous approvals: exactly 1 credit"
rm -f /tmp/cs_req_*.out /tmp/cs_apr_*.out
echo 'CONCURRENCY TESTS PASSED'
