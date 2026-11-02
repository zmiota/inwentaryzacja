/*
# Czysta baza systemu inwentaryzacji

Ten plik jest samodzielnym skryptem instalacyjnym dla nowego serwera Supabase.
Uruchamiaj go jako pojedynczy skrypt, a nie razem ze starym eksportem lub historią
migracji, ponieważ zawiera kompletny schemat wymagany przez obecną aplikację.

## 1. Nowe tabele

- `categories` — kategorie produktów; na początku pusta.
- `app_users` — użytkownicy własnego systemu logowania.
- `inventories` — nagłówki inwentaryzacji.
- `products` — katalog produktów i ich ceny.
- `inventory_entries` — pozycje inwentaryzacji wstępnej.
- `final_inventory_entries` — pozycje inwentaryzacji końcowej.
- `audit_log` — techniczny dziennik działań systemu.

## 2. Kolumny i dane

- Schemat zawiera wszystkie kolumny używane przez aplikację i jej funkcje brzegowe.
- Dodawane jest wyłącznie jedno konto: `admin`.
- Początkowe hasło konta administratora to `admin`; w bazie jest zapisane jako
  hash bcrypt, a nie jako jawny tekst.
- Nie są dodawane kategorie, produkty, inwentaryzacje ani wpisy testowe.

## 3. Integralność danych

- Relacje między tabelami mają klucze obce.
- Po usunięciu inwentaryzacji jej wpisy są usuwane automatycznie.
- Ceny i ilości nie mogą być ujemne.
- Wartości netto są wyliczane przez bazę.
- Daty modyfikacji są aktualizowane automatycznie.
- Kody kreskowe mogą się powtarzać, zgodnie z działaniem obecnej aplikacji.

## 4. Bezpieczeństwo i zgodność

- RLS jest włączone na każdej tabeli.
- Tabele używane bezpośrednio przez aplikację mają osobne reguły SELECT,
  INSERT, UPDATE i DELETE dla ról `anon` oraz `authenticated`, ponieważ obecna
  aplikacja korzysta z własnego logowania i przekazuje klucz anon Supabase.
- `audit_log` nie jest udostępniany przeglądarce; wpisy tworzą funkcje systemowe.
- Funkcje uprzywilejowane mają stałą ścieżkę wyszukiwania i ograniczone uprawnienia.
- Skrypt nie usuwa żadnych obiektów ani danych.

## 5. Ważne informacje

1. Po instalacji zaloguj się jako `admin` z hasłem `admin`.
2. Po pierwszym logowaniu zmień hasło w panelu użytkownika.
3. Ten plik zastępuje stary `database_export.sql` jako czysty eksport instalacyjny.
4. Stare migracje zawierają dane przykładowe i nie powinny być uruchamiane razem z tym plikiem.
*/

CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- ========================================
-- 1. TABELE PODSTAWOWE
-- ========================================

