import 'dart:async';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:pharmacy_app/models/stock_movement.dart';
import '../models/category.dart';
import '../models/medicine.dart';
import '../services/category_service.dart';
import '../services/medicine_service.dart';
import '../services/barcode_scanner_service.dart';
import '../utils/app_theme.dart';
import 'category_manager_dialog.dart';
import 'label_design_screen.dart';

// ─────────────────────────────────────────────────────────────────────────────
class MedicineScreen extends StatefulWidget {
  final MedicineService? medicineService;
  const MedicineScreen({super.key, this.medicineService});
  @override
  State<MedicineScreen> createState() => _MedicineScreenState();
}

class _InventoryColumnSpec {
  final String label;
  final double minWidth;
  final double flex;
  const _InventoryColumnSpec(this.label, this.minWidth, [this.flex = 0]);
}

class _MedicineScreenState extends State<MedicineScreen> {
  static const List<_InventoryColumnSpec> _columns = [
    _InventoryColumnSpec('Brand Name', 180, 2.2),
    _InventoryColumnSpec('Drug Name', 150, 1.8),
    _InventoryColumnSpec('Category', 120, 1.2),
    _InventoryColumnSpec('Barcode', 140, 1.2),
    _InventoryColumnSpec('Price', 105, 0.9),
    _InventoryColumnSpec('Stock', 85, 0.7),
    _InventoryColumnSpec('W_Limit', 85, 0.7),
    _InventoryColumnSpec('Stock_v', 125, 1.0),
    _InventoryColumnSpec('Expiry', 110, 0.9),
    _InventoryColumnSpec('Actions', 184),
  ];

  static const double _rowHeight = 60.0;
  static const List<int> _pageSizeOptions = [25, 50, 100];

  late final MedicineService _svc = widget.medicineService ?? MedicineService();
  final _searchCtrl = TextEditingController();
  List<Medicine> _meds = [];
  InventorySummary _summary = InventorySummary.empty;
  int _page = 1;
  int _pageSize = 50;
  int _totalCount = 0;
  int _totalPages = 1;
  bool _loading = true;
  bool _showInactive = false;
  Timer? _searchDebounce;
  int _loadRequestId = 0;
  bool _isVisibleTab = true;
  final _vScrollCtrl = ScrollController();
  final _hScrollCtrl = ScrollController();
  final _hHeaderScrollCtrl = ScrollController();
  bool _syncingHScroll = false;

  StreamSubscription<String>? _barcodeSub;

  @override
  void initState() {
    super.initState();
    _hScrollCtrl.addListener(_onBodyHorizontalScroll);
    _hHeaderScrollCtrl.addListener(_onHeaderHorizontalScroll);
    _load();

    // Listen for USB scanner barcodes while this screen is active
    _barcodeSub = BarcodeScannerService.instance.barcodes.listen(_onBarcode);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _isVisibleTab = TickerMode.of(context);
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _barcodeSub?.cancel();
    _hScrollCtrl.removeListener(_onBodyHorizontalScroll);
    _hHeaderScrollCtrl.removeListener(_onHeaderHorizontalScroll);
    _searchCtrl.dispose();
    _vScrollCtrl.dispose();
    _hScrollCtrl.dispose();
    _hHeaderScrollCtrl.dispose();
    super.dispose();
  }

  void _onBodyHorizontalScroll() {
    if (_syncingHScroll ||
        !_hHeaderScrollCtrl.hasClients ||
        !_hScrollCtrl.hasClients) {
      return;
    }
    _syncingHScroll = true;
    final target = _hScrollCtrl.offset.clamp(
      _hHeaderScrollCtrl.position.minScrollExtent,
      _hHeaderScrollCtrl.position.maxScrollExtent,
    );
    if (_hHeaderScrollCtrl.offset != target) {
      _hHeaderScrollCtrl.jumpTo(target);
    }
    _syncingHScroll = false;
  }

  void _onHeaderHorizontalScroll() {
    if (_syncingHScroll ||
        !_hScrollCtrl.hasClients ||
        !_hHeaderScrollCtrl.hasClients) {
      return;
    }
    _syncingHScroll = true;
    final target = _hHeaderScrollCtrl.offset.clamp(
      _hScrollCtrl.position.minScrollExtent,
      _hScrollCtrl.position.maxScrollExtent,
    );
    if (_hScrollCtrl.offset != target) {
      _hScrollCtrl.jumpTo(target);
    }
    _syncingHScroll = false;
  }

