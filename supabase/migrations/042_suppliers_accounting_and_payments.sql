-- =============================================================================
-- Migration 042: نظام المشتريات والموردين المحاسبي وسندات الصرف
-- - إضافة بيانات محاسبية اختيارية لجدول الموردين (بدون تغيير أي سلوك قائم)
-- - إنشاء جدول supplier_payments مستقل عن المصروفات لتفادي الازدواج المحاسبي
-- - دوال RPC خفيفة (Minimal Payload) لحساب الأرصدة وكشوف الحساب والسندات على السيرفر
-- =============================================================================

BEGIN;

-- ─── 1. توسيع جدول suppliers بحقول اختيارية آمنة ───────────────────────────────
ALTER TABLE public.suppliers
  ADD COLUMN IF NOT EXISTS tax_number      text,
  ADD COLUMN IF NOT EXISTS address         text,
  ADD COLUMN IF NOT EXISTS opening_balance numeric(12, 2) NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS notes           text;

-- ─── 2. جدول سندات صرف / مدفوعات الموردين (Accounts Payable Payments) ─────────
CREATE TABLE IF NOT EXISTS public.supplier_payments (
  id               uuid           PRIMARY KEY DEFAULT gen_random_uuid(),
  client_id        uuid           NOT NULL UNIQUE,
  voucher_number   text           NOT NULL UNIQUE,
  supplier_id      uuid           NOT NULL REFERENCES public.suppliers(id),
  supply_order_id  uuid           REFERENCES public.supply_orders(id),
  amount           numeric(12, 2) NOT NULL CHECK (amount > 0),
  payment_method   text           NOT NULL DEFAULT 'cash'
                   CHECK (payment_method IN ('cash', 'bank_transfer', 'card', 'cheque')),
  payment_date     date           NOT NULL DEFAULT current_date,
  reference_number text,
  notes            text,
  status           text           NOT NULL DEFAULT 'posted'
                   CHECK (status IN ('posted', 'cancelled')),
  created_by       uuid           REFERENCES auth.users(id),
  created_at       timestamptz    NOT NULL DEFAULT now(),
  cancelled_at     timestamptz,
  cancelled_by     uuid           REFERENCES auth.users(id)
);

CREATE INDEX IF NOT EXISTS idx_supplier_payments_supplier_date
  ON public.supplier_payments (supplier_id, payment_date DESC, created_at DESC)
  WHERE status = 'posted'; 

CREATE INDEX IF NOT EXISTS idx_supplier_payments_created_desc
  ON public.supplier_payments (created_at DESC, id DESC);

CREATE INDEX IF NOT EXISTS idx_supplier_payments_order
  ON public.supplier_payments (supply_order_id)
  WHERE status = 'posted' AND supply_order_id IS NOT NULL;

ALTER TABLE public.supplier_payments ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "supplier_payments_read" ON public.supplier_payments;
CREATE POLICY "supplier_payments_read"
  ON public.supplier_payments FOR SELECT
  USING (_has_role('accountant', 'owner'));

GRANT SELECT ON public.supplier_payments TO authenticated;

