// Added by Neulinc
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:localsend_app/kutuma/update/update_config.dart';
import 'package:localsend_app/util/native/exit_helper.dart';
import 'package:localsend_app/util/native/tray_helper.dart';
import 'package:localsend_isolates/rust/api/crypto.dart' as rust_crypto;
import 'package:logging/logging.dart';

final _logger = Logger('Update');

/// An Ed25519 signature has this many bytes.
const _signatureLength = 64;
const _timeout = Duration(seconds: 30);
const _tempPrefix = 'kutuma-update-';

/// A published release that is newer than the running app.
class UpdateRelease {
  final String version;
  final Uri url;
  final int size;

  /// Lower case hex, as reported by GitHub for the release file.
  final String sha256;

  /// The signature of the installer, made with the update key.
  final Uri signatureUrl;

  const UpdateRelease({required this.version, required this.url, required this.size, required this.sha256, required this.signatureUrl});

  String get fileName => installerName(version);

  /// What the update key signs. The name holds the version, so an old installer cannot be offered as a newer one.
  String get signedMessage => 'kutuma-update-v1\n$fileName\n$size\n$sha256\n';
}

String installerName(String version) => 'Kutuma-$version-windows-x86-64-setup.exe';

/// Fails unless [signature] is the signature of [message] made with the private key of [publicKey].
typedef SignatureVerifier = Future<void> Function(List<int> publicKey, String message, List<int> signature);

Future<void> _verifyWithRust(List<int> publicKey, String message, List<int> signature) async {
  await rust_crypto.verifyUpdateSignature(publicKeyDer: publicKey, message: message, signature: signature);
}

abstract class UpdateBackend {
  /// Returns `null` if there is no newer version. Throws if that could not be found out.
  Future<UpdateRelease?> check(String currentVersion);

  /// Returns the installer. Throws if it could not be downloaded or is not the file of the release.
  Future<File> download(UpdateRelease release, void Function(double progress) onProgress);

  /// Starts the installer and quits the app. Throws if the installer could not be started, and an
  /// [UpdateBusyException] if [isBusy] says that quitting would cut off a transfer.
  Future<void> install(UpdateRelease release, File installer, {required bool Function() isBusy});
}

/// Whether [a] is a higher version than [b]. Both are "major.minor.patch".
bool isNewerVersion(String a, String b) {
  final x = _parseVersion(a);
  final y = _parseVersion(b);
  for (var i = 0; i < 3; i++) {
    if (x[i] != y[i]) {
      return x[i] > y[i];
    }
  }
  return false;
}

List<int> _parseVersion(String version) {
  final match = RegExp(r'^(\d{1,6})\.(\d{1,6})\.(\d{1,6})$').firstMatch(version);
  if (match == null) {
    throw FormatException('Not a version: $version');
  }
  return [for (var i = 1; i <= 3; i++) int.parse(match.group(i)!)];
}

/// Reads GitHub's "latest release" answer. A newer release without a verifiable and signed installer is an error.
UpdateRelease? parseRelease(Map<String, dynamic> json, {required String currentVersion, required String downloadPrefix}) {
  final tag = json['tag_name'] as String;
  final version = tag.startsWith('v') ? tag.substring(1) : tag;
  if (!isNewerVersion(version, currentVersion)) {
    return null;
  }

  final name = installerName(version);
  final assets = (json['assets'] as List).cast<Map<String, dynamic>>();
  Map<String, dynamic> find(String file) =>
      assets.firstWhere((a) => a['name'] == file, orElse: () => throw FormatException('Release $tag has no $file'));
  final asset = find(name);
  final signatureUrl = find('$name.sig')['browser_download_url'] as String;
  final url = asset['browser_download_url'] as String;
  final digest = RegExp(r'^sha256:([0-9a-f]{64})$').firstMatch((asset['digest'] as String?) ?? '');
  final size = asset['size'] as int;

  if (!url.startsWith(downloadPrefix) || !signatureUrl.startsWith(downloadPrefix) || digest == null || size <= 0) {
    throw FormatException('Release $tag has no verifiable installer');
  }

  return UpdateRelease(version: version, url: Uri.parse(url), size: size, sha256: digest.group(1)!, signatureUrl: Uri.parse(signatureUrl));
}

class GitHubUpdateBackend implements UpdateBackend {
  final Uri latestReleaseUrl;
  final String downloadPrefix;
  final List<int> publicKey;
  final SignatureVerifier verifySignature;

  GitHubUpdateBackend({Uri? latestReleaseUrl, String? downloadPrefix, List<int>? publicKey, this.verifySignature = _verifyWithRust})
    : latestReleaseUrl = latestReleaseUrl ?? updateFeedUrl,
      downloadPrefix = downloadPrefix ?? updateDownloadPrefix,
      publicKey = publicKey ?? base64Decode(updatePublicKey);

