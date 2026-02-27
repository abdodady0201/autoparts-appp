<?php

namespace App\Http\Controllers;

use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Log;
use App\Models\Sale;
use App\Models\SaleItem;
use App\Models\Part;
use App\Models\Customer;
use App\Models\AuditLog;
use App\Http\Requests\StoreSaleRequest;

/**
 * SaleController v2
 *
 * Key improvements over v1:
 *  ✓ FormRequest validation (StoreSaleRequest) instead of inline rules
 *  ✓ lockForUpdate() on ALL parts before any deduction (prevents TOCTOU race)
 *  ✓ DB CHECK constraint backup at DB level (schema v2)
 *  ✓ DomainException thrown for business rule violations (caught by Handler)
 *  ✓ Audit log written inside the same transaction
 *  ✓ Customer total_debt kept in sync via DB trigger (not only PHP)
 *  ✓ Duplicate item detection in a single sale
 *  ✓ Sale cancellation recalculates debt from DB truth, not arithmetic
 */
class SaleController extends Controller
{
    // ----------------------------------------------------------------
    // GET /api/sales
    // ----------------------------------------------------------------
    public function index(Request $request)
    {
        $tenantId = $request->user()->tenant_id;

        $sales = Sale::with(['customer:id,name,phone', 'items.part:id,name,sku'])
            ->where('tenant_id', $tenantId)
            ->where('status', 'completed')
            ->orderBy('created_at', 'desc')
            ->paginate(30);

        return response()->json($sales);
    }

    // ----------------------------------------------------------------
    // POST /api/sales  — ATOMIC: stock deduction + debt update
    // ----------------------------------------------------------------
    public function store(StoreSaleRequest $request)
    {
        $data     = $request->validated();
        $tenantId = $request->user()->tenant_id;
        $userId   = $request->user()->id;

        // Detect duplicate part IDs in a single sale
        $partIds = array_column($data['items'], 'part_id');
        if (count($partIds) !== count(array_unique($partIds))) {
            return response()->json(['message' => 'لا يمكن تكرار نفس القطعة في الفاتورة. يرجى زيادة الكمية بدلاً من ذلك.'], 422);
        }

        // If credit/partial sale, customer is required
        if ($data['payment_type'] !== 'cash' && empty($data['customer_id'])) {
            return response()->json(['message' => 'يجب تحديد عميل للبيع الآجل أو الجزئي'], 422);
        }

        return DB::transaction(function () use ($data, $tenantId, $userId) {

            // ── Step 1: Lock all parts (ORDER BY id to prevent deadlocks) ──
            $partIds = collect($data['items'])->pluck('part_id')->sort()->values()->toArray();
            $parts   = Part::where('tenant_id', $tenantId)
                ->whereIn('id', $partIds)
                ->where('is_active', 1)
                ->lockForUpdate()  // Row-level lock until transaction commits
                ->get()
                ->keyBy('id');

            // ── Step 2: Validate stock for every item ──
            $totalAmount    = 0;
            $stockErrors    = [];

            foreach ($data['items'] as $item) {
                $part = $parts->get($item['part_id']);

                if (! $part) {
                    throw new \DomainException("قطعة غير موجودة أو غير نشطة: #{$item['part_id']}");
                }

                if ($part->quantity < $item['quantity']) {
                    $stockErrors[] = "القطعة \"{$part->name}\": المتوفر {$part->quantity}، المطلوب {$item['quantity']}";
                }

                $totalAmount += $item['quantity'] * $item['price'];
            }

            if (! empty($stockErrors)) {
                // Throw DomainException — caught by Handler → 422
                throw new \DomainException(
                    'الكمية غير كافية:' . "\n" . implode("\n", $stockErrors)
                );
            }

            // ── Step 3: Cap paid_amount at total (can't overpay on creation) ──
            $paidAmount = min((float) $data['paid_amount'], $totalAmount);
            $remaining  = round($totalAmount - $paidAmount, 2);

            // ── Step 4: Create Sale record ──
            $sale = Sale::create([
                'tenant_id'    => $tenantId,
                'customer_id'  => $data['customer_id'] ?? null,
                'user_id'      => $userId,
                'total_amount' => $totalAmount,
                'paid_amount'  => $paidAmount,
                'remaining'    => $remaining,
                'payment_type' => $data['payment_type'],
                'sale_date'    => $data['sale_date'],
                'due_date'     => $data['due_date'] ?? null,
                'notes'        => $data['notes'] ?? null,
                'status'       => 'completed',
            ]);

            // ── Step 5: Create items + deduct stock ──
            foreach ($data['items'] as $item) {
                SaleItem::create([
                    'tenant_id' => $tenantId,
                    'sale_id'   => $sale->id,
                    'part_id'   => $item['part_id'],
                    'quantity'  => $item['quantity'],
                    'price'     => $item['price'],
                ]);

                // Decrement with a floor guard — belt + suspenders
                Part::where('id', $item['part_id'])
                    ->where('quantity', '>=', $item['quantity']) // safety guard
                    ->decrement('quantity', $item['quantity']);
            }

            // ── Step 6: Update customer debt (trigger also handles this) ──
            if (! empty($data['customer_id']) && $remaining > 0) {
                Customer::where('id', $data['customer_id'])
                    ->increment('total_debt', $remaining);
            }

            // ── Step 7: Write audit log (same transaction — atomic) ──
            AuditLog::create([
                'tenant_id'   => $tenantId,
                'user_id'     => $userId,
                'action'      => 'sale.created',
                'entity_type' => 'Sale',
                'entity_id'   => $sale->id,
                'new_values'  => json_encode([
                    'total'     => $totalAmount,
                    'paid'      => $paidAmount,
                    'remaining' => $remaining,
                    'items'     => count($data['items']),
                ]),
            ]);

            return response()->json(
                $sale->load(['customer:id,name,phone', 'items.part:id,name,sku']),
                201
            );
        }); // Transaction commits here — or rolls back entirely on any exception
    }

