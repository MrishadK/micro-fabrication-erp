import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:extension_google_sign_in_as_googleapis_auth/extension_google_sign_in_as_googleapis_auth.dart';
import 'package:googleapis_auth/auth_io.dart';
import 'package:path/path.dart' as p;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import '../database_helper.dart';

class GoogleDriveService {
  // Singleton
  static final GoogleDriveService instance = GoogleDriveService._init();
  GoogleDriveService._init();

  // --- CONFIGURATION ---
  static const String _folderName = "MICRO BACKUP";
  static const int _maxBackups = 30; // Maximum number of backups to keep
  static const String _defaultDesktopClientId = String.fromEnvironment(
    'DESKTOP_GOOGLE_CLIENT_ID',
    defaultValue: '540848984717-oc2fa8bvei7jjk55qk3felb5aavflhk2.apps.googleusercontent.com',
  );
  static const String _defaultDesktopClientSecret = String.fromEnvironment(
    'DESKTOP_GOOGLE_CLIENT_SECRET',
    defaultValue: '',
  );

  static final List<String> _scopes = [
    drive.DriveApi.driveFileScope,
  ];

  final GoogleSignIn _googleSignIn = GoogleSignIn(
    scopes: [drive.DriveApi.driveFileScope],
  );

  GoogleSignInAccount? _mobileUser;
  AutoRefreshingAuthClient? _desktopAuthClient;

  // Cached User Details for Desktop & Mobile
  String? _cachedDisplayName;
  String? _cachedEmail;
  String? _cachedPhotoUrl;

  GoogleSignInAccount? get currentUser => _mobileUser;
  String? get displayName => _mobileUser?.displayName ?? _cachedDisplayName;
  String? get email => _mobileUser?.email ?? _cachedEmail;
  String? get photoUrl => _mobileUser?.photoUrl ?? _cachedPhotoUrl;
  bool get isSignedIn =>
      _mobileUser != null || _desktopAuthClient != null || _cachedEmail != null;

  /// Helper: Check if running on desktop
  bool get isDesktop =>
      !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

  /// 1. Sign In (Cross-Platform)
  Future<bool> signIn() async {
    try {
      if (isDesktop) {
        return await _signInDesktop();
      } else {
        _mobileUser = await _googleSignIn.signInSilently();
        _mobileUser ??= await _googleSignIn.signIn();
        if (_mobileUser != null) {
          await _saveProfileLocally(
            _mobileUser!.displayName,
            _mobileUser!.email,
            _mobileUser!.photoUrl,
          );
          return true;
        }
        return false;
      }
    } catch (e) {
      debugPrint("Sign in error: $e");
      return false;
    }
  }

  /// Load desktop OAuth credentials from SharedPreferences, desktop_oauth.json, or environment
  Future<Map<String, String>> _loadDesktopCredentials() async {
    final prefs = await SharedPreferences.getInstance();
    String? clientId = prefs.getString('custom_desktop_client_id')?.trim();
    String? clientSecret = prefs.getString('custom_desktop_client_secret')?.trim();

    if (clientId != null && clientId.isNotEmpty) {
      return {
        'client_id': clientId,
        'client_secret': clientSecret ?? '',
      };
    }

    // Try reading desktop_oauth.json from local disk if not yet saved in prefs
    try {
      final potentialPaths = [
        'desktop_oauth.json',
        p.join(Directory.current.path, 'desktop_oauth.json'),
        p.join(File(Platform.resolvedExecutable).parent.path, 'desktop_oauth.json'),
      ];

      for (final path in potentialPaths) {
        final file = File(path);
        if (file.existsSync()) {
          final content = await file.readAsString();
          final parsed = jsonDecode(content);
          if (parsed is Map) {
            final Map credMap = (parsed['installed'] is Map)
                ? parsed['installed']
                : parsed;
            final fileClientId = credMap['client_id']?.toString().trim();
            final fileClientSecret = credMap['client_secret']?.toString().trim();
            if (fileClientId != null && fileClientId.isNotEmpty) {
              clientId = fileClientId;
              clientSecret = fileClientSecret;
              // Cache into prefs for subsequent runs
              await prefs.setString('custom_desktop_client_id', clientId);
              if (clientSecret != null && clientSecret.isNotEmpty) {
                await prefs.setString('custom_desktop_client_secret', clientSecret);
              }
              break;
            }
          }
        }
      }
    } catch (e) {
      debugPrint("Error reading desktop_oauth.json: $e");
    }

    clientId ??= Platform.environment['DESKTOP_GOOGLE_CLIENT_ID'] ?? _defaultDesktopClientId;
    clientSecret ??= Platform.environment['DESKTOP_GOOGLE_CLIENT_SECRET'] ??
        (_defaultDesktopClientSecret.isNotEmpty ? _defaultDesktopClientSecret : null);

    return {
      'client_id': clientId,
      'client_secret': clientSecret ?? '',
    };
  }

