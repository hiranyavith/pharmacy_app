-- ============================================================================
-- Manual MySQL Migration: Inventory Performance Indexes
-- Run this script in MySQL Workbench, phpMyAdmin, or the mysql CLI
-- against your active database (e.g. gorakapitiya_pharmacy_test_bill).
-- Note: DBHelper.ensurePerformanceIndexes() also creates missing indexes
-- automatically on startup when the database user has INDEX privileges.
-- ============================================================================

CREATE INDEX idx_medicines_active_name ON medicines (is_active, name);
CREATE INDEX idx_medicines_name        ON medicines (name);
CREATE INDEX idx_medicines_barcode     ON medicines (barcode);
CREATE INDEX idx_medicines_category    ON medicines (category);
CREATE INDEX idx_medicines_expiry      ON medicines (expiry_date);
CREATE INDEX idx_medicines_stock       ON medicines (is_active, stock, stock_warning_limit);
