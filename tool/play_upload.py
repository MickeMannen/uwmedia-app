#!/usr/bin/env python3
"""Uploads the app bundle to a testing track of Google Play.

  tool/play_upload.py --key <service account .json> --check
  tool/play_upload.py --key <service account .json> [--track alpha]
      [--notes <text file>] [--bundle <app-release.aab>]

With --check nothing is uploaded: the key is tried and the tracks are
listed with what they hold. Otherwise the bundle
(build/app/outputs/bundle/release/app-release.aab, from
tool/android_bundle.sh) goes to the track as a finished release with
the notes as its "What's new" (en-US, 500 characters at most). The
track "alpha" is Play's "Closed testing - Alpha"; "internal" is the
internal test. Production is refused here: a release there is made in
the Play Console.

The key is a service account's, invited in the Play Console (Users and
permissions) with "Release apps to testing tracks" for this app alone
(owner, 2026-12-03). Only Python's own modules and openssl are used.
"""

import argparse
import base64
import json
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

PACKAGE = "org.christersson.uwmedia"
API = "https://androidpublisher.googleapis.com/androidpublisher/v3/applications/" + PACKAGE
UPLOAD = (
    "https://androidpublisher.googleapis.com/upload/androidpublisher/v3/applications/"
    + PACKAGE
)
SCOPE = "https://www.googleapis.com/auth/androidpublisher"
TRACKS = ("internal", "alpha", "beta")


def b64(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=")


def token(key_file):
    """An access token for the service account of [key_file]."""
    with open(key_file) as f:
        key = json.load(f)
    now = int(time.time())
    claim = {
        "iss": key["client_email"],
        "scope": SCOPE,
        "aud": key["token_uri"],
        "iat": now,
        "exp": now + 1800,
    }
    signed = b64(json.dumps({"alg": "RS256", "typ": "JWT"}).encode()) + b"." + b64(
        json.dumps(claim).encode()
    )
    # The private key goes to openssl on its standard input's side, by a
    # file descriptor, never into a file or an argument.
    import os

    read, write = os.pipe()
    os.write(write, key["private_key"].encode())
    os.close(write)
    try:
        signature = subprocess.run(
            ["openssl", "dgst", "-sha256", "-sign", f"/dev/fd/{read}"],
            input=signed,
            capture_output=True,
            check=True,
            pass_fds=(read,),
        ).stdout
    finally:
        os.close(read)
    body = urllib.parse.urlencode(
        {
            "grant_type": "urn:ietf:params:oauth:grant-type:jwt-bearer",
            "assertion": (signed + b"." + b64(signature)).decode(),
        }
    ).encode()
    answer = json.load(urllib.request.urlopen(key["token_uri"], body, timeout=60))
    return answer["access_token"]


def call(bearer, method, url, data=None, content_type="application/json", timeout=120):
    request = urllib.request.Request(url, data=data, method=method)
    request.add_header("Authorization", "Bearer " + bearer)
    if data is not None:
        request.add_header("Content-Type", content_type)
    try:
        with urllib.request.urlopen(request, timeout=timeout) as answer:
            text = answer.read().decode()
            return json.loads(text) if text else {}
    except urllib.error.HTTPError as e:
        text = e.read().decode(errors="replace")
        try:
            message = json.loads(text)["error"]["message"]
        except (ValueError, KeyError, TypeError):
            message = text[:500]
        sys.exit(f"Google Play refused ({e.code}) {method} {url.split(PACKAGE)[-1]}: {message}")


def main():
    args = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    args.add_argument("--key", required=True)
    args.add_argument("--check", action="store_true")
    args.add_argument("--track", default="alpha")
    args.add_argument("--notes")
    args.add_argument("--bundle", default="build/app/outputs/bundle/release/app-release.aab")
    a = args.parse_args()
    if a.track not in TRACKS:
        sys.exit(f"The track is one of {', '.join(TRACKS)}; production is the Play Console's.")

    bearer = token(a.key)
    edit = call(bearer, "POST", f"{API}/edits", b"{}")["id"]

    if a.check:
        tracks = call(bearer, "GET", f"{API}/edits/{edit}/tracks").get("tracks", [])
        for track in tracks:
            for release in track.get("releases", []) or [{}]:
                print(
                    f"{track['track']:12} {release.get('status', '-'):12} "
                    f"{release.get('name', '')} {release.get('versionCodes', '')}"
                )
        call(bearer, "DELETE", f"{API}/edits/{edit}")
        print("The key works; nothing was changed.")
        return

    notes = ""
    if a.notes:
        with open(a.notes) as f:
            notes = f.read().strip()
        if len(notes) > 500:
            sys.exit(f"The notes are {len(notes)} characters; Play takes 500.")
    with open(a.bundle, "rb") as f:
        bundle = f.read()
    print(f"Uploading {a.bundle} ({len(bundle) / 1e6:.1f} MB)…")
    uploaded = call(
        bearer,
        "POST",
        f"{UPLOAD}/edits/{edit}/bundles?uploadType=media",
        bundle,
        "application/octet-stream",
        timeout=1800,
    )
    code = uploaded["versionCode"]
    release = {"versionCodes": [str(code)], "status": "completed"}
    if notes:
        release["releaseNotes"] = [{"language": "en-US", "text": notes}]
    call(
        bearer,
        "PUT",
        f"{API}/edits/{edit}/tracks/{a.track}",
        json.dumps({"track": a.track, "releases": [release]}).encode(),
    )
    call(bearer, "POST", f"{API}/edits/{edit}:commit", b"")
    print(f"Build {code} is on the track \"{a.track}\".")


if __name__ == "__main__":
    main()
