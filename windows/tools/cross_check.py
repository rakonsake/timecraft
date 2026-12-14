#!/usr/bin/env python3
"""Opens files written by TimeCraft.Core (C#) with an independent implementation.
Usage: python3 -I cross_check.py <TC_EXPORT_DIR> <shared/fixtures/windows-review-0.9.12>
Uses only the public test passphrase from the fixtures. Never run it on real data."""
import sys, os, json, base64, plistlib, hashlib, hmac
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
exp, fx = sys.argv[1], sys.argv[2]
enc = os.path.join(fx, "TimeCraft Sync", "Encrypted Attachments")
kf = json.load(open(os.path.join(enc, "attachments-key.json")))
salt = base64.b64decode(kf["salt"])
key = hashlib.pbkdf2_hmac("sha256", "TC-TEST-ONLY-ไทย-2026".encode(), salt, 600000, 32)
uid = "2E69C0F0-2C51-4DD1-87C3-D0DED3454AD7"
raw = open(os.path.join(exp, "from-windows.tcf"), "rb").read()
assert raw[:4] == b"TCF1"
plain = AESGCM(key).decrypt(raw[4:16], raw[16:], b"TCF1" + uid.encode())
assert plain[:8] == b"bplist00"
p = plistlib.loads(plain)
print("tcf:", p["name"], p["bytes"].decode(), p.get("deleted"), p["edges"])
tag = hmac.new(key, (uid + "/" + p["name"]).encode(), hashlib.sha256).digest()[:16].hex()
assert tag == open(os.path.join(exp, "from-windows.nametag")).read(), "nametag mismatch"
print("nametag ok", tag)
print("bplist:", plistlib.loads(open(os.path.join(exp, "sample.bplist"), "rb").read()))