-- ─── 3. إضافة أو تعديل مورد (محاسب / مالك) ─────────────────────────────────────
CREATE OR REPLACE FUNCTION public.acc_upsert_supplier(
  p_id              uuid    DEFAULT NULL,
  p_name            text    DEFAULT NULL,
  p_phone           text    DEFAULT NULL,
  p_tax_number      text    DEFAULT NULL,
  p_address         text    DEFAULT NULL,
  p_opening_balance numeric DEFAULT 0,
  p_notes           text    DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_uid   uuid := auth.uid();
  v_name  text := nullif(trim(coalesce(p_name, '')), '');
  v_row   public.suppliers%rowtype;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'يجب تسجيل الدخول أولاً';
  END IF;
  IF NOT _has_role('accountant', 'owner') THEN
    RAISE EXCEPTION 'صلاحية مرفوضة: للمحاسب أو المالك فقط';
  END IF;
  IF v_name IS NULL THEN
    RAISE EXCEPTION 'اسم المورد مطلوب';
  END IF;

  IF p_id IS NOT NULL THEN
    UPDATE public.suppliers
    SET name            = v_name,
        phone           = nullif(trim(coalesce(p_phone, '')), ''),
        tax_number      = nullif(trim(coalesce(p_tax_number, '')), ''),
        address         = nullif(trim(coalesce(p_address, '')), ''),
        opening_balance = round(coalesce(p_opening_balance, 0), 2),
        notes           = nullif(trim(coalesce(p_notes, '')), ''),
        updated_at      = now()
    WHERE id = p_id
    RETURNING * INTO v_row;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'المورد غير موجود';
    END IF;
  ELSE
    INSERT INTO public.suppliers (
      name, phone, tax_number, address, opening_balance, notes
    ) VALUES (
      v_name,
      nullif(trim(coalesce(p_phone, '')), ''),
      nullif(trim(coalesce(p_tax_number, '')), ''),
      nullif(trim(coalesce(p_address, '')), ''),
      round(coalesce(p_opening_balance, 0), 2),
      nullif(trim(coalesce(p_notes, '')), '')
    )
    ON CONFLICT (lower(trim(name))) DO UPDATE
      SET phone           = coalesce(nullif(trim(coalesce(p_phone, '')), ''), suppliers.phone),
          tax_number      = coalesce(nullif(trim(coalesce(p_tax_number, '')), ''), suppliers.tax_number),
          address         = coalesce(nullif(trim(coalesce(p_address, '')), ''), suppliers.address),
          opening_balance = CASE
                              WHEN p_opening_balance IS NOT NULL AND p_opening_balance <> 0
                              THEN round(p_opening_balance, 2)
                              ELSE suppliers.opening_balance
                            END,
          notes           = coalesce(nullif(trim(coalesce(p_notes, '')), ''), suppliers.notes),
          is_active       = true,
          updated_at      = now()
    RETURNING * INTO v_row;
  END IF;

  RETURN jsonb_build_object(
    'ok', true,
    'supplier', jsonb_build_object(
      'id',              v_row.id,
      'name',            v_row.name,
      'phone',           v_row.phone,
      'tax_number',      v_row.tax_number,
      'address',         v_row.address,
      'opening_balance', v_row.opening_balance,
      'notes',           v_row.notes
    )
  );
END;
$$;

REVOKE ALL ON FUNCTION public.acc_upsert_supplier(uuid, text, text, text, text, numeric, text) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.acc_upsert_supplier(uuid, text, text, text, text, numeric, text) TO authenticated;

-- ─── 4. ملخص الموردين وأرصدتهم المستحقة (تجميع كامل على السيرفر — أقل بيانات) ─
CREATE OR REPLACE FUNCTION public.acc_get_suppliers_ledger(
  p_search text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_uid     uuid := auth.uid();
  v_q       text := nullif(trim(coalesce(p_search, '')), '');
  v_items   jsonb;
  v_summary jsonb;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'يجب تسجيل الدخول أولاً';
  END IF;
  IF NOT _has_role('accountant', 'owner') THEN
    RAISE EXCEPTION 'صلاحية مرفوضة: للمحاسب أو المالك فقط';
  END IF;

  WITH order_totals AS (
    SELECT
      so.supplier_id,
      count(*) FILTER (WHERE so.status IN ('approved', 'received')) AS orders_count,
      count(*) FILTER (WHERE so.status = 'pending_review')          AS pending_count,
      coalesce(sum(
        CASE WHEN so.status = 'received' THEN
          (SELECT coalesce(sum(coalesce(l.qty_received, l.qty_approved, l.qty_requested, 0) * coalesce(l.unit_cost, 0)), 0)
           FROM public.supply_order_lines l WHERE l.order_id = so.id)
        ELSE 0 END
      ), 0) AS total_received,
      coalesce(sum(
        CASE WHEN so.status = 'approved' THEN
          (SELECT coalesce(sum(coalesce(l.qty_approved, l.qty_requested, 0) * coalesce(l.unit_cost, 0)), 0)
           FROM public.supply_order_lines l WHERE l.order_id = so.id)
        ELSE 0 END
      ), 0) AS total_approved_pending,
      max(so.created_at) FILTER (WHERE so.status IN ('approved', 'received')) AS last_order_at
    FROM public.supply_orders so
    GROUP BY so.supplier_id
  ),
  payment_totals AS (
    SELECT
      sp.supplier_id,
      count(*)                         AS payments_count,
      coalesce(sum(sp.amount), 0)      AS total_paid,
      max(sp.payment_date)             AS last_payment_date
    FROM public.supplier_payments sp
    WHERE sp.status = 'posted'
    GROUP BY sp.supplier_id
  ),
  ledger AS (
    SELECT
      s.id,
      s.name,
      s.phone,
      s.tax_number,
      s.address,
      round(coalesce(s.opening_balance, 0), 2)                           AS opening_balance,
      s.notes,
      coalesce(ot.orders_count, 0)                                       AS orders_count,
      coalesce(ot.pending_count, 0)                                      AS pending_count,
      round(coalesce(ot.total_received, 0), 2)                           AS total_received,
      round(coalesce(ot.total_approved_pending, 0), 2)                   AS total_approved_pending,
      round(coalesce(ot.total_received, 0) + coalesce(ot.total_approved_pending, 0), 2) AS total_purchases,
      coalesce(pt.payments_count, 0)                                     AS payments_count,
      round(coalesce(pt.total_paid, 0), 2)                               AS total_paid,
      round(
        coalesce(s.opening_balance, 0)
        + coalesce(ot.total_received, 0)
        + coalesce(ot.total_approved_pending, 0)
        - coalesce(pt.total_paid, 0),
        2
      )                                                                  AS balance_due,
      ot.last_order_at,
      pt.last_payment_date
    FROM public.suppliers s
    LEFT JOIN order_totals ot   ON ot.supplier_id = s.id
    LEFT JOIN payment_totals pt ON pt.supplier_id = s.id
    WHERE s.is_active = true
      AND (
        v_q IS NULL
        OR s.name ILIKE '%' || v_q || '%'
        OR coalesce(s.phone, '') ILIKE '%' || v_q || '%'
        OR coalesce(s.tax_number, '') ILIKE '%' || v_q || '%'
      )
  )
  SELECT
    coalesce(jsonb_agg(
      jsonb_build_object(
        'id',                     id,
        'name',                   name,
        'phone',                  phone,
        'tax_number',             tax_number,
        'address',                address,
        'opening_balance',        opening_balance,
        'notes',                  notes,
        'orders_count',           orders_count,
        'pending_count',          pending_count,
        'total_received',         total_received,
        'total_approved_pending', total_approved_pending,
        'total_purchases',        total_purchases,
        'payments_count',         payments_count,
        'total_paid',             total_paid,
        'balance_due',            balance_due,
        'last_order_at',          last_order_at,
        'last_payment_date',      last_payment_date
      )
      ORDER BY balance_due DESC, name ASC
    ), '[]'::jsonb),
    jsonb_build_object(
      'suppliers_count',        count(*),
      'total_opening',          round(coalesce(sum(opening_balance), 0), 2),
      'total_purchases',        round(coalesce(sum(total_purchases), 0), 2),
      'total_received',         round(coalesce(sum(total_received), 0), 2),
      'total_approved_pending', round(coalesce(sum(total_approved_pending), 0), 2),
      'total_paid',             round(coalesce(sum(total_paid), 0), 2),
      'total_balance_due',      round(coalesce(sum(balance_due), 0), 2)
    )
  INTO v_items, v_summary
  FROM ledger;

  RETURN jsonb_build_object(
    'summary', v_summary,
    'items',   v_items
  );
END;
$$;

REVOKE ALL ON FUNCTION public.acc_get_suppliers_ledger(text) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.acc_get_suppliers_ledger(text) TO authenticated;

-- ─── 5. كشف حساب مورد واحد (يُجلب فقط عند فتح كشف الحساب أو سند الدفع) ────────
CREATE OR REPLACE FUNCTION public.acc_get_supplier_statement(
  p_supplier_id uuid,
  p_limit       int DEFAULT 100
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_uid           uuid := auth.uid();
  v_limit         int := least(greatest(coalesce(p_limit, 100), 1), 300);
  v_sup           public.suppliers%rowtype;
  v_tot_purchases numeric := 0;
  v_tot_paid      numeric := 0;
  v_balance_due   numeric := 0;
  v_entries       jsonb;
  v_orders        jsonb;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'يجب تسجيل الدخول أولاً';
  END IF;
  IF NOT _has_role('accountant', 'owner') THEN
    RAISE EXCEPTION 'صلاحية مرفوضة';
  END IF;

  SELECT * INTO v_sup FROM public.suppliers WHERE id = p_supplier_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'المورد غير موجود';
  END IF;

  -- ملخص فواتير المورد (بدون إرجاع سطور الأصناف لتقليل البيانات)
  WITH order_sums AS (
    SELECT
      so.id,
      so.number,
      so.status,
      so.created_at,
      so.expected_date,
      round(coalesce((
        SELECT sum(
          CASE
            WHEN so.status = 'received'
              THEN coalesce(l.qty_received, l.qty_approved, l.qty_requested, 0) * coalesce(l.unit_cost, 0)
            ELSE
              coalesce(l.qty_approved, l.qty_requested, 0) * coalesce(l.unit_cost, 0)
          END
        )
        FROM public.supply_order_lines l
        WHERE l.order_id = so.id
      ), 0), 2) AS total_amount,
      round(coalesce((
        SELECT sum(sp.amount)
        FROM public.supplier_payments sp
        WHERE sp.supply_order_id = so.id AND sp.status = 'posted'
      ), 0), 2) AS paid_amount
    FROM public.supply_orders so
    WHERE so.supplier_id = p_supplier_id
      AND so.status IN ('approved', 'received')
    ORDER BY so.created_at DESC
    LIMIT v_limit
  )
  SELECT
    coalesce(jsonb_agg(jsonb_build_object(
      'id',               id,
      'number',           number,
      'status',           status,
      'created_at',       created_at,
      'expected_date',    expected_date,
      'total_amount',     total_amount,
      'paid_amount',      paid_amount,
      'remaining_amount', round(greatest(total_amount - paid_amount, 0), 2)
    )), '[]'::jsonb)
  INTO v_orders
  FROM order_sums;

  -- إجماليات الحساب الدقيقة
  SELECT coalesce(sum(
    CASE
      WHEN so.status = 'received' THEN
        (SELECT coalesce(sum(coalesce(l.qty_received, l.qty_approved, l.qty_requested, 0) * coalesce(l.unit_cost, 0)), 0)
         FROM public.supply_order_lines l WHERE l.order_id = so.id)
      WHEN so.status = 'approved' THEN
        (SELECT coalesce(sum(coalesce(l.qty_approved, l.qty_requested, 0) * coalesce(l.unit_cost, 0)), 0)
         FROM public.supply_order_lines l WHERE l.order_id = so.id)
      ELSE 0
    END
  ), 0)
  INTO v_tot_purchases
  FROM public.supply_orders so
  WHERE so.supplier_id = p_supplier_id
    AND so.status IN ('approved', 'received');

  SELECT coalesce(sum(sp.amount), 0)
  INTO v_tot_paid
  FROM public.supplier_payments sp
  WHERE sp.supplier_id = p_supplier_id AND sp.status = 'posted';

  v_balance_due := round(coalesce(v_sup.opening_balance, 0) + v_tot_purchases - v_tot_paid, 2);

  -- دفتر الأستاذ الزمني مع الرصيد التراكمي
  WITH raw_movements AS (
    -- الرصيد الافتتاحي
    SELECT
      v_sup.created_at                                                   AS sort_ts,
      0                                                                  AS sort_ord,
      'opening'                                                          AS doc_type,
      'OPENING'                                                          AS ref_number,
      'رصيد افتتاحي مرحّل'                                               AS description,
      'posted'                                                           AS status,
      CASE WHEN coalesce(v_sup.opening_balance, 0) >= 0
           THEN round(v_sup.opening_balance, 2) ELSE 0 END              AS credit,
      CASE WHEN coalesce(v_sup.opening_balance, 0) < 0
           THEN round(abs(v_sup.opening_balance), 2) ELSE 0 END         AS debit,
      NULL::uuid                                                         AS doc_id
    WHERE coalesce(v_sup.opening_balance, 0) <> 0

    UNION ALL

    -- فواتير المشتريات (دائن +)
    SELECT
      so.created_at                                                      AS sort_ts,
      1                                                                  AS sort_ord,
      'purchase'                                                         AS doc_type,
      so.number                                                          AS ref_number,
      CASE WHEN so.status = 'received'
           THEN 'فاتورة مشتريات مستلمة #' || so.number
           ELSE 'أمر توريد معتمد (قيد الاستلام) #' || so.number END      AS description,
      so.status                                                          AS status,
      round(coalesce((
        SELECT sum(
          CASE
            WHEN so.status = 'received'
              THEN coalesce(l.qty_received, l.qty_approved, l.qty_requested, 0) * coalesce(l.unit_cost, 0)
            ELSE
              coalesce(l.qty_approved, l.qty_requested, 0) * coalesce(l.unit_cost, 0)
          END
        )
        FROM public.supply_order_lines l
        WHERE l.order_id = so.id
      ), 0), 2)                                                          AS credit,
      0::numeric                                                         AS debit,
      so.id                                                              AS doc_id
    FROM public.supply_orders so
    WHERE so.supplier_id = p_supplier_id
      AND so.status IN ('approved', 'received')

    UNION ALL

    -- سندات الصرف / المدفوعات (مدين -)
    SELECT
      (sp.payment_date + (sp.created_at AT TIME ZONE 'UTC')::time)::timestamptz AS sort_ts,
      2                                                                  AS sort_ord,
      'payment'                                                          AS doc_type,
      sp.voucher_number                                                  AS ref_number,
      'سند صرف (' ||
        CASE sp.payment_method
          WHEN 'cash'          THEN 'كاش'
          WHEN 'bank_transfer' THEN 'تحويل بنكي'
          WHEN 'card'          THEN 'شبكة'
          WHEN 'cheque'        THEN 'شيك'
          ELSE sp.payment_method
        END || ')' ||
        coalesce(' — ' || nullif(sp.notes, ''), '')                      AS description,
      sp.status                                                          AS status,
      0::numeric                                                         AS credit,
      round(sp.amount, 2)                                                AS debit,
      sp.id                                                              AS doc_id
    FROM public.supplier_payments sp
    WHERE sp.supplier_id = p_supplier_id
      AND sp.status = 'posted'
  ),
  with_running AS (
    SELECT
      *,
      round(sum(credit - debit) OVER (ORDER BY sort_ts ASC, sort_ord ASC, ref_number ASC), 2) AS running_balance
    FROM raw_movements
  )
  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'doc_id',          doc_id,
    'doc_type',        doc_type,
    'ref_number',      ref_number,
    'description',     description,
    'status',          status,
    'date',            sort_ts,
    'credit',          credit,
    'debit',           debit,
    'running_balance', running_balance
  ) ORDER BY sort_ts ASC, sort_ord ASC, ref_number ASC), '[]'::jsonb)
  INTO v_entries
  FROM with_running;

  RETURN jsonb_build_object(
    'supplier', jsonb_build_object(
      'id',              v_sup.id,
      'name',            v_sup.name,
      'phone',           v_sup.phone,
      'tax_number',      v_sup.tax_number,
      'address',         v_sup.address,
      'opening_balance', round(coalesce(v_sup.opening_balance, 0), 2),
      'notes',           v_sup.notes
    ),
    'summary', jsonb_build_object(
      'opening_balance', round(coalesce(v_sup.opening_balance, 0), 2),
      'total_purchases', round(v_tot_purchases, 2),
      'total_paid',      round(v_tot_paid, 2),
      'balance_due',     v_balance_due
    ),
    'orders',  v_orders,
    'entries', v_entries
  );
