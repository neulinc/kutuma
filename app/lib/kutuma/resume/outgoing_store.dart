// Added by Neulinc
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;

/// Unfinished transfers are forgotten this long after their last activity.
const resumeLifetime = Duration(days: 7);

class OutgoingFile {
  final String id;
  final String name;
  final String path;
  final int size;

  /// The modification time when the transfer started, in milliseconds since the epoch.
  final int? modified;
  final String fileType;

  /// Set once the receiver has the whole file.
  final bool done;
  final String? sha256;

  const OutgoingFile({
    required this.id,
    required this.name,
    required this.path,
    required this.size,
    required this.modified,
    required this.fileType,
    this.done = false,
    this.sha256,
  });

  OutgoingFile finished(String? sha256) =>
      OutgoingFile(id: id, name: name, path: path, size: size, modified: modified, fileType: fileType, done: true, sha256: sha256);

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'path': path,
    'size': size,
    'modified': modified,
    'fileType': fileType,
    'done': done,
    'sha256': sha256,
  };

  factory OutgoingFile.fromJson(Map<String, dynamic> json) => OutgoingFile(
    id: json['id'] as String,
    name: json['name'] as String,
    path: json['path'] as String,
    size: json['size'] as int,
    modified: json['modified'] as int?,
    fileType: json['fileType'] as String,
    done: json['done'] as bool,
    sha256: json['sha256'] as String?,
  );
}

/// A transfer this device sends and could continue.
class OutgoingTransfer {
  /// The session ID of the first session, as given by the receiver.
  final String transferId;

  /// The fingerprint of the receiver.
  final String peerId;
  final String peerName;
  final DateTime updatedAt;

  /// The files the receiver accepted.
  final List<OutgoingFile> files;

  const OutgoingTransfer({required this.transferId, required this.peerId, required this.peerName, required this.updatedAt, required this.files});

  int get totalBytes => files.fold(0, (sum, file) => sum + file.size);
  int get doneFiles => files.where((file) => file.done).length;
  bool get complete => doneFiles == files.length;

  OutgoingTransfer withFile(OutgoingFile file, DateTime now) => OutgoingTransfer(
    transferId: transferId,
    peerId: peerId,
    peerName: peerName,
    updatedAt: now,
    files: [for (final old in files) old.id == file.id ? file : old],
  );

  Map<String, dynamic> toJson() => {
    'transferId': transferId,
    'peerId': peerId,
    'peerName': peerName,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    'files': [for (final file in files) file.toJson()],
  };

  factory OutgoingTransfer.fromJson(Map<String, dynamic> json) => OutgoingTransfer(
    transferId: json['transferId'] as String,
    peerId: json['peerId'] as String,
    peerName: json['peerName'] as String,
    updatedAt: DateTime.parse(json['updatedAt'] as String),
    files: [for (final file in json['files'] as List) OutgoingFile.fromJson(file as Map<String, dynamic>)],
  );
}

/// Whether the source of [file] is still what it was: `null` if it is gone.
Future<bool?> sourceUnchanged(OutgoingFile file) async {
  final stat = await FileStat.stat(file.path);
  if (stat.type != FileSystemEntityType.file) {
    return null;
  }
  // Seconds: some file systems and pickers drop the fraction.
  final modified = file.modified;
  return stat.size == file.size && (modified == null || stat.modified.millisecondsSinceEpoch ~/ 1000 == modified ~/ 1000);
}

/// One JSON file per transfer.
class OutgoingStore {
  final Directory directory;
  final DateTime Function() now;

  OutgoingStore(this.directory, {this.now = DateTime.now});

  /// The transfer ID comes from the receiver and becomes a file name.
  File? _file(String transferId) => RegExp(r'^[0-9a-fA-F-]{1,64}$').hasMatch(transferId) ? File(path.join(directory.path, '$transferId.json')) : null;

  /// Newest first. Removes the expired ones.
  Future<List<OutgoingTransfer>> load() async {
    if (!await directory.exists()) {
      return [];
    }
    final result = <OutgoingTransfer>[];
    await for (final file in directory.list()) {
      if (file is! File || !file.path.endsWith('.json')) {
        continue;
      }
      try {
        final transfer = OutgoingTransfer.fromJson(jsonDecode(await file.readAsString()) as Map<String, dynamic>);
        if (now().difference(transfer.updatedAt) >= resumeLifetime) {
          await file.delete();
        } else {
          result.add(transfer);
        }
      } catch (_) {
        // Unreadable: nothing to resume.
      }
    }
    return result..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  }

  Future<void> put(OutgoingTransfer transfer) async {
    final file = _file(transfer.transferId);
    if (file == null) {
      return;
    }
    await directory.create(recursive: true);
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(jsonEncode(transfer.toJson()), flush: true);
    await temporary.rename(file.path);
  }

  Future<void> remove(String transferId) async {
    final file = _file(transferId);
    if (file != null && await file.exists()) {
      await file.delete();
    }
  }
}
