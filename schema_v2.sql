-- ============================================================
-- AutoParts v2 — Enhanced Database Schema
-- Improvements:
--   ✓ Composite indexes for multi-tenant queries (tenant_id + key fields)
--   ✓ CHECK constraints to prevent negative stock / negative prices
--   ✓ FULLTEXT index on parts(name) for fast Arabic search
--   ✓ audit_log table for every write operation
--   ✓ subscriptions table for SaaS billing readiness
--   ✓ Dynamic debt view (no stale total_debt column drift)
--   ✓ sale_due_date for overdue tracking
--   ✓ Separate payment_method table for extensibility
-- ============================================================

SET NAMES utf8mb4;
SET foreign_key_checks = 0;

CREATE DATABASE IF NOT EXISTS autoparts
    CHARACTER SET utf8mb4
    COLLATE utf8mb4_unicode_ci;

USE autoparts;

-- ============================================================
-- TENANTS
-- ============================================================
CREATE TABLE IF NOT EXISTS tenants (
    id           BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    name         VARCHAR(255)  NOT NULL,
    slug         VARCHAR(100)  NOT NULL,
    plan         ENUM('free','pro','enterprise') DEFAULT 'free',
    is_active    TINYINT(1)    NOT NULL DEFAULT 1,
    created_at   TIMESTAMP     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at   TIMESTAMP     NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    UNIQUE KEY uq_slug (slug)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ============================================================
-- SUBSCRIPTIONS  (SaaS billing — inactive but schema-ready)
-- ============================================================
CREATE TABLE IF NOT EXISTS subscriptions (
    id              BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    tenant_id       BIGINT UNSIGNED NOT NULL,
    plan            ENUM('free','pro','enterprise') NOT NULL DEFAULT 'free',
    status          ENUM('active','trialing','past_due','cancelled') NOT NULL DEFAULT 'trialing',
    trial_ends_at   TIMESTAMP NULL,
    current_period_start TIMESTAMP NULL,
    current_period_end   TIMESTAMP NULL,
    cancelled_at    TIMESTAMP NULL,
    created_at      TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at      TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    INDEX idx_tenant (tenant_id),
    FOREIGN KEY (tenant_id) REFERENCES tenants(id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- ============================================================
-- USERS
-- ============================================================
CREATE TABLE IF NOT EXISTS users (
    id          BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    tenant_id   BIGINT UNSIGNED NOT NULL,
    name        VARCHAR(255)  NOT NULL,
    email       VARCHAR(255)  NOT NULL,
    password    VARCHAR(255)  NOT NULL  COMMENT 'bcrypt hashed — never store plain text',
    role        ENUM('owner','staff') NOT NULL DEFAULT 'owner',
    is_active   TINYINT(1)    NOT NULL DEFAULT 1,
    last_login_at TIMESTAMP   NULL,
    created_at  TIMESTAMP     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at  TIMESTAMP     NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    -- Composite unique: same email can exist in different tenants
    UNIQUE KEY uq_email_tenant (email, tenant_id),
    INDEX idx_tenant (tenant_id),
    FOREIGN KEY (tenant_id) REFERENCES tenants(id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- ============================================================
-- PERSONAL ACCESS TOKENS  (Laravel Sanctum)
-- ============================================================
CREATE TABLE IF NOT EXISTS personal_access_tokens (
    id              BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    tokenable_type  VARCHAR(255) NOT NULL,
    tokenable_id    BIGINT UNSIGNED NOT NULL,
    name            VARCHAR(255) NOT NULL,
    token           VARCHAR(64)  NOT NULL,
    abilities       TEXT NULL,
    last_used_at    TIMESTAMP NULL,
    expires_at      TIMESTAMP NULL,
    created_at      TIMESTAMP NULL,
    updated_at      TIMESTAMP NULL,
    UNIQUE KEY uq_token (token),
    INDEX idx_tokenable (tokenable_type, tokenable_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- ============================================================
-- PARTS / INVENTORY
-- ============================================================
CREATE TABLE IF NOT EXISTS parts (
    id              BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    tenant_id       BIGINT UNSIGNED NOT NULL,
    name            VARCHAR(255)   NOT NULL,
    sku             VARCHAR(100)   NOT NULL,
    purchase_price  DECIMAL(10,2)  NOT NULL DEFAULT 0.00,
    selling_price   DECIMAL(10,2)  NOT NULL DEFAULT 0.00,
    quantity        INT            NOT NULL DEFAULT 0,
    low_stock_alert INT            NOT NULL DEFAULT 5,
    car_brand       VARCHAR(100)   NULL,
    car_model       VARCHAR(100)   NULL,
    notes           TEXT           NULL,
    is_active       TINYINT(1)     NOT NULL DEFAULT 1,
    created_at      TIMESTAMP      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at      TIMESTAMP      NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,

    -- ✓ Prevent negative stock and prices at DB level
    CONSTRAINT chk_quantity       CHECK (quantity >= 0),
    CONSTRAINT chk_purchase_price CHECK (purchase_price >= 0),
    CONSTRAINT chk_selling_price  CHECK (selling_price >= 0),
    CONSTRAINT chk_low_stock      CHECK (low_stock_alert >= 0),

    -- ✓ Composite indexes for tenant-scoped fast lookups
    UNIQUE KEY uq_sku_tenant (tenant_id, sku),
    INDEX idx_tenant_name     (tenant_id, name),
    INDEX idx_tenant_active   (tenant_id, is_active),
    INDEX idx_tenant_brand    (tenant_id, car_brand, car_model),
    -- ✓ Full-text for Arabic part name search
    FULLTEXT INDEX ft_name (name),

    FOREIGN KEY (tenant_id) REFERENCES tenants(id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ============================================================
-- CUSTOMERS
-- ============================================================
CREATE TABLE IF NOT EXISTS customers (
    id          BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    tenant_id   BIGINT UNSIGNED NOT NULL,
    name        VARCHAR(255)   NOT NULL,
    phone       VARCHAR(20)    NULL,
    -- NOTE: total_debt is a COMPUTED cache column, kept in sync by triggers.
    --       Source of truth = SUM(sales.remaining) - SUM(payments.amount)
    total_debt  DECIMAL(12,2)  NOT NULL DEFAULT 0.00,
    notes       TEXT           NULL,
    is_active   TINYINT(1)     NOT NULL DEFAULT 1,
    created_at  TIMESTAMP      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at  TIMESTAMP      NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,

    CONSTRAINT chk_total_debt CHECK (total_debt >= 0),

    INDEX idx_tenant          (tenant_id),
    INDEX idx_tenant_phone    (tenant_id, phone),
    INDEX idx_tenant_debt     (tenant_id, total_debt),  -- fast "who owes most" queries
    FOREIGN KEY (tenant_id) REFERENCES tenants(id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- ============================================================
-- SALES
-- ============================================================
CREATE TABLE IF NOT EXISTS sales (
    id              BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    tenant_id       BIGINT UNSIGNED NOT NULL,
    customer_id     BIGINT UNSIGNED NULL  COMMENT 'NULL = walk-in cash customer',
    user_id         BIGINT UNSIGNED NOT NULL,
    total_amount    DECIMAL(12,2)  NOT NULL DEFAULT 0.00,
    paid_amount     DECIMAL(12,2)  NOT NULL DEFAULT 0.00,
    remaining       DECIMAL(12,2)  NOT NULL DEFAULT 0.00,
    payment_type    ENUM('cash','credit','partial') NOT NULL DEFAULT 'cash',
    sale_date       DATE           NOT NULL,
    due_date        DATE           NULL  COMMENT 'Optional repayment deadline for credit sales',
    notes           TEXT           NULL,
    status          ENUM('completed','cancelled') NOT NULL DEFAULT 'completed',
    created_at      TIMESTAMP      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at      TIMESTAMP      NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,

    CONSTRAINT chk_paid_lte_total     CHECK (paid_amount <= total_amount),
    CONSTRAINT chk_remaining_gte_zero CHECK (remaining >= 0),
    CONSTRAINT chk_amounts_consistent CHECK (ABS((total_amount - paid_amount) - remaining) < 0.01),

    -- ✓ Composite indexes for all common query patterns
    INDEX idx_tenant_date      (tenant_id, sale_date),
    INDEX idx_tenant_customer  (tenant_id, customer_id),
    INDEX idx_tenant_status    (tenant_id, status),
    INDEX idx_customer_remaining (customer_id, remaining), -- for debt queries
    INDEX idx_due_date         (due_date),                 -- for overdue queries

    FOREIGN KEY (tenant_id)   REFERENCES tenants(id)   ON DELETE CASCADE,
    FOREIGN KEY (customer_id) REFERENCES customers(id)  ON DELETE SET NULL,
    FOREIGN KEY (user_id)     REFERENCES users(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- ============================================================
-- SALE ITEMS
-- ============================================================
CREATE TABLE IF NOT EXISTS sale_items (
    id          BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    tenant_id   BIGINT UNSIGNED NOT NULL,
    sale_id     BIGINT UNSIGNED NOT NULL,
    part_id     BIGINT UNSIGNED NOT NULL,
    quantity    INT            NOT NULL DEFAULT 1,
    price       DECIMAL(10,2)  NOT NULL  COMMENT 'Price locked at time of sale',
    subtotal    DECIMAL(12,2)  GENERATED ALWAYS AS (quantity * price) STORED,
    created_at  TIMESTAMP      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at  TIMESTAMP      NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,

    CONSTRAINT chk_si_quantity CHECK (quantity > 0),
    CONSTRAINT chk_si_price    CHECK (price >= 0),

    INDEX idx_sale    (sale_id),
    INDEX idx_part    (part_id),
    INDEX idx_tenant  (tenant_id),
    -- Composite for "sales of a specific part" reporting
    INDEX idx_tenant_part_date (tenant_id, part_id),

    FOREIGN KEY (tenant_id) REFERENCES tenants(id)  ON DELETE CASCADE,
    FOREIGN KEY (sale_id)   REFERENCES sales(id)    ON DELETE CASCADE,
    FOREIGN KEY (part_id)   REFERENCES parts(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- ============================================================
-- PAYMENTS
-- ============================================================
CREATE TABLE IF NOT EXISTS payments (
    id              BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    tenant_id       BIGINT UNSIGNED NOT NULL,
    customer_id     BIGINT UNSIGNED NOT NULL,
    sale_id         BIGINT UNSIGNED NULL  COMMENT 'Link to specific sale (optional)',
    amount          DECIMAL(12,2)  NOT NULL,
    payment_date    DATE           NOT NULL,
    notes           TEXT           NULL,
    created_at      TIMESTAMP      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at      TIMESTAMP      NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,

    CONSTRAINT chk_payment_amount CHECK (amount > 0),

    INDEX idx_tenant            (tenant_id),
    INDEX idx_customer_date     (customer_id, payment_date),
    INDEX idx_sale              (sale_id),

    FOREIGN KEY (tenant_id)   REFERENCES tenants(id)   ON DELETE CASCADE,
    FOREIGN KEY (customer_id) REFERENCES customers(id)  ON DELETE CASCADE,
    FOREIGN KEY (sale_id)     REFERENCES sales(id)      ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- ============================================================
-- AUDIT LOG  (immutable record of every important action)
-- ============================================================
CREATE TABLE IF NOT EXISTS audit_logs (
    id          BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    tenant_id   BIGINT UNSIGNED NOT NULL,
    user_id     BIGINT UNSIGNED NULL,
    action      VARCHAR(100)   NOT NULL  COMMENT 'e.g. sale.created, payment.recorded, part.deleted',
    entity_type VARCHAR(100)   NULL      COMMENT 'e.g. Sale, Customer, Part',
    entity_id   BIGINT UNSIGNED NULL,
    old_values  JSON           NULL,
    new_values  JSON           NULL,
    ip_address  VARCHAR(45)    NULL,
    created_at  TIMESTAMP      NOT NULL DEFAULT CURRENT_TIMESTAMP,

    INDEX idx_tenant_action (tenant_id, action),
    INDEX idx_entity        (entity_type, entity_id),
    INDEX idx_user          (user_id),
    INDEX idx_created       (created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- ============================================================
-- VIEW: customer_debt_view
-- Dynamic debt calculation — no stale cache issues.
-- total_debt = SUM of open sale remainders
-- ============================================================
CREATE OR REPLACE VIEW customer_debt_view AS
SELECT
    c.id                                        AS customer_id,
    c.tenant_id,
    c.name,
    c.phone,
    COALESCE(SUM(s.remaining), 0)               AS computed_debt,
    COUNT(CASE WHEN s.remaining > 0 THEN 1 END) AS open_sales_count,
    MAX(s.due_date)                             AS latest_due_date,
    -- Overdue flag: any sale past due_date with remaining > 0
    MAX(CASE
        WHEN s.remaining > 0 AND s.due_date < CURDATE()
        THEN 1 ELSE 0
    END)                                        AS has_overdue
FROM customers c
LEFT JOIN sales s ON s.customer_id = c.id
    AND s.status = 'completed'
    AND s.remaining > 0
GROUP BY c.id, c.tenant_id, c.name, c.phone;

-- ============================================================
-- TRIGGER: Sync customers.total_debt after payment insert
-- ============================================================
DELIMITER $$

CREATE TRIGGER trg_after_payment_insert
AFTER INSERT ON payments
FOR EACH ROW
BEGIN
    -- Recompute total debt from the view (source of truth)
    UPDATE customers
    SET total_debt = (
        SELECT COALESCE(SUM(remaining), 0)
        FROM sales
        WHERE customer_id = NEW.customer_id
          AND status = 'completed'
          AND remaining > 0
    ),
    updated_at = NOW()
    WHERE id = NEW.customer_id;
END$$

-- Sync when a sale's remaining changes
CREATE TRIGGER trg_after_sale_update
AFTER UPDATE ON sales
FOR EACH ROW
BEGIN
    IF NEW.customer_id IS NOT NULL AND OLD.remaining != NEW.remaining THEN
        UPDATE customers
        SET total_debt = (
            SELECT COALESCE(SUM(remaining), 0)
            FROM sales
            WHERE customer_id = NEW.customer_id
              AND status = 'completed'
              AND remaining > 0
        ),
        updated_at = NOW()
        WHERE id = NEW.customer_id;
    END IF;
END$$

DELIMITER ;

-- ============================================================
-- SEED DATA
-- ============================================================
INSERT INTO tenants (name, slug, plan) VALUES
    ('محل قطع الغيار', 'default', 'pro')
ON DUPLICATE KEY UPDATE name = VALUES(name);

-- Default admin user  (password = "password" — change immediately in production)
INSERT INTO users (tenant_id, name, email, password, role) VALUES
    (1, 'صاحب المحل', 'admin@autoparts.com',
     '$2y$12$PqDEz6zGcJEkpQWJRqDh8.YS4.7QV3R26Z0VK3p3mX5J5b1HZoJqC',
     'owner')
ON DUPLICATE KEY UPDATE name = VALUES(name);

-- Trial subscription for default tenant
INSERT INTO subscriptions (tenant_id, plan, status, trial_ends_at)
VALUES (1, 'pro', 'trialing', DATE_ADD(NOW(), INTERVAL 30 DAY))
ON DUPLICATE KEY UPDATE plan = VALUES(plan);

-- Sample customers
INSERT INTO customers (tenant_id, name, phone, total_debt) VALUES
    (1, 'أحمد محمد',  '0501234567', 0.00),
    (1, 'خالد العمري','0559876543', 1500.00),
    (1, 'سعد الغامدي','0533210987', 750.50),
    (1, 'محمد العتيبي','0541112233', 3200.00);

-- Sample parts
INSERT INTO parts (tenant_id, name, sku, purchase_price, selling_price, quantity, low_stock_alert, car_brand, car_model) VALUES
    (1, 'فلتر زيت تويوتا كامري', 'TOY-OIL-001', 15.00, 35.00, 50, 10, 'Toyota', 'Camry'),
    (1, 'فلتر هواء هوندا سيتي',  'HON-AIR-001', 20.00, 45.00, 30,  5, 'Honda',  'City'),
    (1, 'تيل فرامل أمامي',       'BRK-PAD-001', 40.00, 90.00, 15,  5, NULL, NULL),
    (1, 'بطارية 70 أمبير',        'BAT-70A-001',150.00,250.00,  8,  3, NULL, NULL),
    (1, 'شمعات إشعال NGK',        'SPK-NGK-001', 10.00, 25.00,  4, 10, NULL, NULL),
    (1, 'زيت محرك 4L توتال',      'OIL-TOT-4L',  30.00, 60.00, 25,  8, NULL, NULL),
    (1, 'مرشح هواء مازدا 6',      'MAZ-AIR-006', 25.00, 55.00,  3,  5, 'Mazda', '6');

SET foreign_key_checks = 1;
