-- =============================================================================
-- ملف حذف جميع الموظفين وخامات المطبخ والمستودع وتصنيفاتها
-- DietKing ERP & POS - Supabase Clean Slate: Employees & Kitchen Inventory
--
-- ⚠️ تحذير: هذا الكود يقوم بحذف كامل للموظفين وخامات ومستلزمات المطبخ والمستودع:
--    1. جميع الموظفين المسجلين من الـ HR وسجلاتهم بالكامل:
--       - سجلات الحضور والانصراف والغياب (attendance_records)
--       - طلبات الإجازات (leave_requests)
--       - طلبات الخصومات والمكافآت (deduction_bonus_requests)
--       - سجل وتاريخ الرواتب (salary_history)
--       - جدول الموظفين نفسه (employees)
--       - إعادة تسلسل كود الموظفين ليبدأ من الرقم 1 (EMP-0001)
--
--    2. جميع خامات ومستلزمات المطبخ والمستودع وتصنيفاتها:
--       - أرصدة المخزون (inventory_stock)
--       - دفتر حركات المخزون (inventory_movements)
--       - أوامر التوريد ومشتريات المستودع بالكامل (supply_orders, supply_order_lines)
--       - طلبات الفروع من المستودع بالكامل (branch_orders, branch_order_lines)
--       - صرفيات ودفعات إنتاج المطبخ بالكامل (kitchen_issues, kitchen_issue_lines, kitchen_batches)
--       - عمليات ومراجعات الجرد بالكامل (stocktakes, stocktake_lines, stocktake_reviews)
--       - عمليات واستيراد الأصناف (inventory_imports, inventory_item_ops)
--       - جدول أصناف وخامات المستودع بالكامل (inventory_items)
--       - إعادة ضبط التصنيفات القياسية الأساسية (inventory_categories) بما فيها FIN للمطبخ
--       - إعادة ضبط وحدات القياس القياسية (inventory_units) بالأعمدة الرسمية (code, label, sort_order)
--       - تصفير عدادات أرقام المستندات الخاصة بالمخزون والأصناف (doc_counters)
--
-- 🛡️ ما الذي يظل محفوظاً ولن يُمس:
--    - الفروع (branches)
--    - حسابات المستخدمين وصلاحيات الدخول (profiles / auth.users)
--    - المنيو ومنتجات البيع وتصنيفاتها وأسعارها وأوزانها (products, categories, product_variants)
--    - المستودعات والموردين (warehouses, suppliers)
--    - إعدادات النظام (app_settings)
-- =============================================================================

BEGIN;

-- ── 1. تعطيل القيود مؤقتاً لتفادي تعارض المفاتيح الخارجية أثناء الحذف الشامل ──
SET CONSTRAINTS ALL DEFERRED;

-- ── 2. حذف جميع بيانات الموظفين المسجلين من قسم الموارد البشرية ──────────────
TRUNCATE TABLE public.attendance_records CASCADE;
TRUNCATE TABLE public.leave_requests CASCADE;
TRUNCATE TABLE public.deduction_bonus_requests CASCADE;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema = 'public' AND table_name = 'salary_history') THEN
    EXECUTE 'TRUNCATE TABLE public.salary_history CASCADE;';
  END IF;
  IF EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema = 'public' AND table_name = 'hr_retention_logs') THEN
    EXECUTE 'TRUNCATE TABLE public.hr_retention_logs CASCADE;';
  END IF;
END $$;

-- فك أي ربط للموظفين في مراجعات الجرد
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'stocktake_reviews' AND column_name = 'deduction_employee_id') THEN
    EXECUTE 'UPDATE public.stocktake_reviews SET deduction_employee_id = NULL WHERE deduction_employee_id IS NOT NULL;';
  END IF;
END $$;

-- حذف جدول الموظفين بالكامل
TRUNCATE TABLE public.employees CASCADE;

-- إعادة عداد تسلسل كود الموظفين ليبدأ أول موظف جديد من EMP-0001
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_sequences WHERE schemaname = 'public' AND sequencename = 'employee_code_seq') THEN
    ALTER SEQUENCE public.employee_code_seq RESTART WITH 1;
  END IF;
END $$;


-- ── 3. حذف جميع حركات وسطور ومستندات الخامات المرتبطة بأصناف المخزون ─────────
-- أرصدة وحركات المخزون
TRUNCATE TABLE public.inventory_stock CASCADE;
TRUNCATE TABLE public.inventory_movements RESTART IDENTITY CASCADE;

-- أوامر التوريد ومشتريات المستودع
TRUNCATE TABLE public.supply_order_lines CASCADE;
TRUNCATE TABLE public.supply_orders CASCADE;

-- طلبات الفروع من المستودع
TRUNCATE TABLE public.branch_order_lines CASCADE;
TRUNCATE TABLE public.branch_orders CASCADE;