  @override
  Future<UpdateRelease?> check(String currentVersion) async {
    final client = _client();
    try {
      final response = await _get(client, latestReleaseUrl, accept: 'application/vnd.github+json');
      if (response.statusCode == HttpStatus.notFound) {
        // Nothing has been published yet.
        await response.drain<void>();
        return null;
      }
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException('Status ${response.statusCode}', uri: latestReleaseUrl);
      }
      final body = await response.transform(utf8.decoder).join().timeout(_timeout);
      return parseRelease(jsonDecode(body) as Map<String, dynamic>, currentVersion: currentVersion, downloadPrefix: downloadPrefix);
    } finally {
      client.close(force: true);
    }
  }

  @override
  Future<File> download(UpdateRelease release, void Function(double progress) onProgress) async {
    await _deleteOldDownloads();
    final directory = await Directory.systemTemp.createTemp(_tempPrefix);
    final file = File('${directory.path}${Platform.pathSeparator}${release.fileName}');
    final client = _client();
    try {
      final response = await _get(client, release.url);
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException('Status ${response.statusCode}', uri: release.url);
      }

      var received = 0;
      final sink = file.openWrite();
      try {
        await sink.addStream(
          response.timeout(_timeout).map((chunk) {
            received += chunk.length;
            if (received > release.size) {
              throw const HttpException('The file is larger than the release says');
            }
            onProgress(received / release.size);
            return chunk;
          }),
        );
      } finally {
        await sink.close();
      }

      // Kept next to the installer, to be checked again before it runs.
      await _signatureFile(file).writeAsBytes(await _downloadSignature(client, release));
      await _verify(release, file);
      return file;
    } catch (_) {
      await _deleteQuietly(directory);
      rethrow;
    } finally {
      client.close(force: true);
    }
  }

  @override
  Future<void> install(UpdateRelease release, File installer, {required bool Function() isBusy}) async {
    // The file has been waiting on disk since it was verified.
    await _verify(release, installer);
    // A transfer may have started during the check.
    if (isBusy()) {
      throw const UpdateBusyException();
    }
    await Process.start(
      installer.path,
      // /RELAUNCH is read by the installer script, which then starts the new version.
      ['/SILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/CLOSEAPPLICATIONS', '/RELAUNCH'],
      mode: ProcessStartMode.detached,
    );
    await destroyTray();
    await exitApp();
  }

  File _signatureFile(File installer) => File('${installer.path}.sig');

  Future<List<int>> _downloadSignature(HttpClient client, UpdateRelease release) async {
    final response = await _get(client, release.signatureUrl);
    if (response.statusCode != HttpStatus.ok) {
      throw HttpException('Status ${response.statusCode}', uri: release.signatureUrl);
    }
    final bytes = <int>[];
    await for (final chunk in response.timeout(_timeout)) {
      bytes.addAll(chunk);
      if (bytes.length > _signatureLength) {
        throw const UpdateVerificationException();
      }
    }
    return bytes;
  }

  HttpClient _client() => HttpClient()
    ..connectionTimeout = _timeout
    ..userAgent = 'Kutuma';

  Future<HttpClientResponse> _get(HttpClient client, Uri url, {String? accept}) async {
    final request = await client.getUrl(url).timeout(_timeout);
    if (accept != null) {
      request.headers.set(HttpHeaders.acceptHeader, accept);
    }
    return request.close().timeout(_timeout);
  }

  Future<void> _verify(UpdateRelease release, File file) async {
    final length = await file.length();
    final digest = await sha256.bind(file.openRead()).first;
    if (length != release.size || digest.toString() != release.sha256) {
      throw const UpdateVerificationException();
    }
    try {
      await verifySignature(publicKey, release.signedMessage, await _signatureFile(file).readAsBytes());
    } catch (e) {
      _logger.warning('The signature of the installer does not verify', e);
      throw const UpdateVerificationException();
    }
  }

  Future<void> _deleteOldDownloads() async {
    try {
      await for (final entry in Directory.systemTemp.list()) {
        final name = entry.path.split(Platform.pathSeparator).last;
        if (entry is Directory && name.startsWith(_tempPrefix)) {
          await _deleteQuietly(entry);
        }
      }
    } catch (e) {
      _logger.warning('Could not look for old downloads', e);
    }
  }

  Future<void> _deleteQuietly(Directory directory) async {
    try {
      await directory.delete(recursive: true);
    } catch (e) {
      _logger.warning('Could not delete ${directory.path}', e);
    }
  }
}

/// The downloaded file is not the one of the release.
class UpdateVerificationException implements Exception {
  const UpdateVerificationException();

  @override
  String toString() => 'The downloaded installer does not match the release or its signature';
}

/// A transfer is running, so the app must not quit now.
class UpdateBusyException implements Exception {
  const UpdateBusyException();
}
