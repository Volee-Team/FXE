#!/usr/bin/env python3
"""watch_age.py NAME HOURS < gh's JSON: how long ago a watch last ran.
LATE past HOURS, and unknown (never "fine") when GitHub gave no answer."""
import datetime as dt, json, sys
name, limit = sys.argv[1], float(sys.argv[2])
try:
    runs = json.load(sys.stdin)
except ValueError:
    sys.exit(print(f"   {name}: (could not read)"))
if not runs:
    sys.exit(print(f"   {name}: LATE, no scheduled run on record"))
at = dt.datetime.fromisoformat(runs[0]["createdAt"].replace("Z", "+00:00"))
hours = (dt.datetime.now(dt.timezone.utc) - at).total_seconds() / 3600
print(f"   {name}: {'LATE, ' if hours > limit else ''}{hours:.0f} hours ago, {runs[0]['conclusion'] or 'still running'}")
