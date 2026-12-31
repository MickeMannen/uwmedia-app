// Builds the app's native code (roadmap v0.2.0 B1, spec §10.130):
// libdivecomputer (third_party/libdivecomputer, LGPL 2.1 or later) with
// the app's own layer over it (native/uwdc, Apache 2.0), as one dynamic library
// on every system. The library is compiled from its sources as they are;
// what its configure script would find out is said here.
import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:native_toolchain_c/native_toolchain_c.dart';

void main(List<String> args) async {
  await build(args, (input, output) async {
    if (!input.config.buildCodeAssets) {
      return;
    }
    final os = input.config.code.targetOS;
    final windows = os == OS.windows;
    final apple = os == OS.macOS || os == OS.iOS;
    final library = input.packageRoot.resolve('third_party/libdivecomputer/');
    // The serial port of the other kind of system is left out; USB,
    // IrDA and the library's own Bluetooth compile to nothing without
    // their libraries (the app carries Bluetooth LE itself).
    final skipped = windows ? 'serial_posix.c' : 'serial_win32.c';
    final sources = [
      for (final file in Directory.fromUri(
        library.resolve('src/'),
      ).listSync().whereType<File>())
        if (file.path.endsWith('.c') && file.uri.pathSegments.last != skipped)
          file.path,
    ]..sort();
    final builder = CBuilder.library(
      name: 'uwdc',
      assetName: 'uwdc',
      sources: [...sources, 'native/uwdc/uwdc.c'],
      // What the library's serial port and sockets want of Windows.
      libraries: windows ? const ['ws2_32', 'advapi32'] : const [],
      includes: [
        'third_party/libdivecomputer/include',
        'third_party/libdivecomputer/src',
        'native/uwdc',
      ],
      defines: {
        'ENABLE_LOGGING': null,
        'HAVE_VERSION_SUFFIX': null,
        if (windows) ...{
          '_CRT_SECURE_NO_WARNINGS': null,
          'HAVE__MKGMTIME': null,
        } else ...{
          'HAVE_PTHREAD_H': null,
          'HAVE_UNISTD_H': null,
          'HAVE_STRERROR_R': null,
          'HAVE_CLOCK_GETTIME': null,
          'HAVE_LOCALTIME_R': null,
          'HAVE_GMTIME_R': null,
          'HAVE_TIMEGM': null,
          'HAVE_STRUCT_TM_TM_GMTOFF': null,
        },
        // Linux's own serial-port header, for the speeds the standard
        // ones do not have.
        if (os == OS.linux) 'HAVE_LINUX_SERIAL_H': null,
        if (apple) ...{
          'HAVE_MACH_MACH_TIME_H': null,
          'HAVE_MACH_ABSOLUTE_TIME': null,
        },
      },
    );
    await builder.run(input: input, output: output);
  });
}
