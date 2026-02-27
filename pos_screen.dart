import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../providers/customer_provider.dart';
import '../providers/inventory_provider.dart';
import '../models/models.dart';
import '../utils/app_theme.dart';
import '../widgets/part_search_dialog.dart';
import '../widgets/customer_picker_dialog.dart';
import 'invoice_screen.dart';

/// PosScreen - Point of Sale / Sales entry terminal
/// Designed for fast operation with large touch targets
class PosScreen extends StatelessWidget {
  const PosScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('نقطة البيع'),
        actions: [
          // Clear cart
          Consumer<SalesProvider>(
            builder: (_, sales, __) => sales.cartItems.isNotEmpty
                ? IconButton(
                    icon: const Icon(Icons.delete_sweep),
                    onPressed: () => _confirmClear(context, sales),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
      body: Column(
        children: [
          // Customer selector + payment type
          _CustomerBar(),

          // Cart items list
          Expanded(child: _CartList()),

          // Order summary + checkout button
          _CheckoutPanel(),
        ],
      ),
    );
  }

  void _confirmClear(BuildContext context, SalesProvider sales) {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('مسح الفاتورة'),
        content: const Text('هل تريد مسح جميع العناصر؟'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
          TextButton(
            onPressed: () {
              sales.clearCart();
              Navigator.pop(context);
            },
            child: const Text('مسح', style: TextStyle(color: AppTheme.danger)),
          ),
        ],
      ),
    );
  }
}

// ============================================================
// Customer Bar - Select customer + payment type
// ============================================================
class _CustomerBar extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.all(12),
      child: Consumer<SalesProvider>(
        builder: (context, sales, _) => Row(
          children: [
            // Customer picker
            Expanded(
              child: GestureDetector(
                onTap: () async {
                  final customer = await showDialog<Customer>(
                    context: context,
                    builder: (_) => const CustomerPickerDialog(),
                  );
                  if (customer != null) sales.setCustomer(customer);
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    border: Border.all(color: const Color(0xFFDDE3EA)),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.person_outline, size: 20, color: AppTheme.primary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          sales.selectedCustomer?.name ?? 'اختر عميل (نقدي)',
                          style: TextStyle(
                            color: sales.selectedCustomer != null ? Colors.black87 : Colors.grey,
                            fontSize: 14,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const Icon(Icons.arrow_drop_down, color: Colors.grey),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),

            // Payment type toggle
            Container(
              decoration: BoxDecoration(
                border: Border.all(color: const Color(0xFFDDE3EA)),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  _PayTypeBtn(type: 'cash', label: 'نقد', icon: Icons.money, current: sales.paymentType),
                  _PayTypeBtn(type: 'credit', label: 'آجل', icon: Icons.credit_card, current: sales.paymentType),
                  _PayTypeBtn(type: 'partial', label: 'جزئي', icon: Icons.percent, current: sales.paymentType),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PayTypeBtn extends StatelessWidget {
  final String type, label;
  final IconData icon;
  final String current;

  const _PayTypeBtn({required this.type, required this.label, required this.icon, required this.current});

  @override
  Widget build(BuildContext context) {
    final selected = type == current;
    return GestureDetector(
      onTap: () => context.read<SalesProvider>().setPaymentType(type),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? AppTheme.primary : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            color: selected ? Colors.white : Colors.grey[700],
            fontWeight: selected ? FontWeight.bold : FontWeight.normal,
          ),
        ),
      ),
    );
  }
}

// ============================================================
// Cart List
// ============================================================
class _CartList extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Consumer<SalesProvider>(
      builder: (context, sales, _) {
        if (sales.cartItems.isEmpty) {
          return Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.shopping_cart_outlined, size: 64, color: Colors.grey[300]),
                const SizedBox(height: 16),
                Text('لم تتم إضافة أي قطع',
                    style: TextStyle(color: Colors.grey[500], fontSize: 15)),
                const SizedBox(height: 20),
                ElevatedButton.icon(
                  onPressed: () => _showPartSearch(context),
                  icon: const Icon(Icons.add),
                  label: const Text('إضافة قطعة'),
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size(160, 46),
                  ),
                ),
              ],
            ),
          );
        }

        return ListView.builder(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          itemCount: sales.cartItems.length,
          itemBuilder: (context, i) => _CartItem(item: sales.cartItems[i], index: i),
        );
      },
    );
  }

  void _showPartSearch(BuildContext context) async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (_) => const PartSearchDialog(),
    );
  }
}

