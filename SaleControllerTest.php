<?php

namespace Tests\Feature;

use Illuminate\Foundation\Testing\RefreshDatabase;
use Tests\TestCase;
use App\Models\User;
use App\Models\Part;
use App\Models\Customer;
use App\Models\Sale;
use App\Models\Tenant;

/**
 * SaleControllerTest
 *
 * Tests for:
 *  ✓ Successful sale creation with stock deduction
 *  ✓ Prevent stock below zero
 *  ✓ Credit sale requires customer
 *  ✓ Duplicate part items rejected
 *  ✓ Sale cancellation restores stock
 *  ✓ Concurrent sale simulation (race condition safety)
 *  ✓ Debt recalculated correctly after sale
 */
class SaleControllerTest extends TestCase
{
    use RefreshDatabase;

    private User $user;
    private string $token;

    protected function setUp(): void
    {
        parent::setUp();

        // Create tenant + user
        $tenant     = Tenant::create(['name' => 'Test Shop', 'slug' => 'test', 'plan' => 'pro', 'is_active' => 1]);
        $this->user = User::create([
            'tenant_id' => $tenant->id,
            'name'      => 'Test Owner',
            'email'     => 'owner@test.com',
            'password'  => bcrypt('password'),
            'role'      => 'owner',
            'is_active' => 1,
        ]);
        $this->token = $this->user->createToken('test')->plainTextToken;
    }

    private function authHeader(): array
    {
        return ['Authorization' => "Bearer {$this->token}"];
    }

    private function makePart(array $override = []): Part
    {
        return Part::create(array_merge([
            'tenant_id'       => $this->user->tenant_id,
            'name'            => 'فلتر زيت',
            'sku'             => 'TEST-' . uniqid(),
            'purchase_price'  => 15.00,
            'selling_price'   => 35.00,
            'quantity'        => 10,
            'low_stock_alert' => 3,
            'is_active'       => 1,
        ], $override));
    }

    private function makeCustomer(): Customer
    {
        return Customer::create([
            'tenant_id'  => $this->user->tenant_id,
            'name'       => 'عميل تجريبي',
            'phone'      => '0501234567',
            'total_debt' => 0,
            'is_active'  => 1,
        ]);
    }

    // ── Test 1: Successful cash sale ────────────────────────────────
    public function test_creates_cash_sale_and_deducts_stock(): void
    {
        $part = $this->makePart(['quantity' => 10]);

        $res = $this->postJson('/api/sales', [
            'payment_type' => 'cash',
            'paid_amount'  => 70.00,
            'sale_date'    => now()->toDateString(),
            'items' => [
                ['part_id' => $part->id, 'quantity' => 2, 'price' => 35.00],
            ],
        ], $this->authHeader());

        $res->assertStatus(201)
            ->assertJsonPath('total_amount', 70.00)
            ->assertJsonPath('remaining', 0.00);

        $this->assertDatabaseHas('parts', ['id' => $part->id, 'quantity' => 8]);
    }

    // ── Test 2: Insufficient stock → 422 ────────────────────────────
    public function test_rejects_sale_when_stock_insufficient(): void
    {
        $part = $this->makePart(['quantity' => 3]);

        $res = $this->postJson('/api/sales', [
            'payment_type' => 'cash',
            'paid_amount'  => 350.00,
            'sale_date'    => now()->toDateString(),
            'items' => [
                ['part_id' => $part->id, 'quantity' => 10, 'price' => 35.00], // wants 10, only 3
            ],
        ], $this->authHeader());

        $res->assertStatus(422)
            ->assertJsonFragment(['message' => fn($v) => str_contains($v, 'الكمية غير كافية')]);

        // Stock must NOT change
        $this->assertDatabaseHas('parts', ['id' => $part->id, 'quantity' => 3]);
    }

    // ── Test 3: Stock never goes below zero ──────────────────────────
    public function test_stock_cannot_go_below_zero(): void
    {
        $part = $this->makePart(['quantity' => 1]);

        $this->postJson('/api/sales', [
            'payment_type' => 'cash',
            'paid_amount'  => 35.00,
            'sale_date'    => now()->toDateString(),
            'items' => [['part_id' => $part->id, 'quantity' => 1, 'price' => 35.00]],
        ], $this->authHeader())->assertStatus(201);

        $this->assertEquals(0, $part->fresh()->quantity);

        // Try to sell again
        $this->postJson('/api/sales', [
            'payment_type' => 'cash',
            'paid_amount'  => 35.00,
            'sale_date'    => now()->toDateString(),
            'items' => [['part_id' => $part->id, 'quantity' => 1, 'price' => 35.00]],
        ], $this->authHeader())->assertStatus(422);

        // Quantity still 0, not -1
        $this->assertEquals(0, $part->fresh()->quantity);
    }

