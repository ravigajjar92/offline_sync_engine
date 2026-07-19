import 'package:meta/meta.dart';

/// Where a product stands relative to the server.
enum ProductSyncState {
  synced,

  /// Image upload queued; product creation waits for the returned URL.
  waitingUpload,
  pendingCreate,
  pendingUpdate,
  pendingDelete,
  failed,
}

/// Platzi Fake Store categories (fixed ids).
const kCategories = <int, String>{
  1: 'Clothes',
  2: 'Electronics',
  3: 'Furniture',
  4: 'Shoes',
  5: 'Miscellaneous',
};

@immutable
class Product {
  const Product({
    required this.localId,
    this.serverId,
    required this.title,
    required this.description,
    required this.price,
    required this.categoryId,
    this.imageUrl,
    this.localImagePath,
    this.syncState = ProductSyncState.synced,
    required this.createdAt,
    required this.updatedAt,
  });

  /// Stable client-side id (survives sync transitions).
  final String localId;

  /// Server-assigned id — captured from the create response. Needed for
  /// PUT / PATCH / DELETE endpoints.
  final int? serverId;

  final String title;
  final String description;
  final double price;
  final int categoryId;

  /// Hosted image URL (from upload response or server data).
  final String? imageUrl;

  /// Local file queued for upload (pre-sync).
  final String? localImagePath;

  final ProductSyncState syncState;
  final DateTime createdAt;
  final DateTime updatedAt;

  String get categoryName => kCategories[categoryId] ?? 'Category $categoryId';
  bool get isPending => syncState != ProductSyncState.synced;

  Product copyWith({
    int? serverId,
    String? title,
    String? description,
    double? price,
    int? categoryId,
    String? imageUrl,
    String? localImagePath,
    ProductSyncState? syncState,
    DateTime? updatedAt,
    bool clearLocalImage = false,
  }) =>
      Product(
        localId: localId,
        serverId: serverId ?? this.serverId,
        title: title ?? this.title,
        description: description ?? this.description,
        price: price ?? this.price,
        categoryId: categoryId ?? this.categoryId,
        imageUrl: imageUrl ?? this.imageUrl,
        localImagePath:
            clearLocalImage ? null : (localImagePath ?? this.localImagePath),
        syncState: syncState ?? this.syncState,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
      );

  Map<String, dynamic> toJson() => {
        'localId': localId,
        'serverId': serverId,
        'title': title,
        'description': description,
        'price': price,
        'categoryId': categoryId,
        'imageUrl': imageUrl,
        'localImagePath': localImagePath,
        'syncState': syncState.name,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
      };

  factory Product.fromJson(Map<String, dynamic> json) => Product(
        localId: json['localId'] as String,
        serverId: (json['serverId'] as num?)?.toInt(),
        title: json['title'] as String? ?? '',
        description: json['description'] as String? ?? '',
        price: (json['price'] as num?)?.toDouble() ?? 0,
        categoryId: (json['categoryId'] as num?)?.toInt() ?? 1,
        imageUrl: json['imageUrl'] as String?,
        localImagePath: json['localImagePath'] as String?,
        syncState: ProductSyncState.values.firstWhere(
          (s) => s.name == json['syncState'],
          orElse: () => ProductSyncState.synced,
        ),
        createdAt: DateTime.parse(json['createdAt'] as String),
        updatedAt: DateTime.parse(json['updatedAt'] as String),
      );

  /// Map a Platzi `/products` API record.
  factory Product.fromApi(Map<String, dynamic> json) {
    final serverId = (json['id'] as num).toInt();
    final images = json['images'];
    final category = json['category'];
    return Product(
      localId: 'srv-$serverId',
      serverId: serverId,
      title: json['title'] as String? ?? '',
      description: json['description'] as String? ?? '',
      price: (json['price'] as num?)?.toDouble() ?? 0,
      categoryId: category is Map
          ? ((category['id'] as num?)?.toInt() ?? 1)
          : 1,
      imageUrl: images is List && images.isNotEmpty
          ? images.first.toString()
          : null,
      syncState: ProductSyncState.synced,
      createdAt:
          DateTime.tryParse(json['creationAt'] as String? ?? '') ??
              DateTime.now(),
      updatedAt:
          DateTime.tryParse(json['updatedAt'] as String? ?? '') ??
              DateTime.now(),
    );
  }
}
