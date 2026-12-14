"""Run with Python 3 and cryptography. Test-only data, never point at a live sync folder."""
import json, plistlib, hashlib, hmac, base64, sys
from pathlib import Path
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from cryptography.exceptions import InvalidTag
if not __debug__:
    sys.exit("Run without -O to enable checks")
root = Path(__file__).resolve().parent
sync = root/"TimeCraft Sync"
entry = json.loads((root/"data.json").read_bytes())["entries"][0]
uid = entry["id"]
assert uid == uid.upper() and entry["diary"] == "PRIVATE_FIXTURE" and entry["rating"] == 4
log, = sync.glob("*.jsonl")
raw = log.read_bytes()
assert raw.endswith(b"\n") and b"PRIVATE_FIXTURE" not in raw
hdr, *rows = map(json.loads, raw.splitlines())
assert hdr["d"] == log.stem and hdr["hdr"] == 1
assert sorted(r["k"] for r in rows) == ["entry", "project", "task"]
r, = [x for x in rows if x["k"]=="entry"]
assert r["id"] == uid.lower() and r["rec"]["id"] == uid
assert r["rec"] == {k:v for k,v in entry.items() if k not in ("diary","rating")}
print("PASS JSONL and omitted diary/rating")
enc = sync/"Encrypted Attachments"
meta = json.loads((enc/"attachments-key.json").read_bytes())
salt, check = (base64.b64decode(meta[k]) for k in ("salt","check"))
def derive(p):
    return hashlib.pbkdf2_hmac("sha256", p.encode(), salt, 600000, 32)
key = derive("TC-TEST-ONLY-ไทย-2026")
aes = AESGCM(key)
assert aes.decrypt(check[:12],check[12:],None) == b"TimeCraft"
try:
    AESGCM(derive("wrong-test-password")).decrypt(check[:12],check[12:],None)
except InvalidTag:
    print("PASS verifier and wrong password")
else:
    raise ValueError("Wrong password accepted")
files = sorted((enc/uid).glob("*.tcf"))
assert len(files)==3
parent = 'none'
for i, f in enumerate(files,1):
    tag, ms, rev, prev = f.stem.split("-")
    assert prev==parent and rev[0]==('x' if i==3 else 'r')
    data=f.read_bytes()
    assert data[:4]==b'TCF1'
    plain=aes.decrypt(data[4:16],data[16:],b'TCF1'+uid.encode())
    assert plain.startswith(b'bplist00')
    obj=plistlib.loads(plain)
    assert obj["name"] == "รายงาน ไทย.txt"
    assert tag==hmac.new(key,(uid+"/"+obj["name"]).encode(),"sha256").hexdigest()[:32]
    assert bool(obj.get("deleted"))==(i==3)
    assert obj["bytes"]==(b"" if i==3 else f"TC-QA V{i} ไทย\n".encode())
    print("PASS revision",i,"deleted",bool(obj.get("deleted")),"edges",obj.get("edges"))
    parent=rev
