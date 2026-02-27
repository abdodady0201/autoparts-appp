<?php

namespace App\Http\Controllers;

use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;
use App\Models\Payment;
use App\Models\Customer;
use App\Models\Sale;
use App\Models\AuditLog;
use App\Http\Requests\StorePaymentRequest;

/**
 * PaymentController v2
 *
 * Improvements:
 *  ✓ Validates amount doesn't exceed computed (real) customer debt
 *  ✓ Recomputes total_debt from DB after payment (not incremental arithmetic)
 *  ✓ Optionally applies payment to specific sale
 *  ✓ Audit log for every payment
 *  ✓ Payment history with running balance
 */
class PaymentController extends Controller
{
    /**
     * POST /api/payments — Record a customer payment
     */
    public function store(StorePaymentRequest $request)
    {
        $data     = $request->validated();
        $tenantId = $request->user()->tenant_id;

        // Fetch customer with tenant isolation
        $customer = Customer::where('tenant_id', $tenantId)
            ->findOrFail($data['customer_id']);

        // ── Compute actual debt from DB (don't trust cached total_debt alone) ──
        $computedDebt = Sale::where('customer_id', $customer->id)
            ->where('status', 'completed')
            ->where('remaining', '>', 0)
            ->sum('remaining');

        if ((float) $data['amount'] > (float) $computedDebt + 0.01) {
            return response()->json([
                'message' => sprintf(
                    'المبلغ المدفوع (%.2f) يتجاوز الدين الفعلي (%.2f)',
                    $data['amount'],
                    $computedDebt
                ),
            ], 422);
        }

        return DB::transaction(function () use ($data, $tenantId, $customer, $computedDebt, $request) {

            // Create payment record
            $payment = Payment::create([
                'tenant_id'    => $tenantId,
                'customer_id'  => $customer->id,
                'sale_id'      => $data['sale_id'] ?? null,
                'amount'       => $data['amount'],
                'payment_date' => $data['payment_date'],
                'notes'        => $data['notes'] ?? null,
            ]);

            $remaining = (float) $data['amount'];

            // ── Apply payment to specific sale if provided ──
            if (! empty($data['sale_id'])) {
                $sale = Sale::where('id', $data['sale_id'])
                    ->where('customer_id', $customer->id)
                    ->lockForUpdate()
                    ->first();

                if ($sale && $sale->remaining > 0) {
                    $apply          = min($remaining, $sale->remaining);
                    $newRemaining   = round($sale->remaining - $apply, 2);
                    $sale->update([
                        'remaining'   => $newRemaining,
                        'paid_amount' => round($sale->paid_amount + $apply, 2),
                    ]);
                    $remaining -= $apply;
                }
            } else {
                // ── Apply to oldest sales first (FIFO) ──
                $openSales = Sale::where('customer_id', $customer->id)
                    ->where('status', 'completed')
                    ->where('remaining', '>', 0)
                    ->orderBy('sale_date')
                    ->lockForUpdate()
                    ->get();

                foreach ($openSales as $sale) {
                    if ($remaining <= 0) break;
                    $apply        = min($remaining, $sale->remaining);
                    $sale->update([
                        'remaining'   => round($sale->remaining - $apply, 2),
                        'paid_amount' => round($sale->paid_amount + $apply, 2),
                    ]);
                    $remaining -= $apply;
                }
            }

            // ── Recompute total_debt from DB (source of truth) ──
            $newDebt = Sale::where('customer_id', $customer->id)
                ->where('status', 'completed')
                ->where('remaining', '>', 0)
                ->sum('remaining');

            $customer->update(['total_debt' => max(0, round($newDebt, 2))]);

            AuditLog::create([
                'tenant_id'   => $tenantId,
                'user_id'     => $request->user()->id,
                'action'      => 'payment.recorded',
                'entity_type' => 'Payment',
                'entity_id'   => $payment->id,
                'new_values'  => json_encode([
                    'customer_id'  => $customer->id,
                    'amount'       => $data['amount'],
                    'debt_before'  => $computedDebt,
                    'debt_after'   => $newDebt,
                ]),
            ]);

            return response()->json([
                'payment'        => $payment,
                'debt_before'    => round($computedDebt, 2),
                'debt_after'     => max(0, round($newDebt, 2)),
                'amount_applied' => $data['amount'],
            ], 201);
        });
    }

    /**
     * GET /api/payments/customer/{customerId}
     * Returns payment history with running balance
     */
    public function byCustomer(Request $request, $customerId)
    {
        $tenantId = $request->user()->tenant_id;

        // Validate customer belongs to tenant
        $customer = Customer::where('tenant_id', $tenantId)->findOrFail($customerId);

        $payments = Payment::where('tenant_id', $tenantId)
            ->where('customer_id', $customerId)
            ->orderBy('payment_date', 'desc')
            ->orderBy('id', 'desc')
            ->get();

        // Add running balance (from newest to oldest)
        $runningBalance = $customer->total_debt;
        $history = $payments->map(function ($p) use (&$runningBalance) {
            $balanceBefore = round($runningBalance + $p->amount, 2);
            $result = array_merge($p->toArray(), [
                'balance_before' => $balanceBefore,
                'balance_after'  => round($runningBalance, 2),
            ]);
            $runningBalance = $balanceBefore; // walk backwards
            return $result;
        });

        return response()->json([
            'customer'        => $customer,
            'current_debt'    => $customer->total_debt,
            'payment_history' => $history,
        ]);
    }
}
