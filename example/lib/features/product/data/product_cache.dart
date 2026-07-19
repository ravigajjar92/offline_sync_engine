import 'dart:convert';
import 'dart:io';

import '../domain/product.dart';

/// JSON-file product cache so synced products survive app restarts.
///
/// Deliberately NOT an Isar collection: an example-level Isar schema would
/// force `build_runner` codegen into the example, which the package itself
/// carefully avoids for consumers. A JSON file is the zero-ceremony local
/// database; swap in Isar/Drift in a real app if your catalog is large.
///
/// Pass a null path (web) for a purely in-memory cache.
class ProductCache {
  ProductCache({String? path}) : _file = path == null ? null : File(path);

  final File? _file;
  final Map<String, Product> _byLocalId = {};
  Future<void> _writeChain = Future.value();

  Future<void> load() async {
    final file = _file;
    if (file == null || !await file.exists()) return;
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is List) {
        for (final e in decoded) {
          if (e is Map) {
            final p = Product.fromJson(Map<String, dynamic>.from(e));
            _byLocalId[p.localId] = p;
          }
        }
      }
    } catch (_) {
      // Corrupt cache is not fatal — start empty; the queue still holds
      // every pending operation.
    }
  }

  List<Product> getAll() {
    final list = _byLocalId.values.toList();
    list.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return list;
  }

  Product? byLocalId(String id) => _byLocalId[id];

  Product? byServerId(int serverId) {
    for (final p in _byLocalId.values) {
      if (p.serverId == serverId) return p;
    }
    return null;
  }

  Future<void> upsert(Product p) {
    _byLocalId[p.localId] = p;
    return _persist();
  }

  Future<void> upsertAll(Iterable<Product> products) {
    for (final p in products) {
      _byLocalId[p.localId] = p;
    }
    return _persist();
  }

  Future<void> remove(String localId) {
    _byLocalId.remove(localId);
    return _persist();
  }

  Future<void> clear() {
    _byLocalId.clear();
    return _persist();
  }

  Future<void> _persist() {
    final file = _file;
    if (file == null) return Future.value();
    final write = _writeChain.then((_) async {
      final encoded = jsonEncode(
          _byLocalId.values.map((p) => p.toJson()).toList(growable: false));
      await file.writeAsString(encoded, flush: true);
    });
    // Chain survives individual write failures (same pattern as the
    // package's FileStorageProvider).
    _writeChain = write.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return write;
  }
}
