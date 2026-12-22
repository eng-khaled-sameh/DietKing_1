-- =============================================================================
-- Migration 043: فهارس الأداء وقابلية التوسع مع كميات البيانات الكبيرة (Zero-Destructive)
-- - إضافة فهارس مركبة (Composite + Keyset) للجداول التشغيلية عالية النمو
-- - آمنة تماماً وقابلة لإعادة التشغيل (بدون أي DROP أو ALTER)
-- =============================================================================

-- 1. جدول المبيعات (sales) وبنود الفواتير (sale_items)
DO $$
BEGIN
  IF to_regclass('public.sales') IS NOT NULL THEN
    -- تسريع ملخص المبيعات وتفاصيل الفواتير بالفرز التنازلي + Keyset Pagination
    CREATE INDEX IF NOT EXISTS idx_sales_status_sold_at_id
      ON public.sales (status, sold_at DESC, id DESC);

    -- تسريع تقارير المبيعات المفلترة بالفرع
    CREATE INDEX IF NOT EXISTS idx_sales_branch_status_sold_at_id
      ON public.sales (branch_id, status, sold_at DESC, id DESC);

    -- تسريع التنظيف الشهري (Retention Purge) والاستعلامات الزمنية
    CREATE INDEX IF NOT EXISTS idx_sales_sold_at
      ON public.sales (sold_at);

    -- تسريع مطابقة الجلسات
    CREATE INDEX IF NOT EXISTS idx_sales_session
      ON public.sales (session_id);
  END IF;

  IF to_regclass('public.sale_items') IS NOT NULL THEN
    -- تسريع جلب بنود الفاتورة وتقرير الوجبات والباقات (منع Seq Scan)
    CREATE INDEX IF NOT EXISTS idx_sale_items_sale_id
      ON public.sale_items (sale_id);

    CREATE INDEX IF NOT EXISTS idx_sale_items_product_id
      ON public.sale_items (product_id);

    CREATE INDEX IF NOT EXISTS idx_sale_items_package_flag
      ON public.sale_items (sale_id, is_package);
  END IF;
END;
$$;

-- 2. جدول فواتير المصروفات (expense_invoices)
DO $$
BEGIN
  IF to_regclass('public.expense_invoices') IS NOT NULL THEN
    -- تسريع تقارير المحاسبة وملخص المصروفات حسب التاريخ والحالة
    CREATE INDEX IF NOT EXISTS idx_expense_invoices_status_date_created
      ON public.expense_invoices (status, expense_date DESC, created_at DESC, id DESC);

    -- تسريع شاشة مصروفات الفرع للكاشير والفلترة بالفرع
    CREATE INDEX IF NOT EXISTS idx_expense_invoices_branch_created
      ON public.expense_invoices (branch_id, created_at DESC, id DESC);

    -- تسريع التصفح بـ Keyset Pagination
    CREATE INDEX IF NOT EXISTS idx_expense_invoices_created_id_desc
      ON public.expense_invoices (created_at DESC, id DESC);
  END IF;
END;
$$;

-- 3. جدول إقفالات الورديات (shift_closings)
DO $$
BEGIN
  IF to_regclass('public.shift_closings') IS NOT NULL THEN
    -- تسريع Keyset Pagination ولوحة التحكم والتنظيف الشهري
    CREATE INDEX IF NOT EXISTS idx_shift_closings_closed_id_desc
      ON public.shift_closings (closed_at DESC, id DESC);

    CREATE INDEX IF NOT EXISTS idx_shift_closings_branch_closed_id_desc
      ON public.shift_closings (branch_id, closed_at DESC, id DESC);
  END IF;
END;
$$;

-- 4. جدول المخزون وطلبات التوريد (inventory_items, supply_orders, branch_orders)
DO $$
BEGIN
  IF to_regclass('public.inventory_items') IS NOT NULL THEN
    -- تسريع Keyset Pagination في نظرة عامة على المخزون
    CREATE INDEX IF NOT EXISTS idx_inventory_items_active_name_id
      ON public.inventory_items (is_active, name, id);
  END IF;

  IF to_regclass('public.supply_orders') IS NOT NULL THEN
    -- تسريع الترتيب الزمني الكلي للطلبات في المحاسبة والمخزن
    CREATE INDEX IF NOT EXISTS idx_supply_orders_created_id_desc
      ON public.supply_orders (created_at DESC, id DESC);
  END IF;

  IF to_regclass('public.branch_orders') IS NOT NULL THEN
    CREATE INDEX IF NOT EXISTS idx_branch_orders_created_id_desc
      ON public.branch_orders (created_at DESC, id DESC);
  END IF;
END;
$$;

-- 5. جداول الموارد البشرية (employees, attendance_records, leave_requests, deduction_bonus_requests)
DO $$
BEGIN
  IF to_regclass('public.employees') IS NOT NULL THEN
    -- تسريع Keyset Pagination في قائمة الموظفين والرواتب
    CREATE INDEX IF NOT EXISTS idx_employees_status_fullname_id
      ON public.employees (status, full_name, id);
  END IF;

  IF to_regclass('public.attendance_records') IS NOT NULL THEN
    CREATE INDEX IF NOT EXISTS idx_attendance_date_employee
      ON public.attendance_records (record_date, employee_id);
  END IF;

  IF to_regclass('public.leave_requests') IS NOT NULL THEN
    CREATE INDEX IF NOT EXISTS idx_leave_requests_status_created_desc
      ON public.leave_requests (status, created_at DESC);

    CREATE INDEX IF NOT EXISTS idx_leave_requests_end_date
      ON public.leave_requests (end_date);
  END IF;

  IF to_regclass('public.deduction_bonus_requests') IS NOT NULL THEN
    CREATE INDEX IF NOT EXISTS idx_deduction_bonus_status_created_desc
      ON public.deduction_bonus_requests (status, created_at DESC);
  END IF;
END;
$$;