  // ── Called whenever the USB scanner fires a complete code ─────────────────
  Future<void> _onBarcode(String code) async {
    if (!mounted || !_isVisibleTab) return;

    _searchDebounce?.cancel();
    // Fill search box and search
    _searchCtrl.text = code;
    setState(() {
      _page = 1;
      _loading = true;
    });

    final med = await _svc.getByBarcode(code);
    if (!mounted) return;

    if (med != null) {
      // Found — show it in the list
      await _load(query: code, resetPage: true);
    } else {
      // Not found — offer to add
      setState(() => _loading = false);
      final add = await showDialog<bool>(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text('Barcode not found'),
          content: Text('No Products is registered with barcode "$code".\n'
              'Would you like to add a new Products with this barcode?'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel')),
            ElevatedButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Add Products')),
          ],
        ),
      );
      if (add == true && mounted) {
        // Pre-fill barcode in the Add form
        _openForm(Medicine(
            name: '',
            category: '',
            price: 0,
            stock: 0,
            barcode: code,
            isActive: true));
      }
    }
  }

  void _onSearchChanged(String q) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 300), () {
      if (!mounted) return;
      _load(query: q, resetPage: true);
    });
  }

  Future<void> _load({String? query, bool resetPage = false}) async {
    final q = query ?? _searchCtrl.text;
    if (resetPage) _page = 1;
    final requestId = ++_loadRequestId;
    setState(() => _loading = true);

    try {
      final results = await Future.wait([
        _svc.getInventoryPage(
          active: !_showInactive,
          query: q,
          page: _page,
          pageSize: _pageSize,
        ),
        _svc.getInventorySummary(
          active: !_showInactive,
          query: q,
        ),
      ]);
      if (!mounted || requestId != _loadRequestId) return;

      final pageResult = results[0] as MedicinePage;
      final summary = results[1] as InventorySummary;

      if (_page > pageResult.totalPages) {
        _page = pageResult.totalPages;
        await _load(query: q);
        return;
      }

      setState(() {
        _meds = pageResult.items;
        _totalCount = pageResult.totalCount;
        _totalPages = pageResult.totalPages;
        _summary = summary;
        _loading = false;
      });

      if (_vScrollCtrl.hasClients) {
        _vScrollCtrl.jumpTo(0);
      }
    } catch (e) {
      if (!mounted || requestId != _loadRequestId) return;
      setState(() => _loading = false);
      showError(context, 'Failed to load inventory: $e');
    }
  }

  void _goToPage(int page) {
    final clamped = page.clamp(1, _totalPages);
    if (clamped == _page) return;
    setState(() => _page = clamped);
    _load();
  }

  void _changePageSize(int newSize) {
    if (newSize == _pageSize) return;
    setState(() {
      _pageSize = newSize;
      _page = 1;
    });
    _load(resetPage: true);
  }

  void _toggleInactiveView(bool showInactive) {
    if (_showInactive == showInactive) return;
    _searchDebounce?.cancel();
    setState(() {
      _showInactive = showInactive;
      _page = 1;
    });
    _load(resetPage: true);
  }

  void _openForm([Medicine? med]) => showDialog(
        context: context,
        builder: (_) => _MedicineForm(
          medicine: med,
          medicineService: _svc,
          onSaved: () => _load(),
        ),
      );

  void _openLabelPrint(Medicine m) => showDialog(
        context: context,
        builder: (_) => LabelDesignScreen(medicine: m),
      );

  void _openRestock(Medicine m) => showDialog(
        context: context,
        builder: (_) => _RestockDialog(
          medicine: m,
          medicineService: _svc,
          onSaved: () => _load(),
        ),
      );

  void _showProductActions(Medicine m) {
    showDialog(
      context: context,
      builder: (dialogCtx) => _ProductActionsDialog(
        medicine: m,
        showInactive: _showInactive,
        onEdit: () {
          Navigator.pop(dialogCtx);
          _openForm(m);
        },
        onLabelPrint: () {
          Navigator.pop(dialogCtx);
          _openLabelPrint(m);
        },
        onRestock: () {
          Navigator.pop(dialogCtx);
          _openRestock(m);
        },
        onToggleActive: () {
          Navigator.pop(dialogCtx);
          if (_showInactive) {
            _activate(m);
          } else {
            _deactivate(m);
          }
        },
      ),
    );
  }

  Future<void> _openCategoryManager() async {
    final result = await showDialog<CategoryManagerResult>(
      context: context,
      builder: (_) => const CategoryManagerDialog(),
    );
    if (result?.changed == true && mounted) {
      _load();
    }
  }

  Future<void> _delete(Medicine m) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Delete Products'),
        content: Text('Delete "${m.name}"? This cannot be undone.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.danger),
            child: const Text('Delete', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (ok == true) {
      await _svc.delete(m.id!);
      if (mounted) showSuccess(context, '${m.name} deleted.');
      _load();
    }
  }

  Future<void> _deactivate(Medicine m) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Deactivate Medicine'),
        content: Text('Deactivate "${m.name}"?\n\n'
            'It will no longer appear in searches and new bills, '
            'but historical bills will still reference it.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.danger),
            child: const Text('Deactivate'),
          ),
        ],
      ),
    );

    if (ok == true) {
      await _svc.deactivate(m.id!);
      if (mounted) {
        showSuccess(context, '${m.name} has been deactivated.');
        _load();
      }
    }
  }

  Future<void> _activate(Medicine m) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Activate Product'),
        content: Text('Reactivate "${m.name}"?\n\n'
            'It will appear in searches again and become available for new bills.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.success),
            child:
                const Text('Activate', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (ok == true) {
      await _svc.activate(m.id!);
      if (mounted) {
        showSuccess(context, '${m.name} has been activated.');
        _load();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final dateFmt = DateFormat('dd MMM yyyy');
    final fmt = NumberFormat('#,##0.00');

    final totalItems = _summary.totalProducts;
    final totalUnits = _summary.totalUnits;
    final totalValue = _summary.totalValue;
    final lowStockCount = _summary.lowStockCount;

    return Column(children: [
      // ── Top bar ────────────────────────────────────────────────────────────
      Container(
        color: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 10,
          children: [
            Text(
                _showInactive ? 'Deactivated Products' : 'Inventory Management',
                style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: AppTheme.textMain)),

            // Right-side controls grouped so they wrap together
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 10,
              children: [
                // Active / Deactivated toggle
                Container(
                  height: 34,
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: Colors.grey[100],
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.grey[300]!),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    _ViewToggleBtn(
                      label: 'Active',
                      icon: Icons.check_circle_outline,
                      selected: !_showInactive,
                      onTap: () => _toggleInactiveView(false),
                    ),
                    _ViewToggleBtn(
                      label: 'Deactivated',
                      icon: Icons.visibility_off_outlined,
                      selected: _showInactive,
                      onTap: () => _toggleInactiveView(true),
                    ),
                  ]),
                ),

                // USB scanner status badge
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppTheme.success.withOpacity(0.1),
                    borderRadius: BorderRadius.circular(20),
                    border:
                        Border.all(color: AppTheme.success.withOpacity(0.3)),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.usb, size: 13, color: AppTheme.success),
                    const SizedBox(width: 5),
                    Text('USB Scanner Ready',
                        style: TextStyle(
                            fontSize: 11,
                            color: AppTheme.success,
                            fontWeight: FontWeight.w500)),
                  ]),
                ),

                // Manual search
                SizedBox(
                  width: 240,
                  child: TextField(
                    controller: _searchCtrl,
                    decoration: const InputDecoration(
                      hintText: 'Search brand, drug, category or barcode…',
                      prefixIcon: Icon(Icons.search, size: 18),
                      isDense: true,
                    ),
                    onChanged: _onSearchChanged,
                    onSubmitted: (q) {
                      _searchDebounce?.cancel();
                      _load(query: q, resetPage: true);
                    },
                  ),
                ),

                IconButton(
                  tooltip: 'Refresh inventory',
                  onPressed: () {
                    _searchDebounce?.cancel();
                    _load();
                  },
                  icon: const Icon(Icons.refresh, size: 20),
                ),

                OutlinedButton.icon(
                  onPressed: _openCategoryManager,
                  icon: const Icon(Icons.category_outlined, size: 18),
                  label: const Text('Categories'),
                ),

                ElevatedButton.icon(
                  onPressed: () => _openForm(),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Add Products'),
                ),
              ],
            ),
          ],
        ),
      ),
      const Divider(height: 1),

      // ── Table ──────────────────────────────────────────────────────────────
      Expanded(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _meds.isEmpty
                ? const Center(
                    child: Text('No Products found.',
                        style: TextStyle(color: AppTheme.textSub)))
                : Padding(
                    padding: const EdgeInsets.all(16),
                    child: Card(
                      clipBehavior: Clip.antiAlias,
                      margin: EdgeInsets.zero,
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final colWidths =
                              _computeColumnWidths(constraints.maxWidth);
                          final tableWidth =
                              colWidths.fold<double>(0, (s, w) => s + w);

                          return Column(
                            children: [
                              // Frozen header synchronized horizontally with table body
                              SingleChildScrollView(
                                controller: _hHeaderScrollCtrl,
                                scrollDirection: Axis.horizontal,
                                physics: const ClampingScrollPhysics(),
                                child: SizedBox(
                                  width: tableWidth,
                                  child: _buildTableHeader(colWidths),
                                ),
                              ),
                              const Divider(height: 1),

                              // Vertically scrollable body
                              Expanded(
                                child: Scrollbar(
                                  controller: _vScrollCtrl,
                                  thumbVisibility: true,
                                  notificationPredicate: (notif) =>
                                      notif.metrics.axis == Axis.vertical,
                                  child: Scrollbar(
                                    controller: _hScrollCtrl,
                                    thumbVisibility: true,
                                    notificationPredicate: (notif) =>
                                        notif.metrics.axis == Axis.horizontal,
                                    child: SingleChildScrollView(
                                      controller: _hScrollCtrl,
                                      scrollDirection: Axis.horizontal,
                                      physics: const ClampingScrollPhysics(),
                                      child: SizedBox(
                                        width: tableWidth,
                                        child: ListView.builder(
                                          controller: _vScrollCtrl,
                                          padding:
                                              const EdgeInsets.only(bottom: 12),
                                          itemCount: _meds.length,
                                          itemExtent: _rowHeight,
                                          itemBuilder: (context, index) =>
                                              _buildTableRow(
                                            _meds[index],
                                            colWidths,
                                            dateFmt,
                                            fmt,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const Divider(height: 1),
                              _buildPaginationBar(),
                            ],
                          );
                        },
                      ),
                    ),
                  ),
      ),

      // ── Inventory Summary Footer ────────────────────────────────────────────
      if (!_loading && _totalCount > 0)
        Container(
          decoration: BoxDecoration(
            color: Colors.white,
            border: Border(top: BorderSide(color: Colors.grey[200]!)),
            boxShadow: [
              BoxShadow(
                  color: Colors.black.withOpacity(0.05),
                  blurRadius: 8,
                  offset: const Offset(0, -2))
            ],
          ),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
          child: Row(children: [
            const Icon(Icons.summarize_outlined,
                size: 16, color: AppTheme.textSub),
            const SizedBox(width: 6),
            Text(
              _searchCtrl.text.isEmpty
                  ? 'Inventory Summary'
                  : 'Filtered Results Summary',
              style: const TextStyle(
                  fontSize: 12,
                  color: AppTheme.textSub,
                  fontWeight: FontWeight.w500),
            ),
            const SizedBox(width: 20),
            _FooterTile(
                label: 'Total Products',
                value: '$totalItems',
                icon: Icons.medication_outlined,
                color: AppTheme.primary),
            _footerDivider(),
            _FooterTile(
                label: 'Total Units',
                value: '$totalUnits',
                icon: Icons.inventory_2_outlined,
                color: AppTheme.secondary),
            _footerDivider(),
            _FooterTile(
                label: 'Low Stock',
                value: '$lowStockCount',
                icon: Icons.warning_amber_outlined,
                color: lowStockCount > 0 ? AppTheme.warning : AppTheme.textSub),
            _footerDivider(),
            Expanded(
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                decoration: BoxDecoration(
                  color: AppTheme.primary.withOpacity(0.07),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppTheme.primary.withOpacity(0.2)),
                ),
                child: Row(children: [
                  const Icon(Icons.account_balance_wallet,
                      size: 18, color: AppTheme.primary),
                  const SizedBox(width: 10),
                  Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Total Inventory Value',
                            style: TextStyle(
                                fontSize: 11, color: AppTheme.textSub)),
                        Text('Rs. ${fmt.format(totalValue)}',
                            style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                color: AppTheme.primary)),
                      ]),
                ]),
              ),
            ),
          ]),
        ),
    ]);
  }

  List<double> _computeColumnWidths(double availableWidth) {
    final totalMinWidth = _columns.fold<double>(0, (s, c) => s + c.minWidth);
    final extra = availableWidth - totalMinWidth;
    if (extra <= 0) {
      return _columns.map((c) => c.minWidth).toList();
    }
    final totalFlex = _columns.fold<double>(0, (s, c) => s + c.flex);
    if (totalFlex <= 0) {
      return _columns.map((c) => c.minWidth).toList();
    }
    return _columns
        .map((c) => c.minWidth + (c.flex > 0 ? extra * (c.flex / totalFlex) : 0))
        .toList();
  }

  Widget _buildTableHeader(List<double> colWidths) {
    final headerBg = Color.alphaBlend(
      AppTheme.primary.withValues(alpha: 0.06),
      Colors.white,
    );
    return Container(
      height: 48,
      color: headerBg,
      child: Row(
        children: List.generate(_columns.length, (i) {
          return _tableCell(
            width: colWidths[i],
            child: Text(
              _columns[i].label,
              overflow: TextOverflow.ellipsis,
              maxLines: 1,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppTheme.textMain,
              ),
            ),
          );
        }),
      ),
    );
  }

  Widget _buildPaginationBar() {
    final start = _totalCount == 0 ? 0 : ((_page - 1) * _pageSize) + 1;
    final end = ((_page - 1) * _pageSize) + _meds.length;

    return Container(
      color: Colors.grey[50],
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 8,
        children: [
          Text(
            'Showing $start–$end of $_totalCount products',
            style: const TextStyle(
              fontSize: 12,
              color: AppTheme.textSub,
              fontWeight: FontWeight.w500,
            ),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Rows:',
                  style: TextStyle(fontSize: 12, color: AppTheme.textSub)),
              const SizedBox(width: 6),
              DropdownButton<int>(
                value: _pageSize,
                isDense: true,
                underline: const SizedBox.shrink(),
                style: const TextStyle(
                  fontSize: 12,
                  color: AppTheme.textMain,
                  fontWeight: FontWeight.w600,
                ),
                items: _pageSizeOptions
                    .map((n) => DropdownMenuItem(value: n, child: Text('$n')))
                    .toList(),
                onChanged: (v) {
                  if (v != null) _changePageSize(v);
                },
              ),
              const SizedBox(width: 12),
              IconButton(
                tooltip: 'First page',
                icon: const Icon(Icons.first_page, size: 18),
                visualDensity: VisualDensity.compact,
                onPressed: _page > 1 ? () => _goToPage(1) : null,
              ),
              IconButton(
                tooltip: 'Previous page',
                icon: const Icon(Icons.chevron_left, size: 18),
                visualDensity: VisualDensity.compact,
                onPressed: _page > 1 ? () => _goToPage(_page - 1) : null,
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text(
                  'Page $_page of $_totalPages',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textMain,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Next page',
                icon: const Icon(Icons.chevron_right, size: 18),
                visualDensity: VisualDensity.compact,
                onPressed: _page < _totalPages ? () => _goToPage(_page + 1) : null,
              ),
              IconButton(
                tooltip: 'Last page',
                icon: const Icon(Icons.last_page, size: 18),
                visualDensity: VisualDensity.compact,
                onPressed:
                    _page < _totalPages ? () => _goToPage(_totalPages) : null,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTableRow(
    Medicine m,
    List<double> colWidths,
    DateFormat dateFmt,
    NumberFormat fmt,
  ) {
    final stockColor = m.isLowStock ? AppTheme.danger : AppTheme.textMain;

    return Material(
      color: Colors.white,
      child: InkWell(
        onDoubleTap: () => _showProductActions(m),
        hoverColor: AppTheme.primary.withValues(alpha: 0.03),
        splashColor: AppTheme.primary.withValues(alpha: 0.06),
        child: Container(
          height: _rowHeight,
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: Colors.grey[200]!),
            ),
          ),
          child: Row(
            children: [
              _tableCell(
                width: colWidths[0],
                child: Text(
                  m.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w500),
                ),
              ),
              _tableCell(
                width: colWidths[1],
                child: Text(
                  m.drugName.isEmpty ? '—' : m.drugName,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color:
                        m.drugName.isEmpty ? AppTheme.textSub : AppTheme.textMain,
                  ),
                ),
              ),
              _tableCell(
                width: colWidths[2],
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: AppTheme.primary.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      m.category,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppTheme.primary,
                      ),
                    ),
                  ),
                ),
              ),
              _tableCell(
                width: colWidths[3],
                child: m.barcode == null || m.barcode!.isEmpty
                    ? const Text('—',
                        style: TextStyle(color: AppTheme.textSub))
                    : Row(
                        children: [
                          const Icon(Icons.qr_code,
                              size: 14, color: AppTheme.textSub),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Text(
                              m.barcode!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                fontFamily: 'monospace',
                              ),
                            ),
                          ),
                        ],
                      ),
              ),
              _tableCell(
                width: colWidths[4],
                child: Text(
                  'Rs. ${m.price.toStringAsFixed(2)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              _tableCell(
                width: colWidths[5],
                child: Row(
                  children: [
                    Text(
                      '${m.stock}',
                      style: TextStyle(
                        color: stockColor,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (m.isLowStock) ...[
                      const SizedBox(width: 4),
                      const Icon(Icons.warning_amber,
                          size: 14, color: AppTheme.warning),
                    ],
                  ],
                ),
              ),
              _tableCell(
                width: colWidths[6],
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: AppTheme.warning.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      '≤ ${m.stockWarningLimit}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppTheme.warning,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
              _tableCell(
                width: colWidths[7],
                child: Text(
                  'Rs. ${fmt.format(m.totalValue)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontWeight: FontWeight.w500,
                    color: AppTheme.textMain,
                  ),
                ),
              ),
              _tableCell(
                width: colWidths[8],
                child: m.expiryDate == null
                    ? const Text('—')
                    : Text(
                        dateFmt.format(m.expiryDate!),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: m.isExpiringSoon
                              ? AppTheme.danger
                              : AppTheme.textMain,
                          fontWeight: m.isExpiringSoon
                              ? FontWeight.w600
                              : FontWeight.normal,
                        ),
                      ),
              ),
              _tableCell(
                width: colWidths[9],
                padding: const EdgeInsets.only(left: 8, right: 12),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: _showInactive
                      ? [
                          _rowActionIcon(
                            icon: Icons.restore,
                            color: AppTheme.success,
                            tooltip: 'Activate',
                            onPressed: () => _activate(m),
                          ),
                        ]
                      : [
                          _rowActionIcon(
                            icon: Icons.edit_outlined,
                            color: AppTheme.primary,
                            tooltip: 'Edit',
                            onPressed: () => _openForm(m),
                          ),
                          _rowActionIcon(
                            icon: Icons.label_outline,
                            color: AppTheme.secondary,
                            tooltip: 'Print Label',
                            onPressed: () => _openLabelPrint(m),
                          ),
                          _rowActionIcon(
                            icon: Icons.add_box_outlined,
                            color: AppTheme.success,
                            tooltip: 'Restock',
                            onPressed: () => _openRestock(m),
                          ),
                          _rowActionIcon(
                            icon: Icons.delete_outline,
                            color: AppTheme.danger,
                            tooltip: 'Deactivate',
                            onPressed: () => _deactivate(m),
                          ),
                        ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _rowActionIcon({
    required IconData icon,
    required Color color,
    required String tooltip,
    required VoidCallback onPressed,
  }) {
    return IconButton(
      constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
      padding: EdgeInsets.zero,
      visualDensity: VisualDensity.compact,
      style: IconButton.styleFrom(
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      icon: Icon(icon, size: 18, color: color),
      tooltip: tooltip,
      onPressed: onPressed,
    );
  }

  Widget _tableCell({
    required double width,
    required Widget child,
    EdgeInsetsGeometry padding =
        const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
  }) {
    return SizedBox(
      width: width,
      child: Padding(
        padding: padding,
        child: child,
      ),
    );
  }
}

class _ProductActionsDialog extends StatelessWidget {
  final Medicine medicine;
  final bool showInactive;
  final VoidCallback onEdit;
  final VoidCallback onLabelPrint;
  final VoidCallback onRestock;
  final VoidCallback onToggleActive;

  const _ProductActionsDialog({
    required this.medicine,
    required this.showInactive,
    required this.onEdit,
    required this.onLabelPrint,
    required this.onRestock,
    required this.onToggleActive,
  });

  @override
  Widget build(BuildContext context) {
    final subtitleParts = <String>[
      if (medicine.drugName.isNotEmpty) medicine.drugName,
      if (medicine.category.isNotEmpty) medicine.category,
      'Rs. ${medicine.price.toStringAsFixed(2)}',
      'Stock: ${medicine.stock}',
    ];

    return AlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
      contentPadding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: AppTheme.primary.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Icon(Icons.medication_outlined,
                color: AppTheme.primary, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  medicine.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitleParts.join('  ·  '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.textSub,
                      fontWeight: FontWeight.normal),
                ),
              ],
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _ProductActionTile(
              icon: Icons.edit_outlined,
              color: AppTheme.primary,
              label: 'Edit',
              subtitle: 'Update product details, price, or expiry',
              onTap: onEdit,
            ),
            const SizedBox(height: 6),
            _ProductActionTile(
              icon: Icons.label_outline,
              color: AppTheme.secondary,
              label: 'Label Print',
              subtitle: 'Design and print barcode label',
              onTap: onLabelPrint,
            ),
            const SizedBox(height: 6),
            _ProductActionTile(
              icon: Icons.add_box_outlined,
              color: AppTheme.success,
              label: 'Restock',
              subtitle: 'Add incoming stock quantity',
              onTap: onRestock,
            ),
            const SizedBox(height: 6),
            _ProductActionTile(
              icon: showInactive ? Icons.restore : Icons.delete_outline,
              color: showInactive ? AppTheme.success : AppTheme.danger,
              label: showInactive ? 'Activate' : 'Deactivate',
              subtitle: showInactive
                  ? 'Restore product to active inventory'
                  : 'Remove from searches and new bills',
              onTap: onToggleActive,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

class _ProductActionTile extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String label;
  final String subtitle;
  final VoidCallback onTap;

  const _ProductActionTile({
    required this.icon,
    required this.color,
    required this.label,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: color.withValues(alpha: 0.05),
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(icon, size: 18, color: color),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: color,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: const TextStyle(
                          fontSize: 11, color: AppTheme.textSub),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right, size: 18, color: color),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Footer helpers ─────────────────────────────────────────────────────────────
class _FooterTile extends StatelessWidget {
  final String label, value;
  final IconData icon;
  final Color color;
  const _FooterTile(
      {required this.label,
      required this.value,
      required this.icon,
      required this.color});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 8),
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label,
                style: const TextStyle(fontSize: 10, color: AppTheme.textSub)),
            Text(value,
                style: TextStyle(
                    fontSize: 15, fontWeight: FontWeight.bold, color: color)),
          ]),
        ]),
      );
}