  /// Helper to get configured ClientId
  Future<ClientId> _getConfiguredClientId() async {
    final creds = await _loadDesktopCredentials();
    final clientId = creds['client_id'] ?? _defaultDesktopClientId;
    final clientSecret = creds['client_secret'];
    return ClientId(
      clientId,
      (clientSecret != null && clientSecret.isNotEmpty) ? clientSecret : null,
    );
  }

  Future<void> setCustomCredentials({required String clientId, String? clientSecret}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('custom_desktop_client_id', clientId.trim());
    if (clientSecret != null && clientSecret.trim().isNotEmpty) {
      await prefs.setString('custom_desktop_client_secret', clientSecret.trim());
    } else {
      await prefs.remove('custom_desktop_client_secret');
    }
  }

  Future<String> getActiveClientId() async {
    final creds = await _loadDesktopCredentials();
    return creds['client_id'] ?? _defaultDesktopClientId;
  }

  Future<String?> getActiveClientSecret() async {
    final creds = await _loadDesktopCredentials();
    final secret = creds['client_secret'];
    return (secret != null && secret.isNotEmpty) ? secret : null;
  }

  /// Generates a URL-safe random string for PKCE code_verifier / OAuth state.
  static String _generateRandomUrlSafe(int length) {
    const chars =
        '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz-._~';
    final rnd = Random.secure();
    return List.generate(length, (_) => chars[rnd.nextInt(chars.length)]).join();
  }

