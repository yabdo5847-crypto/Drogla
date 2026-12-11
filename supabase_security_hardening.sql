-- ══════════════════════════════════════════════════════════════════════════
-- DROGLA STREETWEAR — SUPABASE DATABASE SECURITY & RLS HARDENING (UPDATED)
-- ══════════════════════════════════════════════════════════════════════════

-- 1. التأكد من وجود الأعمدة المطلوبة في الجداول
ALTER TABLE IF EXISTS public.products ADD COLUMN IF NOT EXISTS active BOOLEAN DEFAULT true;
ALTER TABLE IF EXISTS public.categories ADD COLUMN IF NOT EXISTS active BOOLEAN DEFAULT true;
ALTER TABLE IF EXISTS public.shipping_rates ADD COLUMN IF NOT EXISTS active BOOLEAN DEFAULT true;
ALTER TABLE IF EXISTS public.order_items ADD COLUMN IF NOT EXISTS size TEXT;
ALTER TABLE IF EXISTS public.order_items ADD COLUMN IF NOT EXISTS color TEXT;

-- 2. إنشاء جدول الأدمن (admin_users)
CREATE TABLE IF NOT EXISTS public.admin_users (
    id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
    email TEXT UNIQUE,
    role TEXT NOT NULL DEFAULT 'admin',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 3. دالة التحقق من صلاحية الأدمن من خلال الـ Database
CREATE OR REPLACE FUNCTION public.is_admin()
RETURNS BOOLEAN
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
STABLE
AS $$
    SELECT EXISTS (
        SELECT 1 FROM public.admin_users
        WHERE id = auth.uid()
    ) OR (
        auth.jwt() -> 'app_metadata' ->> 'role' = 'admin'
    );
$$;

-- ══════════════════════════════════════════════════════════════════════════
-- 4. تفعيل الحماية المشددة (Row Level Security - RLS) على جميع الجداول
-- ══════════════════════════════════════════════════════════════════════════

ALTER TABLE IF EXISTS public.products ENABLE ROW LEVEL SECURITY;
ALTER TABLE IF EXISTS public.categories ENABLE ROW LEVEL SECURITY;
ALTER TABLE IF EXISTS public.shipping_rates ENABLE ROW LEVEL SECURITY;
ALTER TABLE IF EXISTS public.store_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE IF EXISTS public.orders ENABLE ROW LEVEL SECURITY;
ALTER TABLE IF EXISTS public.order_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE IF EXISTS public.admin_users ENABLE ROW LEVEL SECURITY;

-- ══════════════════════════════════════════════════════════════════════════
-- 5. تنظيف السياسات القديمة
-- ══════════════════════════════════════════════════════════════════════════

-- Products
DROP POLICY IF EXISTS "Public can view active products" ON public.products;
DROP POLICY IF EXISTS "Admins have full access to products" ON public.products;
DROP POLICY IF EXISTS "Allow all for products" ON public.products;
DROP POLICY IF EXISTS "Allow select for products" ON public.products;

-- Categories
DROP POLICY IF EXISTS "Public can view active categories" ON public.categories;
DROP POLICY IF EXISTS "Admins have full access to categories" ON public.categories;
DROP POLICY IF EXISTS "Allow all for categories" ON public.categories;

-- Shipping Rates
DROP POLICY IF EXISTS "Public can view active shipping rates" ON public.shipping_rates;
DROP POLICY IF EXISTS "Admins have full access to shipping rates" ON public.shipping_rates;
DROP POLICY IF EXISTS "Allow all for shipping_rates" ON public.shipping_rates;

-- Store Settings
DROP POLICY IF EXISTS "Public can view store settings" ON public.store_settings;
DROP POLICY IF EXISTS "Admins have full access to store settings" ON public.store_settings;
DROP POLICY IF EXISTS "Allow all for store_settings" ON public.store_settings;

-- Orders
DROP POLICY IF EXISTS "Public can create orders" ON public.orders;
DROP POLICY IF EXISTS "Admins have full access to orders" ON public.orders;
DROP POLICY IF EXISTS "Allow all for orders" ON public.orders;

-- Order Items
DROP POLICY IF EXISTS "Public can create order items" ON public.order_items;
DROP POLICY IF EXISTS "Admins have full access to order items" ON public.order_items;
DROP POLICY IF EXISTS "Allow all for order_items" ON public.order_items;

-- Admin Users
DROP POLICY IF EXISTS "Admins can view admin_users" ON public.admin_users;

-- ══════════════════════════════════════════════════════════════════════════
-- 6. تطبيق السياسات الأمنية المحددة بدقة
-- ══════════════════════════════════════════════════════════════════════════

-- ── PRODUCTS ──
CREATE POLICY "Public can view active products"
ON public.products
FOR SELECT
TO anon, authenticated
USING (COALESCE(active, true) = true OR public.is_admin());

CREATE POLICY "Admins have full access to products"
ON public.products
FOR ALL
TO authenticated
USING (public.is_admin())
WITH CHECK (public.is_admin());


-- ── CATEGORIES ──
CREATE POLICY "Public can view active categories"
ON public.categories
FOR SELECT
TO anon, authenticated
USING (COALESCE(active, true) = true OR public.is_admin());

CREATE POLICY "Admins have full access to categories"
ON public.categories
FOR ALL
TO authenticated
USING (public.is_admin())
WITH CHECK (public.is_admin());


-- ── SHIPPING RATES ──
CREATE POLICY "Public can view active shipping rates"
ON public.shipping_rates
FOR SELECT
TO anon, authenticated
USING (COALESCE(active, true) = true OR public.is_admin());

CREATE POLICY "Admins have full access to shipping rates"
ON public.shipping_rates
FOR ALL
TO authenticated
USING (public.is_admin())
WITH CHECK (public.is_admin());


-- ── STORE SETTINGS ──
CREATE POLICY "Public can view store settings"
ON public.store_settings
FOR SELECT
TO anon, authenticated
USING (id = 1);

CREATE POLICY "Admins have full access to store settings"
ON public.store_settings
FOR ALL
TO authenticated
USING (public.is_admin())
WITH CHECK (public.is_admin());


-- ── ORDERS ──
DROP POLICY IF EXISTS "Public can create orders" ON public.orders;
DROP POLICY IF EXISTS "Public can insert orders" ON public.orders;
DROP POLICY IF EXISTS "Public can select orders" ON public.orders;
DROP POLICY IF EXISTS "Admins have full access to orders" ON public.orders;
DROP POLICY IF EXISTS "Allow all for orders" ON public.orders;

-- Orders and order_items are readable/modifiable ONLY by verified admins.
-- Guests create orders exclusively through the server-side SECURITY DEFINER RPC `create_order`.
CREATE POLICY "Admins have full access to orders"
ON public.orders
FOR ALL
TO authenticated
USING (public.is_admin())
WITH CHECK (public.is_admin());


-- ── ORDER ITEMS ──
DROP POLICY IF EXISTS "Public can create order items" ON public.order_items;
DROP POLICY IF EXISTS "Public can insert order items" ON public.order_items;
DROP POLICY IF EXISTS "Public can select order items" ON public.order_items;
DROP POLICY IF EXISTS "Admins have full access to order items" ON public.order_items;
DROP POLICY IF EXISTS "Allow all for order_items" ON public.order_items;

CREATE POLICY "Admins have full access to order items"
ON public.order_items
FOR ALL
TO authenticated
USING (public.is_admin())
WITH CHECK (public.is_admin());


-- ── SECURE SERVER-SIDE ORDER CREATION RPC ──
-- Computes authoritative product prices, active checks, bundle discounts, and shipping fees on the server.
DROP FUNCTION IF EXISTS public.create_order(TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, JSONB);

CREATE OR REPLACE FUNCTION public.create_order(
    p_customer_name TEXT,
    p_email TEXT,
    p_phone TEXT,
    p_governorate TEXT,
    p_address TEXT,
    p_payment_method TEXT DEFAULT 'Cash on Delivery',
    p_sender_phone TEXT DEFAULT '',
    p_proof_path TEXT DEFAULT '',
    p_items JSONB DEFAULT '[]'::JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_item JSONB;
    v_product RECORD;
    v_size_obj JSONB;
    v_unit_price NUMERIC;
    v_qty INTEGER;
    v_size_label TEXT;
    v_color_label TEXT;
    v_subtotal NUMERIC := 0;
    v_total_qty INTEGER := 0;
    v_target_price NUMERIC := 0;
    v_discount NUMERIC := 0;
    v_after_discount NUMERIC := 0;
    v_shipping_cost NUMERIC := 0;
    v_grand_total NUMERIC := 0;
    v_items_meta TEXT := '';
    v_verified_items JSONB := '[]'::JSONB;
    v_clean_proof TEXT := '';
    v_full_address TEXT := '';
    v_order_row RECORD;
    v_item_row JSONB;
BEGIN
    IF COALESCE(TRIM(p_customer_name), '') = ''
       OR COALESCE(TRIM(p_email), '') = ''
       OR COALESCE(TRIM(p_phone), '') = ''
       OR COALESCE(TRIM(p_governorate), '') = ''
       OR COALESCE(TRIM(p_address), '') = '' THEN
        RAISE EXCEPTION 'Missing required customer or delivery fields.';
    END IF;

    IF p_items IS NULL OR jsonb_typeof(p_items) <> 'array' OR jsonb_array_length(p_items) = 0 THEN
        RAISE EXCEPTION 'Cart cannot be empty.';
    END IF;

    IF jsonb_array_length(p_items) > 50 THEN
        RAISE EXCEPTION 'Too many line items in a single order.';
    END IF;

    -- Look up authoritative shipping rate for selected governorate
    SELECT cost INTO v_shipping_cost
    FROM public.shipping_rates
    WHERE LOWER(TRIM(governorate)) = LOWER(TRIM(p_governorate))
      AND COALESCE(active, true) = true
    LIMIT 1;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Invalid or inactive shipping governorate: %', p_governorate;
    END IF;

    -- Verify every cart item against authoritative catalog prices
    FOR v_item IN SELECT * FROM jsonb_array_elements(p_items)
    LOOP
        SELECT * INTO v_product
        FROM public.products
        WHERE id::TEXT = TRIM(COALESCE(v_item->>'product_id', ''))
        LIMIT 1;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Product not found.';
        END IF;

        IF COALESCE(v_product.active, true) = false THEN
            RAISE EXCEPTION 'Product "%" is currently unavailable.', v_product.name;
        END IF;

        v_qty := LEAST(50, GREATEST(1, COALESCE((v_item->>'quantity')::INTEGER, 1)));
        v_size_label := LEFT(TRIM(COALESCE(v_item->>'size', 'Standard')), 20);
        v_color_label := LEFT(TRIM(COALESCE(v_item->>'color', '')), 30);
        v_unit_price := GREATEST(0, COALESCE(v_product.price::NUMERIC, 0));

        -- Check if specific size has a custom authoritative price
        IF v_product.sizes IS NOT NULL AND jsonb_typeof(v_product.sizes::JSONB) = 'array' THEN
            FOR v_size_obj IN SELECT * FROM jsonb_array_elements(v_product.sizes::JSONB)
            LOOP
                IF LOWER(TRIM(COALESCE(v_size_obj->>'label', ''))) = LOWER(v_size_label)
                   AND (v_size_obj->>'price') IS NOT NULL
                   AND (v_size_obj->>'price') <> '' THEN
                    v_unit_price := GREATEST(0, (v_size_obj->>'price')::NUMERIC);
                    EXIT;
                END IF;
            END LOOP;
        END IF;

        v_subtotal := v_subtotal + (v_unit_price * v_qty);
        v_total_qty := v_total_qty + v_qty;

        IF v_items_meta <> '' THEN
            v_items_meta := v_items_meta || ' ;; ';
        END IF;
        v_items_meta := v_items_meta || format(
            '%s | Size: %s | Color: %s | Qty: %s | Price: %s',
            v_product.name,
            v_size_label,
            CASE WHEN v_color_label <> '' THEN v_color_label ELSE 'Standard' END,
            v_qty,
            ROUND(v_unit_price, 2)
        );

        v_verified_items := v_verified_items || jsonb_build_array(jsonb_build_object(
            'product_id', v_product.id,
            'product_name', v_product.name,
            'quantity', v_qty,
            'price', ROUND(v_unit_price, 2),
            'size', v_size_label,
            'color', CASE WHEN v_color_label <> '' THEN v_color_label ELSE 'Standard' END
        ));
    END LOOP;

    -- Authoritative bundle discount calculation
    v_target_price := v_subtotal;
    IF v_total_qty = 2 THEN
        v_target_price := 1200;
    ELSIF v_total_qty = 3 THEN
        v_target_price := 1600;
    ELSIF v_total_qty = 4 THEN
        v_target_price := 2000;
    ELSIF v_total_qty > 4 THEN
        v_target_price := 2000 + ((v_total_qty - 4) * 500);
    END IF;

    v_discount := GREATEST(0, v_subtotal - v_target_price);
    v_after_discount := GREATEST(0, v_subtotal - v_discount);

    IF v_after_discount >= 1500 THEN
        v_shipping_cost := 0;
    END IF;

    v_grand_total := ROUND(GREATEST(0, v_after_discount + COALESCE(v_shipping_cost, 0)), 2);

    -- Restrict proof path to private payment-proofs bucket filename format
    IF COALESCE(TRIM(p_proof_path), '') ~ '^payment-proofs/proof-[0-9]+-[a-z0-9]+\.[a-zA-Z0-9]{1,5}$' THEN
        v_clean_proof := TRIM(p_proof_path);
    END IF;

    v_full_address := LEFT(
        format(
            '%s - %s (Phone: %s) [Payment: %s%s] [Items: %s]%s',
            TRIM(p_governorate),
            TRIM(p_address),
            TRIM(p_phone),
            COALESCE(NULLIF(TRIM(p_payment_method), ''), 'Cash on Delivery'),
            CASE WHEN COALESCE(TRIM(p_sender_phone), '') <> '' THEN ', From: ' || TRIM(p_sender_phone) ELSE '' END,
            v_items_meta,
            CASE WHEN v_clean_proof <> '' THEN ' [Proof: ' || v_clean_proof || ']' ELSE '' END
        ),
        1000
    );

    INSERT INTO public.orders (customer_name, email, address, total_price)
    VALUES (
        LEFT(TRIM(p_customer_name), 150),
        LEFT(LOWER(TRIM(p_email)), 150),
        v_full_address,
        v_grand_total
    )
    RETURNING * INTO v_order_row;

    FOR v_item_row IN SELECT * FROM jsonb_array_elements(v_verified_items)
    LOOP
        BEGIN
            INSERT INTO public.order_items (order_id, product_id, quantity, price, size, color)
            VALUES (
                v_order_row.id,
                (v_item_row->>'product_id')::BIGINT,
                (v_item_row->>'quantity')::INTEGER,
                (v_item_row->>'price')::NUMERIC,
                v_item_row->>'size',
                v_item_row->>'color'
            );
        EXCEPTION WHEN invalid_text_representation THEN
            INSERT INTO public.order_items (order_id, product_id, quantity, price, size, color)
            VALUES (
                v_order_row.id,
                (v_item_row->>'product_id')::UUID,
                (v_item_row->>'quantity')::INTEGER,
                (v_item_row->>'price')::NUMERIC,
                v_item_row->>'size',
                v_item_row->>'color'
            );
        END;
    END LOOP;

    RETURN jsonb_build_object(
        'order_id', v_order_row.id,
        'subtotal', ROUND(v_subtotal, 2),
        'discount', ROUND(v_discount, 2),
        'shipping', ROUND(COALESCE(v_shipping_cost, 0), 2),
        'total_price', v_grand_total,
        'items', v_verified_items
    );
END;
$$;

REVOKE ALL ON FUNCTION public.create_order(TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, JSONB) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.create_order(TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, JSONB) TO anon, authenticated;


-- ── ADMIN USERS ──
CREATE POLICY "Admins can view admin_users"
ON public.admin_users
FOR ALL
TO authenticated
USING (public.is_admin())
WITH CHECK (public.is_admin());


-- ══════════════════════════════════════════════════════════════════════════
-- 7. سياسات الـ STORAGE (product-images public + payment-proofs private)
-- ══════════════════════════════════════════════════════════════════════════

INSERT INTO storage.buckets (id, name, public)
VALUES ('product-images', 'product-images', true)
ON CONFLICT (id) DO NOTHING;

INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES ('payment-proofs', 'payment-proofs', false, 5242880, ARRAY['image/jpeg', 'image/png', 'image/webp'])
ON CONFLICT (id) DO UPDATE SET
    public = false,
    file_size_limit = 5242880,
    allowed_mime_types = ARRAY['image/jpeg', 'image/png', 'image/webp'];

DROP POLICY IF EXISTS "Public Access product-images" ON storage.objects;
CREATE POLICY "Public Access product-images"
ON storage.objects FOR SELECT
TO public
USING (bucket_id = 'product-images');

-- Lock product-images uploads strictly to verified admins
DROP POLICY IF EXISTS "Public Upload Proof Receipts" ON storage.objects;

DROP POLICY IF EXISTS "Admin Full Storage Access" ON storage.objects;
CREATE POLICY "Admin Full Storage Access"
ON storage.objects FOR ALL
TO authenticated
USING (bucket_id = 'product-images' AND public.is_admin())
WITH CHECK (bucket_id = 'product-images' AND public.is_admin());

-- Payment proofs: guests can upload image proofs only; only admins can view/manage them
DROP POLICY IF EXISTS "Public Upload Payment Proofs" ON storage.objects;
CREATE POLICY "Public Upload Payment Proofs"
ON storage.objects FOR INSERT
TO anon, authenticated
WITH CHECK (
    bucket_id = 'payment-proofs' AND
    LOWER(name) ~ '^proof-[0-9]+-[a-z0-9]+\.(jpg|jpeg|png|webp)$'
);

DROP POLICY IF EXISTS "Admin Read Payment Proofs" ON storage.objects;
CREATE POLICY "Admin Read Payment Proofs"
ON storage.objects FOR SELECT
TO authenticated
USING (bucket_id = 'payment-proofs' AND public.is_admin());

DROP POLICY IF EXISTS "Admin Manage Payment Proofs" ON storage.objects;
CREATE POLICY "Admin Manage Payment Proofs"
ON storage.objects FOR DELETE
TO authenticated
USING (bucket_id = 'payment-proofs' AND public.is_admin());

-- ══════════════════════════════════════════════════════════════════════════
-- 8. إضافة مستخدم كـ Admin (قم بتمرير الإيميل الخاي بك)
-- ══════════════════════════════════════════════════════════════════════════
-- شغّل هذا الكويري في Supabase SQL Editor لإعطاء صلاحية الأدمن للحساب:

INSERT INTO public.admin_users (id, email, role)
SELECT id, email, 'admin'
FROM auth.users
WHERE email = 'yabdo5847@gmail.com'
ON CONFLICT (id) DO UPDATE SET role = 'admin';

