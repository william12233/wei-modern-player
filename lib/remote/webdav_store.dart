/// WebDAV server persistence.
///
/// Server metadata (name/address/username) lives in
/// SharedPreferences; passwords live ONLY in platform secure
/// storage (Android Keystore-backed ciphers, Windows DPAPI via
/// flutter_secure_storage), keyed by server id. Passwords are
/// never written to preferences, the settings backup, history or
/// logs. Deleting a server deletes its password with it.
library;

import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../crash_log.dart';
import 'webdav_client.dart';

/// Password vault seam so tests never touch the platform channel.
abstract class PasswordVault {
  Future<String?> read(String serverId);
  Future<void> write(String serverId, String password);
  Future<void> delete(String serverId);
}

class SecurePasswordVault implements PasswordVault {
  SecurePasswordVault([FlutterSecureStorage? storage])
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  String _key(String serverId) => 'wmp.webdav.password.$serverId';

  @override
  Future<String?> read(String serverId) => _storage.read(key: _key(serverId));

  @override
  Future<void> write(String serverId, String password) =>
      _storage.write(key: _key(serverId), value: password);

  @override
  Future<void> delete(String serverId) => _storage.delete(key: _key(serverId));
}

const _serversKey = 'webdavServers';

class WebDavStore {
  WebDavStore(this._prefs, {PasswordVault? vault})
      : _vault = vault ?? SecurePasswordVault();

  final SharedPreferences _prefs;
  final PasswordVault _vault;

  static Future<WebDavStore> load({PasswordVault? vault}) async =>
      WebDavStore(await SharedPreferences.getInstance(), vault: vault);

  /// Corrupt stored JSON makes every server vanish from the UI;
  /// that must leave a trace instead of looking like a fresh
  /// install. Logged once per corruption (this getter runs on
  /// every build), and only the error type: the raw text holds
  /// server names/addresses.
  static bool _corruptionLogged = false;

  void _logCorruption(Object detail) {
    if (_corruptionLogged) return;
    _corruptionLogged = true;
    CrashLog.recordCaught('webdav-store-corrupt', detail);
  }

  List<WebDavServer> get servers {
    final raw = _prefs.getString(_serversKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        _logCorruption('stored server list is not a JSON list');
        return const [];
      }
      _corruptionLogged = false;
      return [
        for (final entry in decoded)
          if (WebDavServer.fromJson(entry) case final server?) server,
      ];
    } catch (e) {
      _logCorruption('stored server list is not valid JSON (${e.runtimeType})');
      return const [];
    }
  }

  WebDavServer? serverById(String id) {
    for (final server in servers) {
      if (server.id == id) return server;
    }
    return null;
  }

  Future<void> _saveAll(List<WebDavServer> list) => _prefs.setString(
      _serversKey, jsonEncode([for (final s in list) s.toJson()]));

  /// Add or replace [server]. [password] null = keep the stored
  /// one (edit form left blank); empty string clears it. The
  /// password is written first: if secure storage fails, nothing
  /// is persisted and the caller shows the error.
  Future<void> upsert(WebDavServer server, {String? password}) async {
    if (password != null) {
      if (password.isEmpty) {
        await _vault.delete(server.id);
      } else {
        await _vault.write(server.id, password);
      }
    }
    final list = [...servers];
    final index = list.indexWhere((s) => s.id == server.id);
    if (index >= 0) {
      list[index] = server;
    } else {
      list.add(server);
    }
    await _saveAll(list);
  }

  Future<void> remove(String serverId) async {
    await _vault.delete(serverId);
    await _saveAll([
      for (final s in servers)
        if (s.id != serverId) s,
    ]);
  }

  /// Stored password, '' when none. Throws when secure storage
  /// itself fails so the UI can say so instead of pretending the
  /// password is wrong.
  Future<String> passwordFor(String serverId) async =>
      await _vault.read(serverId) ?? '';
}

/// New server id: time-based, no user data in it.
String newWebDavServerId() =>
    DateTime.now().microsecondsSinceEpoch.toRadixString(36);
