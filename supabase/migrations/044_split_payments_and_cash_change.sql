-- =============================================================================
-- Migration 044: دعم الدفع المشترك (كاش + شبكة) وحاسبة الباقي للكاشير
-- - إضافة أعمدة cash_amount, card_amount, paid_amount, change_amount لجدول sales
-- - دالتان مساعدتان لاستخراج حصة الكاش والشبكة بشكل موحّد (مع دعم الفواتير القديمة)
-- - تحديث create_sale, close_shift, ودوال التقارير المحاسبية بدون أي أوامر حذف
-- =============================================================================

BEGIN;

-- ── 1. توسيع جدول sales بأعمدة الدفع الجزئي والباقي (آمن تماماً بدون حذف) ──
ALTER TABLE public.sales
  ADD COLUMN IF NOT EXISTS cash_amount   numeric(12, 2),
  ADD COLUMN IF NOT EXISTS card_amount   numeric(12, 2),
  ADD COLUMN IF NOT EXISTS paid_amount   numeric(12, 2),
  ADD COLUMN IF NOT EXISTS change_amount numeric(12, 2) NOT NULL DEFAULT 0;

-- ── 2. دوال مساعدة موحّدة لحساب حصة الكاش والشبكة ────────────────────────────
CREATE OR REPLACE FUNCTION public._sale_cash_amount(
  p_payment_method text,
  p_total          numeric,
  p_cash_amount    numeric
)
RETURNS numeric
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT CASE
    WHEN p_cash_amount IS NOT NULL THEN p_cash_amount
    WHEN coalesce(p_payment_method, '') ILIKE ANY (ARRAY['%cash%', '%كاش%', '%نقد%'])
      THEN coalesce(p_total, 0)
    ELSE 0
  END;
$$;

CREATE OR REPLACE FUNCTION public._sale_card_amount(
  p_payment_method text,
  p_total          numeric,
  p_card_amount    numeric
)
RETURNS numeric
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT CASE
    WHEN p_card_amount IS NOT NULL THEN p_card_amount
    WHEN coalesce(p_payment_method, '') ILIKE ANY (ARRAY['%card%', '%visa%', '%pos%', '%network%', '%شبكة%', '%مدى%', '%فيزا%', '%بطاق%'])
      AND NOT (coalesce(p_payment_method, '') ILIKE ANY (ARRAY['%cash%', '%كاش%', '%نقد%']))
      THEN coalesce(p_total, 0)
    ELSE 0
  END;
$$;

REVOKE ALL ON FUNCTION public._sale_cash_amount(text, numeric, numeric) FROM public, anon;
GRANT EXECUTE ON FUNCTION public._sale_cash_amount(text, numeric, numeric) TO authenticated;
REVOKE ALL ON FUNCTION public._sale_card_amount(text, numeric, numeric) FROM public, anon;
GRANT EXECUTE ON FUNCTION public._sale_card_amount(text, numeric, numeric) TO authenticated;

