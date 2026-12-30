// Added by Neulinc
// Collects the license files of the Rust crates compiled into the app.
// The license screen of the app only knows the Dart and Flutter packages.
//
//   fvm dart support/scripts/neusend_rust_licenses.dart <output file>
import 'dart:convert';
import 'dart:io';

const _rootCrate = 'rust_lib_localsend_app';
final _licenseFile = RegExp(r'^(licen[cs]e|copying|notice|unlicense|copyright)', caseSensitive: false);

void main(List<String> args) {
  final repository = File.fromUri(Platform.script).parent.parent.parent;
  final result = Process.runSync(
    'cargo',
    ['metadata', '--format-version', '1', '--locked', '--filter-platform', 'x86_64-pc-windows-msvc'],
    workingDirectory: repository.path,
    stdoutEncoding: utf8,
    stderrEncoding: utf8,
  );
  if (result.exitCode != 0) {
    stderr.write(result.stderr);
    exit(1);
  }

  final metadata = jsonDecode(result.stdout as String) as Map<String, dynamic>;
  final packages = {for (final p in (metadata['packages'] as List).cast<Map<String, dynamic>>()) p['id'] as String: p};
  final nodes = {for (final n in ((metadata['resolve'] as Map)['nodes'] as List).cast<Map<String, dynamic>>()) n['id'] as String: n};

  // Everything the plugin crate links, without dev and build dependencies.
  final pending = [packages.values.firstWhere((p) => p['name'] == _rootCrate)['id'] as String];
  final linked = <String>{};
  while (pending.isNotEmpty) {
    final id = pending.removeLast();
    if (!linked.add(id)) continue;
    for (final dep in (nodes[id]!['deps'] as List).cast<Map<String, dynamic>>()) {
      if ((dep['dep_kinds'] as List).any((kind) => (kind as Map)['kind'] == null)) {
        pending.add(dep['pkg'] as String);
      }
    }
  }

  // The crates of this repository are covered by LICENSE.
  final crates = [for (final id in linked) packages[id]!].where((p) => p['source'] != null).toList()
    ..sort((a, b) => (a['name'] as String).compareTo(b['name'] as String));
  final out = StringBuffer('Licenses of the Rust libraries included in NeuSend\n');
  final withoutFile = <String>[];
  for (final crate in crates) {
    final directory = File(crate['manifest_path'] as String).parent;
    final files = directory.listSync().whereType<File>().where((f) => _licenseFile.hasMatch(f.uri.pathSegments.last)).toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    out.writeln('\n${'=' * 80}\n${crate['name']} ${crate['version']}\nLicense: ${crate['license'] ?? 'see below'}');
    final authors = (crate['authors'] as List).join(', ');
    if (authors.isNotEmpty) out.writeln('Authors: $authors');
    if (crate['repository'] != null) out.writeln('Source: ${crate['repository']}');
    if (files.isEmpty) withoutFile.add('${crate['name']} (${crate['license']})');
    for (final file in files) {
      out.writeln('\n--- ${file.uri.pathSegments.last} ---\n${utf8.decode(file.readAsBytesSync(), allowMalformed: true).trim()}');
    }
  }
  File(args.single).writeAsStringSync(out.toString());
  stdout.writeln('${crates.length} crates, ${withoutFile.length} without a license file: ${withoutFile.join(', ')}');
}