CREATE TABLE IF NOT EXISTS categories (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL UNIQUE,
  description text DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS app_users (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  login text NOT NULL UNIQUE,
  password_hash text NOT NULL,
  full_name text DEFAULT '',
  is_admin boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  password_is_hashed boolean NOT NULL DEFAULT true,
  CONSTRAINT check_login_format
    CHECK (login ~ '^[a-zA-Z0-9._-]+$' AND length(login) >= 3 AND length(login) <= 50)
);

CREATE TABLE IF NOT EXISTS inventories (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL,
  type text NOT NULL DEFAULT 'preliminary',
  start_date date,
  end_date date,
  start_time time,
  end_time time,
  unit_name text DEFAULT '',
  unit_address text DEFAULT '',
  inventory_method text DEFAULT 'ciągły',
  status text NOT NULL DEFAULT 'active',
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  user_id uuid REFERENCES app_users(id) ON DELETE SET NULL,
  CONSTRAINT check_inventories_type_valid
    CHECK (type IN ('preliminary', 'final')),
  CONSTRAINT check_inventories_status_valid
    CHECK (status IN ('active', 'completed', 'archived'))
);

CREATE TABLE IF NOT EXISTS products (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL,
  barcode text,
  pku_w text DEFAULT '',
  unit text DEFAULT 'szt',
  net_price numeric DEFAULT 0,
  category_id uuid REFERENCES categories(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  user_id uuid REFERENCES app_users(id) ON DELETE SET NULL,
  invoice_number text DEFAULT '',
  notes text DEFAULT '',
  CONSTRAINT check_products_net_price_positive CHECK (net_price >= 0)
);

CREATE TABLE IF NOT EXISTS inventory_entries (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  inventory_id uuid NOT NULL REFERENCES inventories(id) ON DELETE CASCADE,
  category_id uuid NOT NULL REFERENCES categories(id) ON DELETE RESTRICT,
  product_name text NOT NULL,
  pku_w text DEFAULT '',
  unit text DEFAULT 'szt',
  quantity numeric NOT NULL DEFAULT 0,
  net_price numeric NOT NULL DEFAULT 0,
  net_value numeric GENERATED ALWAYS AS (quantity * net_price) STORED,
  invoice_number text DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  barcode text DEFAULT '',
  notes text DEFAULT '',
  CONSTRAINT check_inventory_entries_quantity_positive CHECK (quantity >= 0),
  CONSTRAINT check_inventory_entries_net_price_positive CHECK (net_price >= 0)
);

CREATE TABLE IF NOT EXISTS final_inventory_entries (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  inventory_id uuid NOT NULL REFERENCES inventories(id) ON DELETE CASCADE,
  sequence_number integer NOT NULL,
  row_number integer NOT NULL DEFAULT 1,
  pku_w text DEFAULT '',
  product_name text NOT NULL,
  unit text DEFAULT 'szt',
  quantity numeric NOT NULL DEFAULT 0,
  net_price numeric NOT NULL DEFAULT 0,
  net_value numeric GENERATED ALWAYS AS (quantity * net_price) STORED,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  barcode text,
  invoice_number text,
  notes text,
  category_id uuid REFERENCES categories(id) ON DELETE RESTRICT,
  CONSTRAINT check_final_inventory_entries_quantity_positive CHECK (quantity >= 0),
  CONSTRAINT check_final_inventory_entries_net_price_positive CHECK (net_price >= 0),
  CONSTRAINT check_final_inventory_entries_sequence_positive CHECK (sequence_number > 0),
  CONSTRAINT check_final_inventory_entries_row_positive CHECK (row_number > 0)
);

CREATE TABLE IF NOT EXISTS audit_log (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid REFERENCES app_users(id) ON DELETE SET NULL,
  action text NOT NULL,
  table_name text NOT NULL,
  record_id uuid,
  old_data jsonb,
  new_data jsonb,
  ip_address text,
  created_at timestamptz NOT NULL DEFAULT now()
);

-- Jedyny rekord startowy: konto administratora.
INSERT INTO app_users (login, password_hash, full_name, is_admin, password_is_hashed)
VALUES ('admin', crypt('admin', gen_salt('bf', 10)), 'Administrator', true, true)
ON CONFLICT (login) DO NOTHING;

-- ========================================
-- 2. INDEKSY
-- ========================================

CREATE INDEX IF NOT EXISTS idx_inventories_user_id ON inventories(user_id);
CREATE INDEX IF NOT EXISTS idx_inventories_status ON inventories(status);
CREATE INDEX IF NOT EXISTS idx_products_category_id ON products(category_id);
CREATE INDEX IF NOT EXISTS idx_products_user_id ON products(user_id);
CREATE INDEX IF NOT EXISTS idx_products_name ON products(name);
CREATE INDEX IF NOT EXISTS idx_products_barcode_search
  ON products(barcode) WHERE barcode IS NOT NULL AND barcode != '';
CREATE INDEX IF NOT EXISTS idx_inventory_entries_inventory_id ON inventory_entries(inventory_id);
CREATE INDEX IF NOT EXISTS idx_inventory_entries_category_id ON inventory_entries(category_id);
CREATE INDEX IF NOT EXISTS idx_inventory_entries_barcode ON inventory_entries(barcode);
CREATE INDEX IF NOT EXISTS idx_final_inventory_entries_inventory_id
  ON final_inventory_entries(inventory_id);
CREATE INDEX IF NOT EXISTS idx_final_inventory_entries_category_id
  ON final_inventory_entries(category_id);
CREATE INDEX IF NOT EXISTS idx_audit_log_user_id ON audit_log(user_id);
CREATE INDEX IF NOT EXISTS idx_audit_log_table_name ON audit_log(table_name);
CREATE INDEX IF NOT EXISTS idx_audit_log_created_at ON audit_log(created_at DESC);
CREATE INDEX IF NOT EXISTS idx_audit_log_action ON audit_log(action);
CREATE INDEX IF NOT EXISTS idx_app_users_login ON app_users(login);
CREATE INDEX IF NOT EXISTS idx_app_users_password_is_hashed
  ON app_users(password_is_hashed);

-- ========================================
-- 3. FUNKCJE I WYZWALACZE
-- ========================================

CREATE OR REPLACE FUNCTION update_updated_at_column()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
BEGIN
  NEW.updated_at = now();
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION audit_trigger_func()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  current_user_id uuid;
BEGIN
  BEGIN
    current_user_id := NULLIF(current_setting('app.current_user_id', true), '')::uuid;
  EXCEPTION WHEN OTHERS THEN
    current_user_id := NULL;
  END;

  IF TG_OP = 'DELETE' THEN
    INSERT INTO audit_log (user_id, action, table_name, record_id, old_data)
    VALUES (current_user_id, 'DELETE', TG_TABLE_NAME, OLD.id, to_jsonb(OLD));
    RETURN OLD;
  ELSIF TG_OP = 'UPDATE' THEN
    INSERT INTO audit_log (user_id, action, table_name, record_id, old_data, new_data)
    VALUES (current_user_id, 'UPDATE', TG_TABLE_NAME, NEW.id, to_jsonb(OLD), to_jsonb(NEW));
    RETURN NEW;
  ELSIF TG_OP = 'INSERT' THEN
    INSERT INTO audit_log (user_id, action, table_name, record_id, new_data)
    VALUES (current_user_id, 'INSERT', TG_TABLE_NAME, NEW.id, to_jsonb(NEW));
    RETURN NEW;
  END IF;

  RETURN NULL;
EXCEPTION WHEN OTHERS THEN
  RETURN COALESCE(NEW, OLD);
END;
$$;

CREATE OR REPLACE FUNCTION cleanup_old_audit_logs()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  deleted_count integer;
BEGIN
  DELETE FROM audit_log
  WHERE created_at < now() - interval '72 hours';

  GET DIAGNOSTICS deleted_count = ROW_COUNT;
  RETURN deleted_count;
END;
$$;

DROP TRIGGER IF EXISTS update_app_users_updated_at ON app_users;
DROP TRIGGER IF EXISTS update_inventories_updated_at ON inventories;
DROP TRIGGER IF EXISTS update_products_updated_at ON products;
DROP TRIGGER IF EXISTS update_inventory_entries_updated_at ON inventory_entries;
DROP TRIGGER IF EXISTS update_final_inventory_entries_updated_at ON final_inventory_entries;

CREATE TRIGGER update_app_users_updated_at
  BEFORE UPDATE ON app_users FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
CREATE TRIGGER update_inventories_updated_at
  BEFORE UPDATE ON inventories FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
CREATE TRIGGER update_products_updated_at
  BEFORE UPDATE ON products FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
CREATE TRIGGER update_inventory_entries_updated_at
  BEFORE UPDATE ON inventory_entries FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
CREATE TRIGGER update_final_inventory_entries_updated_at
  BEFORE UPDATE ON final_inventory_entries FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS audit_app_users_trigger ON app_users;
DROP TRIGGER IF EXISTS audit_inventories_trigger ON inventories;
DROP TRIGGER IF EXISTS audit_products_trigger ON products;
DROP TRIGGER IF EXISTS audit_inventory_entries_trigger ON inventory_entries;
DROP TRIGGER IF EXISTS audit_final_inventory_entries_trigger ON final_inventory_entries;

CREATE TRIGGER audit_app_users_trigger
  AFTER INSERT OR UPDATE OR DELETE ON app_users
  FOR EACH ROW EXECUTE FUNCTION audit_trigger_func();
CREATE TRIGGER audit_inventories_trigger
  AFTER INSERT OR UPDATE OR DELETE ON inventories
  FOR EACH ROW EXECUTE FUNCTION audit_trigger_func();
CREATE TRIGGER audit_products_trigger
  AFTER INSERT OR UPDATE OR DELETE ON products
  FOR EACH ROW EXECUTE FUNCTION audit_trigger_func();
CREATE TRIGGER audit_inventory_entries_trigger
  AFTER INSERT OR UPDATE OR DELETE ON inventory_entries
  FOR EACH ROW EXECUTE FUNCTION audit_trigger_func();
CREATE TRIGGER audit_final_inventory_entries_trigger
  AFTER INSERT OR UPDATE OR DELETE ON final_inventory_entries
  FOR EACH ROW EXECUTE FUNCTION audit_trigger_func();

-- ========================================
-- 4. RLS I UPRAWNIENIA
-- ========================================

ALTER TABLE categories ENABLE ROW LEVEL SECURITY;
ALTER TABLE app_users ENABLE ROW LEVEL SECURITY;
ALTER TABLE inventories ENABLE ROW LEVEL SECURITY;
ALTER TABLE products ENABLE ROW LEVEL SECURITY;
ALTER TABLE inventory_entries ENABLE ROW LEVEL SECURITY;
ALTER TABLE final_inventory_entries ENABLE ROW LEVEL SECURITY;
ALTER TABLE audit_log ENABLE ROW LEVEL SECURITY;

GRANT SELECT, INSERT, UPDATE, DELETE ON categories TO anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON app_users TO anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON inventories TO anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON products TO anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON inventory_entries TO anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON final_inventory_entries TO anon, authenticated;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO anon, authenticated;

DROP POLICY IF EXISTS "Public can select categories" ON categories;
DROP POLICY IF EXISTS "Public can insert categories" ON categories;
DROP POLICY IF EXISTS "Public can update categories" ON categories;
DROP POLICY IF EXISTS "Public can delete categories" ON categories;
CREATE POLICY "Public can select categories" ON categories FOR SELECT TO anon, authenticated USING (true);
CREATE POLICY "Public can insert categories" ON categories FOR INSERT TO anon, authenticated WITH CHECK (true);
CREATE POLICY "Public can update categories" ON categories FOR UPDATE TO anon, authenticated USING (true) WITH CHECK (true);
CREATE POLICY "Public can delete categories" ON categories FOR DELETE TO anon, authenticated USING (true);

DROP POLICY IF EXISTS "Public can select app users" ON app_users;
DROP POLICY IF EXISTS "Public can insert app users" ON app_users;
DROP POLICY IF EXISTS "Public can update app users" ON app_users;
DROP POLICY IF EXISTS "Public can delete app users" ON app_users;
CREATE POLICY "Public can select app users" ON app_users FOR SELECT TO anon, authenticated USING (true);
CREATE POLICY "Public can insert app users" ON app_users FOR INSERT TO anon, authenticated WITH CHECK (true);
CREATE POLICY "Public can update app users" ON app_users FOR UPDATE TO anon, authenticated USING (true) WITH CHECK (true);
CREATE POLICY "Public can delete app users" ON app_users FOR DELETE TO anon, authenticated USING (true);

DROP POLICY IF EXISTS "Public can select inventories" ON inventories;
DROP POLICY IF EXISTS "Public can insert inventories" ON inventories;
DROP POLICY IF EXISTS "Public can update inventories" ON inventories;
DROP POLICY IF EXISTS "Public can delete inventories" ON inventories;
CREATE POLICY "Public can select inventories" ON inventories FOR SELECT TO anon, authenticated USING (true);
CREATE POLICY "Public can insert inventories" ON inventories FOR INSERT TO anon, authenticated WITH CHECK (true);
CREATE POLICY "Public can update inventories" ON inventories FOR UPDATE TO anon, authenticated USING (true) WITH CHECK (true);
CREATE POLICY "Public can delete inventories" ON inventories FOR DELETE TO anon, authenticated USING (true);

DROP POLICY IF EXISTS "Public can select products" ON products;
DROP POLICY IF EXISTS "Public can insert products" ON products;
DROP POLICY IF EXISTS "Public can update products" ON products;
DROP POLICY IF EXISTS "Public can delete products" ON products;
CREATE POLICY "Public can select products" ON products FOR SELECT TO anon, authenticated USING (true);
CREATE POLICY "Public can insert products" ON products FOR INSERT TO anon, authenticated WITH CHECK (true);
CREATE POLICY "Public can update products" ON products FOR UPDATE TO anon, authenticated USING (true) WITH CHECK (true);
CREATE POLICY "Public can delete products" ON products FOR DELETE TO anon, authenticated USING (true);

DROP POLICY IF EXISTS "Public can select inventory entries" ON inventory_entries;
DROP POLICY IF EXISTS "Public can insert inventory entries" ON inventory_entries;
DROP POLICY IF EXISTS "Public can update inventory entries" ON inventory_entries;
DROP POLICY IF EXISTS "Public can delete inventory entries" ON inventory_entries;
CREATE POLICY "Public can select inventory entries" ON inventory_entries FOR SELECT TO anon, authenticated USING (true);
CREATE POLICY "Public can insert inventory entries" ON inventory_entries FOR INSERT TO anon, authenticated WITH CHECK (true);
CREATE POLICY "Public can update inventory entries" ON inventory_entries FOR UPDATE TO anon, authenticated USING (true) WITH CHECK (true);
CREATE POLICY "Public can delete inventory entries" ON inventory_entries FOR DELETE TO anon, authenticated USING (true);

DROP POLICY IF EXISTS "Public can select final inventory entries" ON final_inventory_entries;
DROP POLICY IF EXISTS "Public can insert final inventory entries" ON final_inventory_entries;
DROP POLICY IF EXISTS "Public can update final inventory entries" ON final_inventory_entries;
DROP POLICY IF EXISTS "Public can delete final inventory entries" ON final_inventory_entries;
CREATE POLICY "Public can select final inventory entries" ON final_inventory_entries FOR SELECT TO anon, authenticated USING (true);
CREATE POLICY "Public can insert final inventory entries" ON final_inventory_entries FOR INSERT TO anon, authenticated WITH CHECK (true);
CREATE POLICY "Public can update final inventory entries" ON final_inventory_entries FOR UPDATE TO anon, authenticated USING (true) WITH CHECK (true);
CREATE POLICY "Public can delete final inventory entries" ON final_inventory_entries FOR DELETE TO anon, authenticated USING (true);

REVOKE ALL ON audit_log FROM anon, authenticated;
GRANT SELECT, INSERT ON audit_log TO service_role;

REVOKE EXECUTE ON FUNCTION audit_trigger_func() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION cleanup_old_audit_logs() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION cleanup_old_audit_logs() TO service_role;

-- ========================================
-- 5. CZYSZCZENIE LOGÓW
-- ========================================

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_namespace WHERE nspname = 'cron') THEN
    PERFORM cron.unschedule('cleanup-audit-logs');
    PERFORM cron.schedule(
      'cleanup-audit-logs',
      '0 3 * * *',
      'SELECT public.cleanup_old_audit_logs();'
    );
  END IF;
EXCEPTION WHEN OTHERS THEN
  NULL;
END;
$$;