-- ── 3. تحديث create_sale لدعم cash_amount, card_amount, paid_amount, change_amount
CREATE OR REPLACE FUNCTION public.create_sale(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_uid uuid := auth.uid();
  v_client uuid := nullif(p->>'client_id','')::uuid;
  v_session uuid := nullif(p->>'session_id','')::uuid;
  v_branch_id uuid := nullif(p->>'branch_id','')::uuid;
  v_branch public.branches%rowtype;
  v_existing public.sales%rowtype;
  v_email text;
  v_cashier text;
  v_item jsonb;
  v_pid uuid;
  v_vid uuid;
  v_qty numeric;
  v_price numeric;
  v_pname text;
  v_vlabel text;
  v_cost numeric;
  v_sale_id uuid;
  v_inv text;
  v_num bigint;
  v_subtotal numeric := 0;
  v_discount numeric := coalesce(nullif(p->>'discount_amount','')::numeric, 0);
  v_vat numeric := coalesce(nullif(p->>'vat_amount','')::numeric, 0);
  v_total numeric;
  v_sold timestamptz := coalesce(nullif(p->>'sold_at','')::timestamptz, now());
  v_is_pkg boolean;
  v_payment_method text := coalesce(nullif(trim(p->>'payment_method'), ''), 'cash');
  v_has_split_fields boolean := (p ? 'cash_amount') OR (p ? 'card_amount');
  v_cash_amt numeric;
  v_card_amt numeric;
  v_paid_amt numeric;
  v_change_amt numeric;
  v_sum_parts numeric;
begin
  if v_uid is null then raise exception 'يجب تسجيل الدخول'; end if;
  if v_client is null then raise exception 'client_id مطلوب'; end if;
  if v_branch_id is null then raise exception 'الفرع مطلوب'; end if;

  select * into v_existing from public.sales where client_id = v_client limit 1;
  if found then
    return jsonb_build_object('id', v_existing.id, 'invoice_number', v_existing.invoice_number, 'already_exists', true);
  end if;

  select * into v_branch from public.branches
   where id = v_branch_id and deleted_at is null and is_active;
  if not found then raise exception 'الفرع غير موجود أو غير نشط'; end if;

  select email into v_email from auth.users where id = v_uid;
  v_cashier := split_part(coalesce(v_email, ''), '@', 1);

  -- احتساب المجموع الفرعي مع اعتبار الباقات = 0
  select coalesce(sum(
    case
      when coalesce((item->>'is_package')::boolean, false) = true or coalesce((item->>'unit_price')::numeric, 0) = 0 then 0
      else (item->>'qty')::numeric * (item->>'unit_price')::numeric
    end
  ), 0)
    into v_subtotal
    from jsonb_array_elements(p->'items') as item;

  v_total := round(greatest(v_subtotal - v_discount + v_vat, 0), 2);

  -- احتساب مبالغ الكاش والشبكة والباقي بدقة وتوافق كامل مع الإجمالي
  if v_has_split_fields then
    v_cash_amt := round(greatest(coalesce(nullif(p->>'cash_amount','')::numeric, 0), 0), 2);
    v_card_amt := round(greatest(coalesce(nullif(p->>'card_amount','')::numeric, 0), 0), 2);
    v_sum_parts := v_cash_amt + v_card_amt;

    if v_cash_amt > 0 and v_card_amt > 0 then
      if abs(v_sum_parts - v_total) <= 0.05 then
        v_card_amt := round(greatest(v_total - v_cash_amt, 0), 2);
      elsif v_sum_parts > 0 then
        v_cash_amt := round(v_total * (v_cash_amt / v_sum_parts), 2);
        v_card_amt := round(greatest(v_total - v_cash_amt, 0), 2);
      end if;
      if v_payment_method not ilike '%+%' and v_payment_method not ilike '%مشترك%' then
        v_payment_method := 'كاش + شبكة';
      end if;
    elsif v_card_amt > 0 then
      v_cash_amt := 0;
      v_card_amt := v_total;
    elsif v_cash_amt > 0 or v_total = 0 then
      if v_payment_method ilike any (array['%card%', '%visa%', '%pos%', '%network%', '%شبكة%', '%مدى%', '%فيزا%', '%بطاق%'])
         and not (v_payment_method ilike any (array['%cash%', '%كاش%', '%نقد%'])) then
        v_cash_amt := 0;
        v_card_amt := v_total;
      else
        v_cash_amt := v_total;
        v_card_amt := 0;
      end if;
    else
      v_cash_amt := public._sale_cash_amount(v_payment_method, v_total, null);
      v_card_amt := public._sale_card_amount(v_payment_method, v_total, null);
    end if;
  else
    v_cash_amt := public._sale_cash_amount(v_payment_method, v_total, null);
    v_card_amt := public._sale_card_amount(v_payment_method, v_total, null);
  end if;

  v_paid_amt := round(greatest(coalesce(nullif(p->>'paid_amount','')::numeric, v_total), v_total), 2);
  v_change_amt := round(greatest(coalesce(nullif(p->>'change_amount','')::numeric, v_paid_amt - v_total), 0), 2);

  insert into public.branch_invoice_counters (branch_id, last_number)
  values (v_branch.id, 1)
  on conflict (branch_id)
  do update set last_number = public.branch_invoice_counters.last_number + 1
  returning last_number into v_num;

  v_inv := coalesce(nullif(v_branch.code, ''), 'BR') || '-' || lpad(v_num::text, 6, '0');

  insert into public.sales (
    client_id, invoice_number, local_number, branch_id, branch_name, branch_code,
    cashier_id, cashier_name, shift, session_id, payment_method,
    cash_amount, card_amount, paid_amount, change_amount,
    subtotal, discount_amount, discount_percent, vat_rate, vat_amount, total, notes, sold_at
  ) values (
    v_client, v_inv, nullif(p->>'local_number',''), v_branch.id, v_branch.name, v_branch.code,
    v_uid, v_cashier, nullif(p->>'shift',''), v_session,
    v_payment_method,
    v_cash_amt, v_card_amt, v_paid_amt, v_change_amt,
    v_subtotal, v_discount, nullif(p->>'discount_percent','')::numeric,
    coalesce(nullif(p->>'vat_rate','')::numeric, 0), v_vat, v_total, nullif(p->>'notes',''), v_sold
  )
  returning id into v_sale_id;

  for v_item in select value from jsonb_array_elements(p->'items')
  loop
    v_qty   := (v_item->>'qty')::numeric;
    v_price := (v_item->>'unit_price')::numeric;
    v_pid   := nullif(v_item->>'product_id','')::uuid;
    v_vid   := nullif(v_item->>'variant_id','')::uuid;

    if v_qty is null or v_qty <= 0 then
      raise exception 'كمية غير صحيحة في أحد الأصناف';
    end if;

    if v_vid is not null then
      select pr.id, pr.name, pv.label, pv.cost into v_pid, v_pname, v_vlabel, v_cost
        from public.product_variants pv join public.products pr on pr.id = pv.product_id
       where pv.id = v_vid;
    else
      select pr.name, null::text, pr.cost into v_pname, v_vlabel, v_cost
        from public.products pr where pr.id = v_pid;
    end if;

    if v_pname is null then raise exception 'أحد المنتجات غير موجود'; end if;

    v_pname  := coalesce(nullif(trim(v_item->>'product_name'), ''), v_pname);
    v_vlabel := coalesce(nullif(trim(v_item->>'variant_label'), ''), v_vlabel);
    v_is_pkg := coalesce((v_item->>'is_package')::boolean, (v_price = 0), false);

    if v_is_pkg then
      v_price := 0;
      v_cost := 0;
    end if;

    insert into public.sale_items (sale_id, product_id, variant_id, product_name, variant_label, qty, unit_price, unit_cost, line_total, is_package)
    values (v_sale_id, v_pid, v_vid, v_pname, v_vlabel, v_qty, v_price, coalesce(v_cost, 0), round(v_qty * v_price, 2), v_is_pkg);
  end loop;

  return jsonb_build_object('id', v_sale_id, 'invoice_number', v_inv, 'already_exists', false);
end;
$function$;

REVOKE ALL ON FUNCTION public.create_sale(jsonb) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.create_sale(jsonb) TO authenticated;

-- ── 4. تحديث close_shift لحساب مبيعات الكاش والشبكة من المبالغ الجزئية ──────
CREATE OR REPLACE FUNCTION public.close_shift(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_uid uuid := auth.uid();
  v_client uuid := nullif(p->>'client_id','')::uuid;
  v_session uuid := nullif(p->>'session_id','')::uuid;
  v_branch public.branches%rowtype;
  v_existing public.shift_closings%rowtype;
  v_email text;
  v_opened timestamptz := nullif(p->>'opened_at','')::timestamptz;
  v_closed timestamptz := nullif(p->>'closed_at','')::timestamptz;
  v_counted numeric := nullif(p->>'counted_cash','')::numeric;
  v_opening numeric := coalesce(nullif(p->>'opening_cash','')::numeric, 0);
  v_client_count integer := nullif(p->>'client_invoices_count','')::integer;
  v_count integer; v_cash numeric; v_card numeric; v_other numeric;
  v_total numeric; v_disc numeric; v_vat numeric; v_expected_cash numeric;
  v_diff numeric; v_id uuid;
begin
  if v_uid is null then raise exception 'يجب تسجيل الدخول'; end if;
  perform public._assert_branch_allowed(nullif(p->>'branch_id','')::uuid);
  if v_client is null or v_session is null or v_opened is null or v_closed is null then
    raise exception 'بيانات الوردية ناقصة';
  end if;
  if v_closed < v_opened then raise exception 'وقت الإقفال قبل وقت البداية'; end if;
  if v_counted is null or v_counted < 0 then raise exception 'مبلغ الكاش غير صحيح'; end if;
  if v_opening < 0 then raise exception 'الرصيد الافتتاحي غير صحيح'; end if;

  select * into v_existing from public.shift_closings where client_id = v_client or session_id = v_session;
  if found then
    if v_existing.cashier_id <> v_uid then raise exception 'هذه الوردية مسجلة بالفعل'; end if;
    return jsonb_build_object('id', v_existing.id, 'difference', v_existing.difference,
                              'has_mismatch', v_existing.has_mismatch, 'already_exists', true);
  end if;

  select * into v_branch from public.branches where id = nullif(p->>'branch_id','')::uuid and deleted_at is null;
  if not found then raise exception 'الفرع غير موجود'; end if;

  select email into v_email from auth.users where id = v_uid;

  select count(*),
         coalesce(sum(public._sale_cash_amount(payment_method, total, cash_amount)), 0),
         coalesce(sum(public._sale_card_amount(payment_method, total, card_amount)), 0),
         coalesce(sum(greatest(total - public._sale_cash_amount(payment_method, total, cash_amount) - public._sale_card_amount(payment_method, total, card_amount), 0)), 0),
         coalesce(sum(total), 0), coalesce(sum(discount_amount), 0), coalesce(sum(vat_amount), 0)
    into v_count, v_cash, v_card, v_other, v_total, v_disc, v_vat
    from public.sales
   where session_id = v_session and cashier_id = v_uid
     and branch_id = v_branch.id and status = 'completed';

  v_expected_cash := round(v_cash + v_opening, 2);
  v_diff := round(v_counted - v_expected_cash, 2);

  insert into public.shift_closings (
    client_id, session_id, branch_id, branch_name, branch_code, cashier_id, cashier_name, shift,
    opened_at, closed_at, invoices_count, client_invoices_count,
    cash_sales, card_sales, other_sales, total_sales, discounts_total, vat_total,
    opening_cash, expected_cash, counted_cash, difference, has_mismatch, notes
  ) values (
    v_client, v_session, v_branch.id, v_branch.name, v_branch.code, v_uid,
    split_part(coalesce(v_email, ''), '@', 1), nullif(p->>'shift',''),
    v_opened, v_closed, v_count, v_client_count,
    v_cash, v_card, v_other, v_total, v_disc, v_vat,
    v_opening, v_expected_cash, v_counted, v_diff,
    (v_client_count is not null and v_client_count <> v_count),
    nullif(p->>'notes','')
  ) returning id into v_id;

  return jsonb_build_object('id', v_id, 'difference', v_diff,
                            'has_mismatch', (v_client_count is not null and v_client_count <> v_count),
                            'already_exists', false);
end;
$function$;

REVOKE ALL ON FUNCTION public.close_shift(jsonb) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.close_shift(jsonb) TO authenticated;

-- ── 5. تحديث acc_get_sales_summary لحساب الكاش والشبكة بدقة ───────────────────
CREATE OR REPLACE FUNCTION public.acc_get_sales_summary(
  p_from      timestamptz,
  p_to        timestamptz,
  p_branch_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_uid         uuid := auth.uid();
  v_from        timestamptz := coalesce(p_from, date_trunc('month', now()));
  v_to          timestamptz := coalesce(p_to, now());
  v_total_sales numeric := 0;
  v_subtotal    numeric := 0;
  v_discount    numeric := 0;
  v_vat         numeric := 0;
  v_cash_sales  numeric := 0;
  v_card_sales  numeric := 0;
  v_inv_count   bigint  := 0;
  v_exp_total   numeric := 0;
  v_exp_cash    numeric := 0;
  v_total_cost  numeric := 0;
  v_by_branch   jsonb;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'يجب تسجيل الدخول أولاً';
  END IF;
  IF NOT _has_role('accountant', 'owner', 'branch_manager') THEN
    RAISE EXCEPTION 'صلاحية مرفوضة: لا تملك دور محاسب أو مالك';
  END IF;
  IF _has_role('branch_manager') AND NOT _has_role('accountant', 'owner') THEN
    IF p_branch_id IS NULL OR NOT _can_act_for_branch(p_branch_id) THEN
      RAISE EXCEPTION 'مدير الفرع يمكنه عرض مبيعات فرعه فقط';
    END IF;
  END IF;

  SELECT
    coalesce(sum(s.total), 0),
    coalesce(sum(s.subtotal), 0),
    coalesce(sum(s.discount_amount), 0),
    coalesce(sum(s.vat_amount), 0),
    coalesce(sum(public._sale_cash_amount(s.payment_method, s.total, s.cash_amount)), 0),
    coalesce(sum(public._sale_card_amount(s.payment_method, s.total, s.card_amount)), 0),
    count(*)
  INTO
    v_total_sales, v_subtotal, v_discount, v_vat,
    v_cash_sales, v_card_sales, v_inv_count
  FROM public.sales s
  WHERE s.status = 'completed'
    AND s.sold_at >= v_from AND s.sold_at <= v_to
    AND (p_branch_id IS NULL OR s.branch_id = p_branch_id);

  SELECT coalesce(sum(
    CASE
      WHEN (si.is_package = true OR coalesce(si.unit_price, 0) = 0) THEN 0
      ELSE si.qty * coalesce(nullif(si.unit_cost, 0), pv.cost, pr.cost, 0)
    END
  ), 0)
  INTO v_total_cost
  FROM public.sale_items si
  JOIN public.sales s ON s.id = si.sale_id
  LEFT JOIN public.product_variants pv ON pv.id = si.variant_id
  LEFT JOIN public.products pr ON pr.id = si.product_id
  WHERE s.status = 'completed'
    AND s.sold_at >= v_from AND s.sold_at <= v_to
    AND (p_branch_id IS NULL OR s.branch_id = p_branch_id);

  SELECT
    coalesce(sum(ei.total), 0),
    coalesce(sum(ei.total) FILTER (WHERE ei.payment_method = 'cash'), 0)
  INTO v_exp_total, v_exp_cash
  FROM public.expense_invoices ei
  WHERE ei.status IN ('approved', 'posted')
    AND ei.expense_date >= (v_from AT TIME ZONE 'Africa/Cairo')::date
    AND ei.expense_date <= (v_to AT TIME ZONE 'Africa/Cairo')::date
    AND (p_branch_id IS NULL OR ei.branch_id = p_branch_id);

  SELECT coalesce(jsonb_agg(row_data), '[]'::jsonb)
  INTO v_by_branch
  FROM (
    SELECT jsonb_build_object(
      'branch_id',      s.branch_id,
      'branch_name',    coalesce(s.branch_name, b.name, '—'),
      'total_sales',    coalesce(sum(s.total), 0),
      'invoices_count', count(*)
    ) AS row_data
    FROM public.sales s
    LEFT JOIN public.branches b ON b.id = s.branch_id
    WHERE s.status = 'completed'
      AND s.sold_at >= v_from AND s.sold_at <= v_to
      AND (p_branch_id IS NULL OR s.branch_id = p_branch_id)
    GROUP BY s.branch_id, coalesce(s.branch_name, b.name, '—')
    ORDER BY coalesce(sum(s.total), 0) DESC
  ) sub;

  RETURN jsonb_build_object(
    'from',           v_from,
    'to',             v_to,
    'branch_id',      p_branch_id,
    'total_sales',    v_total_sales,
    'gross_sales',    v_subtotal,
    'net_sales',      v_total_sales,
    'total_discount', v_discount,
    'total_vat',      v_vat,
    'cash_sales',     v_cash_sales,
    'card_sales',     v_card_sales,
    'invoices_count', v_inv_count,
    'total_expenses', v_exp_total,
    'cash_expenses',  v_exp_cash,
    'total_cost',     round(v_total_cost, 2),
    'gross_profit',   round(v_total_sales - v_total_cost, 2),
    'profit_margin',  case when v_total_sales > 0 then round((v_total_sales - v_total_cost) / v_total_sales * 100, 1) else 0 end,
    'net_revenue',    (v_total_sales - v_exp_total),
    'by_branch',      v_by_branch
  );
END;
$$;

REVOKE ALL ON FUNCTION public.acc_get_sales_summary(timestamptz, timestamptz, uuid) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.acc_get_sales_summary(timestamptz, timestamptz, uuid) TO authenticated;

-- ── 6. تحديث acc_get_sales_detail لإرجاع cash_amount و card_amount والباقي ────
CREATE OR REPLACE FUNCTION public.acc_get_sales_detail(
  p_from      timestamptz,
  p_to        timestamptz,
  p_branch_id uuid        DEFAULT NULL,
  p_limit     int         DEFAULT 50,
  p_cursor_ts timestamptz DEFAULT NULL,
  p_cursor_id uuid        DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_uid   uuid := auth.uid();
  v_from  timestamptz := coalesce(p_from, date_trunc('month', now()));
  v_to    timestamptz := coalesce(p_to, now());
  v_limit int := least(greatest(coalesce(p_limit, 50), 1), 200);
  v_rows  jsonb;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'يجب تسجيل الدخول أولاً';
  END IF;
  IF NOT _has_role('accountant', 'owner', 'branch_manager') THEN
    RAISE EXCEPTION 'صلاحية مرفوضة: لا تملك دور محاسب أو مالك';
  END IF;
  IF _has_role('branch_manager') AND NOT _has_role('accountant', 'owner') THEN
    IF p_branch_id IS NULL OR NOT _can_act_for_branch(p_branch_id) THEN
      RAISE EXCEPTION 'مدير الفرع يمكنه عرض مبيعات فرعه فقط';
    END IF;
  END IF;

  SELECT jsonb_agg(row_data)
  INTO   v_rows
  FROM (
    SELECT jsonb_build_object(
      'id',              s.id,
      'client_id',       s.client_id,
      'local_number',    s.local_number,
      'invoice_number',  s.invoice_number,
      'branch_id',       s.branch_id,
      'branch_name',     coalesce(s.branch_name, b.name),
      'cashier_id',      s.cashier_id,
      'cashier_name',    s.cashier_name,
      'subtotal',        s.subtotal,
      'discount_amount', s.discount_amount,
      'vat_amount',      s.vat_amount,
      'total',           s.total,
      'status',          s.status,
      'payment_method',  s.payment_method,
      'cash_amount',     public._sale_cash_amount(s.payment_method, s.total, s.cash_amount),
      'card_amount',     public._sale_card_amount(s.payment_method, s.total, s.card_amount),
      'paid_amount',     coalesce(s.paid_amount, s.total),
      'change_amount',   coalesce(s.change_amount, 0),
      'sold_at',         s.sold_at,
      'items', coalesce((
        SELECT jsonb_agg(jsonb_build_object(
          'id',            si.id,
          'product_id',    si.product_id,
          'variant_id',    si.variant_id,
          'product_name',  si.product_name,
          'variant_label', coalesce(si.variant_label, ''),
          'qty',           si.qty,
          'unit_price',    si.unit_price,
          'unit_cost',     si.unit_cost,
          'line_total',    si.line_total,
          'is_package',    coalesce(si.is_package, false)
        ))
        FROM public.sale_items si
        WHERE si.sale_id = s.id
      ), '[]'::jsonb)
    ) AS row_data
    FROM public.sales s
    LEFT JOIN public.branches b ON b.id = s.branch_id
    WHERE s.status = 'completed'
      AND s.sold_at >= v_from AND s.sold_at <= v_to
      AND (p_branch_id IS NULL OR s.branch_id = p_branch_id)
      AND (
        p_cursor_ts IS NULL
        OR (s.sold_at, s.id) < (p_cursor_ts, p_cursor_id)
      )
    ORDER BY s.sold_at DESC, s.id DESC
    LIMIT v_limit
  ) sub;

  RETURN jsonb_build_object(
    'items', coalesce(v_rows, '[]'::jsonb),
    'limit', v_limit
  );
END;
$$;

REVOKE ALL ON FUNCTION public.acc_get_sales_detail(timestamptz, timestamptz, uuid, int, timestamptz, uuid) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.acc_get_sales_detail(timestamptz, timestamptz, uuid, int, timestamptz, uuid) TO authenticated;

-- ── 7. تحديث acc_get_closings و acc_get_closings_dashboard ───────────────────
CREATE OR REPLACE FUNCTION public.acc_get_closings(
  p_from      timestamptz,
  p_to        timestamptz,
  p_branch_id uuid        DEFAULT NULL,
  p_limit     int         DEFAULT 50,
  p_cursor_ts timestamptz DEFAULT NULL,
  p_cursor_id uuid        DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_uid   uuid := auth.uid();
  v_from  timestamptz := coalesce(p_from, date_trunc('month', now()));
  v_to    timestamptz := coalesce(p_to, now());
  v_limit int := least(greatest(coalesce(p_limit, 50), 1), 200);
  v_rows  jsonb;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'يجب تسجيل الدخول أولاً';
  END IF;
  IF NOT _has_role('accountant', 'owner', 'branch_manager') THEN
    RAISE EXCEPTION 'صلاحية مرفوضة';
  END IF;
  IF _has_role('branch_manager') AND NOT _has_role('accountant', 'owner') THEN
    IF p_branch_id IS NULL OR NOT _can_act_for_branch(p_branch_id) THEN
      RAISE EXCEPTION 'مدير الفرع يمكنه عرض إقفالات فرعه فقط';
    END IF;
  END IF;

  SELECT jsonb_agg(row_data)
  INTO   v_rows
  FROM (
    SELECT
      jsonb_build_object(
        'id',              sc.id,
        'branch_id',       sc.branch_id,
        'branch_name',     coalesce(b.name, '—'),
        'cashier_id',      sc.cashier_id,
        'cashier_name',    coalesce(p.full_name, split_part(u.email, '@', 1), '—'),
        'shift',           coalesce(sc.shift, 'الوردية الأولى'),
        'opening_cash',    coalesce(sc.opening_cash, 0),
        'counted_cash',    coalesce(sc.counted_cash, 0),
        'total_sales',     coalesce(
                             NULLIF(sc.total_sales, 0),
                             (SELECT coalesce(sum(s.total), 0)
                              FROM public.sales s
                              WHERE (s.session_id = sc.session_id
                                     OR (s.cashier_id = sc.cashier_id
                                         AND sc.opened_at IS NOT NULL AND sc.closed_at IS NOT NULL
                                         AND s.created_at BETWEEN sc.opened_at AND sc.closed_at
                                         AND (sc.branch_id IS NULL OR s.branch_id = sc.branch_id)))
                                AND s.status = 'completed'),
                             0
                           ),
        'cash_sales',      (SELECT coalesce(sum(public._sale_cash_amount(s.payment_method, s.total, s.cash_amount)), 0)
                            FROM public.sales s
                            WHERE (s.session_id = sc.session_id
                                   OR (s.cashier_id = sc.cashier_id
                                       AND sc.opened_at IS NOT NULL AND sc.closed_at IS NOT NULL
                                       AND s.created_at BETWEEN sc.opened_at AND sc.closed_at
                                       AND (sc.branch_id IS NULL OR s.branch_id = sc.branch_id)))
                              AND s.status = 'completed'),
        'card_sales',      (SELECT coalesce(sum(public._sale_card_amount(s.payment_method, s.total, s.card_amount)), 0)
                            FROM public.sales s
                            WHERE (s.session_id = sc.session_id
                                   OR (s.cashier_id = sc.cashier_id
                                       AND sc.opened_at IS NOT NULL AND sc.closed_at IS NOT NULL
                                       AND s.created_at BETWEEN sc.opened_at AND sc.closed_at
                                       AND (sc.branch_id IS NULL OR s.branch_id = sc.branch_id)))
                              AND s.status = 'completed'),
        'other_sales',     coalesce(sc.other_sales, 0),
        'invoices_count',  coalesce(
                             NULLIF(sc.invoices_count, 0),
                             (SELECT count(*)
                              FROM public.sales s
                              WHERE (s.session_id = sc.session_id
                                     OR (s.cashier_id = sc.cashier_id
                                         AND sc.opened_at IS NOT NULL AND sc.closed_at IS NOT NULL
                                         AND s.created_at BETWEEN sc.opened_at AND sc.closed_at
                                         AND (sc.branch_id IS NULL OR s.branch_id = sc.branch_id)))
                                AND s.status = 'completed'),
                             0
                           ),
        'expected_cash',   round(
                             coalesce(sc.opening_cash, 0) +
                             (SELECT coalesce(sum(public._sale_cash_amount(s.payment_method, s.total, s.cash_amount)), 0)
                              FROM public.sales s
                              WHERE (s.session_id = sc.session_id
                                     OR (s.cashier_id = sc.cashier_id
                                         AND sc.opened_at IS NOT NULL AND sc.closed_at IS NOT NULL
                                         AND s.created_at BETWEEN sc.opened_at AND sc.closed_at
                                         AND (sc.branch_id IS NULL OR s.branch_id = sc.branch_id)))
                                AND s.status = 'completed'),
                             2
                           ),
        'difference',      round(
                             coalesce(sc.counted_cash, 0) -
                             (
                               coalesce(sc.opening_cash, 0) +
                               (SELECT coalesce(sum(public._sale_cash_amount(s.payment_method, s.total, s.cash_amount)), 0)
                                FROM public.sales s
                                WHERE (s.session_id = sc.session_id
                                       OR (s.cashier_id = sc.cashier_id
                                           AND sc.opened_at IS NOT NULL AND sc.closed_at IS NOT NULL
                                           AND s.created_at BETWEEN sc.opened_at AND sc.closed_at
                                           AND (sc.branch_id IS NULL OR s.branch_id = sc.branch_id)))
                                  AND s.status = 'completed')
                             ),
                             2
                           ),
        'has_mismatch',    sc.has_mismatch,
        'opened_at',       sc.opened_at,
        'closed_at',       sc.closed_at,
        'notes',           sc.notes,
        'review', CASE
          WHEN cr.id IS NOT NULL THEN jsonb_build_object(
            'id',                   cr.id,
            'original_difference',  cr.original_difference,
            'reviewed_difference',  cr.reviewed_difference,
            'review_reason',        cr.review_reason,
            'accountant_notes',     cr.accountant_notes,
            'reviewed_at',          cr.reviewed_at,
            'deduction_request_id', cr.deduction_request_id,
            'deduction_status',     dbr.status
          )
          ELSE NULL
        END
      ) AS row_data
    FROM public.shift_closings sc
    LEFT JOIN public.branches b ON b.id = sc.branch_id
    LEFT JOIN auth.users u ON u.id = sc.cashier_id
    LEFT JOIN public.profiles p ON p.id = sc.cashier_id
    LEFT JOIN public.closing_reviews cr ON cr.closing_id = sc.id
    LEFT JOIN public.deduction_bonus_requests dbr ON dbr.id = cr.deduction_request_id
    WHERE sc.closed_at >= v_from AND sc.closed_at <= v_to
      AND (p_branch_id IS NULL OR sc.branch_id = p_branch_id)
      AND (
        p_cursor_ts IS NULL
        OR (sc.closed_at, sc.id) < (p_cursor_ts, p_cursor_id)
      )
    ORDER BY sc.closed_at DESC, sc.id DESC
    LIMIT v_limit
  ) sub;

  RETURN jsonb_build_object(
    'items', coalesce(v_rows, '[]'::jsonb),
    'limit', v_limit
  );
END;
$$;

REVOKE ALL ON FUNCTION public.acc_get_closings(timestamptz, timestamptz, uuid, int, timestamptz, uuid) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.acc_get_closings(timestamptz, timestamptz, uuid, int, timestamptz, uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.acc_get_closings_dashboard(
  p_from      timestamptz,
  p_to        timestamptz,
  p_branch_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_uid  uuid := auth.uid();
  v_from timestamptz := coalesce(p_from, date_trunc('month', now()));
  v_to   timestamptz := coalesce(p_to, now());
  v_rows jsonb;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'يجب تسجيل الدخول أولاً';
  END IF;
  IF NOT _has_role('accountant', 'owner', 'branch_manager') THEN
    RAISE EXCEPTION 'صلاحية مرفوضة';
  END IF;

  SELECT jsonb_agg(row_data)
  INTO   v_rows
  FROM (
    SELECT jsonb_build_object(
      'id',                  sc.id,
      'branch_name',         coalesce(b.name, '—'),
      'cashier_name',        coalesce(p.full_name, split_part(u.email, '@', 1), '—'),
      'shift',               coalesce(sc.shift, 'الوردية الأولى'),
      'total_sales',         (SELECT coalesce(sum(s.total), 0)
                              FROM public.sales s
                              WHERE (s.session_id = sc.session_id
                                     OR (s.cashier_id = sc.cashier_id
                                         AND sc.opened_at IS NOT NULL AND sc.closed_at IS NOT NULL
                                         AND s.created_at BETWEEN sc.opened_at AND sc.closed_at
                                         AND (sc.branch_id IS NULL OR s.branch_id = sc.branch_id)))
                                AND s.status = 'completed'),
      'difference',          round(
                               coalesce(sc.counted_cash, 0) - (
                                 coalesce(sc.opening_cash, 0) +
                                 (SELECT coalesce(sum(public._sale_cash_amount(s.payment_method, s.total, s.cash_amount)), 0)
                                  FROM public.sales s
                                  WHERE (s.session_id = sc.session_id
                                         OR (s.cashier_id = sc.cashier_id
                                             AND sc.opened_at IS NOT NULL AND sc.closed_at IS NOT NULL
                                             AND s.created_at BETWEEN sc.opened_at AND sc.closed_at
                                             AND (sc.branch_id IS NULL OR s.branch_id = sc.branch_id)))
                                    AND s.status = 'completed')
                               ), 2
                             ),
      'closed_at',           sc.closed_at,
      'has_mismatch',        sc.has_mismatch,
      'is_reviewed',         (cr.id IS NOT NULL)
    ) AS row_data
    FROM public.shift_closings sc
    LEFT JOIN public.branches b ON b.id = sc.branch_id
    LEFT JOIN auth.users u ON u.id = sc.cashier_id
    LEFT JOIN public.profiles p ON p.id = sc.cashier_id
    LEFT JOIN public.closing_reviews cr ON cr.closing_id = sc.id
    WHERE sc.closed_at >= v_from AND sc.closed_at <= v_to
      AND (p_branch_id IS NULL OR sc.branch_id = p_branch_id)
    ORDER BY sc.closed_at DESC
    LIMIT 20
  ) sub;

  RETURN coalesce(v_rows, '[]'::jsonb);
END;
$$;

REVOKE ALL ON FUNCTION public.acc_get_closings_dashboard(timestamptz, timestamptz, uuid) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.acc_get_closings_dashboard(timestamptz, timestamptz, uuid) TO authenticated;

-- ── 8. تحديث التقرير المالي الشامل acc_get_comprehensive_financial_report ─────
CREATE OR REPLACE FUNCTION public.acc_get_comprehensive_financial_report(
  p_from      timestamptz,
  p_to        timestamptz,
  p_branch_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_from timestamptz := coalesce(p_from, date_trunc('month', now()));
  v_to timestamptz := coalesce(p_to, now());
  v_branch_name text := 'الشركة كاملة — جميع الفروع';
  v_sales_count int := 0; v_sales_subtot numeric := 0; v_sales_tax numeric := 0;
  v_sales_total numeric := 0; v_cash_sales numeric := 0; v_card_sales numeric := 0;
  v_exp_count int := 0; v_exp_total numeric := 0; v_exp_by_cat jsonb := '[]'::jsonb;
  v_pur_count int := 0; v_pur_total numeric := 0; v_bo_count int := 0; v_bo_total numeric := 0;
  v_surplus_total numeric := 0; v_shortage_total numeric := 0; v_closings_count int := 0;
BEGIN
  IF v_uid IS NULL OR NOT _has_role('accountant', 'owner', 'branch_manager') THEN
    RAISE EXCEPTION 'صلاحية مرفوضة';
  END IF;
  IF p_branch_id IS NOT NULL THEN
    SELECT name INTO v_branch_name FROM public.branches WHERE id = p_branch_id;
  END IF;

  SELECT
    count(*),
    coalesce(sum(subtotal), 0),
    coalesce(sum(vat_amount), 0),
    coalesce(sum(total), 0),
    coalesce(sum(public._sale_cash_amount(payment_method, total, cash_amount)), 0),
    coalesce(sum(public._sale_card_amount(payment_method, total, card_amount)), 0)
  INTO v_sales_count, v_sales_subtot, v_sales_tax, v_sales_total, v_cash_sales, v_card_sales
  FROM public.sales
  WHERE sold_at >= v_from AND sold_at <= v_to
    AND (p_branch_id IS NULL OR branch_id = p_branch_id)
    AND status = 'completed';

  SELECT count(*), coalesce(sum(total), 0) INTO v_exp_count, v_exp_total
  FROM public.expense_invoices
  WHERE status IN ('approved', 'posted')
    AND expense_date >= (v_from AT TIME ZONE 'Africa/Cairo')::date
    AND expense_date <= (v_to AT TIME ZONE 'Africa/Cairo')::date
    AND (p_branch_id IS NULL OR branch_id = p_branch_id);

  SELECT coalesce(jsonb_agg(jsonb_build_object('category', category, 'total', category_total)), '[]'::jsonb)
  INTO v_exp_by_cat
  FROM (
    SELECT category, sum(total) AS category_total
    FROM public.expense_invoices
    WHERE status IN ('approved', 'posted')
      AND expense_date >= (v_from AT TIME ZONE 'Africa/Cairo')::date
      AND expense_date <= (v_to AT TIME ZONE 'Africa/Cairo')::date
      AND (p_branch_id IS NULL OR branch_id = p_branch_id)
    GROUP BY category ORDER BY category_total DESC
  ) categories;

  SELECT count(DISTINCT so.id), coalesce(sum(coalesce(sol.qty_approved, sol.qty_received, sol.qty_requested, 0) * coalesce(sol.unit_cost, 0)), 0)
  INTO v_pur_count, v_pur_total
  FROM public.supply_orders so JOIN public.supply_order_lines sol ON sol.order_id = so.id
  WHERE so.created_at >= v_from AND so.created_at <= v_to AND so.status IN ('approved', 'received');

  SELECT count(DISTINCT bo.id), coalesce(sum(coalesce(bol.qty_approved, bol.qty_requested, 0) * coalesce(ii.avg_cost, 0)), 0)
  INTO v_bo_count, v_bo_total
  FROM public.branch_orders bo JOIN public.branch_order_lines bol ON bol.order_id = bo.id
  LEFT JOIN public.inventory_items ii ON ii.id = bol.item_id
  WHERE bo.created_at >= v_from AND bo.created_at <= v_to
    AND (p_branch_id IS NULL OR bo.branch_id = p_branch_id)
    AND bo.status IN ('approved', 'delivered', 'received', 'fulfilled', 'closed');

  SELECT count(*),
    coalesce(sum(CASE WHEN difference > 0 THEN difference ELSE 0 END), 0),
    coalesce(sum(CASE WHEN difference < 0 THEN abs(difference) ELSE 0 END), 0)
  INTO v_closings_count, v_surplus_total, v_shortage_total
  FROM public.shift_closings
  WHERE closed_at >= v_from AND closed_at <= v_to AND (p_branch_id IS NULL OR branch_id = p_branch_id);

  RETURN jsonb_build_object(
    'period', jsonb_build_object('from', v_from, 'to', v_to),
    'branch', jsonb_build_object('id', p_branch_id, 'name', v_branch_name),
    'branch_id', p_branch_id,
    'branch_name', v_branch_name,
    'sales', jsonb_build_object(
      'count', v_sales_count,
      'subtotal', round(v_sales_subtot, 2),
      'tax', round(v_sales_tax, 2),
      'vat_amount', round(v_sales_tax, 2),
      'total', round(v_sales_total, 2),
      'cash', round(v_cash_sales, 2),
      'card', round(v_card_sales, 2)
    ),
    'expenses', jsonb_build_object('count', v_exp_count, 'total', round(v_exp_total, 2), 'by_category', v_exp_by_cat),
    'purchases', jsonb_build_object('count', v_pur_count, 'total', round(v_pur_total, 2)),
    'branch_orders', jsonb_build_object('count', v_bo_count, 'total', round(v_bo_total, 2)),
    'branch_warehouse_orders', jsonb_build_object('count', v_bo_count, 'total', round(v_bo_total, 2)),
    'closings', jsonb_build_object('count', v_closings_count, 'surplus', round(v_surplus_total, 2), 'shortage', round(v_shortage_total, 2), 'net_diff', round(v_surplus_total - v_shortage_total, 2)),
    'net_profit', round((v_sales_total + v_surplus_total) - (v_exp_total + (CASE WHEN p_branch_id IS NULL THEN v_pur_total ELSE v_bo_total END)), 2)
  );
END;
$$;

REVOKE ALL ON FUNCTION public.acc_get_comprehensive_financial_report(timestamptz, timestamptz, uuid) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.acc_get_comprehensive_financial_report(timestamptz, timestamptz, uuid) TO authenticated;

-- ── 9. تحديث get_branch_sales_summary و get_sale_details للتوافق التام ─────────
CREATE OR REPLACE FUNCTION public.get_branch_sales_summary(
  p_branch_id uuid DEFAULT NULL,
  p_from      date  DEFAULT NULL,
  p_to        date  DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_result   jsonb;
  v_rows     jsonb;
  v_branches jsonb;
BEGIN
  SELECT jsonb_build_object(
    'total_sales',    COALESCE(SUM(s.total), 0),
    'count',          COUNT(*),
    'cash_total',     COALESCE(SUM(public._sale_cash_amount(s.payment_method, s.total, s.cash_amount)), 0),
    'card_total',     COALESCE(SUM(public._sale_card_amount(s.payment_method, s.total, s.card_amount)), 0),
    'delivery_total', COALESCE(SUM(GREATEST(s.total - public._sale_cash_amount(s.payment_method, s.total, s.cash_amount) - public._sale_card_amount(s.payment_method, s.total, s.card_amount), 0)), 0),
    'avg_basket',     ROUND(COALESCE(AVG(s.total), 0), 2),
    'vat_total',      COALESCE(SUM(s.vat_amount), 0),
    'discount_total', COALESCE(SUM(s.discount_amount), 0)
  )
  INTO v_result
  FROM public.sales s
  WHERE (s.status IS NULL OR s.status IN ('completed', 'paid'))
    AND (p_branch_id IS NULL OR s.branch_id = p_branch_id)
    AND (p_from IS NULL OR s.sold_at::date >= p_from)
    AND (p_to   IS NULL OR s.sold_at::date <= p_to);

  SELECT COALESCE(jsonb_agg(row_data ORDER BY (row_data->>'sold_at') DESC), '[]'::jsonb)
  INTO v_rows
  FROM (
    SELECT jsonb_build_object(
      'id',             s.id,
      'invoice_number', s.invoice_number,
      'branch_id',      s.branch_id,
      'branch_name',    COALESCE(s.branch_name, b.name, 'فرع رئيسي'),
      'cashier_name',   COALESCE(s.cashier_name, 'كاشير'),
      'payment_method', s.payment_method,
      'cash_amount',    public._sale_cash_amount(s.payment_method, s.total, s.cash_amount),
      'card_amount',    public._sale_card_amount(s.payment_method, s.total, s.card_amount),
      'total',          s.total,
      'sold_at',        s.sold_at
    ) AS row_data
    FROM public.sales s
    LEFT JOIN public.branches b ON b.id = s.branch_id
    WHERE (s.status IS NULL OR s.status IN ('completed', 'paid'))
      AND (p_branch_id IS NULL OR s.branch_id = p_branch_id)
      AND (p_from IS NULL OR s.sold_at::date >= p_from)
      AND (p_to   IS NULL OR s.sold_at::date <= p_to)
    ORDER BY s.sold_at DESC
    LIMIT 50
  ) sub;

  SELECT COALESCE(jsonb_agg(jsonb_build_object(
    'branch_id',      sub.branch_id,
    'branch_name',    sub.branch_name,
    'total_sales',    sub.total_sales,
    'count',          sub.order_count,
    'cash_total',     sub.cash_total,
    'card_total',     sub.card_total,
    'delivery_total', sub.delivery_total
  ) ORDER BY sub.total_sales DESC), '[]'::jsonb)
  INTO v_branches
  FROM (
    SELECT
      s.branch_id,
      COALESCE(s.branch_name, b.name, 'فرع') AS branch_name,
      COALESCE(SUM(s.total), 0) AS total_sales,
      COUNT(*) AS order_count,
      COALESCE(SUM(public._sale_cash_amount(s.payment_method, s.total, s.cash_amount)), 0) AS cash_total,
      COALESCE(SUM(public._sale_card_amount(s.payment_method, s.total, s.card_amount)), 0) AS card_total,
      COALESCE(SUM(GREATEST(s.total - public._sale_cash_amount(s.payment_method, s.total, s.cash_amount) - public._sale_card_amount(s.payment_method, s.total, s.card_amount), 0)), 0) AS delivery_total
    FROM public.sales s
    LEFT JOIN public.branches b ON b.id = s.branch_id
    WHERE (s.status IS NULL OR s.status IN ('completed', 'paid'))
      AND (p_from IS NULL OR s.sold_at::date >= p_from)
      AND (p_to   IS NULL OR s.sold_at::date <= p_to)
    GROUP BY s.branch_id, COALESCE(s.branch_name, b.name, 'فرع')
  ) sub;

  RETURN jsonb_build_object(
    'summary',   COALESCE(v_result, '{}'::jsonb),
    'recent',    COALESCE(v_rows, '[]'::jsonb),
    'by_branch', COALESCE(v_branches, '[]'::jsonb)
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.get_branch_sales_summary(uuid, date, date) TO authenticated, anon;

CREATE OR REPLACE FUNCTION public.get_sale_details(p_sale_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_sale record;
  v_items jsonb;
BEGIN
  SELECT s.*, coalesce(s.branch_name, b.name, 'فرع') as b_name
  INTO v_sale
  FROM public.sales s
  LEFT JOIN public.branches b ON b.id = s.branch_id
  WHERE s.id = p_sale_id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('error', 'الفاتورة غير موجودة');
  END IF;

  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'id',            si.id,
    'product_name',  si.product_name,
    'variant_label', si.variant_label,
    'qty',           si.qty,
    'unit_price',    si.unit_price,
    'line_total',    si.line_total
  )), '[]'::jsonb)
  INTO v_items
  FROM public.sale_items si
  WHERE si.sale_id = p_sale_id;

  RETURN jsonb_build_object(
    'id',             v_sale.id,
    'invoice_number', v_sale.invoice_number,
    'branch_id',      v_sale.branch_id,
    'branch_name',    v_sale.b_name,
    'cashier_name',   v_sale.cashier_name,
    'payment_method', v_sale.payment_method,
    'cash_amount',    public._sale_cash_amount(v_sale.payment_method, v_sale.total, v_sale.cash_amount),
    'card_amount',    public._sale_card_amount(v_sale.payment_method, v_sale.total, v_sale.card_amount),
    'paid_amount',    coalesce(v_sale.paid_amount, v_sale.total),
    'change_amount',  coalesce(v_sale.change_amount, 0),
    'subtotal',       v_sale.subtotal,
    'discount_amount',v_sale.discount_amount,
    'vat_amount',     v_sale.vat_amount,
    'total',          v_sale.total,
    'sold_at',        v_sale.sold_at,
    'status',         v_sale.status,
    'notes',          v_sale.notes,
    'items',          v_items
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_sale_details(uuid) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.get_sale_details(uuid) TO authenticated;

NOTIFY pgrst, 'reload schema';

COMMIT;
