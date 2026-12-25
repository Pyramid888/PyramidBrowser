import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';
import '../data/strasse_vault.dart';
import '../data/cipher.dart';

class GoogleAccountSession {
  final String accessToken;
  final String email;
  final String displayName;

  const GoogleAccountSession({
    required this.accessToken,
    required this.email,
    required this.displayName,
  });
}

class GoogleAccountService {
  static const androidClientId =
      '340611064076-ci9avbhuo1e9hnlvf81tb82vgqb62qih.apps.googleusercontent.com';
  static const iosClientId =
      '340611064076-de7q3lmda3vge5iahk0eireigj1u4adm.apps.googleusercontent.com';
  static const webClientId =
      '340611064076-dsfatlrk49h0nl22nu166t39uh567hg5.apps.googleusercontent.com';
  static const windowsClientId =
      '340611064076-83mhp1vgl33hrohe8kjr66qim3t3179b.apps.googleusercontent.com';

  static const driveScope = 'https://www.googleapis.com/auth/drive.appdata';
  static const _refreshTokenKey = 'google_drive_refresh_token';
  static const _secureStorage = FlutterSecureStorage();
  static final http.Client _http = http.Client();
  static Future<void>? _mobileInitialization;

  static Future<void> _initializeMobile() {
    _mobileInitialization ??= GoogleSignIn.instance.initialize(
      clientId: Platform.isIOS ? iosClientId : null,
      serverClientId: webClientId,
    );
    return _mobileInitialization!;
  }

  static Future<GoogleAccountSession> signIn() async {
    if (Platform.isWindows) return _signInWindows();
    if (!Platform.isAndroid && !Platform.isIOS) {
      throw UnsupportedError('La connexion Google est disponible sur Android, iOS et Windows.');
    }

    await _initializeMobile();
    final restored = await _restoreMobile();
    if (restored != null) return restored;

    final account = await GoogleSignIn.instance.authenticate();
    final authorization = await account.authorizationClient.authorizeScopes(
      const [driveScope],
    );
    return GoogleAccountSession(
      accessToken: authorization.accessToken,
      email: account.email,
      displayName: account.displayName ?? account.email,
    );
  }

  static Future<GoogleAccountSession?> restore() async {
    if (Platform.isWindows) return _refreshWindows();
    if (Platform.isAndroid || Platform.isIOS) {
      await _initializeMobile();
      return _restoreMobile();
    }
    return null;
  }

  static Future<GoogleAccountSession?> _restoreMobile() async {
    final attempt = GoogleSignIn.instance.attemptLightweightAuthentication();
    if (attempt == null) return null;
    final account = await attempt;
    if (account == null) return null;
    final authorization = await account.authorizationClient.authorizationForScopes(
      const [driveScope],
    );
    if (authorization == null) return null;
    return GoogleAccountSession(
      accessToken: authorization.accessToken,
      email: account.email,
      displayName: account.displayName ?? account.email,
    );
  }

  static Future<void> signOut() async {
    if (Platform.isWindows) {
      await _secureStorage.delete(key: _refreshTokenKey);
      return;
    }
    if (Platform.isAndroid || Platform.isIOS) {
      await _initializeMobile();
      await GoogleSignIn.instance.signOut();
    }
  }

