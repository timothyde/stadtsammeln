#!/usr/bin/env python3
"""App Store Connect über die API, nur lesen. Für scripts/ios-testflight.sh.

  scripts/asc.py app <bundle-id>                    App-ID, leer ohne App-Eintrag
  scripts/asc.py next-build <app-id>                höchste Build-Nummer plus eins
  scripts/asc.py build <app-id> <version> <build>   Verarbeitungsstand eines Builds
  scripts/asc.py write-key <ordner>                 schreibt AuthKey_<id>.p8 für xcodebuild,
                                                    gibt Pfad, Key-ID und Issuer-ID aus

Der Schlüssel liegt in ~/.config/factory/asc_api_key.json (key_id, issuer_id, key),
anderswo über ASC_KEY_JSON. Er wird nie ausgegeben; openssl bekommt ihn über eine Pipe.
"""
import base64
import json
import os
import subprocess
import sys
import time
import urllib.parse
import urllib.request

API = "https://api.appstoreconnect.apple.com"


def load_key():
    path = os.environ.get("ASC_KEY_JSON") or os.path.expanduser("~/.config/factory/asc_api_key.json")
    with open(path) as f:
        return json.load(f)


def b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def der_to_raw(der: bytes) -> bytes:
    """ECDSA-Signatur von openssl (DER) in r||s mit je 32 Byte, wie JWT sie will."""
    assert der[0] == 0x30
    i = 3 if der[1] & 0x80 else 2
    parts = []
    for _ in range(2):
        assert der[i] == 0x02
        n = der[i + 1]
        parts.append(der[i + 2 : i + 2 + n].lstrip(b"\x00").rjust(32, b"\x00"))
        i += 2 + n
    return parts[0] + parts[1]


def token(key) -> str:
    now = int(time.time())
    header = b64url(json.dumps({"alg": "ES256", "kid": key["key_id"], "typ": "JWT"}).encode())
    payload = b64url(json.dumps({
        "iss": key["issuer_id"], "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1",
    }).encode())
    signing_input = f"{header}.{payload}".encode()
    r, w = os.pipe()
    os.write(w, key["key"].encode())
    os.close(w)
    try:
        out = subprocess.run(
            ["openssl", "dgst", "-sha256", "-sign", f"/dev/fd/{r}"],
            input=signing_input, capture_output=True, pass_fds=(r,), check=True,
        ).stdout
    finally:
        os.close(r)
    return f"{header}.{payload}.{b64url(der_to_raw(out))}"


def get(path: str, params: dict) -> dict:
    url = API + path + "?" + urllib.parse.urlencode(params)
    req = urllib.request.Request(url, headers={"Authorization": f"Bearer {token(load_key())}"})
    with urllib.request.urlopen(req, timeout=60) as res:
        return json.load(res)


def main(args):
    cmd = args[0] if args else ""
    if cmd == "app" and len(args) == 2:
        data = get("/v1/apps", {"filter[bundleId]": args[1], "fields[apps]": "bundleId,name,sku,primaryLocale"})
        for app in data["data"]:
            if app["attributes"]["bundleId"] == args[1]:
                print(app["id"])
    elif cmd == "next-build" and len(args) == 2:
        data = get("/v1/builds", {"filter[app]": args[1], "limit": 200, "fields[builds]": "version"})
        numbers = [int(b["attributes"]["version"]) for b in data["data"] if b["attributes"]["version"].isdigit()]
        print(max(numbers, default=0) + 1)
    elif cmd == "build" and len(args) == 4:
        data = get("/v1/builds", {
            "filter[app]": args[1], "filter[preReleaseVersion.version]": args[2], "filter[version]": args[3],
            "fields[builds]": "version,processingState,usesNonExemptEncryption,expired",
        })
        build = next((b for b in data["data"] if b["attributes"]["version"] == args[3]), None)
        print(build["attributes"]["processingState"] if build else "MISSING")
    elif cmd == "write-key" and len(args) == 2:
        key = load_key()
        os.umask(0o077)
        path = os.path.join(args[1], f"AuthKey_{key['key_id']}.p8")
        with open(path, "w") as f:
            f.write(key["key"])
        print(path, key["key_id"], key["issuer_id"])
    else:
        print(__doc__.strip(), file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
