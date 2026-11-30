// The native layer over libdivecomputer (lib/engine/divecomputer/uwdc.dart,
// spec §10.130), built by the app's build hook: the library answers, and
// knows its computers.
import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/engine/divecomputer/uwdc.dart';

void main() {
  test('the library is built in and says its version', () {
    expect(diveComputerLibraryVersion(), startsWith('0.10.0'));
  });

  test('the computers it knows, and those reached over Bluetooth LE', () {
    final models = diveComputerModels();
    expect(models.length, greaterThan(300));
    final ble = models.where((m) => m.ble).toList();
    expect(ble.length, greaterThan(100));
    final petrel = models.singleWhere(
      (m) => m.vendor == 'Shearwater' && m.product == 'Petrel 3',
    );
    expect(petrel.ble, isTrue);
    expect(models[petrel.index], petrel);
    // A computer of before Bluetooth LE.
    expect(models.firstWhere((m) => m.product == 'Predator').ble, isFalse);
  });

  test('a computer known by its Bluetooth name', () {
    // The library tells the maker's family by the name; the model is the
    // one whose name is in it.
    final perdix = diveComputerForBleName('Perdix 2');
    expect(perdix?.vendor, 'Shearwater');
    expect(perdix?.product, 'Perdix 2');
    expect(diveComputerForBleName('Petrel 3')?.product, 'Petrel 3');
    expect(diveComputerForBleName('Teric')?.product, 'Teric');
    expect(diveComputerForBleName('Perdix')?.product, 'Perdix');
    // Not a dive computer.
    expect(diveComputerForBleName('Kitchen speaker'), isNull);
    expect(diveComputerForBleName(''), isNull);
  });
}
