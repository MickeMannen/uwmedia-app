# flutter_secure_storage_windows, without its C++ part

A copy of the Dart side of `flutter_secure_storage_windows` 4.2.2 (BSD
3-Clause, `LICENSE` here; https://pub.dev/packages/flutter_secure_storage_windows),
used in place of the published package (`dependency_overrides` in the
app's `pubspec.yaml`).

**Why:** the published package also builds a C++ plugin that needs
Visual Studio's ATL component, which the app's Windows build machines do
not have (the dev build of 2026-11-29 failed on `atlstr.h`). That C++
part only reads data written by old versions of the plugin, which this
app never had. The Dart side, which keeps the secrets with Windows' own
data protection (DPAPI), is all the app uses.

**Changed:** `lib/` is unchanged. `pubspec.yaml` no longer names the C++
plugin class, and the `windows/` folder, the example and the tests are
left out.

**To take a newer one:** copy the published package's `lib/` over this
one and keep the `pubspec.yaml` without `pluginClass`.
