// lib/screens/bill_history_screen.dart
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:pharmacy_app/components/TotalLine.dart';
import 'package:pharmacy_app/components/stepperBtn.dart';
import '../models/bill.dart';
import '../services/billing_service.dart';
import '../utils/app_theme.dart';
import '../utils/pdf_generator.dart';

class BillHistoryScreen extends StatefulWidget {
  const BillHistoryScreen({super.key});
  @override
  State<BillHistoryScreen> createState() => _BillHistoryScreenState();
}

class _BillHistoryScreenState extends State<BillHistoryScreen> {
  final _svc = BillingService();
  final _searchCtrl = TextEditingController();
  bool _showEditedTab = false;
  List<Bill> _bills = [];
  List<EditedBill> _editedBills = [];
  int _editedCount = 0;
  bool _loading = true;
  String? _editedLoadError;
  Bill? _selected;
  List<EditedBill> _selectedEditHistory = [];
  EditedBill? _selectedEdit;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load([String? queryOverride]) async {
    final q = queryOverride ?? _searchCtrl.text;
    setState(() {
      _loading = true;
      _editedLoadError = null;
      if (_showEditedTab) {
        _selectedEdit = null;
      } else {
        _selected = null;
        _selectedEditHistory = [];
      }
    });

    final countFuture = _svc.getEditedBillCount();
    if (_showEditedTab) {
      try {
        final edits = await _svc.getEditedBills(query: q);
        final count = await countFuture;
        if (!mounted) return;
        setState(() {
          _editedBills = edits;
          _editedCount = count;
          _loading = false;
        });
      } catch (e) {
        final count = await countFuture;
        if (!mounted) return;
        setState(() {
          _editedBills = [];
          _editedCount = count;
          _editedLoadError = e.toString();
          _loading = false;
        });
      }
    } else {
      final list =
          q.isEmpty ? await _svc.getAllBills() : await _svc.searchBills(q);
      final count = await countFuture;
      if (!mounted) return;
      setState(() {
        _bills = list;
        _editedCount = count;
        _loading = false;
      });
    }
  }

  void _switchTab(bool editedTab) {
    if (_showEditedTab == editedTab) return;
    _searchCtrl.clear();
    setState(() {
      _showEditedTab = editedTab;
    });
    _load('');
  }

  Future<void> _selectBill(Bill bill) async {
    final items = await _svc.getBillItems(bill.id);
    List<EditedBill> history = [];
    if (bill.isEdited) {
      try {
        history = await _svc.getEditHistoryForBill(bill.id);
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _selected = bill..items = items;
      _selectedEditHistory = history;
    });
  }

  Future<void> _openBillFromEdit(EditedBill edit) async {
    _searchCtrl.clear();
    setState(() {
      _showEditedTab = false;
      _selectedEdit = null;
    });
    await _load('');
    if (!mounted) return;
    final match = _bills.where((b) => b.id == edit.billId).toList();
    if (match.isNotEmpty) {
      await _selectBill(match.first);
    } else {
      final fetched = await _svc.getBillById(edit.billId);
      if (fetched != null && mounted) {
        await _selectBill(fetched);
      }
    }
  }

  void _openEditEntryFromBillHistory(EditedBill edit) {
    _searchCtrl.text = edit.invoiceNo;
    setState(() {
      _showEditedTab = true;
    });
    _load(edit.invoiceNo).then((_) {
      if (!mounted) return;
      final match = _editedBills.where((e) => e.id == edit.id).toList();
      if (match.isNotEmpty) {
        setState(() => _selectedEdit = match.first);
      }
    });
  }

