import 'dart:convert';
import 'dart:typed_data';

import 'package:extension_google_sign_in_as_googleapis_auth/extension_google_sign_in_as_googleapis_auth.dart';
import 'package:flexiyo/services/google_auth_service.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:shared_preferences/shared_preferences.dart';

class DriveBackupAccount {
  const DriveBackupAccount({
    required this.email,
    this.displayName,
  });

  final String email;
  final String? displayName;
}

class DriveFileRecord {
  const DriveFileRecord({
    required this.id,
    required this.name,
    this.sizeBytes = 0,
    this.modifiedTime,
  });

  final String id;
  final String name;
  final int sizeBytes;
  final DateTime? modifiedTime;
}

class GoogleDriveBackupClient {
  GoogleDriveBackupClient._();

  static final GoogleDriveBackupClient instance = GoogleDriveBackupClient._();

  static const List<String> driveScopes = [
    drive.DriveApi.driveAppdataScope,
  ];

  static const String _connectedEmailKey = 'flexiyo.backup.drive_email';
  static const String _connectedNameKey = 'flexiyo.backup.drive_name';

  GoogleSignInAccount? _account;
  DriveBackupAccount? _cachedAccount;

  DriveBackupAccount? get connectedAccount => _cachedAccount;

  Future<DriveBackupAccount?> loadSavedAccount() async {
    final prefs = await SharedPreferences.getInstance();
    final email = prefs.getString(_connectedEmailKey);
    if (email == null || email.isEmpty) return null;
    _cachedAccount = DriveBackupAccount(
      email: email,
      displayName: prefs.getString(_connectedNameKey),
    );
    return _cachedAccount;
  }

  Future<DriveBackupAccount?> connect({bool interactive = true}) async {
    await GoogleAuthService.instance.ensureInitialized();

    var account = _account;
    account ??= await GoogleSignIn.instance.attemptLightweightAuthentication();
    if (account == null && interactive) {
      if (!GoogleSignIn.instance.supportsAuthenticate()) {
        throw UnsupportedError(
          'On web, sign in with the Google button to connect Google Drive.',
        );
      }
      account = await GoogleSignIn.instance.authenticate(
        scopeHint: driveScopes,
      );
    }
    if (account == null) return null;

    var authorization =
        await account.authorizationClient.authorizationForScopes(driveScopes);
    if (authorization == null && interactive) {
      authorization =
          await account.authorizationClient.authorizeScopes(driveScopes);
    }
    if (authorization == null) return null;

    _account = account;
    _cachedAccount = DriveBackupAccount(
      email: account.email,
      displayName: account.displayName,
    );
    await _persistAccount(_cachedAccount!);
    return _cachedAccount;
  }

  Future<DriveBackupAccount?> attachWebAccount(
    GoogleSignInAccount account,
  ) async {
    await GoogleAuthService.instance.ensureInitialized();
    final authorization =
        await account.authorizationClient.authorizeScopes(driveScopes);
    _account = account;
    _cachedAccount = DriveBackupAccount(
      email: account.email,
      displayName: account.displayName,
    );
    // Keep reference to authorization so scope grant is complete.
    if (authorization.accessToken.isEmpty) {
      throw StateError('Google Drive authorization returned an empty token.');
    }
    await _persistAccount(_cachedAccount!);
    return _cachedAccount;
  }

  Future<void> disconnect() async {
    _account = null;
    _cachedAccount = null;
    await _clearPersistedAccount();
    await GoogleAuthService.instance.signOut();
  }

