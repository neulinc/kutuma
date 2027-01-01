// Added by Neulinc
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:localsend_app/util/native/exit_helper.dart';
import 'package:localsend_app/util/native/tray_helper.dart';
import 'package:logging/logging.dart';

final _logger = Logger('Update');

const _latestReleaseUrl = 'https://api.github.com/repos/neulinc/kutuma/releases/latest';
const _downloadPrefix = 'https://github.com/neulinc/kutuma/releases/download/';
const _timeout = Duration(seconds: 30);
const _tempPrefix = 'kutuma-update-';

/// A published release that is newer than the running app.
class UpdateRelease {
  final String version;
  final Uri url;
  final int size;

  /// Lower case hex, as reported by GitHub for the release file.
  final String sha256;

  const UpdateRelease({required this.version, required this.url, required this.size, required this.sha256});
}

abstract class UpdateBackend {
  /// Returns `null` if there is no newer version. Throws if that could not be found out.
  Future<UpdateRelease?> check(String currentVersion);

  /// Returns the installer. Throws if it could not be downloaded or is not the file of the release.
  Future<File> download(UpdateRelease release, void Function(double progress) onProgress);

  /// Starts the installer and quits the app. Throws if the installer could not be started.
  Future<void> install(UpdateRelease release, File installer);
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

/// Reads GitHub's "latest release" answer. A newer release without a verifiable installer is an error.
UpdateRelease? parseRelease(Map<String, dynamic> json, {required String currentVersion, String downloadPrefix = _downloadPrefix}) {
  final tag = json['tag_name'] as String;
  final version = tag.startsWith('v') ? tag.substring(1) : tag;
  if (!isNewerVersion(version, currentVersion)) {
    return null;
  }

  final name = 'Kutuma-$version-windows-x86-64-setup.exe';
  final assets = (json['assets'] as List).cast<Map<String, dynamic>>();
  final asset = assets.firstWhere((a) => a['name'] == name, orElse: () => throw FormatException('Release $tag has no $name'));
  final url = asset['browser_download_url'] as String;
  final digest = RegExp(r'^sha256:([0-9a-f]{64})$').firstMatch((asset['digest'] as String?) ?? '');
  final size = asset['size'] as int;

  if (!url.startsWith(downloadPrefix) || digest == null || size <= 0) {
    throw FormatException('Release $tag has no verifiable installer');
  }

  return UpdateRelease(version: version, url: Uri.parse(url), size: size, sha256: digest.group(1)!);
}

class GitHubUpdateBackend implements UpdateBackend {
  final Uri latestReleaseUrl;
  final String downloadPrefix;

  GitHubUpdateBackend({Uri? latestReleaseUrl, this.downloadPrefix = _downloadPrefix})
    : latestReleaseUrl = latestReleaseUrl ?? Uri.parse(_latestReleaseUrl);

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
    final file = File('${directory.path}${Platform.pathSeparator}Kutuma-${release.version}-windows-x86-64-setup.exe');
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
  Future<void> install(UpdateRelease release, File installer) async {
    // The file has been waiting on disk since it was verified.
    await _verify(release, installer);
    await Process.start(
      installer.path,
      // /RELAUNCH is read by the installer script, which then starts the new version.
      ['/SILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/CLOSEAPPLICATIONS', '/RELAUNCH'],
      mode: ProcessStartMode.detached,
    );
    await destroyTray();
    await exitApp();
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
  String toString() => 'The downloaded installer does not match the release';
}
