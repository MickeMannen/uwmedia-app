/// The radio between the app and a dive computer (roadmap v0.2.0 B1, spec
/// §10.130): finding the computers near, and a link that carries the
/// bytes of libdivecomputer's conversation over Bluetooth LE. The app's
/// own is [SystemDiveComputerRadio] (the plugin `universal_ble`, on every
/// system); a test has a made-up one.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:universal_ble/universal_ble.dart';
import 'package:uwmedia_app/core/divecomputer/ble_serial.dart';
import 'package:uwmedia_app/engine/divecomputer/uwdc.dart';

/// Something the radio or a computer refused, in words for the user.
class DiveComputerException implements Exception {
  const DiveComputerException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// A dive computer found near.
typedef FoundComputer = ({
  /// What the system knows the device by (its address, or on Apple
  /// systems an identifier of the system's own).
  String id,

  /// Its Bluetooth name ("Perdix 2").
  String name,

  /// What libdivecomputer takes it for.
  DiveComputerModel model,
});

/// A connection that carries bytes both ways.
abstract interface class DiveComputerLink {
  /// What the computer sends, one Bluetooth packet an event.
  Stream<Uint8List> get packets;

  Future<void> write(Uint8List bytes);

  Future<void> close();
}

abstract interface class DiveComputerRadio {
  /// The dive computers near, each once, for as long as it is listened
  /// to. An error of [DiveComputerException] when Bluetooth is off or not
  /// allowed.
  Stream<FoundComputer> scan();

  /// Connects to [computer]. Throws a [DiveComputerException].
  Future<DiveComputerLink> connect(FoundComputer computer);
}

class SystemDiveComputerRadio implements DiveComputerRadio {
  const SystemDiveComputerRadio();

  static Future<void> _ready() async {
    final AvailabilityState state;
    try {
      state = await UniversalBle.getBluetoothAvailabilityState();
    } on Object catch (e) {
      throw DiveComputerException('Bluetooth cannot be used here ($e).');
    }
    switch (state) {
      case AvailabilityState.poweredOff:
        throw const DiveComputerException(
          'Bluetooth is off. Turn it on and try again.',
        );
      case AvailabilityState.unsupported:
        throw const DiveComputerException(
          'This device has no Bluetooth the app can use.',
        );
      case AvailabilityState.unauthorized:
        throw const DiveComputerException(
          'UWMedia is not allowed to use Bluetooth. Allow it in the '
          'system\'s settings and try again.',
        );
      default:
        break;
    }
    try {
      await UniversalBle.requestPermissions();
    } on Object {
      throw const DiveComputerException(
        'UWMedia is not allowed to use Bluetooth. Allow it in the '
        'system\'s settings and try again.',
      );
    }
  }

  @override
  Stream<FoundComputer> scan() {
    late final StreamController<FoundComputer> found;
    final seen = <String>{};
    found = StreamController<FoundComputer>(
      onListen: () async {
        try {
          await _ready();
          UniversalBle.onScanResult = (device) {
            final name = device.name ?? '';
            if (name.isEmpty || !seen.add(device.deviceId)) {
              return;
            }
            final model = diveComputerForBleName(name);
            if (model == null) {
              // Not a dive computer: it may yet say its name later.
              seen.remove(device.deviceId);
              return;
            }
            found.add((id: device.deviceId, name: name, model: model));
          };
          await UniversalBle.startScan();
        } on DiveComputerException catch (e) {
          found.addError(e);
        } on Object catch (e) {
          found.addError(
            DiveComputerException('Bluetooth could not look around ($e).'),
          );
        }
      },
      onCancel: () async {
        UniversalBle.onScanResult = null;
        try {
          await UniversalBle.stopScan();
        } on Object {
          // Nothing was looking.
        }
        await found.close();
      },
    );
    return found.stream;
  }

  @override
  Future<DiveComputerLink> connect(FoundComputer computer) async {
    final id = computer.id;
    try {
      await _ready();
      await UniversalBle.connect(id, timeout: const Duration(seconds: 30));
      final services = await UniversalBle.discoverServices(id);
      final path = pickSerialPath([
        for (final service in services)
          (
            uuid: service.uuid,
            characteristics: [
              for (final c in service.characteristics)
                (
                  uuid: c.uuid,
                  write: c.properties.contains(CharacteristicProperty.write),
                  writeWithoutResponse: c.properties.contains(
                    CharacteristicProperty.writeWithoutResponse,
                  ),
                  notify: c.properties.contains(CharacteristicProperty.notify),
                  indicate: c.properties.contains(
                    CharacteristicProperty.indicate,
                  ),
                ),
            ],
          ),
      ]);
      if (path == null) {
        await UniversalBle.disconnect(id);
        throw DiveComputerException(
          '${computer.name} offers no way to talk to it that the app '
          'knows (its services: '
          '${services.map((s) => s.uuid).join(', ')}).',
        );
      }
      if (path.indicate) {
        await UniversalBle.subscribeIndications(id, path.service, path.notify);
      } else {
        await UniversalBle.subscribeNotifications(
          id,
          path.service,
          path.notify,
        );
      }
      return _SystemLink(id, path);
    } on DiveComputerException {
      rethrow;
    } on Object catch (e) {
      try {
        await UniversalBle.disconnect(id);
      } on Object {
        // It was not connected.
      }
      throw DiveComputerException(
        '${computer.name} could not be connected to. Is it in its '
        'Bluetooth mode, and near? ($e)',
      );
    }
  }
}

class _SystemLink implements DiveComputerLink {
  _SystemLink(this._id, this._path);

  final String _id;
  final BleSerialPath _path;

  @override
  Stream<Uint8List> get packets =>
      UniversalBle.characteristicValueStream(_id, _path.notify);

  @override
  Future<void> write(Uint8List bytes) => UniversalBle.write(
    _id,
    _path.service,
    _path.write,
    bytes,
    withoutResponse: _path.withoutResponse,
  );

  @override
  Future<void> close() async {
    try {
      await UniversalBle.unsubscribe(_id, _path.service, _path.notify);
    } on Object {
      // Gone already.
    }
    try {
      await UniversalBle.disconnect(_id);
    } on Object {
      // Gone already.
    }
  }
}