END;
$$;

REVOKE ALL ON FUNCTION public.acc_get_supplier_statement(uuid, int) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.acc_get_supplier_statement(uuid, int) TO authenticated;

-- ─── 6. تسجيل سند صرف لمورد (بند دفع) ─────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.acc_create_supplier_payment(
  p_client_id        uuid,
  p_supplier_id      uuid,
  p_amount           numeric,
  p_payment_method   text DEFAULT 'cash',
  p_payment_date     date DEFAULT NULL,
  p_supply_order_id  uuid DEFAULT NULL,
  p_reference_number text DEFAULT NULL,
  p_notes            text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_uid            uuid := auth.uid();
  v_existing       public.supplier_payments%rowtype;
  v_sup            public.suppliers%rowtype;
  v_order_number   text;
  v_year           text;
  v_voucher_number text;
  v_method         text := coalesce(nullif(trim(p_payment_method), ''), 'cash');
  v_date           date := coalesce(p_payment_date, current_date);
  v_amount         numeric := round(coalesce(p_amount, 0), 2);
  v_tot_purchases  numeric := 0;
  v_tot_paid_prev  numeric := 0;
  v_bal_before     numeric := 0;
  v_bal_after      numeric := 0;
  v_row            public.supplier_payments%rowtype;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'يجب تسجيل الدخول أولاً';
  END IF;
  IF NOT _has_role('accountant', 'owner') THEN
    RAISE EXCEPTION 'صلاحية مرفوضة: للمحاسب أو المالك فقط';
  END IF;
  IF v_amount <= 0 THEN
    RAISE EXCEPTION 'مبلغ الدفع يجب أن يكون أكبر من صفر';
  END IF;
  IF v_method NOT IN ('cash', 'bank_transfer', 'card', 'cheque') THEN
    v_method := 'cash';
  END IF;

  SELECT * INTO v_sup FROM public.suppliers WHERE id = p_supplier_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'المورد غير موجود';
  END IF;

  -- Idempotency
  SELECT * INTO v_existing FROM public.supplier_payments WHERE client_id = p_client_id;
  IF FOUND THEN
    RETURN jsonb_build_object(
      'ok', true,
      'already_exists', true,
      'payment', jsonb_build_object(
        'id',                  v_existing.id,
        'voucher_number',      v_existing.voucher_number,
        'supplier_id',         v_existing.supplier_id,
        'supplier_name',       v_sup.name,
        'supplier_phone',      v_sup.phone,
        'supplier_tax_number', v_sup.tax_number,
        'supply_order_id',     v_existing.supply_order_id,
        'order_number',        (SELECT number FROM public.supply_orders WHERE id = v_existing.supply_order_id),
        'amount',              v_existing.amount,
        'payment_method',      v_existing.payment_method,
        'payment_date',        v_existing.payment_date,
        'reference_number',    v_existing.reference_number,
        'notes',               v_existing.notes,
        'status',              v_existing.status,
        'created_at',          v_existing.created_at
      )
    );
  END IF;

  IF p_supply_order_id IS NOT NULL THEN
    SELECT number INTO v_order_number
    FROM public.supply_orders
    WHERE id = p_supply_order_id AND supplier_id = p_supplier_id;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'الفاتورة المختارة لا تتبع هذا المورد';
    END IF;
  END IF;

  -- حساب الرصيد المستحق قبل الدفع
  SELECT coalesce(sum(
    CASE
      WHEN so.status = 'received' THEN
        (SELECT coalesce(sum(coalesce(l.qty_received, l.qty_approved, l.qty_requested, 0) * coalesce(l.unit_cost, 0)), 0)
         FROM public.supply_order_lines l WHERE l.order_id = so.id)
      WHEN so.status = 'approved' THEN
        (SELECT coalesce(sum(coalesce(l.qty_approved, l.qty_requested, 0) * coalesce(l.unit_cost, 0)), 0)
         FROM public.supply_order_lines l WHERE l.order_id = so.id)
      ELSE 0
    END
  ), 0)
  INTO v_tot_purchases
  FROM public.supply_orders so
  WHERE so.supplier_id = p_supplier_id
    AND so.status IN ('approved', 'received');

  SELECT coalesce(sum(amount), 0)
  INTO v_tot_paid_prev
  FROM public.supplier_payments
  WHERE supplier_id = p_supplier_id AND status = 'posted';

  v_bal_before := round(coalesce(v_sup.opening_balance, 0) + v_tot_purchases - v_tot_paid_prev, 2);
  v_bal_after  := round(v_bal_before - v_amount, 2);

  v_year := to_char(v_date, 'YYYY');
  v_voucher_number := _next_doc_number('sup_pay', v_year, 'PAY-SUP-{scope}-{n:4}');

  INSERT INTO public.supplier_payments (
    client_id, voucher_number, supplier_id, supply_order_id,
    amount, payment_method, payment_date, reference_number, notes,
    status, created_by
  ) VALUES (
    p_client_id, v_voucher_number, p_supplier_id, p_supply_order_id,
    v_amount, v_method, v_date,
    nullif(trim(coalesce(p_reference_number, '')), ''),
    nullif(trim(coalesce(p_notes, '')), ''),
    'posted', v_uid
  )
  RETURNING * INTO v_row;

  RETURN jsonb_build_object(
    'ok', true,
    'already_exists', false,
    'balance_before', v_bal_before,
    'balance_after',  v_bal_after,
    'payment', jsonb_build_object(
      'id',                  v_row.id,
      'voucher_number',      v_row.voucher_number,
      'supplier_id',         v_row.supplier_id,
      'supplier_name',       v_sup.name,
      'supplier_phone',      v_sup.phone,
      'supplier_tax_number', v_sup.tax_number,
      'supply_order_id',     v_row.supply_order_id,
      'order_number',        v_order_number,
      'amount',              v_row.amount,
      'payment_method',      v_row.payment_method,
      'payment_date',        v_row.payment_date,
      'reference_number',    v_row.reference_number,
      'notes',               v_row.notes,
      'status',              v_row.status,
      'created_at',          v_row.created_at
    )
  );
END;
$$;

REVOKE ALL ON FUNCTION public.acc_create_supplier_payment(uuid, uuid, numeric, text, date, uuid, text, text) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.acc_create_supplier_payment(uuid, uuid, numeric, text, date, uuid, text, text) TO authenticated;

-- ─── 7. جلب قائمة سندات الصرف للموردين (Keyset Pagination — أقل بيانات) ───────
CREATE OR REPLACE FUNCTION public.acc_get_supplier_payments(
  p_supplier_id uuid        DEFAULT NULL,
  p_limit       int         DEFAULT 50,
  p_cursor_ts   timestamptz DEFAULT NULL,
  p_cursor_id   uuid        DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_uid     uuid := auth.uid();
  v_limit   int := least(greatest(coalesce(p_limit, 50), 1), 200);
  v_items   jsonb;
  v_summary jsonb;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'يجب تسجيل الدخول أولاً';
  END IF;
  IF NOT _has_role('accountant', 'owner') THEN
    RAISE EXCEPTION 'صلاحية مرفوضة';
  END IF;

  SELECT jsonb_build_object(
    'count',         count(*),
    'total_paid',    round(coalesce(sum(amount), 0), 2),
    'cash_paid',     round(coalesce(sum(amount) FILTER (WHERE payment_method = 'cash'), 0), 2),
    'transfer_paid', round(coalesce(sum(amount) FILTER (WHERE payment_method = 'bank_transfer'), 0), 2),
    'card_paid',     round(coalesce(sum(amount) FILTER (WHERE payment_method = 'card'), 0), 2),
    'cheque_paid',   round(coalesce(sum(amount) FILTER (WHERE payment_method = 'cheque'), 0), 2)
  )
  INTO v_summary
  FROM public.supplier_payments
  WHERE status = 'posted'
    AND (p_supplier_id IS NULL OR supplier_id = p_supplier_id);

  SELECT jsonb_agg(row_data)
  INTO v_items
  FROM (
    SELECT jsonb_build_object(
      'id',                  sp.id,
      'voucher_number',      sp.voucher_number,
      'supplier_id',         sp.supplier_id,
      'supplier_name',       s.name,
      'supplier_phone',      s.phone,
      'supplier_tax_number', s.tax_number,
      'supply_order_id',     sp.supply_order_id,
      'order_number',        so.number,
      'amount',              sp.amount,
      'payment_method',      sp.payment_method,
      'payment_date',        sp.payment_date,
      'reference_number',    sp.reference_number,
      'notes',               sp.notes,
      'status',              sp.status,
      'created_at',          sp.created_at
    ) AS row_data
    FROM public.supplier_payments sp
    JOIN public.suppliers s ON s.id = sp.supplier_id
    LEFT JOIN public.supply_orders so ON so.id = sp.supply_order_id
    WHERE (p_supplier_id IS NULL OR sp.supplier_id = p_supplier_id)
      AND (
        p_cursor_ts IS NULL
        OR (sp.created_at, sp.id) < (p_cursor_ts, p_cursor_id)
      )
    ORDER BY sp.created_at DESC, sp.id DESC
    LIMIT v_limit
  ) sub;

  RETURN jsonb_build_object(
    'summary', v_summary,
    'items',   coalesce(v_items, '[]'::jsonb),
    'limit',   v_limit
  );
END;
$$;

REVOKE ALL ON FUNCTION public.acc_get_supplier_payments(uuid, int, timestamptz, uuid) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.acc_get_supplier_payments(uuid, int, timestamptz, uuid) TO authenticated;

-- ─── 8. إلغاء سند صرف (للتصحيح المحاسبي دون حذف السجل) ─────────────────────────
CREATE OR REPLACE FUNCTION public.acc_cancel_supplier_payment(
  p_payment_id uuid,
  p_reason     text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_row public.supplier_payments%rowtype;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'يجب تسجيل الدخول أولاً';
  END IF;
  IF NOT _has_role('accountant', 'owner') THEN
    RAISE EXCEPTION 'صلاحية مرفوضة';
  END IF;

  UPDATE public.supplier_payments
  SET status       = 'cancelled',
      cancelled_at = now(),
      cancelled_by = v_uid,
      notes        = CASE
                       WHEN nullif(trim(coalesce(p_reason, '')), '') IS NOT NULL
                       THEN coalesce(notes || ' | ', '') || 'سبب الإلغاء: ' || trim(p_reason)
                       ELSE notes
                     END
  WHERE id = p_payment_id AND status = 'posted'
  RETURNING * INTO v_row;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'السند غير موجود أو ملغى بالفعل';
  END IF;

  RETURN jsonb_build_object('ok', true, 'id', v_row.id, 'status', v_row.status);
END;
$$;

REVOKE ALL ON FUNCTION public.acc_cancel_supplier_payment(uuid, text) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.acc_cancel_supplier_payment(uuid, text) TO authenticated;

COMMIT;

NOTIFY pgrst, 'reload schema';