Widget _footerDivider() =>
    Container(height: 32, width: 1, color: Colors.grey[200]);

// ── Add / Edit form dialog ─────────────────────────────────────────────────────
class _MedicineForm extends StatefulWidget {
  final Medicine? medicine;
  final MedicineService? medicineService;
  final VoidCallback onSaved;
  const _MedicineForm({
    this.medicine,
    this.medicineService,
    required this.onSaved,
  });
  @override
  State<_MedicineForm> createState() => _MedicineFormState();
}

class _ViewToggleBtn extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;
  const _ViewToggleBtn(
      {required this.label,
      required this.icon,
      required this.selected,
      required this.onTap});

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: selected ? AppTheme.primary : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon,
                size: 14, color: selected ? Colors.white : AppTheme.textSub),
            const SizedBox(width: 5),
            Text(label,
                style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: selected ? Colors.white : AppTheme.textSub)),
          ]),
        ),
      );
}

class _MedicineFormState extends State<_MedicineForm> {
  final _formKey = GlobalKey<FormState>();
  late final MedicineService _svc = widget.medicineService ?? MedicineService();
  final _catSvc = CategoryService();
  final _barcodeFocus = FocusNode();
  bool _generatingBarcode = false;

  late TextEditingController _name,
      _drugName,
      _price,
      _stock,
      _warnLimit,
      _barcode;
  List<ProductCategory> _categories = [];
  bool _loadingCategories = true;
  String? _selectedCategory;
  DateTime? _expiry;
  bool _saving = false;
  bool _barcodeJustScanned = false; // visual flash feedback

