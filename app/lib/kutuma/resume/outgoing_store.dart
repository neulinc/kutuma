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

  /// SHA-256 of the source as the receiver accepted it, taken before the first byte was sent.
  final String? acceptedSha256;

  /// The source changed and the receiver did not accept it again: no longer part of the transfer.
  final bool declined;

  const OutgoingFile({
    required this.id,
    required this.name,
    required this.path,
    required this.size,
    required this.modified,
    required this.fileType,
    this.done = false,
    this.sha256,
    this.acceptedSha256,
    this.declined = false,
  });

  OutgoingFile _copy({int? size, int? modified, bool? done, String? sha256, String? acceptedSha256, bool? declined}) => OutgoingFile(
    id: id,
    name: name,
    path: path,
    size: size ?? this.size,
    modified: modified ?? this.modified,
    fileType: fileType,
    done: done ?? this.done,
    sha256: sha256 ?? this.sha256,
    acceptedSha256: acceptedSha256 ?? this.acceptedSha256,
    declined: declined ?? this.declined,
  );

  OutgoingFile finished(String? sha256) => _copy(done: true, sha256: sha256);

  /// The receiver accepted [source] as it is now.
  OutgoingFile accepted(SourceState source) => _copy(size: source.size, modified: source.modified, acceptedSha256: source.sha256);

  OutgoingFile declinedAt(int size) => _copy(size: size, declined: true);

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'path': path,
    'size': size,
    'modified': modified,
    'fileType': fileType,
    'done': done,
    'sha256': sha256,
    'acceptedSha256': acceptedSha256,
    'declined': declined,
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
    acceptedSha256: json['acceptedSha256'] as String?,
    declined: json['declined'] == true,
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

  /// The files that are still part of the transfer.
  Iterable<OutgoingFile> get _included => files.where((file) => !file.declined);
  int get fileCount => _included.length;
  int get totalBytes => _included.fold(0, (sum, file) => sum + file.size);
  int get doneFiles => _included.where((file) => file.done).length;
  bool get complete => doneFiles == fileCount;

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

/// A source file as it is now.
typedef SourceState = ({int size, int modified, String sha256, bool changed});

/// Compares the source of [file] with what the receiver accepted: `null` if it is gone.
///
/// The content decides, not the modification time. Without an accepted hash, size and time are all there is.
Future<SourceState?> checkSource(OutgoingFile file, Future<String> Function(String path) hash) async {
  final stat = await FileStat.stat(file.path);
  if (stat.type != FileSystemEntityType.file) {
    return null;
  }
  final sha256 = await hash(file.path);
  final modified = stat.modified.millisecondsSinceEpoch;
  final accepted = file.acceptedSha256;
  // Seconds: some file systems and pickers drop the fraction.
  final changed =
      stat.size != file.size || (accepted != null ? sha256 != accepted : file.modified != null && modified ~/ 1000 != file.modified! ~/ 1000);
  return (size: stat.size, modified: modified, sha256: sha256, changed: changed);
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