  static Future<GoogleAccountSession> _signInWindows() async {
    final restored = await _refreshWindows();
    if (restored != null) return restored;

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final redirectUri = 'http://127.0.0.1:${server.port}/';
    final verifier = _randomUrlSafe(64);
    final challenge = base64Url
        .encode(sha256.convert(utf8.encode(verifier)).bytes)
        .replaceAll('=', '');
    final state = _randomUrlSafe(32);
    final callback = Completer<Map<String, String>>();

    final authUri = Uri.https('accounts.google.com', '/o/oauth2/v2/auth', {
      'client_id': windowsClientId,
      'redirect_uri': redirectUri,
      'response_type': 'code',
      'scope': 'openid email profile $driveScope',
      'access_type': 'offline',
      'prompt': 'consent',
      'include_granted_scopes': 'true',
      'code_challenge': challenge,
      'code_challenge_method': 'S256',
      'state': state,
    });

    final subscription = server.listen((request) async {
      final query = request.uri.queryParameters;
      final response = request.response;
      response.statusCode = query['state'] == state ? HttpStatus.ok : HttpStatus.badRequest;
      response.headers.contentType = ContentType.html;
      if (query['state'] != state) {
        response.write('<!doctype html><html><body>Invalid sign-in response. You can close this window.</body></html>');
        await response.close();
        if (!callback.isCompleted) {
          callback.completeError(StateError('Réponse OAuth invalide.'));
        }
        return;
      }

      response.write(
        '<!doctype html><html><head><meta charset="utf-8"><title>PyramidBrowser</title></head>'
        '<body style="font:16px sans-serif;padding:32px;text-align:center">'
        '<h2>Connexion terminée</h2><p>Vous pouvez fermer cette fenêtre et revenir à PyramidBrowser.</p></body></html>',
      );
      await response.close();
      if (!callback.isCompleted) callback.complete(query);
    });

    try {
      final launched = await launchUrl(authUri, mode: LaunchMode.externalApplication);
      if (!launched) throw Exception('Impossible d’ouvrir le navigateur pour la connexion Google.');
      final query = await callback.future.timeout(
        const Duration(minutes: 3),
        onTimeout: () => throw TimeoutException('La connexion Google a expiré.'),
      );
      final error = query['error'];
      if (error != null && error.isNotEmpty) {
        throw Exception('Connexion Google refusée : $error');
      }
      final code = query['code'];
      if (code == null || code.isEmpty) throw Exception('Google n’a pas renvoyé de code de connexion.');

      final tokenResponse = await _http.post(
        Uri.https('oauth2.googleapis.com', '/token'),
        body: {
          'client_id': windowsClientId,
          'code': code,
          'code_verifier': verifier,
          'grant_type': 'authorization_code',
          'redirect_uri': redirectUri,
        },
      ).timeout(const Duration(seconds: 30));
      if (tokenResponse.statusCode != HttpStatus.ok) {
        throw Exception('Échange OAuth impossible (${tokenResponse.statusCode}) : ${tokenResponse.body}');
      }
      final tokenData = jsonDecode(tokenResponse.body) as Map<String, dynamic>;
      final accessToken = tokenData['access_token'] as String?;
      if (accessToken == null || accessToken.isEmpty) {
        throw Exception('Google n’a pas fourni de jeton d’accès.');
      }
        final refreshToken = tokenData['refresh_token'] as String?;
      if (refreshToken != null && refreshToken.isNotEmpty) {
        await _secureStorage.write(
          key: _refreshTokenKey,
          value: await KeyVault.encryptBrowserSecret('google-refresh-token', refreshToken),
        );
      }
      return _sessionFromToken(accessToken);
    } finally {
      await subscription.cancel();
      await server.close(force: true);
    }
  }

  static Future<GoogleAccountSession?> _refreshWindows() async {
    final storedToken = await _secureStorage.read(key: _refreshTokenKey);
    if (storedToken == null || storedToken.isEmpty) return null;
    final String refreshToken;
    if (KeyVault.isBrowserEncryptedSecret(storedToken)) {
      refreshToken = await KeyVault.decryptBrowserSecret('google-refresh-token', storedToken);
    } else {
      var clear = storedToken;
      if (StrasseVault.isEncryptedSecret(storedToken)) {
        final legacyKey = await KeyVault.readLegacyMasterKey();
        if (legacyKey != null) {
          try {
            clear = StrasseVault.decryptSecretWithKey(
              legacyKey,
              'google-refresh-token',
              storedToken,
            );
          } finally {
            legacyKey.fillRange(0, legacyKey.length, 0);
          }
        } else if (StrasseVault.isUnlocked) {
          clear = StrasseVault.decryptSecret('google-refresh-token', storedToken);
        } else {
          return null;
        }
      }
      refreshToken = clear;
      await _secureStorage.write(
        key: _refreshTokenKey,
        value: await KeyVault.encryptBrowserSecret('google-refresh-token', refreshToken),
      );
    }

    final response = await _http.post(
      Uri.https('oauth2.googleapis.com', '/token'),
      body: {
        'client_id': windowsClientId,
        'refresh_token': refreshToken,
        'grant_type': 'refresh_token',
      },
    ).timeout(const Duration(seconds: 30));

    if (response.statusCode != HttpStatus.ok) {
      if (response.statusCode == HttpStatus.badRequest ||
          response.statusCode == HttpStatus.unauthorized) {
        await _secureStorage.delete(key: _refreshTokenKey);
        return null;
      }
      throw Exception('Renouvellement Google impossible (${response.statusCode}).');
    }
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    final accessToken = data['access_token'] as String?;
    if (accessToken == null || accessToken.isEmpty) {
      throw Exception('Google n’a pas renvoyé de jeton d’accès.');
    }
    return _sessionFromToken(accessToken);
  }

