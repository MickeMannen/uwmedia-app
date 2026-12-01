#!/usr/bin/env python3
"""Sets a TestFlight build's "What to Test" text through the App Store
Connect API, with the upload key of tool/local.env (ASC_KEY_ID,
ASC_ISSUER_ID, ASC_KEY_FILE), and waits for Apple to have the build.

  tool/testflight_notes.py <build number> <text file> [--locale en-US]

Needs Python's `cryptography`. Nothing else is changed at Apple.
"""
import base64
import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives.asymmetric.utils import decode_dss_signature

BUNDLE_ID = "org.christersson.uwmedia"
API = "https://api.appstoreconnect.apple.com/v1"
REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def settings():
    found = {}
    path = os.path.join(REPO, "tool", "local.env")
    if os.path.exists(path):
        for line in open(path, encoding="utf-8"):
            name, sep, value = line.strip().partition("=")
            if sep and name.startswith("ASC_"):
                found[name] = value.strip('"')
    for name in ("ASC_KEY_ID", "ASC_ISSUER_ID", "ASC_KEY_FILE"):
        found[name] = os.environ.get(name) or found.get(name)
        if not found[name]:
            sys.exit(f"{name} is needed, in the environment or in tool/local.env.")
    return found


def b64(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=")


def token(env):
    header = {"alg": "ES256", "kid": env["ASC_KEY_ID"], "typ": "JWT"}
    now = int(time.time())
    claims = {"iss": env["ASC_ISSUER_ID"], "iat": now, "exp": now + 600,
              "aud": "appstoreconnect-v1"}
    signed = b64(json.dumps(header).encode()) + b"." + b64(json.dumps(claims).encode())
    key = serialization.load_pem_private_key(
        open(os.path.expanduser(env["ASC_KEY_FILE"]), "rb").read(), None)
    r, s = decode_dss_signature(key.sign(signed, ec.ECDSA(hashes.SHA256())))
    return (signed + b"." + b64(r.to_bytes(32, "big") + s.to_bytes(32, "big"))).decode()


def call(env, method, path, body=None):
    request = urllib.request.Request(
        API + path, method=method,
        data=None if body is None else json.dumps(body).encode(),
        headers={"Authorization": "Bearer " + token(env),
                 "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(request, timeout=60) as answer:
            text = answer.read()
            return json.loads(text) if text else {}
    except urllib.error.HTTPError as e:
        sys.exit(f"{method} {path.split('?')[0]}: {e.code} {e.read().decode()[:600]}")


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    locale = "en-US"
    if "--locale" in sys.argv:
        locale = sys.argv[sys.argv.index("--locale") + 1]
        args.remove(locale)
    if len(args) != 2:
        sys.exit(__doc__)
    number, text = args[0], open(args[1], encoding="utf-8").read().strip()
    if len(text) > 4000:
        sys.exit(f"The text is {len(text)} characters; Apple takes 4000.")
    env = settings()
    apps = call(env, "GET", "/apps?filter[bundleId]=" + BUNDLE_ID)["data"]
    if not apps:
        sys.exit(f"No app with the bundle id {BUNDLE_ID}.")
    query = urllib.parse.urlencode({"filter[app]": apps[0]["id"],
                                    "filter[version]": number})
    build = None
    for _ in range(60):
        builds = call(env, "GET", "/builds?" + query)["data"]
        if builds:
            build = builds[0]
            break
        print(f"Build {number} is not at Apple yet; waiting…", flush=True)
        time.sleep(30)
    if build is None:
        sys.exit(f"Build {number} did not appear in half an hour.")
    print(f"Build {number}: {build['attributes'].get('processingState')}")
    notes = call(env, "GET", f"/builds/{build['id']}/betaBuildLocalizations")["data"]
    same = [n for n in notes if n["attributes"]["locale"] == locale]
    if same:
        call(env, "PATCH", f"/betaBuildLocalizations/{same[0]['id']}",
             {"data": {"type": "betaBuildLocalizations", "id": same[0]["id"],
                       "attributes": {"whatsNew": text}}})
    else:
        call(env, "POST", "/betaBuildLocalizations",
             {"data": {"type": "betaBuildLocalizations",
                       "attributes": {"locale": locale, "whatsNew": text},
                       "relationships": {"build": {"data": {
                           "type": "builds", "id": build["id"]}}}}})
    print(f'"What to Test" ({locale}) set for build {number}: {len(text)} characters.')


if __name__ == "__main__":
    main()
