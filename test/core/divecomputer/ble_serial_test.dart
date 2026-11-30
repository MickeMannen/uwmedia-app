// Which Bluetooth LE service carries a dive computer's conversation
// (lib/core/divecomputer/ble_serial.dart, spec §10.130).
import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/divecomputer/ble_serial.dart';

BleCharacteristicInfo c(
  String uuid, {
  bool write = false,
  bool noResponse = false,
  bool notify = false,
  bool indicate = false,
}) => (
  uuid: uuid,
  write: write,
  writeWithoutResponse: noResponse,
  notify: notify,
  indicate: indicate,
);

void main() {
  final standard = [
    (
      uuid: bleUuid16(0x1800),
      characteristics: [c(bleUuid16(0x2a00), write: true, notify: true)],
    ),
    (uuid: bleUuid16(0x180a), characteristics: [c(bleUuid16(0x2a29))]),
  ];

  test('a Shearwater: its one characteristic, both ways', () {
    final path = pickSerialPath([
      ...standard,
      (
        uuid: 'FE25C237-0ECE-443C-B0AA-E02033E7029D',
        characteristics: [
          c(
            '27B7570B-359E-45A3-91BB-CF7E70049BD2',
            write: true,
            noResponse: true,
            notify: true,
          ),
        ],
      ),
    ]);
    expect(path, (
      service: 'fe25c237-0ece-443c-b0aa-e02033e7029d',
      write: '27b7570b-359e-45a3-91bb-cf7e70049bd2',
      notify: '27b7570b-359e-45a3-91bb-cf7e70049bd2',
      withoutResponse: true,
      indicate: false,
    ));
  });

  test('the serial service of Nordic\'s chips, whatever its order', () {
    final path = pickSerialPath([
      // A maker's own service that comes first and is not the serial one.
      (
        uuid: '0000aaaa-1234-5678-9abc-def012345678',
        characteristics: [
          c('0000aaab-1234-5678-9abc-def012345678', write: true, notify: true),
        ],
      ),
      (
        uuid: '6e400001-b5a3-f393-e0a9-e50e24dcca9e',
        characteristics: [
          c('6e400003-b5a3-f393-e0a9-e50e24dcca9e', notify: true),
          c('6e400002-b5a3-f393-e0a9-e50e24dcca9e', write: true),
        ],
      ),
    ]);
    expect(path?.write, '6e400002-b5a3-f393-e0a9-e50e24dcca9e');
    expect(path?.notify, '6e400003-b5a3-f393-e0a9-e50e24dcca9e');
    expect(path?.withoutResponse, isFalse);
  });

  test('a service the app does not know: the maker\'s own, not '
      'Bluetooth\'s', () {
    final path = pickSerialPath([
      ...standard,
      // No way to write: passed over.
      (
        uuid: '11111111-2222-3333-4444-555555555555',
        characteristics: [
          c('11111111-2222-3333-4444-555555555556', notify: true),
        ],
      ),
      (
        uuid: '98ae7120-e62e-11e3-badd-0002a5d5c51b',
        characteristics: [
          c(
            'aaaaaaaa-e62e-11e3-badd-0002a5d5c51b',
            write: true,
            indicate: true,
          ),
          c('bbbbbbbb-e62e-11e3-badd-0002a5d5c51b', indicate: true),
        ],
      ),
    ]);
    expect(path?.service, '98ae7120-e62e-11e3-badd-0002a5d5c51b');
    expect(path?.write, 'aaaaaaaa-e62e-11e3-badd-0002a5d5c51b');
    // The one that only answers.
    expect(path?.notify, 'bbbbbbbb-e62e-11e3-badd-0002a5d5c51b');
    expect(path?.indicate, isTrue);
  });

  test('the terminal service with a number of Bluetooth\'s own counts', () {
    final path = pickSerialPath([
      ...standard,
      (
        uuid: bleUuid16(0xfefb),
        characteristics: [
          c('00000001-0000-1000-8000-008025000000', noResponse: true),
          c('00000002-0000-1000-8000-008025000000', notify: true),
        ],
      ),
    ]);
    expect(path?.service, bleUuid16(0xfefb));
    expect(path?.withoutResponse, isTrue);
  });

  test('nothing to talk through', () {
    expect(pickSerialPath(standard), isNull);
    expect(pickSerialPath(const []), isNull);
  });
}
