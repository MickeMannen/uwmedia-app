# Images

One folder for each release series. Each folder's `README.md` lists what
its images are for: the GitHub README, the App Store (iPhone and Mac) and
Google Play.

| Folder | Release | In git |
|---|---|---|
| [`v0.1.x/`](v0.1.x/README.md) | 0.1.0 to 0.1.6 | the README's pictures; `store/` is local only |
| [`v0.2.x/`](v0.2.x/README.md) | 0.2.0 to 0.2.8 | this list; the screenshots are local only |
| [`v0.3.x/`](v0.3.x/README.md) | 0.3.0 and after | the README's pictures; the stores' screenshots (`store_content/`) are local only |

`app-store-badge.svg` (Apple's "Download on the App Store" badge) is
shared by every release and stays here.

Git ignores image files (`.gitignore`), so a screenshot stays on the
owner's Mac until it is added on purpose (`git add -f`), after looking
at it and at its metadata (AGENTS.md: no photo goes into git without
that). Only the pictures the GitHub README shows are in git; `docs/images`
is the one part of `docs/` that goes into a release (`main`).