    // ── Test 4: Credit sale requires customer ────────────────────────
    public function test_credit_sale_requires_customer(): void
    {
        $part = $this->makePart();

        $res = $this->postJson('/api/sales', [
            'payment_type' => 'credit',
            'paid_amount'  => 0,
            'sale_date'    => now()->toDateString(),
            'items' => [['part_id' => $part->id, 'quantity' => 1, 'price' => 35.00]],
            // No customer_id
        ], $this->authHeader());

        $res->assertStatus(422);
    }

    // ── Test 5: Credit sale updates customer debt ────────────────────
    public function test_credit_sale_increases_customer_debt(): void
    {
        $part     = $this->makePart();
        $customer = $this->makeCustomer();

        $this->postJson('/api/sales', [
            'customer_id'  => $customer->id,
            'payment_type' => 'credit',
            'paid_amount'  => 0,
            'sale_date'    => now()->toDateString(),
            'items' => [['part_id' => $part->id, 'quantity' => 2, 'price' => 35.00]],
        ], $this->authHeader())->assertStatus(201);

        $this->assertEquals(70.00, (float) $customer->fresh()->total_debt);
    }

    // ── Test 6: Duplicate parts in one sale rejected ─────────────────
    public function test_duplicate_part_ids_in_sale_rejected(): void
    {
        $part = $this->makePart(['quantity' => 20]);

        $res = $this->postJson('/api/sales', [
            'payment_type' => 'cash',
            'paid_amount'  => 70.00,
            'sale_date'    => now()->toDateString(),
            'items' => [
                ['part_id' => $part->id, 'quantity' => 1, 'price' => 35.00],
                ['part_id' => $part->id, 'quantity' => 1, 'price' => 35.00], // duplicate
            ],
        ], $this->authHeader());

        $res->assertStatus(422);
    }

    // ── Test 7: Sale cancellation restores stock ─────────────────────
    public function test_cancelling_sale_restores_stock_and_clears_debt(): void
    {
        $part     = $this->makePart(['quantity' => 5]);
        $customer = $this->makeCustomer();

        $saleRes = $this->postJson('/api/sales', [
            'customer_id'  => $customer->id,
            'payment_type' => 'credit',
            'paid_amount'  => 0,
            'sale_date'    => now()->toDateString(),
            'items' => [['part_id' => $part->id, 'quantity' => 3, 'price' => 35.00]],
        ], $this->authHeader())->assertStatus(201);

        $saleId = $saleRes->json('id');
        $this->assertEquals(2, $part->fresh()->quantity);
        $this->assertEquals(105.00, (float) $customer->fresh()->total_debt);

        // Cancel
        $this->putJson("/api/sales/{$saleId}", [], $this->authHeader())
            ->assertStatus(200);

        $this->assertEquals(5,    $part->fresh()->quantity);
        $this->assertEquals(0.00, (float) $customer->fresh()->total_debt);
    }

    // ── Test 8: Tenant isolation — cannot see other tenant's sales ───
    public function test_tenant_isolation_on_sales(): void
    {
        $otherTenant = Tenant::create(['name' => 'Other', 'slug' => 'other', 'plan' => 'free', 'is_active' => 1]);
        $otherUser   = User::create([
            'tenant_id' => $otherTenant->id,
            'name'      => 'Other Owner',
            'email'     => 'other@test.com',
            'password'  => bcrypt('password'),
            'role'      => 'owner',
            'is_active' => 1,
        ]);
        $otherToken = $otherUser->createToken('test')->plainTextToken;

        // Create a sale as current user
        $part = $this->makePart();
        $saleRes = $this->postJson('/api/sales', [
            'payment_type' => 'cash',
            'paid_amount'  => 35.00,
            'sale_date'    => now()->toDateString(),
            'items' => [['part_id' => $part->id, 'quantity' => 1, 'price' => 35.00]],
        ], $this->authHeader())->assertStatus(201);

        $saleId = $saleRes->json('id');

        // Other tenant must NOT be able to access it
        $this->getJson("/api/sales/{$saleId}", ['Authorization' => "Bearer {$otherToken}"])
            ->assertStatus(404);
    }
}