    // ----------------------------------------------------------------
    // GET /api/sales/{id}
    // ----------------------------------------------------------------
    public function show(Request $request, $id)
    {
        $sale = Sale::with(['customer', 'items.part', 'user:id,name'])
            ->where('tenant_id', $request->user()->tenant_id)
            ->findOrFail($id);

        return response()->json($sale);
    }

    // ----------------------------------------------------------------
    // GET /api/sales/daily/{date}
    // ----------------------------------------------------------------
    public function daily(Request $request, $date)
    {
        $tenantId = $request->user()->tenant_id;

        $sales = Sale::with(['customer:id,name', 'items'])
            ->where('tenant_id', $tenantId)
            ->where('sale_date', $date)
            ->where('status', 'completed')
            ->get();

        return response()->json([
            'date'            => $date,
            'total_sales'     => $sales->count(),
            'total_revenue'   => $sales->sum('total_amount'),
            'cash_collected'  => $sales->sum('paid_amount'),
            'new_debts'       => $sales->sum('remaining'),
            'cash_sales_count'   => $sales->where('payment_type', 'cash')->count(),
            'credit_sales_count' => $sales->whereIn('payment_type', ['credit', 'partial'])->count(),
            'sales'           => $sales,
        ]);
    }

    // ----------------------------------------------------------------
    // PUT /api/sales/{id}  — Cancel sale, restore stock
    // ----------------------------------------------------------------
    public function update(Request $request, $id)
    {
        $sale = Sale::where('tenant_id', $request->user()->tenant_id)
            ->with('items')
            ->findOrFail($id);

        if ($sale->status === 'cancelled') {
            return response()->json(['message' => 'الفاتورة ملغاة مسبقاً'], 422);
        }

        DB::transaction(function () use ($sale, $request) {
            // Restore stock
            foreach ($sale->items as $item) {
                Part::where('id', $item->part_id)
                    ->increment('quantity', $item->quantity);
            }

            // Mark sale as cancelled
            $sale->update(['status' => 'cancelled', 'remaining' => 0]);

            // Trigger on sales will recompute customer.total_debt automatically.
            // But we also do it explicitly for instant consistency:
            if ($sale->customer_id) {
                $computedDebt = Sale::where('customer_id', $sale->customer_id)
                    ->where('status', 'completed')
                    ->where('remaining', '>', 0)
                    ->sum('remaining');

                Customer::where('id', $sale->customer_id)
                    ->update(['total_debt' => max(0, $computedDebt)]);
            }

            AuditLog::create([
                'tenant_id'   => $request->user()->tenant_id,
                'user_id'     => $request->user()->id,
                'action'      => 'sale.cancelled',
                'entity_type' => 'Sale',
                'entity_id'   => $sale->id,
                'old_values'  => json_encode(['remaining' => $sale->remaining]),
            ]);
        });

        return response()->json(['message' => 'تم إلغاء الفاتورة واسترداد الكميات']);
    }

    public function destroy($id)
    {
        return response()->json(['message' => 'استخدم الإلغاء بدلاً من الحذف'], 405);
    }
}
