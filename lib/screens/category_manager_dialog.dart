// lib/screens/category_manager_dialog.dart
import 'package:flutter/material.dart';
import '../models/category.dart';
import '../services/category_service.dart';
import '../utils/app_theme.dart';

class CategoryManagerResult {
  final bool changed;
  final String? selectedName;
  final Map<String, String> renamedNames;

  const CategoryManagerResult({
    this.changed = false,
    this.selectedName,
    this.renamedNames = const {},
  });
}

enum _CategoryFilter { all, active, inactive }

class CategoryManagerDialog extends StatefulWidget {
  final bool selectOnAdd;

  const CategoryManagerDialog({
    super.key,
    this.selectOnAdd = false,
  });

  @override
  State<CategoryManagerDialog> createState() => _CategoryManagerDialogState();
}

class _CategoryManagerDialogState extends State<CategoryManagerDialog> {
  final _svc = CategoryService();
  final _addCtrl = TextEditingController();
  final _searchCtrl = TextEditingController();

  List<ProductCategory> _categories = [];
  Map<String, int> _counts = {};
  bool _loading = true;
  bool _adding = false;
  _CategoryFilter _filter = _CategoryFilter.all;

  bool _changed = false;
  String? _lastAddedName;
  final Map<String, String> _renamedNames = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _addCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final results = await Future.wait([
        _svc.getAll(),
        _svc.getMedicineCountsByCategory(),
      ]);
      if (!mounted) return;
      setState(() {
        _categories = results[0] as List<ProductCategory>;
        _counts = results[1] as Map<String, int>;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      showError(context, 'Failed to load categories: $e');
    }
  }

  String _formatError(Object e) {
    if (e is ArgumentError) return e.message?.toString() ?? e.toString();
    if (e is StateError) return e.message;
    return e.toString();
  }