  // ── Open Edit Dialog ──────────────────────────────────────────────────────
  Future<void> _openBillEditor(Bill bill) async {
    // Deep-copy items so we don't mutate the displayed bill until Save is hit
    final editItems = bill.items
        .map((e) => BillItem(
              id: e.id,
              billId: e.billId,
              medicineId: e.medicineId,
              medName: e.medName,
              drugName: e.drugName,
              quantity: e.quantity,
              unitPrice: e.unitPrice,
              mrp: e.mrp,
            ))
        .toList();

    final controllers = {
      for (var i = 0; i < editItems.length; i++)
        i: TextEditingController(text: '${editItems[i].quantity}')
    };

    double discountValue = bill.discount;
    DiscountType discountType = bill.discountType;
    final discountCtrl = TextEditingController(
        text: discountValue == 0
            ? ''
            : (discountValue == discountValue.toInt()
                ? '${discountValue.toInt()}'
                : '$discountValue'));
    final reasonCtrl = TextEditingController();
    bool saving = false;

    // Recalculate totals dynamically
    double calculateSubtotal() =>
        editItems.fold(0.0, (s, it) => s + it.unitPrice * it.quantity);

    double calculateDiscountAmount() {
      final sub = calculateSubtotal();
      if (discountType == DiscountType.percent) {
        return (sub * discountValue / 100).clamp(0, sub);
      }
      return discountValue.clamp(0, sub);
    }

    double calculateTotal() =>
        (calculateSubtotal() - calculateDiscountAmount()).clamp(0, double.infinity);

    final fmt = NumberFormat('#,##0.00');

    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        return StatefulBuilder(builder: (ctx, setDlg) {
          void stepQty(int i, int delta) {
            final next = editItems[i].quantity + delta;
            if (next < 1) return;
            setDlg(() {
              editItems[i].quantity = next;
              controllers[i]!.text = '$next';
            });
          }

          void onQtyInput(int i, String v) {
            final parsed = int.tryParse(v);
            if (parsed != null && parsed >= 1) {
              setDlg(() => editItems[i].quantity = parsed);
            }
          }

          void removeItem(int i) {
            setDlg(() {
              editItems.removeAt(i);
              controllers.remove(i);
              final entries = controllers.entries.toList();
              controllers.clear();
              for (var j = 0; j < entries.length; j++) {
                controllers[j] = entries[j].value;
              }
            });
          }

          return Dialog(
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            insetPadding:
                const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
            child: ConstrainedBox(
              constraints:
                  const BoxConstraints(maxWidth: 820, maxHeight: 640),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // ── Dialog header ──
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 24, vertical: 16),
                    decoration: BoxDecoration(
                      color: AppTheme.primary.withOpacity(0.06),
                      borderRadius: const BorderRadius.only(
                        topLeft: Radius.circular(16),
                        topRight: Radius.circular(16),
                      ),
                    ),
                    child: Row(children: [
                      const Icon(Icons.edit_note,
                          color: AppTheme.primary, size: 22),
                      const SizedBox(width: 10),
                      Text(
                        'Edit Bill  •  ${bill.invoiceNo}',
                        style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: AppTheme.textMain),
                      ),
                      const Spacer(),
                      IconButton(
                        icon: const Icon(Icons.close, size: 20),
                        onPressed: () => Navigator.pop(ctx),
                        tooltip: 'Cancel',
                      ),
                    ]),
                  ),

                  // ── Table header ──
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 20, vertical: 8),
                    color: Colors.grey[50],
                    child: const Row(children: [
                      Expanded(
                          child: Text('Product',
                              style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 12,
                                  color: AppTheme.textSub))),
                      SizedBox(
                          width: 160,
                          child: Text('Quantity',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 12,
                                  color: AppTheme.textSub))),
                      SizedBox(
                          width: 100,
                          child: Text('Unit Price',
                              textAlign: TextAlign.right,
                              style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 12,
                                  color: AppTheme.textSub))),
                      SizedBox(
                          width: 100,
                          child: Text('Line Total',
                              textAlign: TextAlign.right,
                              style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 12,
                                  color: AppTheme.textSub))),
                      SizedBox(width: 40),
                    ]),
                  ),
                  const Divider(height: 1),

                  // ── Scrollable item rows ──
                  Expanded(
                    child: editItems.isEmpty
                        ? const Center(
                            child: Text('No items in this bill.',
                                style:
                                    TextStyle(color: AppTheme.textSub)))
                        : ListView.separated(
                            padding:
                                const EdgeInsets.symmetric(vertical: 4),
                            itemCount: editItems.length,
                            separatorBuilder: (_, __) =>
                                const Divider(height: 1, indent: 20),
                            itemBuilder: (_, i) {
                              final item = editItems[i];
                              final ctrl = controllers[i]!;

                              return Padding(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 20, vertical: 8),
                                child: Row(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.center,
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(item.medName,
                                              style: const TextStyle(
                                                  fontWeight: FontWeight.w500,
                                                  fontSize: 13)),
                                          if (item.drugName.isNotEmpty)
                                            Text(item.drugName,
                                                style: const TextStyle(
                                                    fontSize: 11,
                                                    color: AppTheme.textSub)),
                                        ],
                                      ),
                                    ),

                                    // Stepper
                                    Container(
                                      width: 160,
                                      height: 36,
                                      decoration: BoxDecoration(
                                        border: Border.all(
                                            color: Colors.grey[300]!),
                                        borderRadius:
                                            BorderRadius.circular(8),
                                        color: Colors.white,
                                      ),
                                      child: Row(children: [
                                        StepperBtn(
                                          icon: Icons.remove,
                                          enabled: item.quantity > 1,
                                          isLeft: true,
                                          onTap: () => stepQty(i, -1),
                                        ),
                                        Expanded(
                                          child: TextField(
                                            controller: ctrl,
                                            textAlign: TextAlign.center,
                                            keyboardType:
                                                TextInputType.number,
                                            inputFormatters: [
                                              FilteringTextInputFormatter
                                                  .digitsOnly,
                                              LengthLimitingTextInputFormatter(
                                                  4),
                                            ],
                                            style: const TextStyle(
                                              fontSize: 14,
                                              fontWeight: FontWeight.bold,
                                              color: AppTheme.textMain,
                                            ),
                                            decoration:
                                                const InputDecoration(
                                              border: InputBorder.none,
                                              isDense: true,
                                              contentPadding:
                                                  EdgeInsets.symmetric(
                                                      vertical: 8),
                                            ),
                                            onChanged: (v) =>
                                                onQtyInput(i, v),
                                            onSubmitted: (v) {
                                              if (v.isEmpty) {
                                                ctrl.text =
                                                    '${item.quantity}';
                                              }
                                            },
                                          ),
                                        ),
                                        StepperBtn(
                                          icon: Icons.add,
                                          enabled: true,
                                          isLeft: false,
                                          onTap: () => stepQty(i, 1),
                                        ),
                                      ]),
                                    ),

                                    // Unit price
                                    SizedBox(
                                      width: 100,
                                      child: Text(
                                        'Rs. ${fmt.format(item.unitPrice)}',
                                        textAlign: TextAlign.right,
                                        style: const TextStyle(
                                            fontSize: 12,
                                            color: AppTheme.textSub),
                                      ),
                                    ),

                                    // Line total
                                    SizedBox(
                                      width: 100,
                                      child: Text(
                                        'Rs. ${fmt.format(item.unitPrice * item.quantity)}',
                                        textAlign: TextAlign.right,
                                        style: const TextStyle(
                                            fontWeight: FontWeight.bold,
                                            fontSize: 13,
                                            color: AppTheme.primary),
                                      ),
                                    ),

                                    // Remove
                                    SizedBox(
                                      width: 40,
                                      child: IconButton(
                                        icon: const Icon(
                                            Icons.delete_outline,
                                            size: 18,
                                            color: AppTheme.danger),
                                        onPressed: () => removeItem(i),
                                        tooltip: 'Remove item',
                                        padding: EdgeInsets.zero,
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                  ),

                  const Divider(height: 1),

                  // ── Footer: reason + discount + totals + actions ──
                  Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 24, vertical: 14),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        TextField(
                          controller: reasonCtrl,
                          maxLength: 255,
                          decoration: const InputDecoration(
                            labelText: 'Edit Reason (optional)',
                            hintText:
                                'e.g., Customer returned item, quantity correction',
                            isDense: true,
                            counterText: '',
                            prefixIcon: Icon(Icons.note_alt_outlined, size: 18),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            // Discount inputs (Toggle + Input Field)
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Text('Discount',
                                    style: TextStyle(
                                        fontSize: 11,
                                        color: AppTheme.textSub,
                                        fontWeight: FontWeight.w600)),
                                const SizedBox(height: 4),
                                Row(
                                  children: [
                                    // Toggle Type Button
                                    Container(
                                      height: 38,
                                      decoration: BoxDecoration(
                                        color: Colors.grey[100],
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(
                                            color: Colors.grey[300]!),
                                      ),
                                      child: Row(
                                        children: [
                                          _DiscountToggleOption(
                                            label: 'Rs.',
                                            selected: discountType ==
                                                DiscountType.rs,
                                            onTap: () {
                                              setDlg(() => discountType =
                                                  DiscountType.rs);
                                            },
                                          ),
                                          _DiscountToggleOption(
                                            label: '%',
                                            selected: discountType ==
                                                DiscountType.percent,
                                            onTap: () {
                                              setDlg(() => discountType =
                                                  DiscountType.percent);
                                            },
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    SizedBox(
                                      width: 110,
                                      child: TextField(
                                        controller: discountCtrl,
                                        keyboardType: const TextInputType
                                            .numberWithOptions(decimal: true),
                                        inputFormatters: [
                                          FilteringTextInputFormatter.allow(
                                              RegExp(r'^\d+\.?\d{0,2}')),
                                        ],
                                        decoration: InputDecoration(
                                          isDense: true,
                                          suffixText: discountType ==
                                                  DiscountType.percent
                                              ? '%'
                                              : 'Rs.',
                                          contentPadding:
                                              const EdgeInsets.symmetric(
                                                  horizontal: 10, vertical: 10),
                                        ),
                                        onChanged: (v) {
                                          setDlg(() => discountValue =
                                              double.tryParse(v) ?? 0.0);
                                        },
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),

                            const Spacer(),

                            // Live totals
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                _SummaryLine('Subtotal',
                                    'Rs. ${fmt.format(calculateSubtotal())}'),
                                if (calculateDiscountAmount() > 0)
                                  _SummaryLine(
                                      discountType == DiscountType.percent
                                          ? 'Discount ($discountValue%)'
                                          : 'Discount',
                                      '- Rs. ${fmt.format(calculateDiscountAmount())}',
                                      color: AppTheme.danger),
                                const SizedBox(height: 4),
                                _SummaryLine('TOTAL',
                                    'Rs. ${fmt.format(calculateTotal())}',
                                    bold: true, color: AppTheme.primary),
                              ],
                            ),

                            const SizedBox(width: 24),

                            // Action buttons
                            Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                ElevatedButton.icon(
                                  icon: saving
                                      ? const SizedBox(
                                          width: 14,
                                          height: 14,
                                          child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              color: Colors.white),
                                        )
                                      : const Icon(Icons.save, size: 16),
                                  label: Text(
                                      saving ? 'Saving...' : 'Save Changes'),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: AppTheme.primary,
                                    foregroundColor: Colors.white,
                                  ),
                                  onPressed: (editItems.isEmpty || saving)
                                      ? null
                                      : () async {
                                          setDlg(() => saving = true);
                                          final updated = bill.copyWith(
                                            items: editItems,
                                            discount: discountValue,
                                            discountType: discountType,
                                            subtotal: calculateSubtotal(),
                                            total: calculateTotal(),
                                          );
                                          try {
                                            final saved =
                                                await _svc.updateBill(
                                              updated,
                                              editReason: reasonCtrl.text,
                                            );
                                            if (ctx.mounted) {
                                              Navigator.pop(ctx);
                                            }
                                            await _load(_searchCtrl.text);
                                            if (mounted) {
                                              final refreshed = _bills
                                                  .where(
                                                      (b) => b.id == bill.id)
                                                  .toList();
                                              await _selectBill(
                                                  refreshed.isNotEmpty
                                                      ? refreshed.first
                                                      : updated);
                                              if (mounted) {
                                                ScaffoldMessenger.of(context)
                                                    .showSnackBar(
                                                  SnackBar(
                                                    content: Text(saved
                                                        ? 'Bill ${bill.invoiceNo} updated and logged in Edited Bills.'
                                                        : 'No changes detected.'),
                                                    backgroundColor: saved
                                                        ? AppTheme.success
                                                        : null,
                                                  ),
                                                );
                                              }
                                            }
                                          } catch (e) {
                                            if (ctx.mounted) {
                                              setDlg(() => saving = false);
                                            }
                                            if (mounted) {
                                              ScaffoldMessenger.of(context)
                                                  .showSnackBar(
                                                SnackBar(
                                                  content: Text(
                                                      'Failed to save bill edit: $e'),
                                                  backgroundColor:
                                                      AppTheme.danger,
                                                ),
                                              );
                                            }
                                          }
                                        },
                                ),
                                const SizedBox(height: 6),
                                TextButton(
                                  onPressed:
                                      saving ? null : () => Navigator.pop(ctx),
                                  child: const Text('Cancel'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        });
      },
    );

    for (final c in controllers.values) {
      c.dispose();
    }
    discountCtrl.dispose();
    reasonCtrl.dispose();
  }

  String _formatDiscountLabel(double discount, DiscountType type) {
    if (type == DiscountType.percent) {
      final clean = discount.truncateToDouble() == discount
          ? discount.toStringAsFixed(0)
          : discount.toStringAsFixed(1);
      return '$clean%';
    }
    return 'Rs. ${NumberFormat('#,##0.00').format(discount)}';
  }

  Widget _buildTabPill({
    required String label,
    required bool selected,
    required VoidCallback onTap,
    int? badgeCount,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? AppTheme.primary : Colors.grey[100],
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: selected ? AppTheme.primary : Colors.grey[300]!,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: selected ? Colors.white : AppTheme.textMain,
              ),
            ),
            if (badgeCount != null && badgeCount > 0) ...[
              const SizedBox(width: 6),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: selected
                      ? Colors.white.withOpacity(0.22)
                      : AppTheme.warning.withOpacity(0.18),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '$badgeCount',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: selected ? Colors.white : AppTheme.warning,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildEditedBadge(int editCount) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: AppTheme.warning.withOpacity(0.14),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: AppTheme.warning.withOpacity(0.45)),
      ),
      child: Text(
        editCount > 1 ? 'Edited ×$editCount' : 'Edited',
        style: const TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: AppTheme.warning,
        ),
      ),
    );
  }

  Widget _buildAllBillsList(NumberFormat fmt, DateFormat dateOnly) {
    if (_bills.isEmpty) {
      return const Center(
        child: Text('No bills found.', style: TextStyle(color: AppTheme.textSub)),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.all(12),
      itemCount: _bills.length,
      separatorBuilder: (_, __) => const SizedBox(height: 6),
      itemBuilder: (_, i) {
        final b = _bills[i];
        final isActive = _selected?.id == b.id;
        return InkWell(
          onTap: () => _selectBill(b),
          borderRadius: BorderRadius.circular(10),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: isActive ? AppTheme.primary.withOpacity(0.06) : Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: isActive ? AppTheme.primary : Colors.transparent,
              ),
              boxShadow: [
                BoxShadow(
                    color: Colors.black.withOpacity(0.04), blurRadius: 4)
              ],
            ),
            child: Row(children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: (b.isEdited ? AppTheme.warning : AppTheme.primary)
                      .withOpacity(0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(
                  b.isEdited ? Icons.edit_note : Icons.receipt,
                  color: b.isEdited ? AppTheme.warning : AppTheme.primary,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            b.invoiceNo,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (b.isEdited) ...[
                          const SizedBox(width: 6),
                          _buildEditedBadge(b.editCount),
                        ],
                      ],
                    ),
                    Text(
                      dateOnly.format(b.createdAt),
                      style: const TextStyle(
                          color: AppTheme.textSub, fontSize: 12),
                    ),
                  ],
                ),
              ),
              Text(
                'Rs. ${fmt.format(b.total)}',
                style: const TextStyle(
                    color: AppTheme.primary, fontWeight: FontWeight.bold),
              ),
            ]),
          ),
        );
      },
    );
  }

  Widget _buildEditedBillsList(NumberFormat fmt, DateFormat dateFmt) {
    if (_editedLoadError != null) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.storage_outlined, size: 44, color: AppTheme.warning),
              SizedBox(height: 10),
              Text(
                'Edited Bills table is not set up yet',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                textAlign: TextAlign.center,
              ),
              SizedBox(height: 6),
              Text(
                'Run edited_bills_migration.sql in MySQL to enable edited bill tracking.',
                style: TextStyle(color: AppTheme.textSub, fontSize: 12),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }

    if (_editedBills.isEmpty) {
      return const Center(
        child: Text(
          'No edited bills recorded yet.',
          style: TextStyle(color: AppTheme.textSub),
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.all(12),
      itemCount: _editedBills.length,
      separatorBuilder: (_, __) => const SizedBox(height: 6),
      itemBuilder: (_, i) {
        final e = _editedBills[i];
        final isActive = _selectedEdit?.id == e.id;
        final diff = e.totalDiff;
        final diffColor = diff == 0
            ? AppTheme.textSub
            : (diff > 0 ? AppTheme.success : AppTheme.danger);
        final diffSign = diff > 0 ? '+' : '';

        return InkWell(
          onTap: () => setState(() => _selectedEdit = e),
          borderRadius: BorderRadius.circular(10),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: isActive ? AppTheme.primary.withOpacity(0.06) : Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: isActive ? AppTheme.primary : Colors.transparent,
              ),
              boxShadow: [
                BoxShadow(
                    color: Colors.black.withOpacity(0.04), blurRadius: 4)
              ],
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: AppTheme.warning.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(Icons.history_edu,
                      color: AppTheme.warning, size: 20),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              e.invoiceNo,
                              style:
                                  const TextStyle(fontWeight: FontWeight.w600),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 1),
                            decoration: BoxDecoration(
                              color: AppTheme.primary.withOpacity(0.1),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              'Edit #${e.editNumber}',
                              style: const TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.primary,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${dateFmt.format(e.editedAt)}${e.editedBy.isNotEmpty ? '  •  by ${e.editedBy}' : ''}',
                        style: const TextStyle(
                            color: AppTheme.textSub, fontSize: 11),
                      ),
                      if (e.editReason.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          e.editReason,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11,
                            color: AppTheme.textMain,
                            fontStyle: FontStyle.italic,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      'Rs. ${fmt.format(e.newTotal)}',
                      style: const TextStyle(
                          color: AppTheme.primary,
                          fontWeight: FontWeight.bold,
                          fontSize: 13),
                    ),
                    Text(
                      'was Rs. ${fmt.format(e.oldTotal)}',
                      style: const TextStyle(
                          color: AppTheme.textSub,
                          fontSize: 11,
                          decoration: TextDecoration.lineThrough),
                    ),
                    Text(
                      '$diffSign${fmt.format(diff)}',
                      style: TextStyle(
                          color: diffColor,
                          fontSize: 11,
                          fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildBillDetails(NumberFormat fmt, DateFormat dateFmt) {
    final selected = _selected;
    if (selected == null) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.receipt_long_outlined, size: 56, color: Colors.grey),
            SizedBox(height: 8),
            Text('Select a bill to view details',
                style: TextStyle(color: AppTheme.textSub)),
          ],
        ),
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        // Header row
        Row(children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      selected.invoiceNo,
                      style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: AppTheme.textMain),
                    ),
                    if (selected.isEdited) ...[
                      const SizedBox(width: 10),
                      _buildEditedBadge(selected.editCount),
                    ],
                  ],
                ),
                Text(
                  dateFmt.format(selected.createdAt),
                  style:
                      const TextStyle(color: AppTheme.textSub, fontSize: 13),
                ),
              ],
            ),
          ),
          ElevatedButton.icon(
            icon: const Icon(Icons.print, size: 16),
            label: const Text('Print'),
            onPressed: () => PdfGenerator.printBill(selected),
          ),
          const SizedBox(width: 8),
          ElevatedButton.icon(
            icon: const Icon(Icons.edit, size: 16),
            label: const Text('Edit'),
            onPressed: () => _openBillEditor(selected),
          ),
        ]),
        const SizedBox(height: 20),

        // Items table
        Card(
          child: Column(children: [
            Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                color: AppTheme.primary.withOpacity(0.06),
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(12),
                  topRight: Radius.circular(12),
                ),
              ),
              child: const Row(children: [
                Expanded(
                    flex: 2,
                    child: Text('Brand Name',
                        style: TextStyle(fontWeight: FontWeight.w600))),
                Expanded(
                    flex: 2,
                    child: Text('Drug Name',
                        style: TextStyle(fontWeight: FontWeight.w600))),
                SizedBox(
                    width: 60,
                    child: Text('Qty',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontWeight: FontWeight.w600))),
                SizedBox(
                    width: 100,
                    child: Text('Unit Price',
                        textAlign: TextAlign.right,
                        style: TextStyle(fontWeight: FontWeight.w600))),
                SizedBox(
                    width: 100,
                    child: Text('Total',
                        textAlign: TextAlign.right,
                        style: TextStyle(fontWeight: FontWeight.w600))),
              ]),
            ),
            ...selected.items.map((item) => Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 16, vertical: 10),
                  decoration: BoxDecoration(
                      border:
                          Border(top: BorderSide(color: Colors.grey[200]!))),
                  child: Row(children: [
                    Expanded(
                        flex: 2,
                        child: Text(item.medName,
                            style:
                                const TextStyle(fontWeight: FontWeight.w500))),
                    Expanded(
                        flex: 2,
                        child: Text(
                            item.drugName.isEmpty ? '—' : item.drugName,
                            style: TextStyle(
                                color: item.drugName.isEmpty
                                    ? AppTheme.textSub
                                    : AppTheme.textMain))),
                    SizedBox(
                        width: 60,
                        child: Text('${item.quantity}',
                            textAlign: TextAlign.center)),
                    SizedBox(
                        width: 100,
                        child: Text('Rs. ${fmt.format(item.unitPrice)}',
                            textAlign: TextAlign.right)),
                    SizedBox(
                        width: 100,
                        child: Text('Rs. ${fmt.format(item.lineTotal)}',
                            textAlign: TextAlign.right,
                            style:
                                const TextStyle(fontWeight: FontWeight.w500))),
                  ]),
                )),
          ]),
        ),

        const SizedBox(height: 12),

        // Totals Summary
        Align(
          alignment: Alignment.centerRight,
          child: Container(
            width: 280,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              boxShadow: [
                BoxShadow(
                    color: Colors.black.withOpacity(0.06), blurRadius: 6)
              ],
            ),
            child: Column(children: [
              TotalLine('Subtotal', 'Rs. ${fmt.format(selected.subtotal)}'),
              TotalLine('Given Price', 'Rs. ${fmt.format(selected.given)}'),
              TotalLine('Change Price', 'Rs. ${fmt.format(selected.change)}'),
              if (selected.discountAmount > 0)
                TotalLine(
                    selected.discountType == DiscountType.percent
                        ? 'Discount (${selected.discount.toStringAsFixed(selected.discount.truncateToDouble() == selected.discount ? 0 : 1)}%)'
                        : 'Discount',
                    '- Rs. ${fmt.format(selected.discountAmount)}',
                    color: AppTheme.danger),
              const Divider(),
              TotalLine('TOTAL', 'Rs. ${fmt.format(selected.total)}',
                  bold: true, color: AppTheme.primary),
            ]),
          ),
        ),
        const SizedBox(height: 12),

        // Payment & Customer Info
        Align(
          alignment: Alignment.centerRight,
          child: Container(
            width: 280,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              boxShadow: [
                BoxShadow(
                    color: Colors.black.withOpacity(0.06), blurRadius: 6)
              ],
            ),
            child: Column(children: [
              TotalLine(
                'Payment Type',
                selected.paymentType.toString().split('.').last.toUpperCase(),
                color: selected.paymentType == PaymentType.cash
                    ? AppTheme.success
                    : AppTheme.textMain,
                bold: true,
              ),
              TotalLine(
                  'Customer Name',
                  selected.customerName.isEmpty ? '-' : selected.customerName),
            ]),
          ),
        ),

        if (_selectedEditHistory.isNotEmpty) ...[
          const SizedBox(height: 20),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.history_edu,
                          size: 18, color: AppTheme.warning),
                      const SizedBox(width: 8),
                      Text(
                        'Edit History (${_selectedEditHistory.length})',
                        style: const TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 14),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  ..._selectedEditHistory.map((edit) {
                    final diff = edit.totalDiff;
                    final diffSign = diff > 0 ? '+' : '';
                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.grey[50],
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.grey[200]!),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Edit #${edit.editNumber}  •  ${dateFmt.format(edit.editedAt)}'
                                  '${edit.editedBy.isNotEmpty ? '  •  by ${edit.editedBy}' : ''}',
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                      fontSize: 12),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Total: Rs. ${fmt.format(edit.oldTotal)} → Rs. ${fmt.format(edit.newTotal)} ($diffSign${fmt.format(diff)})',
                                  style: const TextStyle(
                                      fontSize: 12, color: AppTheme.textSub),
                                ),
                                if (edit.editReason.isNotEmpty)
                                  Text(
                                    'Reason: ${edit.editReason}',
                                    style: const TextStyle(
                                        fontSize: 11,
                                        fontStyle: FontStyle.italic,
                                        color: AppTheme.textMain),
                                  ),
                              ],
                            ),
                          ),
                          TextButton(
                            onPressed: () =>
                                _openEditEntryFromBillHistory(edit),
                            child: const Text('View Diff'),
                          ),
                        ],
                      ),
                    );
                  }),
                ],
              ),
            ),
          ),
        ],
      ]),
    );
  }

  Widget _buildSnapshotItemsCard({
    required String title,
    required Color accentColor,
    required List<EditedBillItem> items,
    required NumberFormat fmt,
  }) {
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              color: accentColor.withOpacity(0.08),
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(12),
                topRight: Radius.circular(12),
              ),
            ),
            child: Row(
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                    color: accentColor,
                  ),
                ),
                const Spacer(),
                Text(
                  '${items.length} item${items.length == 1 ? '' : 's'}',
                  style: const TextStyle(fontSize: 12, color: AppTheme.textSub),
                ),
              ],
            ),
          ),
          if (items.isEmpty)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('No items', style: TextStyle(color: AppTheme.textSub)),
            )
          else
            ...items.map((item) => Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 16, vertical: 9),
                  decoration: BoxDecoration(
                    border: Border(top: BorderSide(color: Colors.grey[200]!)),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(item.medName,
                                style: const TextStyle(
                                    fontWeight: FontWeight.w500, fontSize: 13)),
                            if (item.drugName.isNotEmpty)
                              Text(item.drugName,
                                  style: const TextStyle(
                                      fontSize: 11, color: AppTheme.textSub)),
                          ],
                        ),
                      ),
                      SizedBox(
                        width: 70,
                        child: Text('Qty: ${item.quantity}',
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontSize: 12)),
                      ),
                      SizedBox(
                        width: 100,
                        child: Text('Rs. ${fmt.format(item.unitPrice)}',
                            textAlign: TextAlign.right,
                            style: const TextStyle(
                                fontSize: 12, color: AppTheme.textSub)),
                      ),
                      SizedBox(
                        width: 105,
                        child: Text('Rs. ${fmt.format(item.lineTotal)}',
                            textAlign: TextAlign.right,
                            style: const TextStyle(
                                fontWeight: FontWeight.w600, fontSize: 13)),
                      ),
                    ],
                  ),
                )),
        ],
      ),
    );
  }

  Widget _buildEditedBillDetails(NumberFormat fmt, DateFormat dateFmt) {
    final edit = _selectedEdit;
    if (edit == null) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.history_edu_outlined, size: 56, color: Colors.grey),
            SizedBox(height: 8),
            Text('Select an edited bill to view changes',
                style: TextStyle(color: AppTheme.textSub)),
          ],
        ),
      );
    }

    final diff = edit.totalDiff;
    final diffColor = diff == 0
        ? AppTheme.textSub
        : (diff > 0 ? AppTheme.success : AppTheme.danger);
    final diffSign = diff > 0 ? '+' : '';

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          edit.invoiceNo,
                          style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.bold,
                              color: AppTheme.textMain),
                        ),
                        const SizedBox(width: 10),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: AppTheme.warning.withOpacity(0.14),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            'Edit #${edit.editNumber}',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: AppTheme.warning,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Edited on ${dateFmt.format(edit.editedAt)}'
                      '${edit.editedBy.isNotEmpty ? '  •  by ${edit.editedBy}' : ''}',
                      style: const TextStyle(
                          color: AppTheme.textSub, fontSize: 13),
                    ),
                  ],
                ),
              ),
              ElevatedButton.icon(
                icon: const Icon(Icons.open_in_new, size: 16),
                label: const Text('Open Current Bill'),
                onPressed: () => _openBillFromEdit(edit),
              ),
            ],
          ),
          if (edit.editReason.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: AppTheme.warning.withOpacity(0.08),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppTheme.warning.withOpacity(0.35)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.note_alt_outlined,
                      size: 16, color: AppTheme.warning),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Reason: ${edit.editReason}',
                      style: const TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w500),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 16),

          // Before vs After Totals Summary
          Row(
            children: [
              Expanded(
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('BEFORE EDIT',
                            style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: AppTheme.danger)),
                        const SizedBox(height: 8),
                        TotalLine('Subtotal',
                            'Rs. ${fmt.format(edit.oldSubtotal)}'),
                        TotalLine(
                            'Discount',
                            _formatDiscountLabel(
                                edit.oldDiscount, edit.oldDiscountType)),
                        const Divider(),
                        TotalLine('Total', 'Rs. ${fmt.format(edit.oldTotal)}',
                            bold: true),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('AFTER EDIT',
                            style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: AppTheme.success)),
                        const SizedBox(height: 8),
                        TotalLine('Subtotal',
                            'Rs. ${fmt.format(edit.newSubtotal)}'),
                        TotalLine(
                            'Discount',
                            _formatDiscountLabel(
                                edit.newDiscount, edit.newDiscountType)),
                        const Divider(),
                        TotalLine('Total', 'Rs. ${fmt.format(edit.newTotal)}',
                            bold: true, color: AppTheme.primary),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Card(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 18, vertical: 24),
                  child: Column(
                    children: [
                      const Text('DIFFERENCE',
                          style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: AppTheme.textSub)),
                      const SizedBox(height: 8),
                      Text(
                        '$diffSign Rs. ${fmt.format(diff)}',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: diffColor,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          _buildSnapshotItemsCard(
            title: 'Items Before Edit',
            accentColor: AppTheme.danger,
            items: edit.beforeItems,
            fmt: fmt,
          ),
          const SizedBox(height: 12),
          _buildSnapshotItemsCard(
            title: 'Items After Edit',
            accentColor: AppTheme.success,
            items: edit.afterItems,
            fmt: fmt,
          ),
        ],
      ),
    );
  }

  // ── Build ──────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    final fmt = NumberFormat('#,##0.00');
    final dateFmt = DateFormat('dd MMM yyyy   hh:mm a');
    final dateOnly = DateFormat('dd MMM yyyy');

    return Row(children: [
      // ── Left: Bill list / Edited bills list ──
      Expanded(
        flex: 2,
        child: Column(children: [
          Container(
            color: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(children: [
                  const Text('Bill History',
                      style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: AppTheme.textMain)),
                  const SizedBox(width: 14),
                  _buildTabPill(
                    label: 'All Bills',
                    selected: !_showEditedTab,
                    onTap: () => _switchTab(false),
                  ),
                  const SizedBox(width: 8),
                  _buildTabPill(
                    label: 'Edited Bills',
                    selected: _showEditedTab,
                    badgeCount: _editedCount,
                    onTap: () => _switchTab(true),
                  ),
                ]),
                const SizedBox(height: 10),
                TextField(
                  controller: _searchCtrl,
                  decoration: InputDecoration(
                    hintText: _showEditedTab
                        ? 'Search edited bills by invoice, user, reason, or date…'
                        : 'Search by invoice no or date (YYYY-MM-DD)…',
                    prefixIcon: const Icon(Icons.search, size: 18),
                    isDense: true,
                  ),
                  onChanged: _load,
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _showEditedTab
                    ? _buildEditedBillsList(fmt, dateFmt)
                    : _buildAllBillsList(fmt, dateOnly),
          ),
        ]),
      ),

      const VerticalDivider(width: 1),

      // ── Right: Details pane ──
      Expanded(
        flex: 3,
        child: _showEditedTab
            ? _buildEditedBillDetails(fmt, dateFmt)
            : _buildBillDetails(fmt, dateFmt),
      ),
    ]);
  }
}

// ── Toggle segment button component ──────────────────────────────────────────
class _DiscountToggleOption extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _DiscountToggleOption({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? AppTheme.primary : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.bold,
            color: selected ? Colors.white : AppTheme.textSub,
          ),
        ),
      ),
    );
  }
}

// ── Small helper widget for totals summary inside the dialog ──────────────────
class _SummaryLine extends StatelessWidget {
  final String label;
  final String value;
  final bool bold;
  final Color? color;

  const _SummaryLine(this.label, this.value,
      {this.bold = false, this.color});

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontWeight: bold ? FontWeight.bold : FontWeight.normal,
      fontSize: bold ? 14 : 12,
      color: color ?? AppTheme.textMain,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Text('$label:  ',
            style: const TextStyle(fontSize: 12, color: AppTheme.textSub)),
        Text(value, style: style),
      ]),
    );
  }
}