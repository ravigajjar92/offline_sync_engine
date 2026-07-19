import 'package:meta/meta.dart';

/// Marker key the engine uses to tell a regular Map from a serialised
/// [SyncFileRef] when walking a multipart payload.
const String kSyncFileRefTypeMarker = '_type';
const String kSyncFileRefTypeValue = 'fileRef';

/// Reference to a file on the local filesystem, used inside a multipart
/// payload to mark which entries are file uploads.
///
/// **Storage**: only the path (and optional metadata) is persisted — the
/// file's bytes are NOT copied into the queue. The transport streams the
/// file from disk at execute time. If the file has moved or been deleted in
/// the meantime, the request fails with [FailureReason.validation].
///
/// Usage:
/// ```dart
/// await OfflineSync.enqueue(
///   method: HttpMethod.post,
///   endpoint: '/upload',
///   format: SyncPayloadFormat.multipart,
///   payload: {
///     'title': 'Q3 report',                              // text field
///     'document': SyncFileRef(path: '/.../report.pdf'),  // file part
///   },
/// );
/// ```
@immutable
class SyncFileRef {
  const SyncFileRef({
    required this.path,
    this.filename,
    this.contentType,
    this.sha256,
  });

  /// Absolute filesystem path. Read at execute time, not at enqueue time.
  final String path;

  /// Multipart field filename. Defaults to `basename(path)` when omitted.
  final String? filename;

  /// MIME type override. Defaults to a sniff based on the extension.
  final String? contentType;

  /// Optional SHA-256 hex digest. When present, the transport hashes the
  /// file at execute time and refuses to send if it doesn't match — useful
  /// when the user might have edited the file between enqueue and send.
  final String? sha256;

  Map<String, dynamic> toMap() => {
        kSyncFileRefTypeMarker: kSyncFileRefTypeValue,
        'path': path,
        if (filename != null) 'filename': filename,
        if (contentType != null) 'contentType': contentType,
        if (sha256 != null) 'sha256': sha256,
      };

  factory SyncFileRef.fromMap(Map<String, dynamic> map) {
    return SyncFileRef(
      path: map['path'] as String,
      filename: map['filename'] as String?,
      contentType: map['contentType'] as String?,
      sha256: map['sha256'] as String?,
    );
  }

  /// Whether [value] is the serialised-marker form of a [SyncFileRef].
  static bool isSerialised(Object? value) =>
      value is Map &&
      value[kSyncFileRefTypeMarker] == kSyncFileRefTypeValue;

  @override
  String toString() => 'SyncFileRef(path: $path)';
}