  Future<drive.DriveApi> _requireDriveApi({bool interactive = false}) async {
    await GoogleAuthService.instance.ensureInitialized();

    var account = _account;
    account ??= await GoogleSignIn.instance.attemptLightweightAuthentication();
    if (account == null &&
        interactive &&
        GoogleSignIn.instance.supportsAuthenticate()) {
      account = await GoogleSignIn.instance.authenticate(
        scopeHint: driveScopes,
      );
    }
    if (account == null) {
      throw StateError('Google Drive is not connected on this device.');
    }

    var authorization =
        await account.authorizationClient.authorizationForScopes(driveScopes);
    if (authorization == null && interactive) {
      authorization =
          await account.authorizationClient.authorizeScopes(driveScopes);
    }
    if (authorization == null) {
      throw StateError('Google Drive appDataFolder permission is required.');
    }

    _account = account;
    final authClient = authorization.authClient(scopes: driveScopes);
    return drive.DriveApi(authClient);
  }

  Future<DriveFileRecord?> findFileByName(
    String name, {
    bool interactive = false,
  }) async {
    final api = await _requireDriveApi(interactive: interactive);
    final escaped = name.replaceAll("'", r"\'");
    final list = await api.files.list(
      spaces: 'appDataFolder',
      q: "name = '$escaped' and trashed = false",
      pageSize: 10,
      orderBy: 'modifiedTime desc',
      $fields: 'files(id,name,size,modifiedTime)',
    );
    final files = list.files;
    if (files == null || files.isEmpty) return null;
    final first = files.first;
    final id = first.id;
    if (id == null || id.isEmpty) return null;
    return DriveFileRecord(
      id: id,
      name: first.name ?? name,
      sizeBytes: int.tryParse(first.size ?? '') ?? 0,
      modifiedTime: first.modifiedTime,
    );
  }

  Future<Uint8List> downloadFile(
    String fileId, {
    bool interactive = false,
  }) async {
    final api = await _requireDriveApi(interactive: interactive);
    final response = await api.files.get(
      fileId,
      downloadOptions: drive.DownloadOptions.fullMedia,
    );
    if (response is! drive.Media) {
      throw StateError('Unexpected Drive download response.');
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  Future<String> downloadTextFile(
    String fileId, {
    bool interactive = false,
  }) async {
    final bytes = await downloadFile(fileId, interactive: interactive);
    return utf8.decode(bytes);
  }

  Future<DriveFileRecord> uploadOrUpdateBytes({
    required String name,
    required Uint8List bytes,
    String? existingFileId,
    String mimeType = 'application/octet-stream',
    bool interactive = false,
  }) async {
    final api = await _requireDriveApi(interactive: interactive);
    final media = drive.Media(Stream.value(bytes), bytes.length);

    drive.File result;
    if (existingFileId != null && existingFileId.isNotEmpty) {
      final metadata = drive.File()..name = name;
      result = await api.files.update(
        metadata,
        existingFileId,
        uploadMedia: media,
        $fields: 'id,name,size,modifiedTime',
      );
    } else {
      final metadata = drive.File()
        ..name = name
        ..parents = const ['appDataFolder'];
      result = await api.files.create(
        metadata,
        uploadMedia: media,
        $fields: 'id,name,size,modifiedTime',
      );
    }

    final id = result.id;
    if (id == null || id.isEmpty) {
      throw StateError('Google Drive upload did not return a file ID.');
    }
    return DriveFileRecord(
      id: id,
      name: result.name ?? name,
      sizeBytes: int.tryParse(result.size ?? '') ?? bytes.length,
      modifiedTime: result.modifiedTime,
    );
  }

  Future<void> deleteFile(String fileId, {bool interactive = false}) async {
    final api = await _requireDriveApi(interactive: interactive);
    await api.files.delete(fileId);
  }

  Future<void> _persistAccount(DriveBackupAccount account) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_connectedEmailKey, account.email);
    if (account.displayName != null && account.displayName!.isNotEmpty) {
      await prefs.setString(_connectedNameKey, account.displayName!);
    } else {
      await prefs.remove(_connectedNameKey);
    }
  }

  Future<void> _clearPersistedAccount() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_connectedEmailKey);
    await prefs.remove(_connectedNameKey);
  }
}
