// Added by Neulinc
import 'package:localsend_app/kutuma/update/update_proxy.dart';
import 'package:localsend_isolates/rust/api/update.dart' as rust_update;

/// The web requests of the update, made by the native library.
abstract class UpdateTransport {
  /// Returns the status and the body, which may not be larger than [maxBytes].
  Future<(int, List<int>)> fetch(Uri url, {String? accept, required int maxBytes});

  /// Writes the file at [url] to [path] and reports the number of bytes received so far.
  Stream<int> download(Uri url, String path, {required int maxBytes});
}

/// Certificates are verified by Windows, unlike with Dart's `HttpClient`, and its proxy setting applies.
class RustUpdateTransport implements UpdateTransport {
  const RustUpdateTransport();

  @override
  Future<(int, List<int>)> fetch(Uri url, {String? accept, required int maxBytes}) async {
    final response = await rust_update.updateFetch(url: url.toString(), accept: accept, proxy: findUpdateProxy(url), maxBytes: maxBytes);
    return (response.status, response.body);
  }

  @override
  Stream<int> download(Uri url, String path, {required int maxBytes}) {
    return rust_update
        .updateDownload(url: url.toString(), path: path, proxy: findUpdateProxy(url), maxBytes: BigInt.from(maxBytes))
        .map((received) => received.toInt());
  }
}
