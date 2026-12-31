# libdivecomputer, as UWMedia uses it

This folder is a copy of libdivecomputer's source, not UWMedia's own work.

- **What:** libdivecomputer, https://libdivecomputer.org/,
  https://github.com/libdivecomputer/libdivecomputer
- **Which:** commit `54d077e5089866c121fd3ef3aa4b092936159cfa` of
  2026-11-26 (version 0.10.0-devel), taken on 2026-11-29.
- **Licence:** GNU Lesser General Public License, version 2.1 or (at your
  option) any later version: `COPYING` here, and the notice at the top of
  each source file. UWMedia's own licence (Apache 2.0) does not cover this folder.
- **Changed:** nothing. `src/`, `include/`, `COPYING`, `README` and `NEWS`
  are as upstream has them (the build files of autotools and the Windows
  resource file are left out). Two files are made here in place of the
  ones upstream's build makes: `include/libdivecomputer/version.h` (from
  `version.h.in`, with the version filled in) and `src/revision.h` (the
  commit).
- **How it is built:** `hook/build.dart` compiles these sources, with
  UWMedia's own layer over them (`native/uwdc`, Apache 2.0), into one dynamic
  library that sits beside the app (`uwdc`), on every system. The library
  is not linked into the app's own program: it can be replaced by one
  built from changed sources, by building the app's hook with them.
- **To take a newer one:** copy upstream's `src/` and `include/` over
  these, make the two files above again, run the tests of
  `test/engine/divecomputer`.
