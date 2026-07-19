import 'package:meta/meta.dart';

import 'failure_reason.dart';
import 'http_method.dart';
import 'sync_file_ref.dart';
import 'sync_job_status.dart';
import 'sync_payload_format.dart';

/// A single unit of work queued for synchronization.
///
/// [SyncJob] is value-type / immutable. Mutations are produced via [copyWith].
/// Equality is by [id]; two jobs with the same id are considered the same job
/// regardless of which field revision you hold.
@immutable
class SyncJob {
  final String id;
  final String endpoint;
  final HttpMethod method;
  final Map<String, dynamic> payload;
  final Map<String, String>? headers;

  /// Number of **failed delivery attempts** so far — the initial attempt
  /// counts, so a job that has failed once has `retryCount == 1`. A job
  /// gives up when this exceeds `OfflineSyncConfig.maxRetries`, i.e. after
  /// `maxRetries + 1` total attempts (1 initial + maxRetries retries).
  ///
  /// (The name is kept for storage compatibility; read it as
  /// "failedAttemptCount".)
  final int retryCount;
  final DateTime createdAt;
  final DateTime updatedAt;
  final SyncJobStatus status;
  final String? lastError;

  /// Classification of the most recent failure. `null` while a job is still
  /// healthy. Set by the [SyncManager] when a request fails or succeeds
  /// (cleared on success).
  final FailureReason? failureReason;

  /// How the transport should encode [payload] on the wire. Defaults to
  /// [SyncPayloadFormat.json].
  final SyncPayloadFormat format;

  const SyncJob({
    required this.id,
    required this.endpoint,
    required this.method,
    required this.payload,
    required this.createdAt,
    required this.updatedAt,
    this.headers,
    this.retryCount = 0,
    this.status = SyncJobStatus.pending,
    this.lastError,
    this.failureReason,
    this.format = SyncPayloadFormat.json,
  });

  SyncJob copyWith({
    String? endpoint,
    HttpMethod? method,
    Map<String, dynamic>? payload,
    Map<String, String>? headers,
    int? retryCount,
    DateTime? updatedAt,
    SyncJobStatus? status,
    String? lastError,
    FailureReason? failureReason,
    SyncPayloadFormat? format,
    bool clearError = false,
    bool clearFailureReason = false,
  }) {
    return SyncJob(
      id: id,
      endpoint: endpoint ?? this.endpoint,
      method: method ?? this.method,
      payload: payload ?? this.payload,
      headers: headers ?? this.headers,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      retryCount: retryCount ?? this.retryCount,
      status: status ?? this.status,
      lastError: clearError ? null : (lastError ?? this.lastError),
      failureReason: clearFailureReason
          ? null
          : (failureReason ?? this.failureReason),
      format: format ?? this.format,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'endpoint': endpoint,
        'method': method.name,
        'payload': _normalisePayloadForStorage(payload),
        'headers': headers,
        'retryCount': retryCount,
        'createdAt': createdAt.toUtc().toIso8601String(),
        'updatedAt': updatedAt.toUtc().toIso8601String(),
        'status': status.name,
        'lastError': lastError,
        'failureReason': failureReason?.name,
        'format': format.name,
      };

  factory SyncJob.fromJson(Map<String, dynamic> json) {
    final rawHeaders = json['headers'];
    final rawReason = json['failureReason'] as String?;
    final rawFormat = json['format'] as String?;
    return SyncJob(
      id: json['id'] as String,
      endpoint: json['endpoint'] as String,
      method: HttpMethod.fromWire(json['method'] as String),
      payload: Map<String, dynamic>.from(json['payload'] as Map),
      headers: rawHeaders == null
          ? null
          : Map<String, String>.from(rawHeaders as Map),
      retryCount: (json['retryCount'] as num?)?.toInt() ?? 0,
      createdAt: DateTime.parse(json['createdAt'] as String),
      updatedAt: DateTime.parse(json['updatedAt'] as String),
      status: SyncJobStatus.fromName(
        json['status'] as String? ?? SyncJobStatus.pending.name,
      ),
      lastError: json['lastError'] as String?,
      failureReason:
          rawReason == null ? null : FailureReason.fromName(rawReason),
      format: rawFormat == null
          ? SyncPayloadFormat.json
          : SyncPayloadFormat.fromName(rawFormat),
    );
  }

  /// Walk the payload and convert any [SyncFileRef] values to their
  /// serialised marker-map form so `jsonEncode` accepts them. Other Map /
  /// List values are recursed into so file refs nested inside collections
  /// are caught.
  static Map<String, dynamic> _normalisePayloadForStorage(
    Map<String, dynamic> payload,
  ) {
    return payload.map((k, v) => MapEntry(k, _normaliseValue(v)));
  }

  static Object? _normaliseValue(Object? v) {
    if (v is SyncFileRef) return v.toMap();
    if (v is Map) {
      return v.map<String, dynamic>(
        (k, vv) => MapEntry(k.toString(), _normaliseValue(vv)),
      );
    }
    if (v is List) return v.map(_normaliseValue).toList();
    return v;
  }

  @override
  bool operator ==(Object other) => other is SyncJob && other.id == id;

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() =>
      'SyncJob(id: $id, ${method.wireName} $endpoint, status: ${status.name}, '
      'retry: $retryCount)';
}