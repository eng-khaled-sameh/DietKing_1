-- =============================================================================
-- Clean Slate for Production Delivery
--
-- WARNING: This intentionally removes ALL operational/development data. It is
-- for the final hand-over database only; do not run it on a live customer DB.
--
-- Preserved: users/profiles, branches, menu/catalog, inventory items/categories/
-- units, warehouses, suppliers, and application settings.
--
-- Optional tables are checked before use. Therefore an older deployment without
-- public.audit_log (or any later optional table) will still complete safely.
-- =============================================================================

BEGIN;
SET CONSTRAINTS ALL DEFERRED;

-- Clear all operational records. RESTART IDENTITY resets only identities owned
-- by these operational tables. CASCADE clears their dependent detail rows when
-- present; it never deletes referenced catalog/master records.
DO $$
DECLARE
  table_name text;
BEGIN
  FOREACH table_name IN ARRAY ARRAY[
    -- Sales and cashier shifts
    'sale_items',
    'sales',
    'closing_reviews',
    'shift_closings',

    -- Expenses and their workflow records
    'expense_invoice_items',
    'expense_invoices',
    'expenses',

    -- Supply, branch, kitchen, and stocktake documents
    'supply_order_lines',
    'supply_orders',
    'branch_order_lines',
    'branch_orders',
    'kitchen_issue_lines',
    'kitchen_issues',
    'kitchen_batches',
    'stocktake_reviews',
    'stocktake_lines',
    'stocktakes',
    'inventory_imports',
    'inventory_item_ops',
    'inventory_movements',

    -- HR operational history and development employees
    'attendance_records',
    'leave_requests',
    'deduction_bonus_requests',
    'salary_history',
    'employees',

    -- Notifications, approvals, audit, and retention logs
    'notification_reads',
    'notifications',
    'audit_log',
    'admin_approvals',
    'acc_retention_logs',
    'hr_retention_logs',

    -- Number/document counters
    'branch_invoice_counters',
    'branch_expense_counters',
    'doc_counters'
  ]
  LOOP
    IF to_regclass(format('public.%I', table_name)) IS NOT NULL THEN
      EXECUTE format('TRUNCATE TABLE public.%I RESTART IDENTITY CASCADE', table_name);
    END IF;
  END LOOP;
END $$;

-- Keep the inventory catalog but reset each item's current on-hand balance.
-- The transaction ledger was cleared above, so this makes the opening balance
-- explicitly zero for the customer's first physical stocktake.
DO $$
BEGIN
  IF to_regclass('public.inventory_stock') IS NOT NULL THEN
    EXECUTE 'UPDATE public.inventory_stock SET quantity = 0, updated_at = now()';
  END IF;
END $$;

-- Reset the HQ expense counter to its initial state when that feature exists.
DO $$
BEGIN
  IF to_regclass('public.hq_expense_counter') IS NOT NULL THEN
    EXECUTE 'TRUNCATE TABLE public.hq_expense_counter';
    EXECUTE '
      INSERT INTO public.hq_expense_counter (id, last_number)
      VALUES (1, 0)
      ON CONFLICT (id) DO UPDATE SET last_number = 0
    ';
  END IF;
END $$;

-- Employee codes begin again from EMP-0001 if the sequence is installed.
DO $$
BEGIN
  IF EXISTS (
    SELECT 1
    FROM pg_sequences
    WHERE schemaname = 'public' AND sequencename = 'employee_code_seq'
  ) THEN
    ALTER SEQUENCE public.employee_code_seq RESTART WITH 1;
  END IF;
END $$;

-- Force connected clients to refresh their cached operational data, if the
-- synchronization table is part of this deployment.
DO $$
BEGIN
  IF to_regclass('public.data_versions') IS NOT NULL THEN
    EXECUTE 'UPDATE public.data_versions SET version = version + 1, updated_at = now()';
  END IF;
END $$;

COMMIT;

SELECT
  'Operational development data was cleared successfully; catalog, users, settings, branches, warehouses, suppliers, and inventory items were preserved.' AS status;
