import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/snack.dart';
import '../domain/product.dart';
import '../product_providers.dart';

/// Add & Edit share this form. Editing with a replaced image demonstrates
/// the chained upload → PUT flow; adding with an image the upload → POST
/// flow.
class ProductFormPage extends ConsumerStatefulWidget {
  const ProductFormPage({super.key, this.editLocalId});
  final String? editLocalId;

  bool get isEdit => editLocalId != null;

  @override
  ConsumerState<ProductFormPage> createState() => _ProductFormPageState();
}

class _ProductFormPageState extends ConsumerState<ProductFormPage> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _title;
  late final TextEditingController _description;
  late final TextEditingController _price;
  int _categoryId = 1;

  Product? _editing;
  String? _pickedImagePath; // newly picked (not yet queued)
  bool _removedImage = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    if (widget.isEdit) {
      final repo = ref.read(productRepositoryProvider);
      _editing = repo?.current
          .where((p) => p.localId == widget.editLocalId)
          .firstOrNull;
    }
    _title = TextEditingController(text: _editing?.title ?? '');
    _description = TextEditingController(text: _editing?.description ?? '');
    _price = TextEditingController(
        text: _editing == null ? '' : _editing!.price.toStringAsFixed(2));
    _categoryId = _editing?.categoryId ?? 1;
  }

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _price.dispose();
    super.dispose();
  }

  Future<void> _pickImage(ImageSource source) async {
    final picked = await ImagePicker()
        .pickImage(source: source, maxWidth: 1200, imageQuality: 85);
    if (picked == null) return;
    // Copy out of the picker's temp dir — the OS may purge temp files
    // before an offline job finally uploads (SyncFileRef stores the path,
    // not the bytes).
    final docs = await getApplicationDocumentsDirectory();
    final safePath =
        '${docs.path}/upload_${DateTime.now().millisecondsSinceEpoch}.jpg';
    await File(picked.path).copy(safePath);
    setState(() {
      _pickedImagePath = safePath;
      _removedImage = false;
    });
  }

  void _showImageSheet() {
    showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!kIsWeb && (Platform.isAndroid || Platform.isIOS))
              ListTile(
                leading: const Icon(Icons.photo_camera_outlined),
                title: const Text('Camera'),
                onTap: () {
                  Navigator.pop(sheetContext);
                  _pickImage(ImageSource.camera);
                },
              ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Gallery'),
              onTap: () {
                Navigator.pop(sheetContext);
                _pickImage(ImageSource.gallery);
              },
            ),
            if (_pickedImagePath != null || _editing?.imageUrl != null)
              ListTile(
                leading: const Icon(Icons.delete_outline),
                title: const Text('Remove image'),
                onTap: () {
                  Navigator.pop(sheetContext);
                  setState(() {
                    _pickedImagePath = null;
                    _removedImage = true;
                  });
                },
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final repo = ref.read(productRepositoryProvider);
    if (repo == null) return;
    setState(() => _saving = true);

    final title = _title.text.trim();
    final description = _description.text.trim();
    final price = double.parse(_price.text.trim());

    try {
      if (_editing == null) {
        await repo.create(
          title: title,
          description: description,
          price: price,
          categoryId: _categoryId,
          imagePath: _pickedImagePath,
        );
      } else {
        await repo.update(
          _editing!.copyWith(
            title: title,
            description: description,
            price: price,
            categoryId: _categoryId,
          ),
          newImagePath: _pickedImagePath,
        );
      }
      if (mounted) {
        Snack.success(
            context,
            _pickedImagePath != null
                ? 'Saved — image upload queued, product follows automatically'
                : 'Saved — queued for synchronization');
        context.pop();
      }
    } catch (e) {
      if (mounted) Snack.error(context, 'Save failed: $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
          title: Text(widget.isEdit ? 'Edit Product' : 'Add Product')),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _ImagePickerTile(
              pickedPath: _pickedImagePath,
              existingUrl: _removedImage ? null : _editing?.imageUrl,
              onTap: kIsWeb ? null : _showImageSheet,
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _title,
              decoration: const InputDecoration(
                  labelText: 'Product name', border: OutlineInputBorder()),
              validator: (v) =>
                  v == null || v.trim().isEmpty ? 'Name is required' : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _description,
              maxLines: 3,
              decoration: const InputDecoration(
                  labelText: 'Description', border: OutlineInputBorder()),
              validator: (v) => v == null || v.trim().isEmpty
                  ? 'Description is required'
                  : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _price,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                  labelText: 'Price (USD)',
                  prefixText: '\$ ',
                  border: OutlineInputBorder()),
              validator: (v) {
                final d = double.tryParse(v?.trim() ?? '');
                if (d == null) return 'Enter a valid number';
                if (d <= 0) return 'Price must be positive';
                return null;
              },
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<int>(
              initialValue: _categoryId,
              decoration: const InputDecoration(
                  labelText: 'Category', border: OutlineInputBorder()),
              items: [
                for (final e in kCategories.entries)
                  DropdownMenuItem(value: e.key, child: Text(e.value)),
              ],
              onChanged: (v) => setState(() => _categoryId = v ?? 1),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _saving ? null : () => context.pop(),
                    child: const Text('Cancel'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    onPressed: _saving ? null : _save,
                    child: _saving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2))
                        : const Text('Save'),
                  ),
                ),
              ],
            ),
            if (kIsWeb)
              const Padding(
                padding: EdgeInsets.only(top: 16),
                child: Text(
                  'Image upload is unavailable on web: multipart uploads '
                  'stream files from disk (dart:io).',
                  style: TextStyle(fontSize: 12, color: Colors.black54),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ImagePickerTile extends StatelessWidget {
  const _ImagePickerTile({
    required this.pickedPath,
    required this.existingUrl,
    required this.onTap,
  });

  final String? pickedPath;
  final String? existingUrl;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    Widget child;
    if (pickedPath != null) {
      child = Image.file(File(pickedPath!), fit: BoxFit.cover);
    } else if (existingUrl != null) {
      child = Image.network(existingUrl!, fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => const Icon(Icons.broken_image));
    } else {
      child = Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.add_photo_alternate_outlined,
              size: 44, color: Colors.grey.shade500),
          const SizedBox(height: 6),
          Text(onTap == null ? 'Images unavailable on web' : 'Add image',
              style: TextStyle(color: Colors.grey.shade600)),
        ],
      );
    }

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        height: 170,
        width: double.infinity,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: Colors.grey.shade100,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.grey.shade300),
        ),
        child: child,
      ),
    );
  }
}
