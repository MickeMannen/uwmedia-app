---
name: release
model: sonnet
description: The owner's "prepare a release" workflow for the UWMedia app - pick the version and the target (Gitea or GitHub, never both by default), turn the Unreleased changelog section into release notes, bump pubspec.yaml, make the release commit and tag, push to the named remote, write the short release notes. Use only when the owner asks to prepare a release.
---

# Prepare a release

Run only when the owner asks ("prepare a release", "prepare for release
0.1.1 on GitHub"). The work is checked and the release prepared on
`v0.1`; `main` then gets the release as one commit (AGENTS.md,
Git: `main` has a history of its own and nothing is merged between the
two). Stop before anything the owner did not ask for.

**The target.** A release goes to one remote, the one the owner names:
`gitea` (the owner's server, for releases kept in-house) or `github`
(the public repo). Never both unless the owner says both. When the
request does not name one, ask before step 1. Gitea's "Dev release" builds of `v0.1` are not releases and
are not made here.

Refuse and say why if any of these holds: the tree is dirty; the
Everything suite (`tool/run_tests.sh 4`) has not passed in this session;
the speed check (`tool/perf_check.sh`; it times on the machine `PERF_HOST`
of `tool/local.env` names, the owner's quiet Mac mini from 2026-12-14, and
on this desktop where none is named) has not passed in
this session; the version already exists as a tag (`git tag --list 'v*'`,
and `git ls-remote --tags <target>`); the branch is not `v0.1`.

The speed check holds the platform check's timed runs (colour, colour +
overlay, overlay-only per format, on the 20 s perf clip) to this
machine's baseline in `tool/platform_check/perf_baselines/`. When it
reports a run SLOWER, stop and show the owner its table; only the owner
decides that a slowdown is accepted, and then `tool/perf_check.sh
--update` records the new times (a commit of its own, before the release
commit). A machine without a baseline gets one the same way, on the
owner's word. When it reports a run faster, say so; lowering the baseline
is again the owner's call.

For the releases of v0.1.0 (desktop, then the phones) the speed work is
moved to v0.2.0, section G (owner, 2026-11-21): run the speed check and
report its table, but a slower run does not stop the release, and the
baseline is not changed. From v0.2.0 on the rule above holds again.

1. **Pick the version**: the one the owner named, else the next patch
   after the newest tag (`git tag --sort=-v:refname | head -1`). Say
   which one you chose, and the target.
2. **Changelog and version**: rename `## [Unreleased]` in `CHANGELOG.md`
   to `## [<version>] - <today, YYYY-MM-DD>` and tidy the bullets into
   release notes without adding anything that is not in the tree. In
   `pubspec.yaml` set `version: <version>+<build>` where build is the
   previous build number plus one. Show the changelog section to the
   owner before going on.
   **The overlays, for the owner to look at** (owner, 2026-12-21), before
   anything is committed:
   ```
   OVERLAY_SHEETS_VERSION=<version> flutter test tool/overlay_sheets.dart
   ```
   It writes one picture per dive computer, with every page in many
   situations, and `check.txt` to `test_data/overlays/<version>/`. Give
   the owner the folder and what `check.txt` has that the previous
   release's did not, and wait for their word before step 3. Overlays
   changed after that are drawn and shown again.
3. **On `v0.1`**: commit those two files with the message
   `Release <version>` and push it: `git push gitea v0.1`.
4. **On `main`**: one commit whose tree is `v0.1`'s without the
   documents of `docs/` (owner, 2026-11-27: the spec, the roadmaps and
   the design notes stay on Gitea; only `docs/images`, which the README
   shows, is released) and without `spike/` (owner, 2026-11-28: the
   try-outs stay on Gitea), then the tag, then the push to the target
   only. These are the commits the no-commit rule allows for a release.
   Check before the commit that `git ls-files docs` lists `docs/images`
   alone and that `git ls-files spike` lists nothing. And, before
   leaving the work branch (`docs/` is gone on `main`), that no word of
   `docs/never_public.txt` is in what is released (owner, 2026-12-25):
   ```
   git grep -n -i -I -f <(grep -v '^#' docs/never_public.txt) HEAD -- . ':!docs' ':!spike'
   ```
   must find nothing; nor may the release notes (step 5) or the commit
   message hold one.
   - A later release:
     ```
     git checkout main
     git read-tree -u --reset v0.1
     git rm -r -q -f -- docs ':!docs/images'
     git rm -r -q -f --ignore-unmatch -- spike
     git commit -m "UWMedia <version>"
     git tag v<version>
     git push <target> main v<version>
     git checkout v0.1
     ```
     (`-f`: without it git refuses to take out a document that is new
     since the last release, as it is only in the index then; seen with
     0.2.2. The files come back with the checkout of the work branch.)
     Gitea's `main` was brought to the same history as GitHub's with a
     force push on 2026-12-03 (owner), so a push there is an ordinary
     one from 0.2.3 on.
   - The first release (2026-11): `main` still holds the old scaffold
     commit and is started again, with no parent:
     ```
     git checkout --orphan release-root v0.1
     git commit -m "UWMedia <version>"
     git branch -f main release-root && git checkout main && git branch -D release-root
     git tag v<version>
     ```
     Pushing it replaces the old `main` on Gitea (a force push,
     `git push --force gitea main v<version>`): say so and push only on
     the owner's word. On GitHub, `main` is new.
   - When the second remote gets the same release later, push the same
     `main` and tag there; both remotes always hold the same `main`.
5. **Release notes**: a brief overview, not the changelog: one sentence
   on what the release is about, then at most 8 bullets for what a user
   notices most, most noticeable first, one short line each, no headings,
   sub-bullets or implementation detail. After the bullets, one line
   naming the dive computers (owner, 2026-12-23: release pages are
   indexed on their own, so they name what a diver searches for), made
   each time from the README's overlay table ("Dive-computer overlays")
   so that it is never out of date: the brands separated by " · ", each
   with its models, then the logs read, e.g.
   `Dive computers: Shearwater Perdix 2 and 3, Peregrine TX, Petrel,
   Teric, Tern · Garmin Descent Mk3i, X50i · … Logs: FIT, UDDF,
   Subsurface, Shearwater, Suunto, and those libdivecomputer reads.`
   End with
   `Full notes: <repo URL>/blob/v<version>/CHANGELOG.md` (GitHub) or
   `<repo URL>/src/tag/v<version>/CHANGELOG.md` (Gitea). Write the notes
   file in the session scratchpad.
   - **GitHub:**
     ```
     gh release create v<version> --title "UWMedia <version>" --notes-file <scratchpad>/notes.md --repo MickeMannen/uwmedia-app
     ```
   - **Gitea:** no release page (owner, 2026-12-03): the tag and
     `main` are what Gitea gets, and no notes file is written for it.
     Only when the owner asks for a release page there: the notes
     file's text with Gitea's link, for the owner to create the release
     from the tag in Gitea's web page (Releases, New release), unless
     they gave a token for this session; never make a token.
6. **The desktop builds, on GitHub** (owner, 2026-11-23: when a new tag
   is pushed to GitHub, start the Release Build for that tag and attach
   it to the release). After the release exists (step 5), start the
   workflow once, from the tag:
   ```
   gh workflow run "Release Build" --repo MickeMannen/uwmedia-app --ref v<version> -f create_release=true
   ```
   The other inputs keep their defaults (all three desktop apps, macOS
   signed and notarised, Windows not signed). First look that no run for
   the tag is going already (`gh run list --workflow "Release Build"`):
   two runs attach the same files twice. Follow the run to its end
   (`gh run watch <id> --exit-status`), then check the release's files
   (`gh release view v<version> --json assets`): one download each for
   macOS, Windows and Linux. The run's last step removes the downloads
   of old releases (owner, 2026-12-21; `tool/prune_downloads.sh`: the 5
   newest releases of the active series keep theirs, and the newest of
   each older series; pages, notes and tags stay): say in the report
   which went. A failed job is reported with its log, not
   started again without the owner's word. This is for a new release
   tag on GitHub only: not for a push of `main` alone, not for Gitea,
   and nothing is started for the phones.
7. **TestFlight, the Mac and the iPhone** (owner, 2026-12-02: with a
   release, the Mac's store build and the iPhone's build go to
   TestFlight too). With a release to GitHub, from the release commit
   on the work branch and on this Mac, one after the other:
   ```
   tool/build_store.sh --upload
   python3 tool/testflight_notes.py <build number> <scratchpad>/what_to_test_mac.txt
   tool/build_ios_store.sh --upload
   python3 tool/testflight_notes.py <build number> <scratchpad>/what_to_test_iphone.txt
   ```
   Each build prints the build number it uploaded (the time,
   yymmddhhmm); the notes tool waits until Apple has the build and sets
   its "What to Test": a line on what the build is, then the release's
   changes that the system has as numbered things to try, worded for it
   (a click on the Mac, a tap on the phone), under 4000 characters. A
   failed upload is reported, not tried again in another way. Nothing
   is submitted for review in either store.
8. **Google Play, the closed test** (owner, 2026-12-03: with a release
   the Android bundle goes to Play's closed testing too), from the
   release commit on the work branch:
   ```
   tool/android_bundle.sh
   python3 tool/play_upload.py --key <the service account's .json> --track alpha --notes <scratchpad>/play_notes.txt
   ```
   The key is the owner's, outside the repo (its place is in
   `docs/google-play-submission.private.md`); it may release to the
   testing tracks of this app and nothing else. The notes are Play's
   "What's new": what an Android user notices, 500 characters at most.
   `--check` tries the key and lists the tracks without changing
   anything. A refused upload is reported, not tried in another way.
   Nothing goes to production and nothing is sent for review.
   **Then the testers are told** (owner, 2026-12-03: every upload to
   the closed test starts a new thread in the testers' Google Group,
   which reaches all its members; the group's address and the account
   to send from are in `tool/local.env`, not in git):
   ```
   tool/testers_mail.py "UWMedia <version> is in the closed test" <scratchpad>/testers_mail.txt
   ```
   The text, short and not formal (owner, 2026-12-03: no opening about
   the version being on Google Play and how it updates): "New in
   <version>:" and what is new for an Android user (Play's "What's
   new", a line each), what is known and not fixed, and how to answer (a reply to the
   thread, or "Mail the report" on the About page). The tool ends the
   text with the link to Play's page of the closed test (owner,
   2026-12-17: the mail of 0.3.0 had none). The tool opens the
   message in the owner's mail program (eM Client, not the Mac's Mail),
   filled in, and names the account it must be sent from (a mail link
   cannot choose it; the first one went from the wrong account); the
   owner chooses that account and sends it, as
   only a member's own account may post. Not before Play has taken the
   bundle. An upload to the closed test outside a release gets its
   thread too.
9. **Report the release URL, the run and the files on the release, the
   TestFlight builds, the Play track, the testers' message waiting to
   be sent, and stop.**
