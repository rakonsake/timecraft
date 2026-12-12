#!/bin/bash
# Runs two TimeCraft instances with throwaway data against one sync folder, plus a simulated third device.
# Does not touch your real data (uses TIMECRAFT_SUPPORT_DIR).
set -u
cd "$(dirname "$0")/.."
BIN="build/TimeCraft.app/Contents/MacOS/TimeCraft"
T=/tmp/tc-sync-test
rm -rf "$T"; mkdir -p "$T/A" "$T/B" "$T/sync/TimeCraft Sync"
SYNC="$T/sync/TimeCraft Sync"
CA=11111111-1111-1111-1111-111111111111
CB=22222222-2222-2222-2222-222222222222
seed() { # dir clientID name deviceID
  printf '{"clients":[{"id":"%s","name":"%s","notes":""}]}' "$2" "$3" > "$1/data.json"
  printf '{"folderPath":"%s","deviceID":"%s","hardwareID":"","stamps":{},"offsets":{},"devices":{}}' "$SYNC" "$4" > "$1/sync-state.json"
}
seed "$T/A" $CA "Client A" aaaa
seed "$T/B" $CB "Client B" bbbb
TIMECRAFT_SUPPORT_DIR="$T/A" "$BIN" >"$T/A.log" 2>&1 & PA=$!
sleep 3
TIMECRAFT_SUPPORT_DIR="$T/B" "$BIN" >"$T/B.log" 2>&1 & PB=$!
sleep 20
names() { python3 -c "import json,sys; print(sorted(c['name'] for c in json.load(open(sys.argv[1]))['clients']))" "$1"; }
echo "== step 1: after both start =="
echo "A: $(names $T/A/data.json)"; echo "B: $(names $T/B/data.json)"
ls -la "$SYNC"
# Simulated device C renames Client A and deletes Client B.
NOW=$(python3 -c 'import time; print("%.3f" % (time.time()+1))')
{
  echo '{"app":"TimeCraft","d":"cccc","hdr":1,"n":"Test device C"}'
  echo "{\"d\":\"cccc\",\"id\":\"$CA\",\"k\":\"client\",\"t\":$NOW,\"rec\":{\"id\":\"$CA\",\"name\":\"Client A renamed\",\"notes\":\"\"}}"
  echo "{\"d\":\"cccc\",\"id\":\"$CB\",\"k\":\"client\",\"t\":$NOW,\"del\":true}"
} > "$SYNC/cccc.jsonl"
sleep 20
echo "== step 2: after device C's rename + delete =="
echo "A: $(names $T/A/data.json)"; echo "B: $(names $T/B/data.json)"
echo "== change files =="
for f in "$SYNC"/*.jsonl; do echo "--- $(basename "$f")"; cat "$f"; done
kill $PA $PB 2>/dev/null
echo "== logs =="; cat "$T/A.log" "$T/B.log"