  static Future<GoogleAccountSession> _sessionFromToken(String accessToken) async {
    final response = await _http.get(
      Uri.https('www.googleapis.com', '/oauth2/v3/userinfo'),
      headers: {'Authorization': 'Bearer $accessToken'},
    ).timeout(const Duration(seconds: 20));
    if (response.statusCode != HttpStatus.ok) {
      throw Exception('Impossible de récupérer le compte Google (${response.statusCode}).');
    }
    final user = jsonDecode(response.body) as Map<String, dynamic>;
    return GoogleAccountSession(
      accessToken: accessToken,
      email: '${user['email'] ?? ''}',
      displayName: '${user['name'] ?? user['email'] ?? 'Google'}',
    );
  }

  static String _randomUrlSafe(int length) {
    final random = Random.secure();
    final bytes = List<int>.generate(length, (_) => random.nextInt(256));
    return base64Url.encode(bytes).replaceAll('=', '');
  }
}

class GoogleDriveVault {
  final String accessToken;
  final http.Client _client;

  GoogleDriveVault(this.accessToken, {http.Client? client}) : _client = client ?? http.Client();

  Map<String, String> get _headers => {
        'Authorization': 'Bearer $accessToken',
      };

  Future<String?> readEncrypted() async {
    final id = await _findFileId();
    if (id == null) return null;

    final response = await _client.get(
      Uri.https('www.googleapis.com', '/drive/v3/files/$id', {'alt': 'media'}),
      headers: _headers,
    ).timeout(const Duration(seconds: 30));
    if (response.statusCode == HttpStatus.unauthorized) {
      throw Exception('Session Google expirée. Reconnectez votre compte puis réessayez.');
    }
    if (response.statusCode != HttpStatus.ok) {
      throw Exception('Lecture Google Drive impossible (${response.statusCode}).');
    }
    return response.body;
  }

  Future<void> writeEncrypted(String encryptedData) async {
    final id = await _findFileId();
    if (id != null) {
      final response = await _client.patch(
        Uri.https('www.googleapis.com', '/upload/drive/v3/files/$id', {'uploadType': 'media'}),
        headers: {..._headers, 'Content-Type': 'application/octet-stream'},
        body: encryptedData,
      ).timeout(const Duration(seconds: 45));
      if (response.statusCode == HttpStatus.unauthorized) {
        throw Exception('Session Google expirée. Reconnectez votre compte puis réessayez.');
      }
      if (response.statusCode != HttpStatus.ok) {
        throw Exception('Mise à jour Google Drive impossible (${response.statusCode}).');
      }
      return;
    }

    final boundary = 'pyramidbrowser_${DateTime.now().microsecondsSinceEpoch}';
    final metadata = jsonEncode({
      'name': 'PyramidBrowser-vault-v1',
      'mimeType': 'application/octet-stream',
      'parents': ['appDataFolder'],
    });
    final body = StringBuffer()
      ..write('--$boundary\r\n')
      ..write('Content-Type: application/json; charset=UTF-8\r\n\r\n')
      ..write('$metadata\r\n')
      ..write('--$boundary\r\n')
      ..write('Content-Type: application/octet-stream\r\n\r\n')
      ..write('$encryptedData\r\n')
      ..write('--$boundary--');

    final response = await _client.post(
      Uri.https('www.googleapis.com', '/upload/drive/v3/files', {
        'uploadType': 'multipart',
        'fields': 'id,name',
      }),
      headers: {
        ..._headers,
        'Content-Type': 'multipart/related; boundary=$boundary',
      },
      body: body.toString(),
    ).timeout(const Duration(seconds: 45));
    if (response.statusCode == HttpStatus.unauthorized) {
      throw Exception('Session Google expirée. Reconnectez votre compte puis réessayez.');
    }
    if (response.statusCode != HttpStatus.ok && response.statusCode != HttpStatus.created) {
      throw Exception('Création du coffre Google Drive impossible (${response.statusCode}) : ${response.body}');
    }
  }

  Future<String?> _findFileId() async {
    final response = await _client.get(
      Uri.https('www.googleapis.com', '/drive/v3/files', {
        'q': "name='PyramidBrowser-vault-v1' and 'appDataFolder' in parents and trashed=false",
        'spaces': 'appDataFolder',
        'pageSize': '1',
        'fields': 'files(id,name)',
      }),
      headers: _headers,
    ).timeout(const Duration(seconds: 30));
    if (response.statusCode == HttpStatus.unauthorized) {
      throw Exception('Session Google expirée. Reconnectez votre compte puis réessayez.');
    }
    if (response.statusCode != HttpStatus.ok) {
      throw Exception('Accès au dossier privé Google Drive impossible (${response.statusCode}) : ${response.body}');
    }
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    final files = data['files'] as List? ?? const [];
    if (files.isEmpty) return null;
    return (files.first as Map<String, dynamic>)['id'] as String?;
  }
}