  StreamSubscription<String>? _barcodeSub;

  int get _stockVal => int.tryParse(_stock.text) ?? 0;
  int get _limitVal => int.tryParse(_warnLimit.text) ?? 10;
  bool get _willWarn => _stockVal <= _limitVal && _stockVal >= 0;

  @override
  void initState() {
    super.initState();
    final m = widget.medicine;
    _name = TextEditingController(text: m?.name ?? '');
    _drugName = TextEditingController(text: m?.drugName ?? '');
    final initialCat = m?.category.trim() ?? '';
    _selectedCategory = initialCat.isEmpty ? null : initialCat;
    _price = TextEditingController(
        text: m != null && m.price > 0 ? m.price.toStringAsFixed(2) : '');
    _stock = TextEditingController(
        text: m != null && m.stock > 0 ? m.stock.toString() : '');
    _warnLimit =
        TextEditingController(text: (m?.stockWarningLimit ?? 10).toString());
    _barcode = TextEditingController(text: m?.barcode ?? '');
    _expiry = m?.expiryDate;

    _loadCategories();

    // When a USB scan arrives while the form is open, fill the barcode field
    // regardless of which field currently has focus.
    _barcodeSub = BarcodeScannerService.instance.barcodes.listen((code) {
      if (!mounted) return;
      setState(() {
        _barcode.text = code;
        _barcodeJustScanned = true;
      });
      // Flash the field green briefly
      Future.delayed(const Duration(seconds: 2), () {
        if (mounted) setState(() => _barcodeJustScanned = false);
      });
    });
  }

