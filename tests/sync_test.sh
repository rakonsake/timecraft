#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
APP="${1:-build/$(cat VERSION)/TimeCraft.app}"
if [[ $# == 0 && ! -d "$APP" ]]; then APP="build/TimeCraft.app"; fi
BIN="$APP/Contents/MacOS/TimeCraft"
version=$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")
test "$version" = "$(cat VERSION)" || { echo "Unexpected app version $version"; exit 1; }
echo "Testing $APP ($version)"
T=$(mktemp -d)
cleanup() {
    for pid in ${PA:-} ${PB:-}; do kill "$pid" 2>/dev/null || true; wait "$pid" || true; done
    rm -rf "$T"
}
trap cleanup EXIT
export T
python3 - <<'PY'
import json,os,pathlib
root=pathlib.Path(os.environ['T'])
sync=root/'sync'
sync.mkdir()
for n,mac in enumerate(['A','B'],1):
    path=root/mac
    path.mkdir()
    id=str(n)*8+'-1111-1111-1111-111111111111'
    data={'clients':[dict(id=id,name=mac,notes='')],'settings':{'hotkeyEnabled':False}}
    if mac=='A':
        data['entries']=[dict(id='33333333-1111-1111-1111-111111111111', taskID=id, start='2026-12-11T10:00:00Z', end='2026-12-11T10:25:00Z',note='shared work',diary='private content',rating=4)]
    (path/'data.json').write_text(json.dumps(data))
    (path/'sync-state.json').write_text(json.dumps(dict(folderPath=str(sync),shareDiary=False,deviceID=mac,hardwareID='',stamps={},offsets={},devices={})))
PY
TIMECRAFT_SUPPORT_DIR="$T/A" "$BIN" >"$T/A.log" 2>&1 & PA=$!
TIMECRAFT_SUPPORT_DIR="$T/B" "$BIN" >"$T/B.log" 2>&1 & PB=$!
python3 - <<'PY'
import json,time,pathlib,os
root=pathlib.Path(os.environ['T'])
def check(names):
    for attempt in range(95):
        data=[json.loads((root/mac/'data.json').read_text()) for mac in 'AB']
        if all(sorted(c['name'] for c in d['clients'])==names and d.get('entries') for d in data):
            a,b=[d['entries'][0] for d in data]
            assert a['diary']=='private content' and a['rating']==4
            assert b['note']=='shared work' and not b.get('diary') and not b.get('rating')
            logs=''.join(p.read_text() for p in (root/'sync').glob('*.jsonl'))
            assert 'private content' not in logs and '"rating"' not in logs
            return
        if attempt % 15 == 0: print("Waiting", [[c["name"] for c in d["clients"]] for d in data],flush=True)
        time.sleep(1)
    raise AssertionError('Sync timed out')
check(['A','B'])
print("PASS two app instances and diary redaction",flush=True)
a,b=[str(i)*8+'-1111-1111-1111-111111111111' for i in (1,2)]
base=dict(k='client',d='third',t=time.time()+1)
changes=[dict(base,id=a,rec=dict(id=a,name='Renamed',notes='')),dict(base,id=b,**{'del':True})]
(root/'sync'/'third.jsonl').write_text(''.join(json.dumps(row)+'\n' for row in changes))
check(['Renamed'])
print("PASS third-device rename and deletion")
PY
