#!/usr/bin/env bash
# CI's `supabase start`, with retries.
#
#   bash scripts/ci-supabase-start.sh -x realtime,storage-api,...
#
# On GitHub's runners the first start sometimes dies half way: Docker Hub
# answers "Rate exceeded" to an image pull, or the database container finds
# port 54322 "already in use" by the half-started attempt. Each time the job
# failed and a person reran it (#165, #167, #169 and #170 on 2026-12-01 and
# 12-02). A failed start is now stopped and tried again, up to three times,
# with a wait that gives the registry's limit time to clear. Any other
# failure still fails the job on the third try.
set -u
for attempt in 1 2 3; do
  if supabase start "$@"; then
    exit 0
  fi
  echo "::warning::supabase start failed (attempt $attempt of 3); stopping what started and trying again."
  supabase stop --no-backup >/dev/null 2>&1 || true
  docker ps -aq --filter "label=com.supabase.cli.project" | xargs -r docker rm -f >/dev/null 2>&1 || true
  [ "$attempt" -lt 3 ] && sleep $((attempt * 30))
done
echo "::error::supabase start failed three times."
exit 1
