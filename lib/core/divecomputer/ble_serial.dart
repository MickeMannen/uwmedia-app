/// Which of a dive computer's Bluetooth LE services carries its serial
/// conversation (roadmap v0.2.0 B1, spec §10.130). libdivecomputer speaks
/// each computer's protocol but leaves the carrying of its bytes to the
/// app: over Bluetooth LE that is one characteristic to write to and one
/// that notifies. Pure Dart.
library;

/// A characteristic as the system lists it.
typedef BleCharacteristicInfo = ({
  String uuid,
  bool write,
  bool writeWithoutResponse,
  bool notify,
  bool indicate,
});

/// A service as the system lists it.
typedef BleServiceInfo = ({
  String uuid,
  List<BleCharacteristicInfo> characteristics,
});

/// Where the bytes go: written to [write] (without waiting for an answer
/// to each when [withoutResponse]), received from [notify] (by
/// indications when [indicate]).
typedef BleSerialPath = ({
  String service,
  String write,
  String notify,
  bool withoutResponse,
  bool indicate,
});

/// A 16-bit number as the full identifier Bluetooth gives it.
String bleUuid16(int short) =>
    '0000${short.toRadixString(16).padLeft(4, '0')}-0000-1000-8000-'
    '00805f9b34fb';

String _lower(String uuid) => uuid.toLowerCase();

/// The services every Bluetooth LE device has, which are never the
/// serial one: those Bluetooth itself numbers (generic access, device
/// information, battery and the like), but for the few makers' own serial
/// services that were given such a number.
bool _isStandard(String uuid) {
  final id = _lower(uuid);
  return id.endsWith('-0000-1000-8000-00805f9b34fb') &&
      !_numberedSerial.contains(id);
}

// Serial services with a number of Bluetooth's own: the terminal service
// of the modules in Heinrichs Weikamp's and others' computers.
final _numberedSerial = {bleUuid16(0xfefb)};

/// Serial services the app knows by their identifier, with the
/// characteristic to write to and the one that answers where a service
/// has more than one candidate of each. (The identifiers are the makers'
/// published ones.)
const Map<String, ({String? write, String? notify})> knownSerialServices = {
  // Shearwater: one characteristic for both ways.
  'fe25c237-0ece-443c-b0aa-e02033e7029d': (
    write: '27b7570b-359e-45a3-91bb-cf7e70049bd2',
    notify: '27b7570b-359e-45a3-91bb-cf7e70049bd2',
  ),
  // The serial service of Nordic's chips, used by many makers.
  '6e400001-b5a3-f393-e0a9-e50e24dcca9e': (
    write: '6e400002-b5a3-f393-e0a9-e50e24dcca9e',
    notify: '6e400003-b5a3-f393-e0a9-e50e24dcca9e',
  ),
};

BleCharacteristicInfo? _named(BleServiceInfo service, String? uuid) {
  if (uuid == null) {
    return null;
  }
  for (final c in service.characteristics) {
    if (_lower(c.uuid) == uuid) {
      return c;
    }
  }
  return null;
}

BleSerialPath? _pathIn(
  BleServiceInfo service, {
  String? write,
  String? notify,
}) {
  bool writes(BleCharacteristicInfo c) => c.write || c.writeWithoutResponse;
  bool tells(BleCharacteristicInfo c) => c.notify || c.indicate;
  final out =
      _named(service, write) ??
      service.characteristics.where(writes).firstOrNull;
  final back =
      _named(service, notify) ??
      // One that only answers before one that does both.
      service.characteristics
          .where((c) => tells(c) && !writes(c))
          .firstOrNull ??
      service.characteristics.where(tells).firstOrNull;
  if (out == null || back == null || !writes(out) || !tells(back)) {
    return null;
  }
  return (
    service: _lower(service.uuid),
    write: _lower(out.uuid),
    notify: _lower(back.uuid),
    // Without an answer to each write where the computer takes that: it
    // is how a serial stream is sent.
    withoutResponse: out.writeWithoutResponse,
    indicate: !back.notify && back.indicate,
  );
}

/// The serial path among [services]: a service the app knows first, then
/// the first service of the maker's own that has a characteristic to
/// write to and one that answers. `null` when there is none.
BleSerialPath? pickSerialPath(List<BleServiceInfo> services) {
  for (final service in services) {
    final known = knownSerialServices[_lower(service.uuid)];
    if (known != null) {
      final path = _pathIn(service, write: known.write, notify: known.notify);
      if (path != null) {
        return path;
      }
    }
  }
  for (final service in services) {
    if (_isStandard(service.uuid)) {
      continue;
    }
    final path = _pathIn(service);
    if (path != null) {
      return path;
    }
  }
  return null;
}
