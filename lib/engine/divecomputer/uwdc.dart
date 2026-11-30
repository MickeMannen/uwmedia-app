/// The app's native layer over libdivecomputer (roadmap v0.2.0 B1, spec
/// §10.130; `native/uwdc/uwdc.h`, built by `hook/build.dart`): the
/// functions as they are, and the computers the library knows.
library;

import 'dart:ffi';

import 'package:ffi/ffi.dart';

const _asset = 'package:uwmedia_app/uwdc';

@Native<Pointer<Utf8> Function()>(symbol: 'uwdc_version', assetId: _asset)
external Pointer<Utf8> _version();

@Native<Int Function()>(symbol: 'uwdc_descriptor_count', assetId: _asset)
external int _descriptorCount();

@Native<Pointer<Utf8> Function(Int)>(
  symbol: 'uwdc_descriptor_vendor',
  assetId: _asset,
)
external Pointer<Utf8> _descriptorVendor(int index);

@Native<Pointer<Utf8> Function(Int)>(
  symbol: 'uwdc_descriptor_product',
  assetId: _asset,
)
external Pointer<Utf8> _descriptorProduct(int index);

@Native<UnsignedInt Function(Int)>(
  symbol: 'uwdc_descriptor_transports',
  assetId: _asset,
)
external int _descriptorTransports(int index);

@Native<Int Function(Pointer<Utf8>)>(
  symbol: 'uwdc_descriptor_for_ble',
  assetId: _asset,
)
external int _descriptorForBle(Pointer<Utf8> name);

/// A session of the native layer (`uwdc_session`).
final class UwdcSession extends Opaque {}

@Native<
  Pointer<UwdcSession> Function(Pointer<NativeFunction<Void Function()>>)
>(symbol: 'uwdc_session_new', assetId: _asset)
external Pointer<UwdcSession> uwdcSessionNew(
  Pointer<NativeFunction<Void Function()>> wake,
);

@Native<Void Function(Pointer<UwdcSession>)>(
  symbol: 'uwdc_session_free',
  assetId: _asset,
)
external void uwdcSessionFree(Pointer<UwdcSession> session);

@Native<Void Function(Pointer<UwdcSession>, Pointer<Utf8>)>(
  symbol: 'uwdc_session_set_name',
  assetId: _asset,
)
external void uwdcSessionSetName(
  Pointer<UwdcSession> session,
  Pointer<Utf8> name,
);

@Native<Void Function(Pointer<UwdcSession>, Pointer<Uint8>, Size)>(
  symbol: 'uwdc_session_push',
  assetId: _asset,
)
external void uwdcSessionPush(
  Pointer<UwdcSession> session,
  Pointer<Uint8> data,
  int size,
);

@Native<
  Int Function(Pointer<UwdcSession>, Pointer<Pointer<Uint8>>, Pointer<Size>)
>(symbol: 'uwdc_session_event', assetId: _asset)
external int uwdcSessionEvent(
  Pointer<UwdcSession> session,
  Pointer<Pointer<Uint8>> data,
  Pointer<Size> size,
);

@Native<Void Function(Pointer<UwdcSession>)>(
  symbol: 'uwdc_session_pop',
  assetId: _asset,
)
external void uwdcSessionPop(Pointer<UwdcSession> session);

@Native<Void Function(Pointer<UwdcSession>, Int)>(
  symbol: 'uwdc_session_written',
  assetId: _asset,
)
external void uwdcSessionWritten(Pointer<UwdcSession> session, int ok);

@Native<Void Function(Pointer<UwdcSession>)>(
  symbol: 'uwdc_session_cancel',
  assetId: _asset,
)
external void uwdcSessionCancel(Pointer<UwdcSession> session);

@Native<Int Function(Pointer<UwdcSession>, Int, Pointer<Uint8>, Size)>(
  symbol: 'uwdc_download',
  assetId: _asset,
)
external int uwdcDownload(
  Pointer<UwdcSession> session,
  int descriptor,
  Pointer<Uint8> fingerprint,
  int fingerprintSize,
);

@Native<Pointer<Utf8> Function(Int, Pointer<Uint8>, Size)>(
  symbol: 'uwdc_parse',
  assetId: _asset,
)
external Pointer<Utf8> uwdcParse(int descriptor, Pointer<Uint8> data, int size);

@Native<Void Function(Pointer<Void>)>(symbol: 'uwdc_free', assetId: _asset)
external void uwdcFree(Pointer<Void> pointer);

/// What a session has to say (`UWDC_EVENT_*`).
abstract final class UwdcEvent {
  static const none = 0;
  static const write = 1;
  static const progress = 2;
  static const device = 3;
  static const dive = 4;
  static const log = 5;
  static const done = 6;
}

/// libdivecomputer's bit for Bluetooth LE among a computer's transports.
const transportBle = 32;

/// libdivecomputer's version, as it says it ("0.10.0-devel").
String diveComputerLibraryVersion() => _version().toDartString();

/// A dive computer the library knows.
typedef DiveComputerModel = ({
  /// Its place in the library's list: what a download is asked for by.
  int index,
  String vendor,
  String product,

  /// Whether it can be reached over Bluetooth LE.
  bool ble,
});

/// Every computer the library knows, in its order.
List<DiveComputerModel> diveComputerModels() => [
  for (var i = 0; i < _descriptorCount(); i++)
    (
      index: i,
      vendor: _descriptorVendor(i).toDartString(),
      product: _descriptorProduct(i).toDartString(),
      ble: _descriptorTransports(i) & transportBle != 0,
    ),
];

/// The computer that goes by the Bluetooth LE [name] ("Perdix 2"), `null`
/// when the library knows none by it. The library tells a maker's family
/// by the name: of its models, the one whose name is in [name], else the
/// first (the computer says which model it is when it is asked).
DiveComputerModel? diveComputerForBleName(String name) {
  final text = name.toNativeUtf8();
  try {
    final index = _descriptorForBle(text);
    return index < 0
        ? null
        : (
            index: index,
            vendor: _descriptorVendor(index).toDartString(),
            product: _descriptorProduct(index).toDartString(),
            ble: true,
          );
  } finally {
    malloc.free(text);
  }
}