  /// Desktop Sign In via RFC 8252 Loopback OAuth (127.0.0.1 IPv4).
  /// Avoids Windows 10 `localhost` IPv4/IPv6 mismatch and handles `/favicon.ico`
  /// or error cases cleanly by always returning an HTML page to the browser.
  Future<bool> _signInDesktop() async {
    HttpServer? server;
    try {
      final clientId = await _getConfiguredClientId();
      _desktopAuthClient?.close();
      _desktopAuthClient = null;

      // Bind explicit IPv4 loopback 127.0.0.1 so Chrome/Edge on Windows 10 never
      // hits ::1 vs 127.0.0.1 DNS resolution failures.
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final redirectUri = 'http://127.0.0.1:${server.port}';

      final codeVerifier = _generateRandomUrlSafe(64);
      final state = _generateRandomUrlSafe(32);
      final challengeBytes = sha256.convert(ascii.encode(codeVerifier)).bytes;
      final codeChallenge = base64UrlEncode(challengeBytes).replaceAll('=', '');

      final authUri = Uri.https('accounts.google.com', '/o/oauth2/v2/auth', {
        'client_id': clientId.identifier,
        'response_type': 'code',
        'redirect_uri': redirectUri,
        'scope': _scopes.join(' '),
        'code_challenge': codeChallenge,
        'code_challenge_method': 'S256',
        'access_type': 'offline',
        'prompt': 'consent',
        'state': state,
      });

      if (await canLaunchUrl(authUri)) {
        await launchUrl(authUri, mode: LaunchMode.externalApplication);
      } else {
        throw 'Could not launch Google Sign-In URL';
      }

      AccessCredentials? credentials;
      await for (final request
          in server.timeout(const Duration(minutes: 5))) {
        // Ignore browser preconnects / favicon requests without aborting login
        if (request.uri.path == '/favicon.ico') {
          request.response.statusCode = HttpStatus.notFound;
          await request.response.close();
          continue;
        }

        final params = request.uri.queryParameters;
        final error = params['error'];
        final code = params['code'];
        final returnedState = params['state'];

        String? failureMsg;
        if (error != null) {
          failureMsg = 'Google authorization cancelled or denied ($error).';
        } else if (returnedState != state) {
          failureMsg = 'Security state mismatch. Please retry Sign In.';
        } else if (code == null || code.isEmpty) {
          failureMsg = 'Missing authorization code from Google.';
        } else {
          try {
            final tokenBody = <String, String>{
              'client_id': clientId.identifier,
              if (clientId.secret != null && clientId.secret!.isNotEmpty)
                'client_secret': clientId.secret!,
              'code': code,
              'code_verifier': codeVerifier,
              'redirect_uri': redirectUri,
              'grant_type': 'authorization_code',
            };
            final tokenRes = await http.post(
              Uri.https('oauth2.googleapis.com', '/token'),
              headers: {'Content-Type': 'application/x-www-form-urlencoded'},
              body: tokenBody,
            );
            final Map<String, dynamic> json =
                jsonDecode(tokenRes.body) as Map<String, dynamic>;
            if (tokenRes.statusCode != 200 || json['access_token'] == null) {
              final errDesc = json['error_description'] ?? json['error'] ?? tokenRes.body;
              failureMsg = 'Token exchange failed: $errDesc';
            } else {
              final accessTokenStr = json['access_token'] as String;
              final refreshTokenStr = json['refresh_token'] as String?;
              final expiresIn = (json['expires_in'] as num?)?.toInt() ?? 3600;
              final expiry =
                  DateTime.now().toUtc().add(Duration(seconds: expiresIn));
              credentials = AccessCredentials(
                AccessToken('Bearer', accessTokenStr, expiry),
                refreshTokenStr,
                _scopes,
              );
            }
          } catch (e) {
            failureMsg = 'Could not reach Google servers: $e';
          }
        }

        // Always return a valid HTML response so the browser never shows a broken page
        request.response
          ..statusCode = HttpStatus.ok
          ..headers.set('content-type', 'text/html; charset=UTF-8')
          ..write(
            failureMsg == null
                ? _buildPostAuthHtml()
                : _buildPostAuthErrorHtml(failureMsg),
          );
        await request.response.flush();
        await request.response.close();

        if (failureMsg != null) {
          throw failureMsg;
        }
        break;
      }

      if (credentials == null) return false;

      final client = autoRefreshingClient(clientId, credentials, http.Client());
      _desktopAuthClient = client;

      // Save credentials for silent sign-in
      final prefs = await SharedPreferences.getInstance();
      if (client.credentials.refreshToken != null) {
        await prefs.setString(
          'desktop_gdrive_refresh_token',
          client.credentials.refreshToken!,
        );
      }
      await prefs.setString(
        'desktop_gdrive_access_token',
        client.credentials.accessToken.data,
      );
      await prefs.setString(
        'desktop_gdrive_token_expiry',
        client.credentials.accessToken.expiry.toIso8601String(),
      );

      // Fetch user profile from Google Drive endpoint
      await _fetchDesktopUserProfile(client);
      return true;
    } catch (e) {
      debugPrint("Desktop Sign-in failed: $e");
      return false;
    } finally {
      await server?.close(force: true);
    }
  }

  static String _buildPostAuthErrorHtml(String errorMessage) {
    final safeMsg = const HtmlEscape().convert(errorMessage);
    return '''<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <title>Google Drive Sign-In Error • Micro</title>
  <style>
    body { font-family: "Segoe UI", sans-serif; background: #FEF2F2; color: #111827;
           display: flex; align-items: center; justify-content: center; min-height: 100vh; margin: 0; }
    .card { background: #FFF; border: 1px solid #FECACA; border-radius: 16px;
            max-width: 440px; padding: 32px; text-align: center; box-shadow: 0 10px 25px rgba(0,0,0,0.06); }
    h1 { font-size: 20px; color: #991B1B; margin-bottom: 10px; }
    p { font-size: 14px; color: #4B5563; line-height: 1.5; }
  </style>
</head>
<body>
  <div class="card">
    <h1>Google Drive Connection Failed</h1>
    <p>$safeMsg</p>
    <p style="margin-top:14px;font-size:12px;color:#6B7280;">You may close this tab and try again in Micro Manager.</p>
  </div>
</body>
</html>''';
  }

