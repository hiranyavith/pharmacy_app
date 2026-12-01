-- ============================================================================
-- Manual MySQL Migration: Edited Bills Tracking
-- Run this script in MySQL Workbench, phpMyAdmin, or the mysql CLI
-- against your active database (e.g. gorakapitiya_pharmacy_test).
-- ============================================================================

USE gorakapitiya_pharmacy_test;

-- 1. Header table for every bill edit event (keeps the original bill_id & invoice_no)
CREATE TABLE IF NOT EXISTS edited_bills (
  id                INT AUTO_INCREMENT PRIMARY KEY,
  bill_id           INT NOT NULL,
  invoice_no        VARCHAR(30) NOT NULL,
  edit_number       INT NOT NULL DEFAULT 1,
  old_subtotal      DECIMAL(10,2) NOT NULL DEFAULT 0.00,
  old_discount      DECIMAL(10,2) NOT NULL DEFAULT 0.00,
  old_discount_type VARCHAR(10) NOT NULL DEFAULT 'rs',
  old_total         DECIMAL(10,2) NOT NULL DEFAULT 0.00,
  new_subtotal      DECIMAL(10,2) NOT NULL DEFAULT 0.00,
  new_discount      DECIMAL(10,2) NOT NULL DEFAULT 0.00,
  new_discount_type VARCHAR(10) NOT NULL DEFAULT 'rs',
  new_total         DECIMAL(10,2) NOT NULL DEFAULT 0.00,
  edit_reason       VARCHAR(255) NULL,
  edited_by         VARCHAR(50) NULL,
  edited_at         TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  INDEX idx_edited_bills_bill_id (bill_id),
  INDEX idx_edited_bills_invoice_no (invoice_no),
  INDEX idx_edited_bills_edited_at (edited_at),
  CONSTRAINT fk_edited_bills_bill
    FOREIGN KEY (bill_id) REFERENCES bills(id) ON DELETE CASCADE
);

-- 2. Line-item snapshots ('before' and 'after') for each edit event
CREATE TABLE IF NOT EXISTS edited_bill_items (
  id             INT AUTO_INCREMENT PRIMARY KEY,
  edited_bill_id INT NOT NULL,
  snapshot_type  ENUM('before', 'after') NOT NULL,
  medicine_id    INT NULL,
  med_name       VARCHAR(150) NOT NULL,
  drug_name      VARCHAR(150) NULL,
  quantity       INT NOT NULL,
  unit_price     DECIMAL(10,2) NOT NULL,
  line_total     DECIMAL(10,2) NOT NULL,
  mrp            DECIMAL(10,2) NOT NULL DEFAULT 0.00,
  INDEX idx_edited_bill_items_edit_id (edited_bill_id),
  CONSTRAINT fk_edited_bill_items_edit
    FOREIGN KEY (edited_bill_id) REFERENCES edited_bills(id) ON DELETE CASCADE
);
