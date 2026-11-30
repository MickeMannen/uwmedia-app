/// Where the app keeps a secret, such as the user's Garmin key (spec
/// §10.128): the system's own store for them (the Keychain on a Mac and
/// an iPhone, the Keystore on Android, the user's protected data on
/// Windows, the keyring on Linux), never the settings file.
library;

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// A secret the store could not read or keep, in words for the user.
class SecretStoreException implements Exception {
  const SecretStoreException(this.message);

  final String message;

  @override
  String toString() => message;
}

abstract interface class SecretStore {
  /// The secret kept as [name]; `null` when there is none.
  Future<String?> read(String name);

  Future<void> write(String name, String value);

  Future<void> delete(String name);
}

/// The system's store.
class SystemSecretStore implements SecretStore {
  const SystemSecretStore();

  // A Mac build that is not signed with a team has no data-protection
  // keychain: the login keychain is used there.
  static const _storage = FlutterSecureStorage(
    mOptions: MacOsOptions(usesDataProtectionKeychain: false),
  );

  static Future<T> _asked<T>(Future<T> Function() ask) async {
    try {
      return await ask();
    } on PlatformException catch (e) {
      throw SecretStoreException(
        'The system\'s store for secrets could not be used'
        '${e.message == null ? '' : ' (${e.message})'}.',
      );
    } on MissingPluginException {
      throw const SecretStoreException(
        'This system has no store for secrets the app can use.',
      );
    }
  }

  @override
  Future<String?> read(String name) => _asked(() => _storage.read(key: name));

  @override
  Future<void> write(String name, String value) =>
      _asked(() => _storage.write(key: name, value: value));

  @override
  Future<void> delete(String name) => _asked(() => _storage.delete(key: name));
}

/// A store in memory, for tests.
class MemorySecretStore implements SecretStore {
  final Map<String, String> held = {};

  @override
  Future<String?> read(String name) async => held[name];

  @override
  Future<void> write(String name, String value) async => held[name] = value;

  @override
  Future<void> delete(String name) async => held.remove(name);
}