  Future<void> _addCategory() async {
    final name = _addCtrl.text.trim();
    if (name.isEmpty) {
      showError(context, 'Please enter a category name.');
      return;
    }
    setState(() => _adding = true);
    try {
      final created = await _svc.add(name);
      _addCtrl.clear();
      _changed = true;
      _lastAddedName = created.name;
      if (mounted) {
        showSuccess(context, 'Category "${created.name}" added.');
      }
      await _load();
    } catch (e) {
      if (mounted) showError(context, _formatError(e));
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  Future<void> _editCategory(ProductCategory cat) async {
    final ctrl = TextEditingController(text: cat.name);
    final formKey = GlobalKey<FormState>();

    final newName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(children: [
          Icon(Icons.edit_outlined, color: AppTheme.primary, size: 20),
          SizedBox(width: 8),
          Text('Edit Category'),
        ]),
        content: SizedBox(
          width: 360,
          child: Form(
            key: formKey,
            child: TextFormField(
              controller: ctrl,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Category Name *',
                prefixIcon: Icon(Icons.category_outlined, size: 18),
              ),
              validator: (v) =>
                  v == null || v.trim().isEmpty ? 'Required' : null,
              onFieldSubmitted: (_) {
                if (formKey.currentState!.validate()) {
                  Navigator.pop(ctx, ctrl.text.trim());
                }
              },
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton.icon(
            onPressed: () {
              if (formKey.currentState!.validate()) {
                Navigator.pop(ctx, ctrl.text.trim());
              }
            },
            icon: const Icon(Icons.save_outlined, size: 16),
            label: const Text('Save'),
          ),
        ],
      ),
    );
    ctrl.dispose();

    if (newName == null || newName == cat.name) return;

    try {
      await _svc.update(cat.id!, cat.name, newName);
      _changed = true;
      _renamedNames[cat.name] = newName;
      if (_lastAddedName == cat.name) {
        _lastAddedName = newName;
      }
      if (mounted) {
        showSuccess(context, 'Category renamed to "$newName".');
      }
      await _load();
    } catch (e) {
      if (mounted) showError(context, _formatError(e));
    }
  }

  Future<void> _toggleActive(ProductCategory cat) async {
    final activating = !cat.isActive;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(activating ? 'Activate Category' : 'Deactivate Category'),
        content: Text(
          activating
              ? 'Activate "${cat.name}"?\n\n'
                  'It will appear in the product category dropdown again.'
              : 'Deactivate "${cat.name}"?\n\n'
                  'It will be hidden from the product category dropdown when adding new products, '
                  'while existing products keep their category.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor:
                  activating ? AppTheme.success : AppTheme.warning,
            ),
            child: Text(activating ? 'Activate' : 'Deactivate'),
          ),
        ],
      ),
    );

    if (ok != true) return;

    try {
      if (activating) {
        await _svc.activate(cat.id!);
      } else {
        await _svc.deactivate(cat.id!);
      }
      _changed = true;
      if (mounted) {
        showSuccess(
          context,
          'Category "${cat.name}" ${activating ? 'activated' : 'deactivated'}.',
        );
      }
      await _load();
    } catch (e) {
      if (mounted) showError(context, _formatError(e));
    }
  }

  Future<void> _removeCategory(ProductCategory cat) async {
    final usedCount = _counts[cat.name] ?? await _svc.countMedicinesUsing(cat.name);
    if (!mounted) return;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove Category'),
        content: Text(
          usedCount > 0
              ? 'Remove "${cat.name}"?\n\n'
                  '$usedCount product(s) currently use this category. Removing it deletes it from the category list (existing products keep their label, or you can Deactivate it instead).'
              : 'Remove "${cat.name}"? This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.danger),
            child: const Text('Remove'),
          ),
        ],
      ),
    );

    if (ok != true) return;

    try {
      await _svc.delete(cat.id!);
      _changed = true;
      if (_lastAddedName == cat.name) {
        _lastAddedName = null;
      }
      if (mounted) {
        showSuccess(context, 'Category "${cat.name}" removed.');
      }
      await _load();
    } catch (e) {
      if (mounted) showError(context, _formatError(e));
    }
  }

  List<ProductCategory> get _filteredCategories {
    final q = _searchCtrl.text.trim().toLowerCase();
    return _categories.where((c) {
      if (_filter == _CategoryFilter.active && !c.isActive) return false;
      if (_filter == _CategoryFilter.inactive && c.isActive) return false;
      if (q.isNotEmpty && !c.name.toLowerCase().contains(q)) return false;
      return true;
    }).toList();
  }

  void _close() {
    Navigator.pop(
      context,
      CategoryManagerResult(
        changed: _changed,
        selectedName: widget.selectOnAdd ? _lastAddedName : null,
        renamedNames: Map.unmodifiable(_renamedNames),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final totalCount = _categories.length;
    final activeCount = _categories.where((c) => c.isActive).length;
    final inactiveCount = totalCount - activeCount;
    final visible = _filteredCategories;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: AlertDialog(
        title: Row(children: [
          const Icon(Icons.category_outlined,
              color: AppTheme.primary, size: 22),
          const SizedBox(width: 8),
          const Expanded(
            child: Text('Manage Categories'),
          ),
          IconButton(
            icon: const Icon(Icons.close, size: 20),
            tooltip: 'Close',
            onPressed: _close,
          ),
        ]),
        content: SizedBox(
          width: 560,
          height: 480,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ── Add category row ─────────────────────────────────────────
              Row(children: [
                Expanded(
                  child: TextField(
                    controller: _addCtrl,
                    decoration: const InputDecoration(
                      labelText: 'New Category Name',
                      hintText: 'e.g. Analgesic, Antibiotic, Syrup…',
                      prefixIcon: Icon(Icons.add_circle_outline, size: 18),
                      isDense: true,
                    ),
                    onSubmitted: (_) => _adding ? null : _addCategory(),
                  ),
                ),
                const SizedBox(width: 10),
                ElevatedButton.icon(
                  onPressed: _adding ? null : _addCategory,
                  icon: _adding
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.add, size: 18),
                  label: const Text('Add'),
                ),
              ]),
              const SizedBox(height: 14),

              // ── Filter pills & Search ────────────────────────────────────
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  Container(
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      color: Colors.grey[100],
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.grey[300]!),
                    ),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      _FilterPill(
                        label: 'All ($totalCount)',
                        selected: _filter == _CategoryFilter.all,
                        onTap: () =>
                            setState(() => _filter = _CategoryFilter.all),
                      ),
                      _FilterPill(
                        label: 'Active ($activeCount)',
                        selected: _filter == _CategoryFilter.active,
                        onTap: () =>
                            setState(() => _filter = _CategoryFilter.active),
                      ),
                      _FilterPill(
                        label: 'Deactivated ($inactiveCount)',
                        selected: _filter == _CategoryFilter.inactive,
                        onTap: () =>
                            setState(() => _filter = _CategoryFilter.inactive),
                      ),
                    ]),
                  ),
                  SizedBox(
                    width: 200,
                    child: TextField(
                      controller: _searchCtrl,
                      decoration: const InputDecoration(
                        hintText: 'Filter categories…',
                        prefixIcon: Icon(Icons.search, size: 16),
                        isDense: true,
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // ── Category list ────────────────────────────────────────────
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.grey[200]!),
                    borderRadius: BorderRadius.circular(10),
                    color: AppTheme.bg,
                  ),
                  child: _loading
                      ? const Center(child: CircularProgressIndicator())
                      : visible.isEmpty
                          ? Center(
                              child: Text(
                                _categories.isEmpty
                                    ? 'No categories yet. Add one above.'
                                    : 'No categories match the current filter.',
                                style: const TextStyle(color: AppTheme.textSub),
                              ),
                            )
                          : ListView.separated(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              itemCount: visible.length,
                              separatorBuilder: (_, __) =>
                                  const Divider(height: 1),
                              itemBuilder: (_, i) {
                                final cat = visible[i];
                                final count = _counts[cat.name] ?? 0;
                                return ListTile(
                                  dense: true,
                                  leading: CircleAvatar(
                                    radius: 16,
                                    backgroundColor: cat.isActive
                                        ? AppTheme.primary
                                            .withValues(alpha: 0.1)
                                        : Colors.grey[200],
                                    child: Icon(
                                      Icons.category_outlined,
                                      size: 16,
                                      color: cat.isActive
                                          ? AppTheme.primary
                                          : AppTheme.textSub,
                                    ),
                                  ),
                                  title: Row(children: [
                                    Flexible(
                                      child: Text(
                                        cat.name,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontWeight: FontWeight.w600,
                                          color: cat.isActive
                                              ? AppTheme.textMain
                                              : AppTheme.textSub,
                                          decoration: cat.isActive
                                              ? null
                                              : TextDecoration.lineThrough,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 7, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: cat.isActive
                                            ? AppTheme.success
                                                .withValues(alpha: 0.12)
                                            : Colors.grey[200],
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Text(
                                        cat.isActive ? 'Active' : 'Inactive',
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w600,
                                          color: cat.isActive
                                              ? AppTheme.success
                                              : AppTheme.textSub,
                                        ),
                                      ),
                                    ),
                                  ]),
                                  subtitle: Text(
                                    '$count product${count == 1 ? '' : 's'}',
                                    style: const TextStyle(
                                        fontSize: 11, color: AppTheme.textSub),
                                  ),
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                        icon: const Icon(Icons.edit_outlined,
                                            size: 18, color: AppTheme.primary),
                                        tooltip: 'Edit',
                                        onPressed: () => _editCategory(cat),
                                      ),
                                      IconButton(
                                        icon: Icon(
                                          cat.isActive
                                              ? Icons.visibility_off_outlined
                                              : Icons.restore,
                                          size: 18,
                                          color: cat.isActive
                                              ? AppTheme.warning
                                              : AppTheme.success,
                                        ),
                                        tooltip: cat.isActive
                                            ? 'Deactivate'
                                            : 'Activate',
                                        onPressed: () => _toggleActive(cat),
                                      ),
                                      IconButton(
                                        icon: const Icon(Icons.delete_outline,
                                            size: 18, color: AppTheme.danger),
                                        tooltip: 'Remove',
                                        onPressed: () => _removeCategory(cat),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          ElevatedButton(
            onPressed: _close,
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }
}

class _FilterPill extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _FilterPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? AppTheme.primary : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: selected ? Colors.white : AppTheme.textSub,
          ),
        ),
      ),
    );
  }
}