class _CartItem extends StatelessWidget {
  final SaleItem item;
  final int index;

  const _CartItem({required this.item, required this.index});

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            // Name and price
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(item.partName,
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                  Text(
                    '${item.price.toStringAsFixed(0)} ر.س × ${item.quantity}',
                    style: TextStyle(color: Colors.grey[600], fontSize: 13),
                  ),
                ],
              ),
            ),

            // Subtotal
            Text(
              '${item.subtotal.toStringAsFixed(0)} ر.س',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: AppTheme.primary),
            ),
            const SizedBox(width: 12),

            // Qty controls
            Row(
              children: [
                _QtyBtn(
                  icon: Icons.remove,
                  onTap: () => context.read<SalesProvider>()
                      .updateCartItemQty(item.partId, item.quantity - 1),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Text('${item.quantity}',
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                ),
                _QtyBtn(
                  icon: Icons.add,
                  onTap: () => context.read<SalesProvider>()
                      .updateCartItemQty(item.partId, item.quantity + 1),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _QtyBtn extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;

  const _QtyBtn({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        width: 30,
        height: 30,
        decoration: BoxDecoration(
          color: AppTheme.surface,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: Colors.grey.shade300),
        ),
        child: Icon(icon, size: 18, color: AppTheme.primary),
      ),
    );
  }
}

// ============================================================
// Checkout Panel - Summary and pay button
// ============================================================
class _CheckoutPanel extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        boxShadow: [BoxShadow(color: Colors.black12, blurRadius: 8, offset: const Offset(0, -2))],
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
      ),
      padding: const EdgeInsets.all(16),
      child: Consumer<SalesProvider>(
        builder: (context, sales, _) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Total
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('المجموع:', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                Text(
                  '${sales.cartTotal.toStringAsFixed(0)} ر.س',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppTheme.primary),
                ),
              ],
            ),

            // Paid / Remaining for partial
            if (sales.paymentType == 'partial') ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  const Text('المبلغ المدفوع:', style: TextStyle(fontSize: 14)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextFormField(
                      initialValue: sales.paidAmount.toStringAsFixed(0),
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      onChanged: (v) => sales.setPaidAmount(double.tryParse(v) ?? 0),
                      decoration: const InputDecoration(
                        contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        suffixText: 'ر.س',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('المتبقي (دين):', style: TextStyle(fontSize: 14, color: AppTheme.danger)),
                  Text(
                    '${sales.cartRemaining.toStringAsFixed(0)} ر.س',
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: AppTheme.danger),
                  ),
                ],
              ),
            ],

            const SizedBox(height: 12),

            Row(
              children: [
                // Add item button
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: sales.cartItems.isEmpty
                        ? null
                        : () => showModalBottomSheet(
                            context: context,
                            isScrollControlled: true,
                            builder: (_) => const PartSearchDialog(),
                          ),
                    icon: const Icon(Icons.add),
                    label: const Text('إضافة'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 52),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                // Complete sale button
                Expanded(
                  flex: 2,
                  child: ElevatedButton.icon(
                    onPressed: sales.cartItems.isEmpty || sales.isLoading ? null : () => _completeSale(context, sales),
                    icon: sales.isLoading
                        ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                        : const Icon(Icons.check_circle),
                    label: const Text('إتمام البيع'),
                    style: ElevatedButton.styleFrom(
                      minimumSize: const Size(0, 52),
                      backgroundColor: AppTheme.success,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _completeSale(BuildContext context, SalesProvider sales) async {
    // Validate credit sale requires customer
    if (sales.paymentType != 'cash' && sales.selectedCustomer == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('الرجاء اختيار عميل للبيع الآجل'),
          backgroundColor: AppTheme.warning,
        ),
      );
      return;
    }

    final sale = await sales.submitSale();

    if (!context.mounted) return;

    if (sale != null) {
      // Navigate to invoice
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => InvoiceScreen(sale: sale)),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('حدث خطأ في إتمام البيع'), backgroundColor: AppTheme.danger),
      );
    }
  }
}
