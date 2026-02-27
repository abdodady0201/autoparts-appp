import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../providers/customer_provider.dart';
import '../models/models.dart';
import '../utils/app_theme.dart';

class CustomersScreen extends StatefulWidget {
  const CustomersScreen({super.key});

  @override
  State<CustomersScreen> createState() => _CustomersScreenState();
}

class _CustomersScreenState extends State<CustomersScreen>
    with AutomaticKeepAliveClientMixin {
  final _searchCtrl = TextEditingController();
  bool _showDebtOnly = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<CustomerProvider>().loadCustomers();
    });
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('العملاء والديون'),
        actions: [
          Consumer<CustomerProvider>(
            builder: (_, cp, __) {
              final overdueCount = cp.overdueCustomerCount;
              return overdueCount > 0
                  ? Stack(
                      children: [
                        IconButton(
                          icon: const Icon(Icons.warning_amber, color: Colors.amber),
                          onPressed: () => setState(() => _showDebtOnly = !_showDebtOnly),
                        ),
                        Positioned(
                          right: 6, top: 6,
                          child: Container(
                            width: 18, height: 18,
                            decoration: const BoxDecoration(
                              color: AppTheme.danger, shape: BoxShape.circle),
                            child: Center(
                              child: Text('$overdueCount',
                                  style: const TextStyle(color: Colors.white, fontSize: 10)),
                            ),
                          ),
                        ),
                      ],
                    )
                  : const SizedBox.shrink();
            },
          ),
        ],
      ),
      body: Column(
        children: [
          // Search + filter bar
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _searchCtrl,
                    decoration: InputDecoration(
                      hintText: 'بحث بالاسم أو الجوال...',
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: _searchCtrl.text.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear),
                              onPressed: () {
                                _searchCtrl.clear();
                                context.read<CustomerProvider>().loadCustomers();
                              },
                            )
                          : null,
                    ),
                    onChanged: (v) => context.read<CustomerProvider>().loadCustomers(search: v),
                  ),
                ),
                const SizedBox(width: 8),
                FilterChip(
                  label: const Text('المدينون'),
                  selected: _showDebtOnly,
                  onSelected: (v) {
                    setState(() => _showDebtOnly = v);
                    context.read<CustomerProvider>().loadCustomers(hasDebtOnly: v);
                  },
                  selectedColor: AppTheme.danger.withOpacity(0.15),
                  checkmarkColor: AppTheme.danger,
                  labelStyle: TextStyle(
                    color: _showDebtOnly ? AppTheme.danger : Colors.black87,
                    fontWeight: _showDebtOnly ? FontWeight.bold : FontWeight.normal,
                  ),
                ),
              ],
            ),
          ),

          // Summary chips
          Consumer<CustomerProvider>(
            builder: (_, cp, __) => cp.customers.isNotEmpty
                ? Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                    child: Row(
                      children: [
                        _summaryChip(
                          '${cp.customers.length} عميل',
                          Colors.grey,
                          Icons.people,
                        ),
                        const SizedBox(width: 8),
                        _summaryChip(
                          '${cp.customersWithDebt} مدين',
                          AppTheme.warning,
                          Icons.credit_card,
                        ),
                        if (cp.overdueCustomerCount > 0) ...[
                          const SizedBox(width: 8),
                          _summaryChip(
                            '${cp.overdueCustomerCount} متأخر',
                            AppTheme.danger,
                            Icons.warning_amber,
                          ),
                        ],
                      ],
                    ),
                  )
                : const SizedBox.shrink(),
          ),

          // Customer list
          Expanded(
            child: Consumer<CustomerProvider>(
              builder: (context, cp, _) {
                if (cp.isLoading && cp.customers.isEmpty) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (cp.customers.isEmpty) {
                  return Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.people_outline, size: 64, color: Colors.grey.shade300),
                        const SizedBox(height: 16),
                        Text(
                          _showDebtOnly ? 'لا يوجد عملاء مدينون' : 'لا يوجد عملاء',
                          style: TextStyle(color: Colors.grey.shade500, fontSize: 15),
                        ),
                      ],
                    ),
                  );
                }
                return RefreshIndicator(
                  onRefresh: () => cp.loadCustomers(hasDebtOnly: _showDebtOnly),
                  child: ListView.builder(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    itemCount: cp.customers.length,
                    itemBuilder: (_, i) => CustomerCard(customer: cp.customers[i]),
                  ),
                );
              },
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _showAddDialog(context),
        icon: const Icon(Icons.person_add),
        label: const Text('عميل جديد'),
        backgroundColor: AppTheme.primary,
        foregroundColor: Colors.white,
      ),
    );
  }

  Widget _summaryChip(String label, Color color, IconData icon) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      color: color.withOpacity(0.1),
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: color.withOpacity(0.3)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 5),
        Text(label, style: TextStyle(fontSize: 12, color: color, fontWeight: FontWeight.bold)),
      ],
    ),
  );

  void _showAddDialog(BuildContext context) {
    final nameCtrl  = TextEditingController();
    final phoneCtrl = TextEditingController();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: Container(
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('عميل جديد', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              const SizedBox(height: 16),
              TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'الاسم *'), autofocus: true),
              const SizedBox(height: 12),
              TextField(
                controller: phoneCtrl,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(labelText: 'رقم الجوال'),
              ),
              const SizedBox(height: 20),
              ElevatedButton(
                onPressed: () async {
                  if (nameCtrl.text.isEmpty) return;
                  final c = await context.read<CustomerProvider>().createCustomer({
                    'name':  nameCtrl.text.trim(),
                    'phone': phoneCtrl.text.trim().isEmpty ? null : phoneCtrl.text.trim(),
                  });
                  if (!context.mounted) return;
                  Navigator.pop(context);
                  if (c == null) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('خطأ في إضافة العميل'), backgroundColor: AppTheme.danger),
                    );
                  }
                },
                child: const Text('حفظ'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─── CustomerCard ─────────────────────────────────────────────────────────────
class CustomerCard extends StatelessWidget {
  final Customer customer;
  const CustomerCard({super.key, required this.customer});

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => CustomerDetailScreen(customerId: customer.id)),
        ),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              // Avatar with overdue indicator
              Stack(
                clipBehavior: Clip.none,
                children: [
                  CircleAvatar(
                    radius: 24,
                    backgroundColor: customer.statusColor.withOpacity(0.15),
                    child: Text(
                      customer.name.isNotEmpty ? customer.name[0] : '؟',
                      style: TextStyle(
                        color: customer.statusColor,
                        fontWeight: FontWeight.bold,
                        fontSize: 18,
                      ),
                    ),
                  ),
                  if (customer.overdueStatus == OverdueStatus.overdue)
                    Positioned(
                      right: -2, bottom: -2,
                      child: Container(
                        width: 16, height: 16,
                        decoration: const BoxDecoration(
                          color: AppTheme.danger, shape: BoxShape.circle),
                        child: const Icon(Icons.priority_high, size: 12, color: Colors.white),
                      ),
                    ),
                ],
              ),
              const SizedBox(width: 12),

              // Name + phone
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(customer.name,
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                    if (customer.phone != null)
                      Text(customer.phone!,
                          style: const TextStyle(fontSize: 12, color: Colors.grey)),
                  ],
                ),
              ),

              // Debt badge
              if (customer.hasDebt)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: customer.statusColor.withOpacity(0.1),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: customer.statusColor.withOpacity(0.4)),
                      ),
                      child: Text(
                        '${customer.totalDebt.toStringAsFixed(0)} ر.س',
                        style: TextStyle(
                          color: customer.statusColor,
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                        ),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(customer.statusLabel,
                        style: TextStyle(fontSize: 10, color: customer.statusColor)),
                  ],
                )
              else
                const Text('مسدد', style: TextStyle(color: AppTheme.success, fontSize: 12)),

              const SizedBox(width: 4),
              const Icon(Icons.chevron_left, color: Colors.grey, size: 20),
            ],
          ),
        ),
      ),
    );
  }
}