  /// Silent Sign In on app startup
  Future<bool> signInSilently() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _cachedDisplayName = prefs.getString('cached_user_name');
      _cachedEmail = prefs.getString('cached_user_email');
      _cachedPhotoUrl = prefs.getString('cached_user_photo');

      if (isDesktop) {
        final refreshToken = prefs.getString('desktop_gdrive_refresh_token');
        final accessTokenData = prefs.getString('desktop_gdrive_access_token');
        final expiryStr = prefs.getString('desktop_gdrive_token_expiry');

        if (refreshToken != null && accessTokenData != null) {
          final expiry = DateTime.tryParse(expiryStr ?? '')?.toUtc() ??
              DateTime.now().toUtc().add(const Duration(hours: 1));
          final credentials = AccessCredentials(
            AccessToken('Bearer', accessTokenData, expiry),
            refreshToken,
            _scopes,
          );

          final clientId = await _getConfiguredClientId();
          _desktopAuthClient = autoRefreshingClient(
            clientId,
            credentials,
            http.Client(),
          );
          return true;
        }
        return false;
      } else {
        _mobileUser = await _googleSignIn.signInSilently();
        return _mobileUser != null;
      }
    } catch (e) {
      debugPrint("Silent sign in error: $e");
      return false;
    }
  }

  Future<void> _fetchDesktopUserProfile(http.Client client) async {
    try {
      final driveApi = drive.DriveApi(client);
      final about = await driveApi.about.get($fields: 'user');
      if (about.user != null) {
        _cachedDisplayName = about.user!.displayName;
        _cachedEmail = about.user!.emailAddress;
        _cachedPhotoUrl = about.user!.photoLink;
        await _saveProfileLocally(
          _cachedDisplayName,
          _cachedEmail,
          _cachedPhotoUrl,
        );
        return;
      }
    } catch (e) {
      debugPrint("Could not fetch user profile via Drive about: $e");
    }

    try {
      final response = await client.get(
        Uri.parse('https://www.googleapis.com/oauth2/v2/userinfo'),
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        _cachedDisplayName = data['name'];
        _cachedEmail = data['email'];
        _cachedPhotoUrl = data['picture'];
        await _saveProfileLocally(
          _cachedDisplayName,
          _cachedEmail,
          _cachedPhotoUrl,
        );
      }
    } catch (e) {
      debugPrint("Could not fetch user profile: $e");
    }
  }

  Future<void> _saveProfileLocally(
    String? name,
    String? email,
    String? photoUrl,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    if (name != null) await prefs.setString('cached_user_name', name);
    if (email != null) await prefs.setString('cached_user_email', email);
    if (photoUrl != null) await prefs.setString('cached_user_photo', photoUrl);
    _cachedDisplayName = name;
    _cachedEmail = email;
    _cachedPhotoUrl = photoUrl;
  }

  /// 2. Sign Out
  Future<void> signOut() async {
    try {
      if (isDesktop) {
        _desktopAuthClient?.close();
        _desktopAuthClient = null;
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove('desktop_gdrive_refresh_token');
        await prefs.remove('desktop_gdrive_access_token');
        await prefs.remove('desktop_gdrive_token_expiry');
        await prefs.remove('cached_user_name');
        await prefs.remove('cached_user_email');
        await prefs.remove('cached_user_photo');
      } else {
        await _googleSignIn.disconnect();
        await _googleSignIn.signOut();
        _mobileUser = null;
      }
      _cachedDisplayName = null;
      _cachedEmail = null;
      _cachedPhotoUrl = null;
    } catch (e) {
      debugPrint("Sign out error: $e");
    }
  }

  /// Helper to get an authenticated HTTP Client for Drive API
  Future<http.Client?> _getAuthenticatedClient() async {
    if (isDesktop) {
      if (_desktopAuthClient == null) {
        final success = await signInSilently();
        if (!success) {
          final loggedIn = await signIn();
          if (!loggedIn) return null;
        }
      }
      return _desktopAuthClient;
    } else {
      if (_mobileUser == null) {
        _mobileUser = await _googleSignIn.signInSilently();
        _mobileUser ??= await _googleSignIn.signIn();
      }
      if (_mobileUser == null) return null;
      return await _googleSignIn.authenticatedClient();
    }
  }

  /// 3. Upload Database (Backup to Google Drive)
  Future<String?> uploadDatabase() async {
    final client = await _getAuthenticatedClient();
    if (client == null) return null;

    final driveApi = drive.DriveApi(client);

    // Get Local DB File
    final dbPathStr = await DatabaseHelper.instance.getPublicDataPath();
    final dbFile = File(p.join(dbPathStr, 'fab_shop_pro.db'));

    if (!dbFile.existsSync()) {
      debugPrint("DB file does not exist at ${dbFile.path}");
      return null;
    }

    // 1. Try to find the folder "MICRO BACKUP"
    String? folderId = await _getFolderId(driveApi, _folderName);

    // 2. If it doesn't exist, create it automatically
    if (folderId == null) {
      folderId = await _createFolder(driveApi, _folderName);
    }

    // Prepare File Metadata
    var driveFile = drive.File();
    driveFile.name =
        "backup_${DateTime.now().toIso8601String().replaceAll(':', '-')}.db";
    driveFile.parents = [folderId];

    // Upload
    final media = drive.Media(dbFile.openRead(), dbFile.lengthSync());
    final result = await driveApi.files.create(driveFile, uploadMedia: media);

    // Clean up old backups exceeding limit
    await _cleanupOldBackups(driveApi, folderId);

    // Update last backup time
    final prefs = await SharedPreferences.getInstance();
    final now = DateTime.now().toString().split('.')[0];
    await prefs.setString('last_backup_time', now);

    return result.id;
  }

  /// 4. Restore Database from Google Drive (e.g. from Android)
  Future<bool> restoreLatestBackup() async {
    final client = await _getAuthenticatedClient();
    if (client == null) return false;

    final driveApi = drive.DriveApi(client);

    // Find Backup Folder
    final folderId = await _getFolderId(driveApi, _folderName);
    if (folderId == null) return false;

    // Find Latest File inside that folder
    final fileList = await driveApi.files.list(
      q: "'$folderId' in parents and trashed = false",
      orderBy: "createdTime desc",
      pageSize: 1,
    );

    if (fileList.files == null || fileList.files!.isEmpty) return false;

    final backupFile = fileList.files!.first;
    final String fileId = backupFile.id!;

    // Download file
    final drive.Media media =
        await driveApi.files.get(
              fileId,
              downloadOptions: drive.DownloadOptions.fullMedia,
            )
            as drive.Media;

    // Safely close active database connection before replacing
    await DatabaseHelper.instance.close();

    // Save to Local DB Path
    final dbPathStr = await DatabaseHelper.instance.getPublicDataPath();
    final targetDir = Directory(dbPathStr);
    if (!await targetDir.exists()) await targetDir.create(recursive: true);

    final saveFile = File(p.join(dbPathStr, 'fab_shop_pro.db'));

    final List<int> dataStore = [];
    await media.stream.forEach((data) {
      dataStore.addAll(data);
    });

    await saveFile.writeAsBytes(dataStore, flush: true);

    // Reopen database to verify
    await DatabaseHelper.instance.database;
    return true;
  }

  /// 5. List available backups with details
  Future<List<Map<String, dynamic>>> listBackups() async {
    final client = await _getAuthenticatedClient();
    if (client == null) return [];

    try {
      final driveApi = drive.DriveApi(client);
      final folderId = await _getFolderId(driveApi, _folderName);
      if (folderId == null) return [];

      final fileList = await driveApi.files.list(
        q: "'$folderId' in parents and trashed = false",
        orderBy: "createdTime desc",
        pageSize: 10,
        $fields: "files(id, name, createdTime, size)",
      );

      return fileList.files?.map((f) {
            final sizeBytes = int.tryParse(f.size ?? '0') ?? 0;
            final sizeFormatted = sizeBytes > 0
                ? "${(sizeBytes / (1024 * 1024)).toStringAsFixed(2)} MB"
                : "";
            return {
              'id': f.id ?? '',
              'name': f.name ?? 'backup.db',
              'createdTime': f.createdTime?.toLocal().toString().split('.')[0] ?? '',
              'size': sizeFormatted,
            };
          }).toList() ??
          [];
    } catch (e) {
      debugPrint("List backups error: $e");
      return [];
    }
  }

  // --- Helpers ---

  Future<String?> _getFolderId(drive.DriveApi api, String folderName) async {
    final list = await api.files.list(
      q: "mimeType = 'application/vnd.google-apps.folder' and name = '$folderName' and trashed = false",
    );
    if (list.files?.isNotEmpty ?? false) return list.files!.first.id;
    return null;
  }

  Future<String> _createFolder(drive.DriveApi api, String folderName) async {
    var folder = drive.File();
    folder.name = folderName;
    folder.mimeType = "application/vnd.google-apps.folder";
    final result = await api.files.create(folder);
    return result.id!;
  }

  Future<void> _cleanupOldBackups(drive.DriveApi api, String folderId) async {
    try {
      final fileList = await api.files.list(
        q: "'$folderId' in parents and trashed = false",
        orderBy: "createdTime asc",
        pageSize: 100,
      );

      final files = fileList.files;
      if (files != null && files.length > _maxBackups) {
        int excessCount = files.length - _maxBackups;
        for (int i = 0; i < excessCount; i++) {
          final fileId = files[i].id;
          if (fileId != null) {
            await api.files.delete(fileId);
            debugPrint("Deleted old backup: ${files[i].name}");
          }
        }
      }
    } catch (e) {
      debugPrint("Failed to clean up old backups: $e");
    }
  }

  /// Minimal HTML page served to the browser upon successful Google OAuth authorization
  static String _buildPostAuthHtml() {
    return '''<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <title>Google Drive Connected • Micro</title>
  <style>
    * {
      box-sizing: border-box;
      margin: 0;
      padding: 0;
      font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
    }
    body {
      min-height: 100vh;
      display: flex;
      align-items: center;
      justify-content: center;
      background: #F9FAFB;
      color: #111827;
      padding: 20px;
    }
    .card {
      background: #FFFFFF;
      border: 1px solid #E5E7EB;
      border-radius: 12px;
      padding: 36px 28px;
      max-width: 420px;
      width: 100%;
      text-align: center;
      box-shadow: 0 1px 3px rgba(0, 0, 0, 0.04);
    }
    .check-icon {
      width: 44px;
      height: 44px;
      margin: 0 auto 16px;
      background: #ECFDF5;
      border: 1px solid #A7F3D0;
      border-radius: 50%;
      display: flex;
      align-items: center;
      justify-content: center;
    }
    .check-icon svg {
      width: 22px;
      height: 22px;
      stroke: #059669;
      stroke-width: 2.5;
      fill: none;
      stroke-linecap: round;
      stroke-linejoin: round;
    }
    h1 {
      font-size: 18px;
      font-weight: 600;
      color: #111827;
      margin-bottom: 8px;
    }
    p {
      font-size: 14px;
      color: #4B5563;
      line-height: 1.5;
    }
    .subtext {
      margin-top: 18px;
      padding-top: 14px;
      border-top: 1px solid #F3F4F6;
      font-size: 12px;
      color: #9CA3AF;
    }
  </style>
</head>
<body>
  <div class="card">
    <div class="check-icon">
      <svg viewBox="0 0 24 24">
        <polyline points="20 6 9 17 4 12"></polyline>
      </svg>
    </div>
    <h1>Google Drive Connected</h1>
    <p>You can close this page now and return to the Micro app.</p>
    <div class="subtext">Micro • Industrial Fabrication ERP</div>
  </div>
  <script>
    try { window.close(); } catch (e) {}
  </script>
</body>
</html>''';
  }

  /// Checks active internet connection by pinging Google DNS / domains
  Future<bool> checkInternetConnection() async {
    try {
      final result = await InternetAddress.lookup('google.com')
          .timeout(const Duration(seconds: 3));
      return result.isNotEmpty && result[0].rawAddress.isNotEmpty;
    } catch (_) {
      try {
        final result = await InternetAddress.lookup('8.8.8.8')
            .timeout(const Duration(seconds: 2));
        return result.isNotEmpty && result[0].rawAddress.isNotEmpty;
      } catch (_) {
        return false;
      }
    }
  }

  /// Verifies Google Drive connectivity and session validity without opening browser login.
  Future<Map<String, dynamic>> checkDriveConnectivity() async {
    final hasInternet = await checkInternetConnection();
    if (!hasInternet) {
      return {
        'connected': false,
        'reason': 'Failed: No internet connection',
        'isOffline': true,
      };
    }

    final prefs = await SharedPreferences.getInstance();
    if (isDesktop) {
      final refreshToken = prefs.getString('desktop_gdrive_refresh_token');
      if (refreshToken == null || refreshToken.isEmpty) {
        return {
          'connected': false,
          'reason': 'Failed: Google not logged in',
          'isOffline': false,
        };
      }

      // Stored token exists, attempt silent refresh
      try {
        final success =
            await signInSilently().timeout(const Duration(seconds: 5));
        if (!success || _desktopAuthClient == null) {
          return {
            'connected': false,
            'reason': 'Failed: Google session expired',
            'isOffline': false,
          };
        }

        // Verify API access
        final driveApi = drive.DriveApi(_desktopAuthClient!);
        await driveApi.about
            .get($fields: 'user')
            .timeout(const Duration(seconds: 4));
        return {
          'connected': true,
          'email': email ?? _cachedEmail ?? 'Google Drive Connected',
          'reason': null,
          'isOffline': false,
        };
      } on SocketException catch (_) {
        return {
          'connected': false,
          'reason': 'Failed: No internet connection',
          'isOffline': true,
        };
      } on drive.DetailedApiRequestError catch (apiErr) {
        if (apiErr.status == 401 || apiErr.status == 403) {
          return {
            'connected': false,
            'reason': 'Failed: Google Drive access denied',
            'isOffline': false,
          };
        }
        return {
          'connected': false,
          'reason': 'Failed: Unable to connect to Google Drive',
          'isOffline': false,
        };
      } catch (e) {
        final errStr = e.toString().toLowerCase();
        if (errStr.contains('timeout')) {
          return {
            'connected': false,
            'reason': 'Failed: Connection timed out',
            'isOffline': false,
          };
        }
        return {
          'connected': false,
          'reason': 'Failed: Unable to connect to Google Drive',
          'isOffline': false,
        };
      }
    } else {
      // Mobile
      try {
        final account = await _googleSignIn
            .signInSilently()
            .timeout(const Duration(seconds: 4));
        if (account == null) {
          return {
            'connected': false,
            'reason': 'Failed: Google not logged in',
            'isOffline': false,
          };
        }
        return {
          'connected': true,
          'email': account.email,
          'reason': null,
          'isOffline': false,
        };
      } catch (e) {
        return {
          'connected': false,
          'reason': 'Failed: Unable to connect to Google Drive',
          'isOffline': false,
        };
      }
    }
  }

  /// Retrieves metadata of the latest remote backup in MICRO BACKUP
  Future<Map<String, dynamic>?> getLatestBackupMetadata() async {
    try {
      final client = await _getAuthenticatedClient();
      if (client == null) return null;

      final driveApi = drive.DriveApi(client);
      final folderId = await _getFolderId(driveApi, _folderName);
      if (folderId == null) return null;

      final fileList = await driveApi.files.list(
        q: "'$folderId' in parents and trashed = false",
        orderBy: "createdTime desc",
        pageSize: 1,
        $fields: "files(id, name, createdTime, size, modifiedTime)",
      );

      if (fileList.files == null || fileList.files!.isEmpty) return null;
      final f = fileList.files!.first;
      return {
        'id': f.id,
        'name': f.name,
        'createdTime': f.createdTime,
        'modifiedTime': f.modifiedTime,
        'size': f.size,
      };
    } catch (e) {
      debugPrint("getLatestBackupMetadata error: $e");
      return null;
    }
  }
}