-- صرفيات المطبخ ودفعات الإنتاج
TRUNCATE TABLE public.kitchen_issue_lines CASCADE;
TRUNCATE TABLE public.kitchen_issues CASCADE;
TRUNCATE TABLE public.kitchen_batches CASCADE;

-- عمليات ومراجعات الجرد
TRUNCATE TABLE public.stocktake_reviews CASCADE;
TRUNCATE TABLE public.stocktake_lines CASCADE;
TRUNCATE TABLE public.stocktakes CASCADE;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema = 'public' AND table_name = 'inventory_imports') THEN
    EXECUTE 'TRUNCATE TABLE public.inventory_imports CASCADE;';
  END IF;
  IF EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema = 'public' AND table_name = 'inventory_item_ops') THEN
    EXECUTE 'TRUNCATE TABLE public.inventory_item_ops CASCADE;';
  END IF;
END $$;


-- ── 4. حذف أصناف وخامات المطبخ والمستودع وإعادة ضبط التصنيفات والوحدات القياسية ─
-- حذف جميع أصناف وخامات المستودع
TRUNCATE TABLE public.inventory_items CASCADE;

-- تفريغ تصنيفات المخزون ثم إعادة غرس التصنيفات القياسية الأساسية للنظام (بما فيها FIN للمطبخ)
TRUNCATE TABLE public.inventory_categories CASCADE;

INSERT INTO public.inventory_categories (code, name, kind, is_system, sort_order) VALUES
  ('PRT', 'بروتينات ولحوم',         'raw',      false,  1),
  ('VEG', 'خضار وطازج',             'raw',      false,  2),
  ('BEV', 'مشروبات',                'raw',      false,  3),
  ('OIL', 'زيوت',                   'raw',      false,  4),
  ('SPY', 'بهارات وتوابل',          'raw',      false,  5),
  ('CRB', 'نشويات وحبوب',           'raw',      false,  6),
  ('DAI', 'ألبان وبيض',             'raw',      false,  7),
  ('CLN', 'مستلزمات نظافة',         'supply',   false,  8),
  ('BRN', 'مستلزمات الفروع',        'supply',   false,  9),
  ('PKG', 'تغليف وعبوات',           'supply',   false, 10),
  ('FIN', 'منتج تام',              'finished', true,  99)
ON CONFLICT (code) DO UPDATE
  SET name = EXCLUDED.name, kind = EXCLUDED.kind, is_system = EXCLUDED.is_system;

-- تفريغ وحدات القياس وإعادة إدراج الوحدات القياسية المعتمدة في النظام بكامل أعمدتها الصحيحة
TRUNCATE TABLE public.inventory_units CASCADE;

INSERT INTO public.inventory_units (code, label, sort_order) VALUES
  ('كجم',     'كيلوجرام',  1),
  ('جرام',    'جرام',       2),
  ('لتر',     'لتر',        3),
  ('مل',      'ملليلتر',   4),
  ('عبوة',   'عبوة',       5),
  ('كرتونة',  'كرتونة',    6),
  ('قطعة',   'قطعة',       7),
  ('علبة',   'علبة',       8),
  ('كيس',    'كيس',        9),
  ('زجاجة',  'زجاجة',     10),
  ('دستة',   'دستة',      11),
  ('رول',    'رول',       12)
ON CONFLICT (code) DO UPDATE
  SET label = EXCLUDED.label, sort_order = EXCLUDED.sort_order;


-- ── 5. تصفير عدادات أرقام المستندات والأصناف لتبدأ من 1 ─────────────────────────
TRUNCATE TABLE public.doc_counters;


-- ── 6. تحديث بصمات المزامنة لتحديث أجهزة النظام ───────────────────────────────
UPDATE public.data_versions
SET version = version + 1,
    updated_at = now();

COMMIT;


-- ── 7. تقرير تأكيد الحذف النظيف ──────────────────────────────────────────────
SELECT 
  'تم تصفير الموظفين وخامات المطبخ والمستودع وإعادة ضبط الوحدات والتصنيفات القياسية بنجاح' AS status,
  (SELECT count(*) FROM public.employees)             AS remaining_employees_count,
  (SELECT count(*) FROM public.attendance_records)    AS remaining_attendance_count,
  (SELECT count(*) FROM public.leave_requests)        AS remaining_leave_requests_count,
  (SELECT count(*) FROM public.inventory_items)       AS remaining_inventory_items_count,
  (SELECT count(*) FROM public.inventory_categories)  AS active_standard_categories_count,
  (SELECT count(*) FROM public.inventory_units)       AS active_standard_units_count,
  (SELECT count(*) FROM public.products)              AS preserved_menu_products_count,
  (SELECT count(*) FROM public.branches)              AS preserved_branches_count,
  (SELECT count(*) FROM public.profiles)              AS preserved_users_count;