// ─── CustomerDetailScreen ─────────────────────────────────────────────────────
class CustomerDetailScreen extends StatefulWidget {
  final int customerId;
  const CustomerDetailScreen({super.key, required this.customerId});

  @override
  State<CustomerDetailScreen> createState() => _CustomerDetailScreenState();
}

class _CustomerDetailScreenState extends State<CustomerDetailScreen> {
  Map<String, dynamic>? _summary;
  bool _loading = true;

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    setState(() => _loading = true);
    _summary = await context.read<CustomerProvider>().getDebtSummary(widget.customerId);
    setState(() => _loading = false);
  }

  Customer? get _customer {
    try {
      return context.read<CustomerProvider>().customers.firstWhere((c) => c.id == widget.customerId);
    } catch (_) { return null; }
  }

  @override
  Widget build(BuildContext context) {
    final customer = _customer;

    return Scaffold(
      appBar: AppBar(
        title: Text(customer?.name ?? 'تفاصيل العميل'),
        actions: [
          if (customer != null && customer.hasDebt)
            TextButton.icon(
              onPressed: () => _showPaymentSheet(context, customer),
              icon: const Icon(Icons.payment, color: Colors.white, size: 20),
              label: const Text('دفعة', style: TextStyle(color: Colors.white)),
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  // Debt summary card
                  if (_summary != null) _DebtSummaryCard(summary: _summary!),
                  const SizedBox(height: 14),

                  // Unpaid sales
                  if (_summary != null && (_summary!['unpaid_sales'] as List).isNotEmpty) ...[
                    const _SectionHeader('الفواتير غير المسددة'),
                    ...(_summary!['unpaid_sales'] as List).map((s) => _UnpaidSaleCard(sale: s)),
                    const SizedBox(height: 14),
                  ],

                  // Payment history
                  if (_summary != null && (_summary!['payment_history'] as List).isNotEmpty) ...[
                    const _SectionHeader('سجل الدفعات'),
                    ...(_summary!['payment_history'] as List).map((p) => _PaymentHistoryRow(payment: p)),
                  ],
                ],
              ),
            ),
    );
  }

  void _showPaymentSheet(BuildContext context, Customer customer) {
    final amountCtrl = TextEditingController();
    final notesCtrl  = TextEditingController();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: Container(
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('تسجيل دفعة — ${customer.name}',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              const SizedBox(height: 4),
              Text('الدين المتبقي: ${customer.totalDebt.toStringAsFixed(2)} ر.س',
                  style: const TextStyle(color: AppTheme.danger, fontWeight: FontWeight.bold)),
              const SizedBox(height: 16),
              TextField(
                controller: amountCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                autofocus: true,
                decoration: const InputDecoration(labelText: 'المبلغ *', suffixText: 'ر.س'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: notesCtrl,
                decoration: const InputDecoration(labelText: 'ملاحظة'),
              ),
              const SizedBox(height: 20),
              ElevatedButton(
                onPressed: () async {
                  final amount = double.tryParse(amountCtrl.text);
                  if (amount == null || amount <= 0) return;

                  final now = DateTime.now();
                  final dateStr = '${now.year}-${now.month.toString().padLeft(2,'0')}-${now.day.toString().padLeft(2,'0')}';

                  final result = await context.read<CustomerProvider>().recordPayment(
                    customerId: customer.id,
                    amount:     amount,
                    date:       dateStr,
                    notes:      notesCtrl.text,
                  );

                  if (!context.mounted) return;
                  Navigator.pop(context);

                  if (result.success) {
                    HapticFeedback.mediumImpact();
                    _load();
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('✓ تم تسجيل دفعة ${amount.toStringAsFixed(2)} ر.س'),
                        backgroundColor: AppTheme.success,
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                  } else {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(result.error ?? 'خطأ في تسجيل الدفعة'),
                        backgroundColor: AppTheme.danger,
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                  }
                },
                child: const Text('حفظ الدفعة'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;
  const _SectionHeader(this.title);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: AppTheme.primary)),
  );
}

class _DebtSummaryCard extends StatelessWidget {
  final Map<String, dynamic> summary;
  const _DebtSummaryCard({required this.summary});

  @override
  Widget build(BuildContext context) {
    final debt = (summary['computed_debt'] as num?)?.toDouble() ?? 0.0;
    final status = summary['overdue_status'] as String? ?? 'clear';
    final paid = (summary['total_paid'] as num?)?.toDouble() ?? 0.0;

    Color statusColor = AppTheme.success;
    String statusText = 'مسدد';
    if (status == 'overdue') { statusColor = AppTheme.danger; statusText = 'متأخر السداد'; }
    else if (status == 'high') { statusColor = AppTheme.danger; statusText = 'دين كبير'; }
    else if (status == 'moderate') { statusColor = AppTheme.warning; statusText = 'دين معتدل'; }

    return Card(
      color: statusColor.withOpacity(0.05),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('الدين المتبقي:', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                Text(
                  '${debt.toStringAsFixed(2)} ر.س',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: statusColor),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('إجمالي ما تم دفعه:'),
                Text('${paid.toStringAsFixed(2)} ر.س',
                    style: const TextStyle(color: AppTheme.success, fontWeight: FontWeight.bold)),
              ],
            ),
            const Divider(height: 16),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: statusColor.withOpacity(0.1),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(statusText, style: TextStyle(color: statusColor, fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      ),
    );
  }
}

class _UnpaidSaleCard extends StatelessWidget {
  final dynamic sale;
  const _UnpaidSaleCard({required this.sale});

  @override
  Widget build(BuildContext context) {
    final isOverdue = sale['is_overdue'] == true || sale['is_overdue'] == 1;
    final daysOverdue = (sale['days_overdue'] as num?)?.toInt() ?? 0;
    final remaining = (sale['remaining'] as num).toDouble();

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: Icon(
          isOverdue ? Icons.warning_amber : Icons.receipt_long,
          color: isOverdue ? AppTheme.danger : AppTheme.primary,
        ),
        title: Row(
          children: [
            Text('فاتورة #${sale['id']}', style: const TextStyle(fontWeight: FontWeight.bold)),
            if (isOverdue) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: AppTheme.danger, borderRadius: BorderRadius.circular(10)),
                child: Text('متأخر $daysOverdue يوم',
                    style: const TextStyle(color: Colors.white, fontSize: 10)),
              ),
            ],
          ],
        ),
        subtitle: Text(sale['sale_date'] as String? ?? ''),
        trailing: Text(
          '${remaining.toStringAsFixed(0)} ر.س',
          style: TextStyle(
            fontWeight: FontWeight.bold, fontSize: 15,
            color: isOverdue ? AppTheme.danger : AppTheme.warning,
          ),
        ),
      ),
    );
  }
}

class _PaymentHistoryRow extends StatelessWidget {
  final dynamic payment;
  const _PaymentHistoryRow({required this.payment});

  @override
  Widget build(BuildContext context) {
    final amount = (payment['amount'] as num).toDouble();
    return ListTile(
      dense: true,
      leading: Container(
        width: 36, height: 36,
        decoration: BoxDecoration(
          color: AppTheme.success.withOpacity(0.1), shape: BoxShape.circle),
        child: const Icon(Icons.check, color: AppTheme.success, size: 18),
      ),
      title: Text('${amount.toStringAsFixed(2)} ر.س',
          style: const TextStyle(fontWeight: FontWeight.bold)),
      trailing: Text(payment['payment_date'] as String? ?? '',
          style: const TextStyle(color: Colors.grey, fontSize: 12)),
      subtitle: payment['notes'] != null && (payment['notes'] as String).isNotEmpty
          ? Text(payment['notes'] as String, style: const TextStyle(fontSize: 11))
          : null,
    );
  }
}
