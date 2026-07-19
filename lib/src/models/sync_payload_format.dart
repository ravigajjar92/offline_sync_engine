/// How the engine should encode a [SyncJob]'s payload on the wire.
///
/// Defaults to [json]; existing code paths and stored jobs without an
/// explicit format continue to work unchanged.
enum SyncPayloadFormat {
  /// `application/json; charset=utf-8` — `jsonEncode(payload)`.
  json,

  /// `application/x-www-form-urlencoded` — `key1=value1&key2=value2...`,
  /// percent-encoded. Payload values are stringified.
  formUrlEncoded,

  /// `multipart/form-data` — text fields plus file parts streamed from disk.
  /// Use [SyncFileRef] (or its serialised marker form) inside the payload to
  /// mark which entries are file uploads; every other entry becomes a text
  /// field.
  multipart;

  static SyncPayloadFormat fromName(String value) =>
      SyncPayloadFormat.values.firstWhere(
        (f) => f.name == value,
        orElse: () => SyncPayloadFormat.json,
      );
}