  @override
  void dispose() {
    _barcodeSub?.cancel();
    _barcodeFocus.dispose();
    _name.dispose();
    _drugName.dispose();
    _price.dispose();
    _stock.dispose();
    _warnLimit.dispose();
    _barcode.dispose();
    super.dispose();
  }

  Future<void> _loadCategories({String? selectName}) async {
    setState(() => _loadingCategories = true);
    try {
      final list = await _catSvc.getActive();
      if (!mounted) return;
      setState(() {
        _categories = list;
        if (selectName != null && selectName.isNotEmpty) {
          _selectedCategory = selectName;
        }
        _loadingCategories = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadingCategories = false);
      showError(context, 'Failed to load categories: $e');
    }
  }

  Future<void> _openCategoryManager() async {
    final result = await showDialog<CategoryManagerResult>(
      context: context,
      builder: (_) => const CategoryManagerDialog(selectOnAdd: true),
    );
    if (!mounted || result == null) return;

    var nextSelection = _selectedCategory;
    if (nextSelection != null && result.renamedNames.isNotEmpty) {
      while (result.renamedNames.containsKey(nextSelection)) {
        nextSelection = result.renamedNames[nextSelection];
      }
    }
    if (result.selectedName != null && result.selectedName!.isNotEmpty) {
      nextSelection = result.selectedName;
    }

    await _loadCategories(selectName: nextSelection);
    if (!mounted) return;

    if (nextSelection != null &&
        !_categories.any((c) => c.name == nextSelection) &&
        result.changed) {
      // Clear selection if the previously selected category was removed or deactivated
      // unless we are editing an existing product that still holds that legacy value.
      if (widget.medicine == null || widget.medicine!.category.trim() != nextSelection) {
        setState(() => _selectedCategory = null);
      }
    }

    if (result.changed) {
      widget.onSaved();
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    final med = Medicine(
      id: widget.medicine?.id,
      name: _name.text.trim(),
      drugName: _drugName.text.trim(),
      category: (_selectedCategory ?? '').trim(),
      price: double.tryParse(_price.text) ?? 0,
      stock: int.tryParse(_stock.text) ?? 0,
      stockWarningLimit: int.tryParse(_warnLimit.text) ?? 10,
      barcode: _barcode.text.trim().isEmpty ? null : _barcode.text.trim(),
      expiryDate: _expiry,
      isActive: true,
    );
    try {
      widget.medicine == null ? await _svc.add(med) : await _svc.update(med);
      if (mounted) {
        Navigator.pop(context);
        showSuccess(context,
            widget.medicine == null ? 'Product added.' : 'Product updated.');
        widget.onSaved();
      }
    } catch (e) {
      if (mounted) showError(context, 'Error: $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final first = (_expiry != null && _expiry!.isBefore(now)) ? _expiry! : now;
    final d = await showDatePicker(
      context: context,
      initialDate: _expiry ?? now.add(const Duration(days: 365)),
      firstDate: first,
      lastDate: now.add(const Duration(days: 3650)),
    );
    if (d != null) setState(() => _expiry = d);
  }

  Future<void> _generateBarcode() async {
    setState(() => _generatingBarcode = true);
    try {
      final code = await _svc.generateUniqueBarcode();
      if (mounted) {
        setState(() {
          _barcode.text = code;
          _barcodeJustScanned = true; // Flashes the green highlight feedback
        });
        Future.delayed(const Duration(seconds: 2), () {
          if (mounted) setState(() => _barcodeJustScanned = false);
        });
      }
    } catch (e) {
      if (mounted) showError(context, 'Failed to generate barcode: $e');
    } finally {
      if (mounted) setState(() => _generatingBarcode = false);
    }
  }

  Widget _buildCategoryField() {
    final hasLegacyValue = _selectedCategory != null &&
        _selectedCategory!.isNotEmpty &&
        !_categories.any((c) => c.name == _selectedCategory);

    final items = <DropdownMenuItem<String>>[
      if (hasLegacyValue)
        DropdownMenuItem<String>(
          value: _selectedCategory,
          child: Text(
            '$_selectedCategory (inactive)',
            style: const TextStyle(color: AppTheme.textSub),
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ..._categories.map(
        (c) => DropdownMenuItem<String>(
          value: c.name,
          child: Text(c.name, overflow: TextOverflow.ellipsis),
        ),
      ),
    ];

    final currentValue =
        (_selectedCategory != null && _selectedCategory!.isNotEmpty)
            ? _selectedCategory
            : null;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: _loadingCategories
              ? const InputDecorator(
                  decoration: InputDecoration(
                    labelText: 'Category',
                    prefixIcon: Icon(Icons.category_outlined, size: 18),
                  ),
                  child: Row(children: [
                    SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    SizedBox(width: 8),
                    Text('Loading categories…',
                        style: TextStyle(color: AppTheme.textSub)),
                  ]),
                )
              : DropdownButtonFormField<String>(
                  key: ValueKey('cat_dropdown_$currentValue'),
                  initialValue: currentValue,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: 'Category',
                    prefixIcon: const Icon(Icons.category_outlined, size: 18),
                    hintText: items.isEmpty
                        ? 'No active categories'
                        : 'Select category',
                    suffixIcon: currentValue != null
                        ? IconButton(
                            icon: const Icon(Icons.clear, size: 16),
                            tooltip: 'Clear category',
                            onPressed: () =>
                                setState(() => _selectedCategory = null),
                          )
                        : null,
                  ),
                  items: items,
                  onChanged: (v) => setState(() => _selectedCategory = v),
                ),
        ),
        const SizedBox(width: 8),
        SizedBox(
          height: 48,
          child: OutlinedButton.icon(
            onPressed: _openCategoryManager,
            icon: const Icon(Icons.tune, size: 16),
            label: const Text('Manage'),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 12),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.medicine != null;
    return AlertDialog(
      title: Row(children: [
        Icon(isEdit ? Icons.edit : Icons.add_circle,
            color: AppTheme.primary, size: 22),
        const SizedBox(width: 8),
        Text(isEdit ? 'Edit Product' : 'Add Product'),
      ]),
      content: SizedBox(
        width: 480,
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              // Brand Name
              TextFormField(
                controller: _name,
                decoration: const InputDecoration(
                  labelText: 'Brand Name *',
                  prefixIcon: Icon(Icons.medication_outlined, size: 18),
                ),
                validator: (v) => v == null || v.isEmpty ? 'Required' : null,
              ),
              const SizedBox(height: 12),

              // Drug Name
              TextFormField(
                controller: _drugName,
                decoration: const InputDecoration(
                  labelText: 'Drug Name',
                  prefixIcon: Icon(Icons.science_outlined, size: 18),
                ),
              ),
              const SizedBox(height: 12),

              // Category
              _buildCategoryField(),
              const SizedBox(height: 12),

              // ── Barcode field ────────────────────────────────────────
              // Highlighted green for 2 s after a USB scan fills it in.
              AnimatedContainer(
                duration: const Duration(milliseconds: 300),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: _barcodeJustScanned
                        ? AppTheme.success
                        : Colors.transparent,
                    width: _barcodeJustScanned ? 2 : 0,
                  ),
                  color: _barcodeJustScanned
                      ? AppTheme.success.withOpacity(0.06)
                      : Colors.transparent,
                ),
                child: TextFormField(
                  controller: _barcode,
                  focusNode: _barcodeFocus,
                  decoration: InputDecoration(
                    labelText: 'Barcode',
                    prefixIcon: Icon(
                      Icons.qr_code,
                      size: 18,
                      color: _barcodeJustScanned
                          ? AppTheme.success
                          : AppTheme.textSub,
                    ),
                    hintText: 'Scan with USB scanner or generate',
                    suffixIcon: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_barcodeJustScanned) ...[
                          const Icon(Icons.check_circle,
                              color: AppTheme.success, size: 18),
                          const SizedBox(width: 4),
                          Text(
                            'Updated!',
                            style: TextStyle(
                              color: AppTheme.success,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                        // ── Auto-Generate Button ────────────────────────────────────
                        Padding(
                          padding: const EdgeInsets.only(right: 6.0),
                          child: TextButton.icon(
                            onPressed:
                                _generatingBarcode ? null : _generateBarcode,
                            icon: _generatingBarcode
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2),
                                  )
                                : const Icon(Icons.auto_awesome, size: 16),
                            label: const Text('Generate',
                                style: TextStyle(fontSize: 12)),
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 6),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  style: const TextStyle(fontFamily: 'monospace'),
                ),
              ),

              // USB scanner hint
              Padding(
                padding: const EdgeInsets.only(top: 4, left: 4),
                child: Row(children: [
                  Icon(Icons.usb, size: 12, color: AppTheme.textSub),
                  const SizedBox(width: 4),
                  Text(
                    'Point USB scanner at product — barcode fills automatically',
                    style: TextStyle(
                        fontSize: 11, color: AppTheme.textSub.withOpacity(0.8)),
                  ),
                ]),
              ),
              const SizedBox(height: 12),

              // Price + Stock
              Row(children: [
                Expanded(
                  child: TextFormField(
                    controller: _price,
                    decoration: const InputDecoration(
                      labelText: 'Price (Rs.) *',
                      prefixText: 'Rs. ',
                    ),
                    keyboardType: TextInputType.number,
                    validator: (v) => double.tryParse(v ?? '') == null
                        ? 'Enter valid price'
                        : null,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextFormField(
                    controller: _stock,
                    decoration: const InputDecoration(
                      labelText: 'Stock Qty *',
                      prefixIcon: Icon(Icons.inventory_2_outlined, size: 18),
                    ),
                    keyboardType: TextInputType.number,
                    onChanged: (_) => setState(() {}),
                    validator: (v) => int.tryParse(v ?? '') == null
                        ? 'Enter valid qty'
                        : null,
                  ),
                ),
              ]),
              const SizedBox(height: 12),

              // Stock Warning Limit
              TextFormField(
                controller: _warnLimit,
                decoration: InputDecoration(
                  labelText: 'Stock Warning Limit *',
                  prefixIcon: const Icon(Icons.warning_amber_outlined,
                      size: 18, color: AppTheme.warning),
                  helperText: 'Alert triggers when stock ≤ this number',
                  suffixIcon: _stockVal > 0 && _limitVal > 0
                      ? Tooltip(
                          message: _willWarn
                              ? 'Stock is AT or BELOW the warning limit!'
                              : 'Stock is above the warning limit',
                          child: Icon(
                            _willWarn
                                ? Icons.warning_amber_rounded
                                : Icons.check_circle_outline,
                            color:
                                _willWarn ? AppTheme.warning : AppTheme.success,
                            size: 20,
                          ))
                      : null,
                ),
                keyboardType: TextInputType.number,
                onChanged: (_) => setState(() {}),
                validator: (v) =>
                    int.tryParse(v ?? '') == null ? 'Enter valid number' : null,
              ),

              // Live warning preview
              if (_stockVal > 0 || _limitVal > 0) ...[
                const SizedBox(height: 10),
                AnimatedContainer(
                  duration: const Duration(milliseconds: 250),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: _willWarn
                        ? AppTheme.warning.withOpacity(0.10)
                        : AppTheme.success.withOpacity(0.08),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: _willWarn
                          ? AppTheme.warning.withOpacity(0.4)
                          : AppTheme.success.withOpacity(0.3),
                    ),
                  ),
                  child: Row(children: [
                    Icon(
                      _willWarn
                          ? Icons.warning_amber_rounded
                          : Icons.check_circle_outline,
                      color: _willWarn ? AppTheme.warning : AppTheme.success,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _willWarn
                            ? 'Stock ($_stockVal) is at or below the warning '
                                'limit ($_limitVal). This item will appear in '
                                'Low Stock Alerts.'
                            : 'Stock ($_stockVal) is above the warning limit '
                                '($_limitVal). No alert will be triggered.',
                        style: TextStyle(
                          fontSize: 12,
                          color:
                              _willWarn ? AppTheme.warning : AppTheme.success,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ]),
                ),
              ],
              const SizedBox(height: 12),

              // Expiry Date
              InkWell(
                onTap: _pickDate,
                borderRadius: BorderRadius.circular(8),
                child: InputDecorator(
                  decoration: const InputDecoration(
                    labelText: 'Expiry Date',
                    prefixIcon: Icon(Icons.calendar_today_outlined, size: 18),
                    suffixIcon: Icon(Icons.edit_calendar, size: 18),
                  ),
                  child: Text(
                    _expiry == null
                        ? 'Tap to select…'
                        : DateFormat('dd MMM yyyy').format(_expiry!),
                    style: TextStyle(
                      color: _expiry == null
                          ? AppTheme.textSub
                          : AppTheme.textMain,
                    ),
                  ),
                ),
              ),
            ]),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        ElevatedButton.icon(
          onPressed: _saving ? null : _save,
          icon: _saving
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: Colors.white))
              : Icon(isEdit ? Icons.save_outlined : Icons.add, size: 16),
          label: Text(isEdit ? 'Update' : 'Add Product'),
        ),
      ],
    );
  }
}

class _RestockDialog extends StatefulWidget {
  final Medicine medicine;
  final MedicineService? medicineService;
  final VoidCallback onSaved;
  const _RestockDialog({
    required this.medicine,
    this.medicineService,
    required this.onSaved,
  });
  @override
  State<_RestockDialog> createState() => _RestockDialogState();
}

class _RestockDialogState extends State<_RestockDialog> {
  final _formKey = GlobalKey<FormState>();
  late final MedicineService _svc = widget.medicineService ?? MedicineService();
  final _qty = TextEditingController();
  final _cost = TextEditingController();
  final _supplier = TextEditingController();
  final _notes = TextEditingController();
  bool _saving = false;
  bool _showHistory = false;
  List<StockMovement> _history = [];
  bool _loadingHistory = false;

  @override
  void dispose() {
    _qty.dispose();
    _cost.dispose();
    _supplier.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _loadHistory() async {
    setState(() => _loadingHistory = true);
    final h = await _svc.getStockHistory(widget.medicine.id!);
    if (mounted)
      setState(() {
        _history = h;
        _loadingHistory = false;
      });
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      await _svc.restock(
        widget.medicine.id!,
        int.parse(_qty.text),
        costPrice: double.tryParse(_cost.text),
        supplier: _supplier.text.trim().isEmpty ? null : _supplier.text.trim(),
        notes: _notes.text.trim().isEmpty ? null : _notes.text.trim(),
      );
      if (mounted) {
        Navigator.pop(context);
        showSuccess(
            context, '${_qty.text} units added to ${widget.medicine.name}.');
        widget.onSaved();
      }
    } catch (e) {
      if (mounted) showError(context, 'Error: $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dateFmt = DateFormat('dd MMM yyyy, hh:mm a');
    final fmt = NumberFormat('#,##0.00');

    return AlertDialog(
      title: Row(children: [
        const Icon(Icons.add_box_outlined, color: AppTheme.success, size: 22),
        const SizedBox(width: 8),
        Expanded(
            child: Text('Restock — ${widget.medicine.name}',
                overflow: TextOverflow.ellipsis)),
        IconButton(
          icon: Icon(_showHistory ? Icons.close : Icons.history, size: 20),
          tooltip: _showHistory ? 'Close history' : 'View stock history',
          onPressed: () {
            setState(() => _showHistory = !_showHistory);
            if (_showHistory && _history.isEmpty) _loadHistory();
          },
        ),
      ]),
      content: SizedBox(
        width: 420,
        child: _showHistory ? _buildHistory(dateFmt, fmt) : _buildForm(),
      ),
      actions: _showHistory
          ? [
              TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Close'))
            ]
          : [
              TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel')),
              ElevatedButton.icon(
                onPressed: _saving ? null : _save,
                icon: _saving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.add, size: 16),
                label: const Text('Add Stock'),
                style:
                    ElevatedButton.styleFrom(backgroundColor: AppTheme.success),
              ),
            ],
    );
  }

  Widget _buildForm() {
    return Form(
      key: _formKey,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          margin: const EdgeInsets.only(bottom: 12),
          decoration: BoxDecoration(
            color: AppTheme.primary.withOpacity(0.06),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(children: [
            const Icon(Icons.inventory_2_outlined,
                size: 16, color: AppTheme.primary),
            const SizedBox(width: 8),
            Text('Current stock: ${widget.medicine.stock} units',
                style:
                    const TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
          ]),
        ),
        TextFormField(
          controller: _qty,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Quantity Received *',
            prefixIcon: Icon(Icons.add_circle_outline, size: 18),
          ),
          validator: (v) {
            final n = int.tryParse(v ?? '');
            if (n == null || n <= 0) return 'Enter a valid quantity';
            return null;
          },
        ),
        const SizedBox(height: 12),
        TextFormField(
          controller: _cost,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: 'Cost Price per Unit (optional)',
            prefixText: 'Rs. ',
          ),
        ),
        const SizedBox(height: 12),
        TextFormField(
          controller: _supplier,
          decoration: const InputDecoration(
            labelText: 'Supplier (optional)',
            prefixIcon: Icon(Icons.local_shipping_outlined, size: 18),
          ),
        ),
        const SizedBox(height: 12),
        TextFormField(
          controller: _notes,
          decoration: const InputDecoration(
            labelText: 'Notes (optional)',
            prefixIcon: Icon(Icons.note_outlined, size: 18),
          ),
          maxLines: 2,
        ),
      ]),
    );
  }

