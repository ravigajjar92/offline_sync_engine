import 'package:meta/meta.dart';

/// Where this contact stands relative to the server.
enum ContactSyncState {
  /// Server has the latest version.
  synced,

  /// Created locally; POST has not landed yet.
  pendingCreate,

  /// Local edits not yet pushed.
  pendingUpdate,

  /// Deletion not yet pushed; record kept around so the UI can reflect intent
  /// (struck through, etc.) — purged once the DELETE succeeds.
  pendingDelete,

  /// Last sync attempt for this record failed past `maxRetries`.
  failed,
}

@immutable
class Contact {
  const Contact({
    required this.id,
    required this.name,
    required this.email,
    this.username,
    this.phone,
    this.website,
    this.syncState = ContactSyncState.synced,
    this.serverId,
  });

  /// Stable client-side identifier. Survives sync state transitions.
  final String id;

  /// Numeric id assigned by the server (JSONPlaceholder). `null` until the
  /// initial POST round-trips. Used for subsequent PUT / DELETE endpoints.
  final int? serverId;

  final String name;
  final String? username;
  final String email;
  final String? phone;
  final String? website;
  final ContactSyncState syncState;

  bool get isPending =>
      syncState == ContactSyncState.pendingCreate ||
      syncState == ContactSyncState.pendingUpdate ||
      syncState == ContactSyncState.pendingDelete;

  Contact copyWith({
    String? name,
    String? username,
    String? email,
    String? phone,
    String? website,
    ContactSyncState? syncState,
    int? serverId,
    bool clearServerId = false,
  }) {
    return Contact(
      id: id,
      serverId: clearServerId ? null : (serverId ?? this.serverId),
      name: name ?? this.name,
      username: username ?? this.username,
      email: email ?? this.email,
      phone: phone ?? this.phone,
      website: website ?? this.website,
      syncState: syncState ?? this.syncState,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        if (serverId != null) 'serverId': serverId,
        'name': name,
        if (username != null) 'username': username,
        'email': email,
        if (phone != null) 'phone': phone,
        if (website != null) 'website': website,
        'syncState': syncState.name,
      };

  factory Contact.fromJson(Map<String, dynamic> json) => Contact(
        id: json['id'] as String,
        serverId: (json['serverId'] as num?)?.toInt(),
        name: json['name'] as String,
        username: json['username'] as String?,
        email: json['email'] as String,
        phone: json['phone'] as String?,
        website: json['website'] as String?,
        syncState: ContactSyncState.values.firstWhere(
          (e) => e.name == (json['syncState'] as String? ?? 'synced'),
          orElse: () => ContactSyncState.synced,
        ),
      );

  /// Shape expected by JSONPlaceholder / sent in `payload`.
  Map<String, dynamic> toApiPayload() => {
        if (serverId != null) 'id': serverId,
        'name': name,
        if (username != null) 'username': username,
        'email': email,
        if (phone != null) 'phone': phone,
        if (website != null) 'website': website,
      };

  /// Build a [Contact] from a server response body (JSONPlaceholder /users).
  factory Contact.fromApiBody(Map<String, dynamic> json) {
    final serverId = (json['id'] as num).toInt();
    return Contact(
      id: 'jp-$serverId',
      serverId: serverId,
      name: json['name'] as String? ?? '',
      username: json['username'] as String?,
      email: json['email'] as String? ?? '',
      phone: json['phone'] as String?,
      website: json['website'] as String?,
      syncState: ContactSyncState.synced,
    );
  }
}
