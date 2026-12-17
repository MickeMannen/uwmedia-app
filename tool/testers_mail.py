#!/usr/bin/env python3
"""Opens a new message to the testers' Google Group in the owner's mail
program, filled in and not sent: a new thread for a build that went to
Google Play's closed test (owner, 2026-12-03). The owner reads it and
presses Send; nothing is sent from here. The link to Play's page of
the closed test is put at the end of the text when it is not in it.

  tool/testers_mail.py <subject> <text file>

The group's address and the account to send from are in tool/local.env
(TESTERS_GROUP, TESTERS_MAIL_FROM), which is not in git. A mail link
cannot choose the sending account, so the tool says which one it must
be: the group takes a new thread from a member's address only.

The program is eM Client (owner, 2026-12-03: not the Mac's own Mail,
which is the system's default for such a link and is not used); another
one is named with MAIL_APP in the environment. Where that program is
not installed the system's default opens.
"""
import os
import subprocess
import sys
import urllib.parse

# Where a tester gets the build: Play's page of the closed test. Every
# message ends with it (owner, 2026-12-17: the mail of 0.3.0 had no
# link).
PLAY_TEST_LINK = "https://play.google.com/apps/testing/org.christersson.uwmedia"

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def settings():
    found = {}
    try:
        with open(os.path.join(REPO, "tool", "local.env")) as f:
            for line in f:
                name, sep, value = line.strip().partition("=")
                if sep and not name.startswith("#"):
                    found[name] = value
    except OSError:
        pass
    return found


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    local = settings()
    group = os.environ.get("TESTERS_GROUP") or local.get("TESTERS_GROUP")
    if not group:
        sys.exit("TESTERS_GROUP is needed, in the environment or in tool/local.env.")
    sender = os.environ.get("TESTERS_MAIL_FROM") or local.get("TESTERS_MAIL_FROM")
    with open(sys.argv[2]) as f:
        body = f.read().strip()
    if PLAY_TEST_LINK not in body:
        body += f"\n\nGet it from Google Play: {PLAY_TEST_LINK}"
    query = urllib.parse.urlencode(
        {"subject": sys.argv[1], "body": body}, quote_via=urllib.parse.quote
    )
    link = f"mailto:{group}?{query}"
    app = os.environ.get("MAIL_APP", "eM Client")
    if subprocess.run(["open", "-a", app, link]).returncode != 0:
        app = "the system's mail program"
        subprocess.run(["open", link], check=True)
    print(f"A draft to {group} is open in {app}: read it and send it.")
    if sender:
        print(f"Send it from {sender}: choose that account in the From field first.")


if __name__ == "__main__":
    main()