  Widget _buildHistory(DateFormat dateFmt, NumberFormat fmt) {
    if (_loadingHistory) {
      return const SizedBox(
          height: 200, child: Center(child: CircularProgressIndicator()));
    }
    if (_history.isEmpty) {
      return const SizedBox(
        height: 200,
        child: Center(
          child: Text('No stock arrivals recorded yet.',
              style: TextStyle(color: AppTheme.textSub)),
        ),
      );
    }
    return SizedBox(
      height: 320,
      child: ListView.separated(
        itemCount: _history.length,
        separatorBuilder: (_, __) => const Divider(height: 1),
        itemBuilder: (_, i) {
          final h = _history[i];
          return ListTile(
            dense: true,
            leading: const Icon(Icons.add_box_outlined,
                color: AppTheme.success, size: 20),
            title: Text('+${h.quantity} units',
                style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text(
              [
                dateFmt.format(h.createdAt),
                if (h.supplier != null) h.supplier!,
                if (h.notes != null) h.notes!,
              ].join('  ·  '),
              style: const TextStyle(fontSize: 11),
            ),
            trailing: h.costPrice != null
                ? Text('Rs. ${fmt.format(h.totalCost)}',
                    style: const TextStyle(
                        fontSize: 12, fontWeight: FontWeight.w500))
                : null,
          );
        },
      ),
    );
  }
}
