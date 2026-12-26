import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

abstract class CredentialStore {
  Future<String?> readPassword(String profileId);
  Future<void> writePassword(String profileId, String password);
  Future<String?> readJwtToken(String profileId);
  Future<void> writeJwtToken(String profileId, String token);
  Future<void> clearProfileSecrets(String profileId);
}

class FlutterSecureCredentialStore implements CredentialStore {
  FlutterSecureCredentialStore([FlutterSecureStorage? storage])
      : _storage = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(
                encryptedSharedPreferences: true,
              ),
            );

  final FlutterSecureStorage _storage;

  String _passwordKey(String id) => 'aguet.profile.$id.password';
  String _jwtKey(String id) => 'aguet.profile.$id.jwt';

  @override
  Future<String?> readPassword(String profileId) =>
      _storage.read(key: _passwordKey(profileId));

  @override
  Future<void> writePassword(String profileId, String password) =>
      _storage.write(key: _passwordKey(profileId), value: password);

  @override
  Future<String?> readJwtToken(String profileId) =>
      _storage.read(key: _jwtKey(profileId));

  @override
  Future<void> writeJwtToken(String profileId, String token) =>
      _storage.write(key: _jwtKey(profileId), value: token);

  @override
  Future<void> clearProfileSecrets(String profileId) async {
    await _storage.delete(key: _passwordKey(profileId));
    await _storage.delete(key: _jwtKey(profileId));
  }
}

class InMemoryCredentialStore implements CredentialStore {
  final Map<String, String> _passwords = {};
  final Map<String, String> _tokens = {};

  @override
  Future<String?> readPassword(String profileId) async => _passwords[profileId];

  @override
  Future<void> writePassword(String profileId, String password) async {
    _passwords[profileId] = password;
  }

  @override
  Future<String?> readJwtToken(String profileId) async => _tokens[profileId];

  @override
  Future<void> writeJwtToken(String profileId, String token) async {
    _tokens[profileId] = token;
  }

  @override
  Future<void> clearProfileSecrets(String profileId) async {
    _passwords.remove(profileId);
    _tokens.remove(profileId);
  }
}

final credentialStoreProvider = Provider<CredentialStore>(
  (ref) => FlutterSecureCredentialStore(),
);
