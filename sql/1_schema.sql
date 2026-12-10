-- =============================================================================
-- Branch Inventory | 1_schema.sql | Database installer
-- =============================================================================
-- What it does : Creates the complete Branch Inventory backend: 19 tables,
--                56 functions (public RPCs and private helpers), triggers,
--                indexes, row-level security on every table, and grants.
-- Where to run : Supabase Dashboard > SQL Editor > New query. Paste the whole
--                file and click Run. Run it once, on a new, empty project.
-- Requires     : A Supabase project (PostgreSQL 15 or newer). No extensions.
-- Safe to run  : The script checks the project first and stops with a clear
--                message if Branch Inventory is already installed. Everything
--                runs in one transaction: if any statement fails, nothing is
--                created, so you can fix the cause and run it again.
-- Next step    : 2_seed_settings.sql
-- =============================================================================

begin;

-- Pre-flight checks: stop early with a readable message instead of a raw error.
do $preflight$
declare
  existing text;
begin
  if current_setting('server_version_num')::int < 130000 then
    raise exception 'Branch Inventory needs PostgreSQL 13 or newer (this server is %).', current_setting('server_version');
  end if;
  if to_regclass('auth.users') is null then
    raise exception 'The auth.users table was not found. Run this script in a Supabase project (Dashboard > SQL Editor).';
  end if;
  select string_agg(t, ', ') into existing
  from unnest(array['app_settings','branches','audit_log','shift_sessions','daily_cash_report','subcategories','products','delivery_plan','delivery_plan_item','delivery','delivery_history','shift_openings','end_of_day_sale','expenses','live_stock','mutation_requests','stock_movements','user_profiles','users']) as t
  where to_regclass('public.' || quote_ident(t)) is not null;
  if existing is not null then
    raise exception 'Branch Inventory is already installed, or these tables already exist: %. Use a new, empty Supabase project.', existing;
  end if;
end
$preflight$;

create schema if not exists inventory_private;
revoke all on schema inventory_private from public;

create table public."app_settings" (
  "id" smallint default 1 not null,
  "business_name" text default 'Branch Inventory'::text not null,
  "currency_code" text default 'PHP'::text not null,
  "currency_symbol" text default '₱'::text not null,
  "locale" text default 'en_PH'::text not null,
  "timezone" text default 'Asia/Manila'::text not null,
  "week_start" integer default 6 not null,
  "version" integer default 1 not null,
  "created_at" timestamp with time zone default now() not null,
  "updated_at" timestamp with time zone default now() not null,
  constraint "app_settings_pkey" PRIMARY KEY (id),
  constraint "app_settings_business_name_check" CHECK ((length(TRIM(BOTH FROM business_name)) > 0)),
  constraint "app_settings_id_check" CHECK ((id = 1)),
  constraint "app_settings_week_start_check" CHECK (((week_start >= 0) AND (week_start <= 6)))
);

create table public."branches" (
  "id" uuid default gen_random_uuid() not null,
  "name" text not null,
  "normalized_name" text generated always as (lower(TRIM(BOTH FROM name))) stored,
  "address" text,
  "is_active" boolean default true not null,
  "night_shift_enabled" boolean default false not null,
  "version" integer default 1 not null,
  "created_at" timestamp with time zone default now() not null,
  "updated_at" timestamp with time zone default now() not null,
  constraint "branches_normalized_name_key" UNIQUE (normalized_name),
  constraint "branches_pkey" PRIMARY KEY (id),
  constraint "branches_name_check" CHECK ((length(TRIM(BOTH FROM name)) > 0))
);

create table public."audit_log" (
  "id" uuid default gen_random_uuid() not null,
  "branch_id" uuid,
  "entity_type" text not null,
  "entity_id" uuid,
  "action" text not null,
  "actor_id" uuid,
  "before_data" jsonb,
  "after_data" jsonb,
  "reason" text,
  "created_at" timestamp with time zone default clock_timestamp() not null,
  constraint "audit_log_pkey" PRIMARY KEY (id),
  constraint "audit_log_branch_id_fkey" FOREIGN KEY (branch_id) REFERENCES branches(id)
);
CREATE INDEX audit_log_branch_id_created_at_id_idx ON public.audit_log USING btree (branch_id, created_at DESC, id);

create table public."shift_sessions" (
  "id" uuid default gen_random_uuid() not null,
  "branch_id" uuid not null,
  "business_date" date not null,
  "shift" text not null,
  "status" text default 'draft'::text not null,
  "opened_by" uuid,
  "submitted_at" timestamp with time zone,
  "closed_at" timestamp with time zone,
  "reopened_at" timestamp with time zone,
  "version" integer default 1 not null,
  "created_at" timestamp with time zone default now() not null,
  "updated_at" timestamp with time zone default now() not null,
  constraint "shift_sessions_branch_id_business_date_shift_key" UNIQUE (branch_id, business_date, shift),
  constraint "shift_sessions_branch_id_id_business_date_shift_key" UNIQUE (branch_id, id, business_date, shift),
  constraint "shift_sessions_branch_id_id_key" UNIQUE (branch_id, id),
  constraint "shift_sessions_pkey" PRIMARY KEY (id),
  constraint "shift_sessions_branch_id_fkey" FOREIGN KEY (branch_id) REFERENCES branches(id),
  constraint "shift_sessions_shift_check" CHECK ((shift = ANY (ARRAY['day'::text, 'night'::text]))),
  constraint "shift_sessions_status_check" CHECK ((status = ANY (ARRAY['draft'::text, 'sales_submitted'::text, 'locked'::text])))
);
CREATE UNIQUE INDEX one_active_shift_per_branch ON public.shift_sessions USING btree (branch_id) WHERE (status <> 'locked'::text);
CREATE INDEX shift_sessions_branch_id_business_date_shift_idx ON public.shift_sessions USING btree (branch_id, business_date DESC, shift);

create table public."daily_cash_report" (
  "id" uuid default gen_random_uuid() not null,
  "shift_id" uuid not null,
  "branch_id" uuid not null,
  "report_date" date not null,
  "shift" text not null,
  "counted_bills" numeric(18,2) default 0 not null,
  "counted_coins" numeric(18,2) default 0 not null,
  "counted_cash" numeric(18,2) default 0 not null,
  "sales_total" numeric(18,2) default 0 not null,
  "expected_total" numeric(18,2) default 0 not null,
  "expenses_total" numeric(18,2) default 0 not null,
  "discrepancy" numeric(18,2) default 0 not null,
  "is_locked" boolean default false not null,
  "submitted_at" timestamp with time zone,
  "submitted_by" uuid,
  "submitted_by_email" text,
  "version" integer default 1 not null,
  "created_at" timestamp with time zone default now() not null,
  "updated_at" timestamp with time zone default now() not null,
  constraint "daily_cash_report_branch_id_report_date_shift_key" UNIQUE (branch_id, report_date, shift),
  constraint "daily_cash_report_shift_id_key" UNIQUE (shift_id),
  constraint "daily_cash_report_pkey" PRIMARY KEY (id),
  constraint "daily_cash_report_branch_id_shift_id_report_date_shift_fkey" FOREIGN KEY (branch_id, shift_id, report_date, shift) REFERENCES shift_sessions(branch_id, id, business_date, shift)
);

create table public."subcategories" (
  "id" uuid default gen_random_uuid() not null,
  "branch_id" uuid not null,
  "name" text not null,
  "normalized_name" text generated always as (lower(TRIM(BOTH FROM name))) stored,
  "sort_order" integer default 0 not null,
  "version" integer default 1 not null,
  "created_at" timestamp with time zone default now() not null,
  "updated_at" timestamp with time zone default now() not null,
  constraint "subcategories_branch_id_id_key" UNIQUE (branch_id, id),
  constraint "subcategories_branch_id_normalized_name_key" UNIQUE (branch_id, normalized_name),
  constraint "subcategories_pkey" PRIMARY KEY (id),
  constraint "subcategories_branch_id_fkey" FOREIGN KEY (branch_id) REFERENCES branches(id),
  constraint "subcategories_name_check" CHECK ((length(TRIM(BOTH FROM name)) > 0))
);

create table public."products" (
  "id" uuid default gen_random_uuid() not null,
  "branch_id" uuid not null,
  "name" text not null,
  "category" text not null,
  "subcategory_id" uuid,
  "unit" text not null,
  "delivery_unit" text,
  "delivery_conversion" numeric(18,6) default 1 not null,
  "price_per_unit" numeric(18,2) default 0 not null,
  "is_active" boolean default true not null,
  "version" integer default 1 not null,
  "created_at" timestamp with time zone default now() not null,
  "updated_at" timestamp with time zone default now() not null,
  constraint "products_branch_id_id_key" UNIQUE (branch_id, id),
  constraint "products_pkey" PRIMARY KEY (id),
  constraint "products_branch_id_fkey" FOREIGN KEY (branch_id) REFERENCES branches(id),
  constraint "products_branch_id_subcategory_id_fkey" FOREIGN KEY (branch_id, subcategory_id) REFERENCES subcategories(branch_id, id),
  constraint "products_category_check" CHECK ((category = ANY (ARRAY['saleable'::text, 'consumable'::text]))),
  constraint "products_check" CHECK (((delivery_unit IS NOT NULL) OR ((delivery_conversion)::numeric = (1)::numeric))),
  constraint "products_delivery_conversion_check" CHECK (((delivery_conversion)::numeric > (0)::numeric)),
  constraint "products_name_check" CHECK ((length(TRIM(BOTH FROM name)) > 0)),
  constraint "products_unit_check" CHECK ((length(TRIM(BOTH FROM unit)) > 0))
);
CREATE INDEX products_branch_id_is_active_name_idx ON public.products USING btree (branch_id, is_active, name);
CREATE INDEX products_subcategory_id_idx ON public.products USING btree (subcategory_id);

create table public."delivery_plan" (
  "id" uuid default gen_random_uuid() not null,
  "branch_id" uuid not null,
  "plan_date" date not null,
  "status" text default 'draft'::text not null,
  "notes" text,
  "confirmed_shift" text,
  "created_by" uuid,
  "created_by_email" text,
  "version" integer default 1 not null,
  "created_at" timestamp with time zone default now() not null,
  "updated_at" timestamp with time zone default now() not null,
  constraint "delivery_plan_branch_id_id_key" UNIQUE (branch_id, id),
  constraint "delivery_plan_branch_id_plan_date_key" UNIQUE (branch_id, plan_date),
  constraint "delivery_plan_pkey" PRIMARY KEY (id),
  constraint "delivery_plan_branch_id_fkey" FOREIGN KEY (branch_id) REFERENCES branches(id),
  constraint "delivery_plan_confirmed_shift_check" CHECK ((confirmed_shift = ANY (ARRAY['day'::text, 'night'::text]))),
  constraint "delivery_plan_status_check" CHECK ((status = ANY (ARRAY['draft'::text, 'delivered'::text, 'cancelled'::text])))
);

create table public."delivery_plan_item" (
  "id" uuid default gen_random_uuid() not null,
  "plan_id" uuid not null,
  "branch_id" uuid not null,
  "product_id" uuid not null,
  "planned_qty" numeric(18,6) not null,
  "conversion_snapshot" numeric(18,6) not null,
  "quantity_in_units" numeric(18,6) not null,
  "version" integer default 1 not null,
  "created_at" timestamp with time zone default now() not null,
  "updated_at" timestamp with time zone default now() not null,
  constraint "delivery_plan_item_branch_id_id_key" UNIQUE (branch_id, id),
  constraint "delivery_plan_item_plan_id_product_id_key" UNIQUE (plan_id, product_id),
  constraint "delivery_plan_item_pkey" PRIMARY KEY (id),
  constraint "delivery_plan_item_branch_id_plan_id_fkey" FOREIGN KEY (branch_id, plan_id) REFERENCES delivery_plan(branch_id, id),
  constraint "delivery_plan_item_branch_id_product_id_fkey" FOREIGN KEY (branch_id, product_id) REFERENCES products(branch_id, id),
  constraint "delivery_plan_item_conversion_snapshot_check" CHECK (((conversion_snapshot)::numeric > (0)::numeric)),
  constraint "delivery_plan_item_planned_qty_check" CHECK (((planned_qty)::numeric > (0)::numeric)),
  constraint "delivery_plan_item_quantity_in_units_check" CHECK (((quantity_in_units)::numeric > (0)::numeric))
);

create table public."delivery" (
  "id" uuid default gen_random_uuid() not null,
  "plan_item_id" uuid not null,
  "branch_id" uuid not null,
  "product_id" uuid not null,
  "shift_id" uuid not null,
  "delivery_date" date not null,
  "shift" text not null,
  "quantity_delivered" numeric(18,6) not null,
  "conversion_snapshot" numeric(18,6) not null,
  "quantity_in_units" numeric(18,6) not null,
  "product_name_snapshot" text not null,
  "unit_snapshot" text not null,
  "delivery_unit_snapshot" text,
  "submitted_by" uuid,
  "submitted_by_email" text,
  "is_reversed" boolean default false not null,
  "version" integer default 1 not null,
  "created_at" timestamp with time zone default now() not null,
  "updated_at" timestamp with time zone default now() not null,
  constraint "delivery_plan_item_id_key" UNIQUE (plan_item_id),
  constraint "delivery_pkey" PRIMARY KEY (id),
  constraint "delivery_branch_id_plan_item_id_fkey" FOREIGN KEY (branch_id, plan_item_id) REFERENCES delivery_plan_item(branch_id, id),
  constraint "delivery_branch_id_product_id_fkey" FOREIGN KEY (branch_id, product_id) REFERENCES products(branch_id, id),
  constraint "delivery_branch_id_shift_id_delivery_date_shift_fkey" FOREIGN KEY (branch_id, shift_id, delivery_date, shift) REFERENCES shift_sessions(branch_id, id, business_date, shift),
  constraint "delivery_conversion_snapshot_check" CHECK (((conversion_snapshot)::numeric > (0)::numeric)),
  constraint "delivery_quantity_delivered_check" CHECK (((quantity_delivered)::numeric > (0)::numeric)),
  constraint "delivery_quantity_in_units_check" CHECK (((quantity_in_units)::numeric > (0)::numeric))
);
CREATE INDEX delivery_branch_id_delivery_date_idx ON public.delivery USING btree (branch_id, delivery_date DESC);
CREATE INDEX delivery_shift_id_product_id_idx ON public.delivery USING btree (shift_id, product_id);

create table public."delivery_history" (
  "id" uuid default gen_random_uuid() not null,
  "delivery_id" uuid,
  "branch_id" uuid not null,
  "product_name" text not null,
  "delivery_date" date not null,
  "shift" text not null,
  "quantity_delivered" numeric(18,6) not null,
  "quantity_in_units" numeric(18,6) not null,
  "action" text not null,
  "performed_by" uuid,
  "performed_by_email" text,
  "reason" text,
  "before_data" jsonb,
  "after_data" jsonb,
  "created_at" timestamp with time zone default now() not null,
  constraint "delivery_history_pkey" PRIMARY KEY (id),
  constraint "delivery_history_branch_id_fkey" FOREIGN KEY (branch_id) REFERENCES branches(id),
  constraint "delivery_history_delivery_id_fkey" FOREIGN KEY (delivery_id) REFERENCES delivery(id),
  constraint "delivery_history_action_check" CHECK ((action = ANY (ARRAY['created'::text, 'corrected'::text, 'reversed'::text])))
);
CREATE INDEX delivery_history_branch_id_created_at_id_idx ON public.delivery_history USING btree (branch_id, created_at DESC, id);

create table public."shift_openings" (
  "id" uuid default gen_random_uuid() not null,
  "shift_id" uuid not null,
  "branch_id" uuid not null,
  "product_id" uuid not null,
  "opening_qty" numeric(18,6) not null,
  "product_name_snapshot" text not null,
  "category_snapshot" text not null,
  "unit_snapshot" text not null,
  "delivery_unit_snapshot" text,
  "conversion_snapshot" numeric(18,6) not null,
  "price_snapshot" numeric(18,2) not null,
  "source" text not null,
  "override_reason" text,
  "version" integer default 1 not null,
  "created_at" timestamp with time zone default now() not null,
  "updated_at" timestamp with time zone default now() not null,
  constraint "shift_openings_shift_id_product_id_key" UNIQUE (shift_id, product_id),
  constraint "shift_openings_pkey" PRIMARY KEY (id),
  constraint "shift_openings_branch_id_product_id_fkey" FOREIGN KEY (branch_id, product_id) REFERENCES products(branch_id, id),
  constraint "shift_openings_branch_id_shift_id_fkey" FOREIGN KEY (branch_id, shift_id) REFERENCES shift_sessions(branch_id, id),
  constraint "shift_openings_category_snapshot_check" CHECK ((category_snapshot = ANY (ARRAY['saleable'::text, 'consumable'::text]))),
  constraint "shift_openings_conversion_snapshot_check" CHECK (((conversion_snapshot)::numeric > (0)::numeric)),
  constraint "shift_openings_source_check" CHECK ((source = ANY (ARRAY['previous_closing'::text, 'initial_stock'::text, 'admin_override'::text])))
);

create table public."end_of_day_sale" (
  "id" uuid default gen_random_uuid() not null,
  "shift_id" uuid not null,
  "branch_id" uuid not null,
  "product_id" uuid not null,
  "sale_date" date not null,
  "shift" text not null,
  "opening_stock" numeric(18,6) not null,
  "delivered_qty" numeric(18,6) default 0 not null,
  "closing_stock" numeric(18,6),
  "posted_closing_stock" numeric(18,6),
  "posted_version" integer,
  "consumable_checked" boolean default false not null,
  "units_sold" numeric(18,6) default 0 not null,
  "price_snapshot" numeric(18,2) not null,
  "expected_value" numeric(18,2) default 0 not null,
  "product_name_snapshot" text not null,
  "category_snapshot" text not null,
  "unit_snapshot" text not null,
  "delivery_unit_snapshot" text,
  "conversion_snapshot" numeric(18,6) not null,
  "submitted_by" uuid,
  "submitted_by_email" text,
  "version" integer default 1 not null,
  "created_at" timestamp with time zone default now() not null,
  "updated_at" timestamp with time zone default now() not null,
  constraint "end_of_day_sale_branch_id_product_id_sale_date_shift_key" UNIQUE (branch_id, product_id, sale_date, shift),
  constraint "end_of_day_sale_shift_id_product_id_key" UNIQUE (shift_id, product_id),
  constraint "end_of_day_sale_pkey" PRIMARY KEY (id),
  constraint "end_of_day_sale_branch_id_shift_id_sale_date_shift_fkey" FOREIGN KEY (branch_id, shift_id, sale_date, shift) REFERENCES shift_sessions(branch_id, id, business_date, shift),
  constraint "end_of_day_sale_shift_id_product_id_fkey" FOREIGN KEY (shift_id, product_id) REFERENCES shift_openings(shift_id, product_id),
  constraint "end_of_day_sale_conversion_snapshot_check" CHECK (((conversion_snapshot)::numeric > (0)::numeric))
);

create table public."expenses" (
  "id" uuid default gen_random_uuid() not null,
  "shift_id" uuid not null,
  "branch_id" uuid not null,
  "expense_date" date not null,
  "shift" text not null,
  "item" text not null,
  "description" text,
  "value" numeric(18,2) not null,
  "submitted_by" uuid,
  "submitted_by_email" text,
  "is_deleted" boolean default false not null,
  "version" integer default 1 not null,
  "created_at" timestamp with time zone default now() not null,
  "updated_at" timestamp with time zone default now() not null,
  constraint "expenses_pkey" PRIMARY KEY (id),
  constraint "expenses_branch_id_shift_id_expense_date_shift_fkey" FOREIGN KEY (branch_id, shift_id, expense_date, shift) REFERENCES shift_sessions(branch_id, id, business_date, shift),
  constraint "expenses_item_check" CHECK ((length(TRIM(BOTH FROM item)) > 0)),
  constraint "expenses_value_check" CHECK (((value)::numeric > (0)::numeric))
);
CREATE INDEX expenses_branch_id_expense_date_shift_idx ON public.expenses USING btree (branch_id, expense_date DESC, shift);
CREATE INDEX expenses_shift_id_idx ON public.expenses USING btree (shift_id);

create table public."live_stock" (
  "id" uuid default gen_random_uuid() not null,
  "branch_id" uuid not null,
  "product_id" uuid not null,
  "quantity" numeric(18,6) default 0 not null,
  "last_shift_id" uuid,
  "updated_date" timestamp with time zone default now() not null,
  "version" integer default 1 not null,
  "created_at" timestamp with time zone default now() not null,
  "updated_at" timestamp with time zone default now() not null,
  constraint "live_stock_branch_id_product_id_key" UNIQUE (branch_id, product_id),
  constraint "live_stock_pkey" PRIMARY KEY (id),
  constraint "live_stock_branch_id_last_shift_id_fkey" FOREIGN KEY (branch_id, last_shift_id) REFERENCES shift_sessions(branch_id, id),
  constraint "live_stock_branch_id_product_id_fkey" FOREIGN KEY (branch_id, product_id) REFERENCES products(branch_id, id)
);

create table public."mutation_requests" (
  "id" uuid not null,
  "actor_id" uuid not null,
  "operation" text not null,
  "payload" jsonb not null,
  "result" jsonb not null,
  "created_at" timestamp with time zone default now() not null,
  constraint "mutation_requests_pkey" PRIMARY KEY (id)
);

create table public."stock_movements" (
  "id" uuid default gen_random_uuid() not null,
  "branch_id" uuid not null,
  "product_id" uuid not null,
  "shift_id" uuid,
  "movement_type" text not null,
  "delta" numeric(18,6) not null,
  "balance_after" numeric(18,6) not null,
  "reference_id" uuid,
  "actor_id" uuid,
  "reason" text,
  "created_at" timestamp with time zone default clock_timestamp() not null,
  constraint "stock_movements_pkey" PRIMARY KEY (id),
  constraint "stock_movements_branch_id_product_id_fkey" FOREIGN KEY (branch_id, product_id) REFERENCES products(branch_id, id),
  constraint "stock_movements_branch_id_shift_id_fkey" FOREIGN KEY (branch_id, shift_id) REFERENCES shift_sessions(branch_id, id),
  constraint "stock_movements_delta_check" CHECK (((delta > '-Infinity'::numeric) AND (delta < 'Infinity'::numeric))),
  constraint "stock_movements_movement_type_check" CHECK ((movement_type = ANY (ARRAY['receipt'::text, 'sale_count'::text, 'consumable_count'::text, 'adjustment'::text, 'reversal'::text, 'opening_override'::text, 'delivery_correction'::text])))
);
CREATE INDEX stock_movements_branch_id_created_at_idx ON public.stock_movements USING btree (branch_id, created_at DESC);

create table public."user_profiles" (
  "id" uuid not null,
  "full_name" text,
  "email" text,
  "role" text not null,
  "branch_id" uuid,
  "is_active" boolean default true not null,
  "can_access_dashboard" boolean default true not null,
  "can_access_delivery" boolean default false not null,
  "can_access_sales" boolean default false not null,
  "can_access_expenses" boolean default false not null,
  "can_access_reports" boolean default true not null,
  "version" integer default 1 not null,
  "created_at" timestamp with time zone default now() not null,
  "updated_at" timestamp with time zone default now() not null,
  constraint "user_profiles_pkey" PRIMARY KEY (id),
  constraint "user_profiles_branch_id_fkey" FOREIGN KEY (branch_id) REFERENCES branches(id),
  constraint "user_profiles_id_fkey" FOREIGN KEY (id) REFERENCES auth.users(id) ON DELETE RESTRICT,
  constraint "user_profiles_check" CHECK (((NOT is_active) OR (role = 'admin'::text) OR (branch_id IS NOT NULL))),
  constraint "user_profiles_role_check" CHECK ((role = ANY (ARRAY['admin'::text, 'staff'::text])))
);
CREATE INDEX user_profiles_branch_id_idx ON public.user_profiles USING btree (branch_id);

create table public."users" (
  "id" uuid not null,
  "email" text,
  "full_name" text,
  "version" integer default 1 not null,
  "created_at" timestamp with time zone default now() not null,
  "updated_at" timestamp with time zone default now() not null,
  constraint "users_pkey" PRIMARY KEY (id),
  constraint "users_id_fkey" FOREIGN KEY (id) REFERENCES auth.users(id) ON DELETE CASCADE
);

-- Row level security
alter table public."app_settings" enable row level security;
alter table public."branches" enable row level security;
alter table public."audit_log" enable row level security;
alter table public."shift_sessions" enable row level security;
alter table public."daily_cash_report" enable row level security;
alter table public."subcategories" enable row level security;
alter table public."products" enable row level security;
alter table public."delivery_plan" enable row level security;
alter table public."delivery_plan_item" enable row level security;
alter table public."delivery" enable row level security;
alter table public."delivery_history" enable row level security;
alter table public."shift_openings" enable row level security;
alter table public."end_of_day_sale" enable row level security;
alter table public."expenses" enable row level security;
alter table public."live_stock" enable row level security;
alter table public."mutation_requests" enable row level security;
alter table public."stock_movements" enable row level security;
alter table public."user_profiles" enable row level security;
alter table public."users" enable row level security;

-- Functions (private helpers first, then the public RPC surface)
CREATE OR REPLACE FUNCTION inventory_private.admin_mutation(op text, j jsonb, ev integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare id1 uuid; b uuid; oldj jsonb; outj jsonb; v int; factor numeric; target public.user_profiles; active1 bool;
begin
 perform inventory_private.require_admin();
 id1=nullif(j->>'id','')::uuid; b=nullif(j->>'branch_id','')::uuid;
 case op
 when 'save_branch' then
  if id1 is null then
   insert into public.branches(name,address,night_shift_enabled) values(trim(j->>'name'),j->>'address',coalesce((j->>'night_shift_enabled')::bool,false)) returning id into id1;
  else
   select to_jsonb(x),version into strict oldj,v from public.branches x where id=id1;
   perform inventory_private.assert_version(v,ev);
   if (((oldj->>'is_active')::bool and coalesce((j->>'is_active')::bool,true)=false)
     or ((oldj->>'night_shift_enabled')::bool and coalesce((j->>'night_shift_enabled')::bool,true)=false))
     and exists(select 1 from public.shift_sessions where branch_id=id1 and status<>'locked') then raise exception 'SHIFT_LOCKED: finish active shift before disabling branch/night mode'; end if;
   update public.branches set name=trim(j->>'name'),address=j->>'address',is_active=coalesce((j->>'is_active')::bool,true),
   night_shift_enabled=coalesce((j->>'night_shift_enabled')::bool,night_shift_enabled) where id=id1;
  end if;
  b=id1; select to_jsonb(x) into outj from public.branches x where id=id1;
 when 'save_product','archive_product' then
  if id1 is not null then
   select to_jsonb(x),version,branch_id into strict oldj,v,b from public.products x where id=id1;
   perform inventory_private.assert_version(v,ev);
   if j->>'branch_id' is not null and (j->>'branch_id')::uuid<>b then raise exception 'VALIDATION_ERROR: cannot move product'; end if;
  end if;
  perform inventory_private.require_branch(b);
  if exists(select 1 from public.shift_sessions where branch_id=b and status<>'locked') then raise exception 'SHIFT_LOCKED: catalog frozen during active shift'; end if;
  if id1 is not null and exists(select 1 from public.delivery_plan_item i join public.delivery_plan p on p.id=i.plan_id where i.product_id=id1 and p.status='draft') then
   raise exception 'VALIDATION_ERROR: finish or cancel draft plans before changing product'; end if;
  if op='archive_product' then
   if id1 is null then raise exception 'VALIDATION_ERROR: id required'; end if;
   update public.products set is_active=false where id=id1;
  else
   factor=case when nullif(trim(j->>'delivery_unit'),'') is null then 1 else inventory_private.number(j,'delivery_conversion') end;
   if factor<=0 then raise exception 'VALIDATION_ERROR: conversion must be positive'; end if;
   if id1 is null then
    insert into public.products(branch_id,name,category,subcategory_id,unit,delivery_unit,delivery_conversion,price_per_unit,is_active)
    values(b,trim(j->>'name'),j->>'category',nullif(j->>'subcategory_id','')::uuid,trim(j->>'unit'),nullif(trim(j->>'delivery_unit'),''),factor,
    inventory_private.number(j,'price_per_unit',2),coalesce((j->>'is_active')::bool,true)) returning id into id1;
    insert into public.live_stock(branch_id,product_id) values(b,id1);
   else
    update public.products set name=trim(j->>'name'),category=j->>'category',subcategory_id=nullif(j->>'subcategory_id','')::uuid,
    unit=trim(j->>'unit'),delivery_unit=nullif(trim(j->>'delivery_unit'),''),delivery_conversion=factor,
    price_per_unit=inventory_private.number(j,'price_per_unit',2),is_active=coalesce((j->>'is_active')::bool,true) where id=id1;
   end if;
  end if;
  select to_jsonb(x) into outj from public.products x where id=id1;
 when 'save_subcategory','delete_subcategory' then
  if id1 is not null then
   select to_jsonb(x),version,branch_id into strict oldj,v,b from public.subcategories x where id=id1;
   perform inventory_private.assert_version(v,ev);
  end if;
  perform inventory_private.require_branch(b);
  if op='delete_subcategory' then
   if id1 is null then raise exception 'VALIDATION_ERROR: id required'; end if;
   update public.products set subcategory_id=null where subcategory_id=id1;
   delete from public.subcategories where id=id1;
   outj=jsonb_build_object('id',id1,'deleted',true);
  elsif id1 is null then
   insert into public.subcategories(branch_id,name,sort_order) values(b,trim(j->>'name'),coalesce((j->>'sort_order')::int,0)) returning id into id1;
  else
   update public.subcategories set name=trim(j->>'name'),sort_order=coalesce((j->>'sort_order')::int,0) where id=id1;
  end if;
  if op<>'delete_subcategory' then select to_jsonb(x) into outj from public.subcategories x where id=id1; end if;
 when 'set_staff_access' then
  if id1 is null or not exists(select 1 from auth.users where id=id1) then raise exception 'VALIDATION_ERROR: create/invite Auth user first'; end if;
  select * into target from public.user_profiles where id=id1;
  if found then
   oldj=to_jsonb(target); perform inventory_private.assert_version(target.version,ev);
   if target.role='admin' and target.is_active and (j->>'role'<>'admin' or coalesce((j->>'is_active')::bool,true)=false)
    and (select count(*) from public.user_profiles where role='admin' and is_active)=1 then raise exception 'VALIDATION_ERROR: cannot remove last admin'; end if;
  end if;
  active1=coalesce((j->>'is_active')::bool,true);
  if active1 and j->>'role'='staff' then perform inventory_private.require_branch(b); end if;
  insert into public.user_profiles(id,full_name,email,role,branch_id,is_active,can_access_dashboard,can_access_delivery,can_access_sales,can_access_expenses,can_access_reports)
  values(id1,j->>'full_name',(select email from auth.users where id=id1),j->>'role',b,active1,
  coalesce((j->>'can_access_dashboard')::bool,true),coalesce((j->>'can_access_delivery')::bool,false),coalesce((j->>'can_access_sales')::bool,false),
  coalesce((j->>'can_access_expenses')::bool,false),coalesce((j->>'can_access_reports')::bool,true))
  on conflict(id) do update set full_name=excluded.full_name,email=excluded.email,role=excluded.role,branch_id=excluded.branch_id,is_active=excluded.is_active,
  can_access_dashboard=excluded.can_access_dashboard,can_access_delivery=excluded.can_access_delivery,can_access_sales=excluded.can_access_sales,
  can_access_expenses=excluded.can_access_expenses,can_access_reports=excluded.can_access_reports;
  select to_jsonb(x) into outj from public.user_profiles x where id=id1;
 when 'save_settings' then
  select to_jsonb(x),version into strict oldj,v from public.app_settings x where id=1;
  perform inventory_private.assert_version(v,ev);
  if not exists(select 1 from pg_timezone_names where name=j->>'timezone') then raise exception 'VALIDATION_ERROR: timezone'; end if;
  if length(trim(coalesce(j->>'currency_code','')))<>3 or length(trim(coalesce(j->>'locale','')))=0 or length(trim(coalesce(j->>'currency_symbol','')))=0 then raise exception 'VALIDATION_ERROR: currency/locale'; end if;
  if exists(select 1 from public.shift_sessions) and ((j->>'currency_code') is distinct from (oldj->>'currency_code') or (j->>'timezone') is distinct from (oldj->>'timezone')) then
   raise exception 'VALIDATION_ERROR: currency/timezone frozen after first shift'; end if;
  update public.app_settings set business_name=trim(j->>'business_name'),currency_code=j->>'currency_code',currency_symbol=j->>'currency_symbol',locale=j->>'locale',
  timezone=j->>'timezone',week_start=(j->>'week_start')::int where id=1;
  select to_jsonb(x) into outj from public.app_settings x where id=1;
 else raise exception 'VALIDATION_ERROR: unknown administration operation';
 end case;
 perform inventory_private.audit(op,id1,b,op,oldj,outj,j->>'reason');
 return outj;
end $function$;
CREATE OR REPLACE FUNCTION inventory_private.assert_version(actual integer, expected integer)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin if expected is null or actual<>expected then raise exception 'VERSION_CONFLICT: reload this record'; end if; end $function$;
CREATE OR REPLACE FUNCTION inventory_private.audit(kind text, entity uuid, b uuid, action_name text, old_data jsonb, new_data jsonb, why text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
 insert into public.audit_log(entity_type,entity_id,branch_id,action,actor_id,before_data,after_data,reason)
 values(kind,entity,b,action_name,auth.uid(),old_data,new_data,why)
$function$;
CREATE OR REPLACE FUNCTION inventory_private.auth_insert()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin insert into public.users(id,email,full_name) values(new.id,new.email,new.raw_user_meta_data->>'full_name') on conflict(id) do nothing; return new; end $function$;
CREATE OR REPLACE FUNCTION inventory_private.can_read_branch(b uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select exists(select 1 from public.user_profiles p join public.branches b1 on b1.id=b
 where p.id=auth.uid() and p.is_active and (p.role='admin' or (p.branch_id=b and b1.is_active)))
$function$;
CREATE OR REPLACE FUNCTION inventory_private.is_admin()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select exists(select 1 from public.user_profiles where id=auth.uid() and role='admin' and is_active)
$function$;
CREATE OR REPLACE FUNCTION inventory_private.latest_session(s uuid)
 RETURNS shift_sessions
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v public.shift_sessions; latest uuid;
begin
 select * into strict v from public.shift_sessions where id=s;
 select id into latest from public.shift_sessions where branch_id=v.branch_id order by business_date desc,case shift when 'night' then 1 else 0 end desc limit 1;
 if latest<>s then raise exception 'DEPENDENT_PERIOD_EXISTS'; end if;
 -- Standalone stock adjustments after close make historical correction unsafe.
 if v.closed_at is not null and exists(select 1 from public.stock_movements where branch_id=v.branch_id and shift_id is null and created_at>v.closed_at) then
 raise exception 'DEPENDENT_PERIOD_EXISTS: later stock adjustment'; end if;
 return v;
end $function$;
CREATE OR REPLACE FUNCTION inventory_private.move_stock(b uuid, p uuid, s uuid, amount numeric, kind text, ref uuid, why text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare balance numeric;
begin
 insert into public.live_stock(branch_id,product_id,quantity) values(b,p,0) on conflict(branch_id,product_id) do nothing;
 update public.live_stock set quantity=quantity+amount,last_shift_id=coalesce(s,last_shift_id),updated_date=clock_timestamp()
 where branch_id=b and product_id=p returning quantity into balance;
 insert into public.stock_movements(branch_id,product_id,shift_id,movement_type,delta,balance_after,reference_id,actor_id,reason)
 values(b,p,s,kind,amount,balance,ref,auth.uid(),why);
end $function$;
CREATE OR REPLACE FUNCTION inventory_private.mutate(op text, rid uuid, j jsonb, ev integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare p public.user_profiles; cached public.mutation_requests; result1 jsonb; payload1 jsonb; module1 text;
begin
 if rid is null or j is null or jsonb_typeof(j)<>'object' then raise exception 'VALIDATION_ERROR: request_id and object payload required'; end if;
 p=inventory_private.profile();
 -- Version 1 deliberately serializes mutations for one business. This avoids
 -- cross-workflow races; scale by branch only after lock-order tests are added.
 perform pg_advisory_xact_lock(492001,1);
 p=inventory_private.profile();
 module1=case when op in('open_shift','save_sales_draft','submit_sales','submit_cash_count') then 'sales'
 when op='confirm_delivery_plan' then 'delivery' when op in('save_expense','remove_expense') then 'expenses' else null end;
 if module1 is null then perform inventory_private.require_admin(); end if;
 payload1=jsonb_build_object('payload',j,'expected_version',ev);
 select * into cached from public.mutation_requests where id=rid;
 if found then
  if cached.actor_id<>auth.uid() or cached.operation<>op or cached.payload<>payload1 then raise exception 'VERSION_CONFLICT: request ID reused for different operation'; end if;
  if cached.result->'data'->>'branch_id' is not null then perform inventory_private.require_branch((cached.result->'data'->>'branch_id')::uuid,module1); end if;
  result1=cached.result;
  -- A former admin may now be staff. Never replay their old financial payload.
  if not inventory_private.is_admin() then
   result1=jsonb_set(result1,'{data}',(result1->'data')-array['sales_total','expected_total','expenses_total','discrepancy','price_snapshot','expected_value','price_per_unit']);
  end if;
  return result1;
 end if;
 if op in('save_branch','save_product','archive_product','save_subcategory','delete_subcategory','set_staff_access','save_settings') then
  result1=inventory_private.admin_mutation(op,j,ev);
 elsif op in('adjust_stock','open_shift','set_opening_stock','save_delivery_plan','cancel_delivery_plan','confirm_delivery_plan','correct_delivery','reverse_delivery') then
  result1=inventory_private.stock_mutation(op,j,ev);
 else result1=inventory_private.sales_mutation(op,j,ev); end if;
 result1=jsonb_build_object('ok',true,'data',result1,'request_id',rid);
 insert into public.mutation_requests(id,actor_id,operation,payload,result) values(rid,auth.uid(),op,payload1,result1);
 return result1;
end $function$;
CREATE OR REPLACE FUNCTION inventory_private.number(j jsonb, k text, scale_count integer DEFAULT 6)
 RETURNS numeric
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare n numeric;
begin
 if j->>k is null then raise exception 'VALIDATION_ERROR: % is required',k; end if;
 n=(j->>k)::numeric;
 if not(n>=0 and n<'Infinity'::numeric) or n<>round(n,scale_count) then raise exception 'VALIDATION_ERROR: invalid %',k; end if;
 return n;
end $function$;
CREATE OR REPLACE FUNCTION inventory_private.profile()
 RETURNS user_profiles
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare p public.user_profiles;
begin
 if auth.uid() is null then raise exception 'UNAUTHENTICATED' using errcode='42501'; end if;
 select * into p from public.user_profiles where id=auth.uid() and is_active;
 if not found then raise exception 'FORBIDDEN: active profile required' using errcode='42501'; end if;
 if p.role='staff' and not exists(select 1 from public.branches where id=p.branch_id and is_active) then
 raise exception 'BRANCH_UNAVAILABLE' using errcode='42501'; end if;
 return p;
end $function$;
CREATE OR REPLACE FUNCTION inventory_private.reason(j jsonb)
 RETURNS text
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
begin if length(trim(coalesce(j->>'reason','')))<3 then raise exception 'VALIDATION_ERROR: reason required'; end if; return trim(j->>'reason'); end $function$;
CREATE OR REPLACE FUNCTION inventory_private.recompute_cash(s uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v public.shift_sessions; sales numeric; expense_sum numeric;
begin
 select * into strict v from public.shift_sessions where id=s;
 select coalesce(sum(expected_value),0) into sales from public.end_of_day_sale where shift_id=s and posted_closing_stock is not null;
 select coalesce(sum(value),0) into expense_sum from public.expenses where shift_id=s and not is_deleted;
 insert into public.daily_cash_report(shift_id,branch_id,report_date,shift,sales_total,expected_total,expenses_total,discrepancy)
 values(s,v.branch_id,v.business_date,v.shift,sales,sales,expense_sum,expense_sum-sales)
 on conflict(shift_id) do update set sales_total=excluded.sales_total,expected_total=excluded.expected_total,
 expenses_total=excluded.expenses_total,counted_cash=public.daily_cash_report.counted_bills+public.daily_cash_report.counted_coins,
 discrepancy=public.daily_cash_report.counted_bills+public.daily_cash_report.counted_coins+excluded.expenses_total-excluded.sales_total;
end $function$;
CREATE OR REPLACE FUNCTION inventory_private.reject_history_change()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
 RAISE EXCEPTION 'IMMUTABLE_HISTORY: append a correction or reversal instead' USING ERRCODE='55000';
END $function$;
CREATE OR REPLACE FUNCTION inventory_private.require_admin()
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin perform inventory_private.profile(); if not inventory_private.is_admin() then raise exception 'FORBIDDEN' using errcode='42501'; end if; end $function$;
CREATE OR REPLACE FUNCTION inventory_private.require_branch(b uuid, module text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare p public.user_profiles;
begin
 p=inventory_private.profile();
 if not exists(select 1 from public.branches where id=b and is_active) then raise exception 'BRANCH_UNAVAILABLE'; end if;
 if p.role='admin' then return; end if;
 if p.branch_id<>b then raise exception 'FORBIDDEN: branch' using errcode='42501'; end if;
 if module is not null and not (case module when 'dashboard' then p.can_access_dashboard when 'delivery' then p.can_access_delivery
 when 'sales' then p.can_access_sales when 'expenses' then p.can_access_expenses when 'reports' then p.can_access_reports else false end)
 then raise exception 'FORBIDDEN: module' using errcode='42501'; end if;
end $function$;
CREATE OR REPLACE FUNCTION inventory_private.sales_mutation(op text, j jsonb, ev integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare s public.shift_sessions; e public.expenses; c public.daily_cash_report; id1 uuid; oldj jsonb; outj jsonb; why text;
begin
 s=inventory_private.latest_session((j->>'shift_id')::uuid);
 perform inventory_private.require_branch(s.branch_id,case when op in('save_expense','remove_expense') then 'expenses' else 'sales' end);
 if s.reopened_at is not null then perform inventory_private.require_admin(); end if;
 if op in('save_expense','remove_expense') then
  -- Expense edit version is its row version; new expense requires session version.
  id1=nullif(j->>'id','')::uuid;
  if id1 is null then perform inventory_private.assert_version(s.version,ev);
  else
   select * into strict e from public.expenses where id=id1 and shift_id=s.id;
   perform inventory_private.assert_version(e.version,ev);
   if not inventory_private.is_admin() and e.submitted_by is distinct from auth.uid() then raise exception 'FORBIDDEN: expense owner' using errcode='42501'; end if;
   if e.is_deleted then raise exception 'VALIDATION_ERROR: expense removed'; end if;
   oldj=to_jsonb(e);
  end if;
 else perform inventory_private.assert_version(s.version,ev); end if;
 case op
 when 'save_sales_draft','submit_sales','correct_shift' then
  if op='correct_shift' then
   perform inventory_private.require_admin(); why=inventory_private.reason(j);
   if s.reopened_at is null then raise exception 'SHIFT_LOCKED: explicitly reopen first'; end if;
  end if;
  oldj=to_jsonb(s);
  perform inventory_private.write_counts(s.id,j->'lines',op<>'save_sales_draft');
  if op='correct_shift' and (j ? 'counted_bills' or j ? 'counted_coins') then
   update public.daily_cash_report set counted_bills=inventory_private.number(j,'counted_bills',2),counted_coins=inventory_private.number(j,'counted_coins',2) where shift_id=s.id;
   perform inventory_private.recompute_cash(s.id);
  end if;
  id1=s.id; select to_jsonb(t) into outj from public.shift_sessions t where id=s.id;
 when 'save_expense','remove_expense' then
  if s.status='locked' then raise exception 'SHIFT_LOCKED'; end if;
  if op='remove_expense' then
   if id1 is null then raise exception 'VALIDATION_ERROR: expense id required'; end if;
   why=inventory_private.reason(j); update public.expenses set is_deleted=true where id=id1;
  elsif id1 is null then
   insert into public.expenses(shift_id,branch_id,expense_date,shift,item,description,value,submitted_by,submitted_by_email)
   values(s.id,s.branch_id,s.business_date,s.shift,trim(j->>'item'),j->>'description',inventory_private.number(j,'value',2),auth.uid(),(select email from public.user_profiles where id=auth.uid())) returning id into id1;
  else
   update public.expenses set item=trim(j->>'item'),description=j->>'description',value=inventory_private.number(j,'value',2) where id=id1;
  end if;
  perform inventory_private.recompute_cash(s.id);
  update public.shift_sessions set updated_at=now() where id=s.id;
  select to_jsonb(t) into outj from public.expenses t where id=id1;
 when 'submit_cash_count' then
  if s.status<>'sales_submitted' then raise exception 'SHIFT_LOCKED: submit sales before cash'; end if;
  perform inventory_private.recompute_cash(s.id);
  update public.daily_cash_report set counted_bills=inventory_private.number(j,'counted_bills',2),counted_coins=inventory_private.number(j,'counted_coins',2),
  is_locked=true,submitted_at=clock_timestamp(),submitted_by=auth.uid(),submitted_by_email=(select email from public.user_profiles where id=auth.uid()) where shift_id=s.id;
  perform inventory_private.recompute_cash(s.id);
  update public.shift_sessions set status='locked',closed_at=clock_timestamp() where id=s.id;
  select * into strict c from public.daily_cash_report where shift_id=s.id;
  id1=c.id; outj=to_jsonb(c);
  if not inventory_private.is_admin() then outj=outj-array['sales_total','expected_total','expenses_total','discrepancy']; end if;
 when 'reopen_shift' then
  perform inventory_private.require_admin(); why=inventory_private.reason(j);
  if s.status='draft' then raise exception 'VALIDATION_ERROR: shift already draft'; end if;
  oldj=to_jsonb(s);
  update public.shift_sessions set status='draft',reopened_at=clock_timestamp() where id=s.id returning to_jsonb(shift_sessions) into outj;
  update public.daily_cash_report set is_locked=false,submitted_at=null where shift_id=s.id;
  id1=s.id;
 else raise exception 'VALIDATION_ERROR: unknown sales operation';
 end case;
 perform inventory_private.audit(op,id1,s.branch_id,op,oldj,outj,why);
 return outj;
end $function$;
CREATE OR REPLACE FUNCTION inventory_private.stock_mutation(op text, j jsonb, ev integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare b uuid; id1 uuid; s public.shift_sessions; prev public.shift_sessions; prod public.products;
 plan public.delivery_plan; receipt public.delivery; x record; line jsonb; oldj jsonb; outj jsonb;
 n numeric; factor numeric; base numeric; delta1 numeric; current_qty numeric; day1 date; shift1 text; why text; v int;
begin
 b=nullif(j->>'branch_id','')::uuid; id1=nullif(j->>'id','')::uuid;
 case op
 when 'adjust_stock' then
  perform inventory_private.require_admin();
  select * into strict prod from public.products where id=(j->>'product_id')::uuid; b=prod.branch_id;
  perform inventory_private.require_branch(b); why=inventory_private.reason(j);
  if exists(select 1 from public.shift_sessions where branch_id=b and status<>'locked') then raise exception 'SHIFT_LOCKED: use opening override or finish shift'; end if;
  select quantity,version into strict current_qty,v from public.live_stock where branch_id=b and product_id=prod.id;
  perform inventory_private.assert_version(v,ev); n=inventory_private.number(j,'quantity');
  perform inventory_private.move_stock(b,prod.id,null,n-current_qty,'adjustment',prod.id,why);
  select to_jsonb(t) into outj from public.live_stock t where branch_id=b and product_id=prod.id;
 when 'open_shift' then
  perform inventory_private.require_branch(b,'sales');
  day1=(j->>'business_date')::date; shift1=j->>'shift';
  if day1 is null or shift1 is null or shift1 not in('day','night') then raise exception 'VALIDATION_ERROR: business_date/shift'; end if;
  if day1>(select (now() at time zone timezone)::date from public.app_settings where id=1) then raise exception 'VALIDATION_ERROR: future date'; end if;
  if not inventory_private.is_admin() and day1<>(select (now() at time zone timezone)::date-case when shift1='night' then 1 else 0 end from public.app_settings where id=1) then
   raise exception 'FORBIDDEN: staff must use current operational date'; end if;
  select * into s from public.shift_sessions where branch_id=b and business_date=day1 and shift=shift1;
  if found then return to_jsonb(s); end if;
  if exists(select 1 from public.shift_sessions where branch_id=b and status<>'locked') then raise exception 'SHIFT_LOCKED: close previous shift first'; end if;
  select * into prev from public.shift_sessions where branch_id=b order by business_date desc,case shift when 'night' then 1 else 0 end desc limit 1;
  if found and (day1,case shift1 when 'night' then 1 else 0 end)<=(prev.business_date,case prev.shift when 'night' then 1 else 0 end) then raise exception 'DEPENDENT_PERIOD_EXISTS'; end if;
  if shift1='night' then
   if not (select night_shift_enabled from public.branches where id=b) then raise exception 'VALIDATION_ERROR: night mode disabled'; end if;
   if prev.id is null or prev.business_date<>day1 or prev.shift<>'day' or prev.status<>'locked' then raise exception 'VALIDATION_ERROR: close same-date day shift first'; end if;
  end if;
  if not exists(select 1 from public.products where branch_id=b and is_active) then raise exception 'VALIDATION_ERROR: create active products first'; end if;
  insert into public.shift_sessions(branch_id,business_date,shift,opened_by) values(b,day1,shift1,auth.uid()) returning * into s;
  insert into public.shift_openings(shift_id,branch_id,product_id,opening_qty,product_name_snapshot,category_snapshot,unit_snapshot,delivery_unit_snapshot,conversion_snapshot,price_snapshot,source)
  select s.id,b,p.id,ls.quantity,p.name,p.category,p.unit,p.delivery_unit,p.delivery_conversion,p.price_per_unit,
   case when prev.id is null then 'initial_stock' else 'previous_closing' end
  from public.products p join public.live_stock ls on ls.product_id=p.id and ls.branch_id=p.branch_id where p.branch_id=b and p.is_active;
  outj=to_jsonb(s); id1=s.id;
 when 'set_opening_stock' then
  perform inventory_private.require_admin(); s=inventory_private.latest_session((j->>'shift_id')::uuid); b=s.branch_id;
  perform inventory_private.require_branch(b); perform inventory_private.assert_version(s.version,ev); why=inventory_private.reason(j);
  if s.status<>'draft' or s.submitted_at is not null then raise exception 'SHIFT_LOCKED: opening can only change before first submission'; end if;
  if jsonb_typeof(j->'lines') is distinct from 'array' or jsonb_array_length(j->'lines')=0 then raise exception 'VALIDATION_ERROR: lines required'; end if;
  if (select count(*)<>count(distinct value->>'product_id') from jsonb_array_elements(j->'lines')) then raise exception 'VALIDATION_ERROR: duplicate product'; end if;
  for line in select value from jsonb_array_elements(j->'lines') loop
   select opening_qty into strict current_qty from public.shift_openings where shift_id=s.id and product_id=(line->>'product_id')::uuid;
   n=inventory_private.number(line,'opening_qty');
   update public.shift_openings set opening_qty=n,source='admin_override',override_reason=why where shift_id=s.id and product_id=(line->>'product_id')::uuid;
   if exists(select 1 from public.end_of_day_sale sale where sale.shift_id=s.id and sale.product_id=(line->>'product_id')::uuid and closing_stock>n+delivered_qty) then raise exception 'VALIDATION_ERROR: opening makes draft count invalid'; end if;
   update public.end_of_day_sale set opening_stock=n where shift_id=s.id and product_id=(line->>'product_id')::uuid;
   perform inventory_private.move_stock(b,(line->>'product_id')::uuid,s.id,n-current_qty,'opening_override',s.id,why);
  end loop;
  update public.shift_sessions set updated_at=now() where id=s.id returning to_jsonb(shift_sessions) into outj; id1=s.id;
 when 'save_delivery_plan' then
  perform inventory_private.require_admin(); perform inventory_private.require_branch(b);
  day1=(j->>'plan_date')::date;
  select * into plan from public.delivery_plan where branch_id=b and plan_date=day1;
  if found then
   perform inventory_private.assert_version(plan.version,ev); if plan.status<>'draft' then raise exception 'ALREADY_CONFIRMED: only draft plans editable'; end if;
   oldj=to_jsonb(plan); update public.delivery_plan set notes=j->>'notes' where id=plan.id returning * into plan;
   delete from public.delivery_plan_item where plan_id=plan.id;
  else
   insert into public.delivery_plan(branch_id,plan_date,notes,created_by,created_by_email)
   values(b,day1,j->>'notes',auth.uid(),(select email from public.user_profiles where id=auth.uid())) returning * into plan;
  end if;
  if jsonb_typeof(j->'lines') is distinct from 'array' or jsonb_array_length(j->'lines')=0 then raise exception 'VALIDATION_ERROR: nonempty lines required'; end if;
  for line in select value from jsonb_array_elements(j->'lines') loop
   select * into strict prod from public.products where id=(line->>'product_id')::uuid and branch_id=b and is_active;
   n=inventory_private.number(line,'planned_qty'); if n<=0 then raise exception 'VALIDATION_ERROR: planned_qty must be positive'; end if;
   base=n*prod.delivery_conversion;
   if base<>round(base,6) then raise exception 'VALIDATION_ERROR: converted quantity exceeds six decimals'; end if;
   insert into public.delivery_plan_item(plan_id,branch_id,product_id,planned_qty,conversion_snapshot,quantity_in_units) values(plan.id,b,prod.id,n,prod.delivery_conversion,base);
  end loop;
  outj=to_jsonb(plan); id1=plan.id;
 when 'cancel_delivery_plan' then
  perform inventory_private.require_admin(); select * into strict plan from public.delivery_plan where id=id1; b=plan.branch_id;
  perform inventory_private.require_branch(b); perform inventory_private.assert_version(plan.version,ev); why=inventory_private.reason(j);
  if plan.status<>'draft' then raise exception 'ALREADY_CONFIRMED'; end if;
  oldj=to_jsonb(plan); update public.delivery_plan set status='cancelled' where id=id1 returning to_jsonb(delivery_plan) into outj;
 when 'confirm_delivery_plan' then
  select * into strict plan from public.delivery_plan where id=id1; b=plan.branch_id;
  perform inventory_private.require_branch(b,'delivery'); perform inventory_private.assert_version(plan.version,ev);
  if plan.status<>'draft' then raise exception 'ALREADY_CONFIRMED'; end if;
  select * into strict s from public.shift_sessions where branch_id=b and business_date=plan.plan_date and shift=j->>'shift';
  if s.status<>'draft' or s.submitted_at is not null then raise exception 'SHIFT_LOCKED: receipts must precede initial sales submission'; end if;
  if not exists(select 1 from public.delivery_plan_item where plan_id=plan.id) then raise exception 'VALIDATION_ERROR: empty plan'; end if;
  for x in select i.*,p.name,p.unit,p.delivery_unit from public.delivery_plan_item i join public.products p on p.id=i.product_id where i.plan_id=plan.id order by i.product_id loop
   if not exists(select 1 from public.shift_openings where shift_id=s.id and product_id=x.product_id) then raise exception 'VALIDATION_ERROR: product not in shift snapshot'; end if;
   insert into public.delivery(plan_item_id,branch_id,product_id,shift_id,delivery_date,shift,quantity_delivered,conversion_snapshot,quantity_in_units,
   product_name_snapshot,unit_snapshot,delivery_unit_snapshot,submitted_by,submitted_by_email)
   values(x.id,b,x.product_id,s.id,plan.plan_date,s.shift,x.planned_qty,x.conversion_snapshot,x.quantity_in_units,x.name,x.unit,x.delivery_unit,auth.uid(),(select email from public.user_profiles where id=auth.uid())) returning * into receipt;
   perform inventory_private.move_stock(b,x.product_id,s.id,x.quantity_in_units,'receipt',receipt.id);
   insert into public.delivery_history(delivery_id,branch_id,product_name,delivery_date,shift,quantity_delivered,quantity_in_units,action,performed_by,performed_by_email,after_data)
   values(receipt.id,b,x.name,plan.plan_date,s.shift,x.planned_qty,x.quantity_in_units,'created',auth.uid(),receipt.submitted_by_email,to_jsonb(receipt));
   update public.end_of_day_sale set delivered_qty=delivered_qty+x.quantity_in_units where shift_id=s.id and product_id=x.product_id;
  end loop;
  update public.shift_sessions set updated_at=now() where id=s.id;
  oldj=to_jsonb(plan); update public.delivery_plan set status='delivered',confirmed_shift=s.shift where id=plan.id returning to_jsonb(delivery_plan) into outj;
 when 'correct_delivery','reverse_delivery' then
  perform inventory_private.require_admin(); select * into strict receipt from public.delivery where id=id1; b=receipt.branch_id;
  perform inventory_private.require_branch(b); perform inventory_private.assert_version(receipt.version,ev); why=inventory_private.reason(j);
  s=inventory_private.latest_session(receipt.shift_id);
  if s.status<>'draft' then raise exception 'SHIFT_LOCKED: reopen latest shift first'; end if;
  if receipt.is_reversed then raise exception 'VALIDATION_ERROR: already reversed'; end if;
  oldj=to_jsonb(receipt);
  if op='correct_delivery' then
   n=inventory_private.number(j,'quantity_delivered'); if n<=0 then raise exception 'VALIDATION_ERROR: use reversal for zero'; end if;
   base=n*receipt.conversion_snapshot;
   if base<>round(base,6) then raise exception 'VALIDATION_ERROR: converted precision'; end if;
   delta1=base-receipt.quantity_in_units;
   update public.delivery set quantity_delivered=n,quantity_in_units=base where id=id1 returning * into receipt;
  else
   delta1=-receipt.quantity_in_units; update public.delivery set is_reversed=true where id=id1 returning * into receipt;
  end if;
  -- Before first count, adjust live inventory. After a posted physical count,
  -- receipt corrections change inferred sales, not that counted physical stock.
  if not exists(select 1 from public.end_of_day_sale where shift_id=s.id and product_id=receipt.product_id and posted_closing_stock is not null) then
   perform inventory_private.move_stock(b,receipt.product_id,s.id,delta1,case when op='reverse_delivery' then 'reversal' else 'delivery_correction' end,id1,why);
  end if;
  update public.end_of_day_sale set delivered_qty=delivered_qty+delta1 where shift_id=s.id and product_id=receipt.product_id;
  if exists(select 1 from public.end_of_day_sale where shift_id=s.id and product_id=receipt.product_id and closing_stock>opening_stock+delivered_qty) then raise exception 'VALIDATION_ERROR: corrected receipt makes closing count invalid'; end if;
  insert into public.delivery_history(delivery_id,branch_id,product_name,delivery_date,shift,quantity_delivered,quantity_in_units,action,performed_by,performed_by_email,reason,before_data,after_data)
  values(id1,b,receipt.product_name_snapshot,receipt.delivery_date,receipt.shift,receipt.quantity_delivered,receipt.quantity_in_units,
  case when op='reverse_delivery' then 'reversed' else 'corrected' end,auth.uid(),(select email from public.user_profiles where id=auth.uid()),why,oldj,to_jsonb(receipt));
  update public.shift_sessions set updated_at=now() where id=s.id;
  outj=to_jsonb(receipt);
 else raise exception 'VALIDATION_ERROR: unknown stock operation';
 end case;
 perform inventory_private.audit(op,id1,b,op,oldj,outj,why);
 return outj;
end $function$;
CREATE OR REPLACE FUNCTION inventory_private.touch_row()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin new.updated_at=clock_timestamp(); new.version=old.version+1; return new; end $function$;
CREATE OR REPLACE FUNCTION inventory_private.write_counts(sid uuid, lines jsonb, finalize boolean)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare s public.shift_sessions; line jsonb; o public.shift_openings; delivered numeric; closing1 numeric; sold numeric; revenue numeric; bal numeric;
begin
 select * into strict s from public.shift_sessions where id=sid;
 if s.status<>'draft' then raise exception 'SHIFT_LOCKED'; end if;
 if s.reopened_at is not null then perform inventory_private.require_admin(); end if;
 if jsonb_typeof(lines) is distinct from 'array' or jsonb_array_length(lines)=0 then raise exception 'VALIDATION_ERROR: counts required'; end if;
 if (select count(*)<>count(distinct value->>'product_id') from jsonb_array_elements(lines)) then raise exception 'VALIDATION_ERROR: duplicate product'; end if;
 if finalize and jsonb_array_length(lines)<>(select count(*) from public.shift_openings where shift_id=sid) then raise exception 'VALIDATION_ERROR: count every product'; end if;
 for line in select value from jsonb_array_elements(lines) order by value->>'product_id' loop
  select * into strict o from public.shift_openings where shift_id=sid and product_id=(line->>'product_id')::uuid;
  select coalesce(sum(quantity_in_units),0) into delivered from public.delivery where shift_id=sid and product_id=o.product_id and not is_reversed;
  closing1=case when not finalize and line->>'closing_stock' is null then null else inventory_private.number(line,'closing_stock') end;
  if closing1>o.opening_qty+delivered then raise exception 'VALIDATION_ERROR: closing exceeds available for %',o.product_id; end if;
  sold=case when o.category_snapshot='consumable' then 0 else o.opening_qty+delivered-coalesce(closing1,0) end;
  revenue=round(sold*o.price_snapshot,2);
  insert into public.end_of_day_sale(shift_id,branch_id,product_id,sale_date,shift,opening_stock,delivered_qty,closing_stock,consumable_checked,
  price_snapshot,product_name_snapshot,category_snapshot,unit_snapshot,delivery_unit_snapshot,conversion_snapshot)
  values(sid,s.branch_id,o.product_id,s.business_date,s.shift,o.opening_qty,delivered,closing1,
  o.category_snapshot='consumable' and coalesce((line->>'consumable_checked')::bool,false),o.price_snapshot,o.product_name_snapshot,o.category_snapshot,o.unit_snapshot,o.delivery_unit_snapshot,o.conversion_snapshot)
  on conflict(shift_id,product_id) do update set opening_stock=excluded.opening_stock,delivered_qty=excluded.delivered_qty,
  closing_stock=excluded.closing_stock,consumable_checked=excluded.consumable_checked;
  if finalize then
   select quantity into strict bal from public.live_stock where branch_id=s.branch_id and product_id=o.product_id;
   -- Latest shift is serialized; setting the physical count via a delta also
   -- handles corrections and repeated posted counts without double deduction.
   perform inventory_private.move_stock(s.branch_id,o.product_id,sid,closing1-bal,
   case when o.category_snapshot='consumable' then 'consumable_count' else 'sale_count' end,sid);
   update public.end_of_day_sale set units_sold=sold,expected_value=revenue,posted_closing_stock=closing1,posted_version=version+1,
   submitted_by=auth.uid(),submitted_by_email=(select email from public.user_profiles where id=auth.uid()) where shift_id=sid and product_id=o.product_id;
  end if;
 end loop;
 update public.shift_sessions set status=case when finalize then 'sales_submitted' else 'draft' end,
 submitted_at=case when finalize then clock_timestamp() else submitted_at end where id=sid;
 if finalize then perform inventory_private.recompute_cash(sid); end if;
end $function$;
CREATE OR REPLACE FUNCTION public.adjust_stock(p_request_id uuid, p_payload jsonb, p_expected_version integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ select inventory_private.mutate('adjust_stock',p_request_id,p_payload,p_expected_version) $function$;
CREATE OR REPLACE FUNCTION public.archive_product(p_request_id uuid, p_payload jsonb, p_expected_version integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ select inventory_private.mutate('archive_product',p_request_id,p_payload,p_expected_version) $function$;
CREATE OR REPLACE FUNCTION public.cancel_delivery_plan(p_request_id uuid, p_payload jsonb, p_expected_version integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ select inventory_private.mutate('cancel_delivery_plan',p_request_id,p_payload,p_expected_version) $function$;
CREATE OR REPLACE FUNCTION public.confirm_delivery_plan(p_request_id uuid, p_payload jsonb, p_expected_version integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ select inventory_private.mutate('confirm_delivery_plan',p_request_id,p_payload,p_expected_version) $function$;
CREATE OR REPLACE FUNCTION public.correct_delivery(p_request_id uuid, p_payload jsonb, p_expected_version integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ select inventory_private.mutate('correct_delivery',p_request_id,p_payload,p_expected_version) $function$;
CREATE OR REPLACE FUNCTION public.correct_shift(p_request_id uuid, p_payload jsonb, p_expected_version integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ select inventory_private.mutate('correct_shift',p_request_id,p_payload,p_expected_version) $function$;
CREATE OR REPLACE FUNCTION public.delete_staff_account(p_request_id uuid, p_payload jsonb, p_expected_version integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
 actor uuid; target uuid; target_email text; profile public.user_profiles;
 cached public.mutation_requests; envelope jsonb; response jsonb;
BEGIN
 PERFORM inventory_private.require_admin();
 PERFORM pg_advisory_xact_lock(492001,1);
 PERFORM inventory_private.require_admin();
 actor := auth.uid();
 IF p_request_id IS NULL OR p_payload IS NULL OR jsonb_typeof(p_payload) <> 'object' THEN
  RAISE EXCEPTION 'VALIDATION_ERROR: request ID and account details required';
 END IF;
 envelope := jsonb_build_object('payload',p_payload,'expected_version',p_expected_version);
 SELECT * INTO cached FROM public.mutation_requests WHERE id=p_request_id;
 IF FOUND THEN
  IF cached.actor_id<>actor OR cached.operation<>'delete_staff_account' OR cached.payload<>envelope THEN
   RAISE EXCEPTION 'VERSION_CONFLICT: request ID reused for different operation';
  END IF;
  RETURN cached.result;
 END IF;
 target := nullif(p_payload->>'id','')::uuid;
 IF target IS NULL THEN RAISE EXCEPTION 'VALIDATION_ERROR: choose an account'; END IF;
 IF target=actor THEN RAISE EXCEPTION 'VALIDATION_ERROR: you cannot delete your own account'; END IF;
 SELECT email INTO target_email FROM auth.users WHERE id=target FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'VALIDATION_ERROR: account no longer exists; refresh Staff'; END IF;
 IF nullif(trim(p_payload->>'confirm_email'),'') IS NULL OR
    lower(trim(p_payload->>'confirm_email')) IS DISTINCT FROM lower(target_email) THEN
  RAISE EXCEPTION 'VALIDATION_ERROR: type the account email to confirm deletion';
 END IF;
 SELECT * INTO profile FROM public.user_profiles WHERE id=target FOR UPDATE;
 IF FOUND THEN
  PERFORM inventory_private.assert_version(profile.version,p_expected_version);
  IF profile.role='admin' AND profile.is_active AND
     (SELECT count(*) FROM public.user_profiles WHERE role='admin' AND is_active)<=1 THEN
   RAISE EXCEPTION 'VALIDATION_ERROR: cannot delete the last active administrator';
  END IF;
 ELSIF p_expected_version IS NOT NULL THEN
  RAISE EXCEPTION 'VERSION_CONFLICT: account access changed; refresh Staff';
 END IF;
 IF EXISTS (SELECT 1 FROM storage.objects WHERE owner=target OR owner_id=target::text) THEN
  RAISE EXCEPTION 'VALIDATION_ERROR: transfer or remove this account''s stored files before deletion';
 END IF;
 PERFORM inventory_private.audit('account',target,profile.branch_id,'delete_account',
  jsonb_build_object('email',target_email,'profile',to_jsonb(profile)),
  jsonb_build_object('deleted',true),'Administrator confirmed account email');
 DELETE FROM public.user_profiles WHERE id=target;
 -- Supabase's foreign keys cascade identities, sessions, and refresh tokens.
 DELETE FROM auth.users WHERE id=target;
 response := jsonb_build_object('ok',true,'data',jsonb_build_object('id',target,'deleted',true),'request_id',p_request_id);
 INSERT INTO public.mutation_requests(id,actor_id,operation,payload,result)
 VALUES(p_request_id,actor,'delete_staff_account',envelope,response);
 RETURN response;
END;
$function$;
CREATE OR REPLACE FUNCTION public.delete_subcategory(p_request_id uuid, p_payload jsonb, p_expected_version integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ select inventory_private.mutate('delete_subcategory',p_request_id,p_payload,p_expected_version) $function$;
CREATE OR REPLACE FUNCTION public.get_app_context()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare p public.user_profiles;
begin
 p=inventory_private.profile();
 return jsonb_build_object('profile',to_jsonb(p),'settings',(select to_jsonb(a) from public.app_settings a where id=1),
 'branches',(select coalesce(jsonb_agg(to_jsonb(b) order by b.name),'[]') from public.branches b where p.role='admin' or (b.id=p.branch_id and b.is_active)));
end $function$;
CREATE OR REPLACE FUNCTION public.get_business_clock()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE zone text; today date;
BEGIN
 PERFORM inventory_private.profile();
 SELECT timezone INTO STRICT zone FROM public.app_settings WHERE id=1;
 today=(now() AT TIME ZONE zone)::date;
 RETURN jsonb_build_object('today',today,'night_date',today-1,'timezone',zone,'server_time',now());
END $function$;
CREATE OR REPLACE FUNCTION public.get_catalog(p_branch_id uuid, p_search text DEFAULT ''::text, p_active_only boolean DEFAULT true, p_limit integer DEFAULT 100, p_offset integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare rows1 jsonb; total1 int;
begin
 perform inventory_private.require_branch(p_branch_id);
 select count(*) into total1 from public.products where branch_id=p_branch_id and (not p_active_only or is_active) and name ilike '%'||coalesce(p_search,'')||'%';
 select coalesce(jsonb_agg(case when inventory_private.is_admin() then to_jsonb(x) else to_jsonb(x)-'price_per_unit' end order by x.name,x.id),'[]') into rows1
 from (select * from public.products where branch_id=p_branch_id and (not p_active_only or is_active) and name ilike '%'||coalesce(p_search,'')||'%'
 order by name,id limit greatest(1,least(coalesce(p_limit,100),500)) offset greatest(coalesce(p_offset,0),0)) x;
 return jsonb_build_object('rows',rows1,'total',total1);
end $function$;
CREATE OR REPLACE FUNCTION public.get_catalog_filtered(p_branch_id uuid, p_search text DEFAULT ''::text, p_active_only boolean DEFAULT true, p_limit integer DEFAULT 100, p_offset integer DEFAULT 0, p_category text DEFAULT 'all'::text, p_subcategory text DEFAULT 'all'::text, p_status text DEFAULT 'all'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare rows1 jsonb; total1 int;
begin
 perform inventory_private.require_branch(p_branch_id);
 select count(*) into total1 from public.products where branch_id=p_branch_id and (not p_active_only or is_active) and name ilike '%'||coalesce(p_search,'')||'%' and (p_category='all' or category=p_category) and (p_subcategory='all' or (p_subcategory='none' and subcategory_id is null) or subcategory_id::text=p_subcategory) and (p_status='all' or (p_status='active' and is_active) or (p_status='archived' and not is_active));
 select coalesce(jsonb_agg(case when inventory_private.is_admin() then to_jsonb(x) else to_jsonb(x)-'price_per_unit' end order by x.name,x.id),'[]') into rows1
 from (select * from public.products where branch_id=p_branch_id and (not p_active_only or is_active) and name ilike '%'||coalesce(p_search,'')||'%' and (p_category='all' or category=p_category) and (p_subcategory='all' or (p_subcategory='none' and subcategory_id is null) or subcategory_id::text=p_subcategory) and (p_status='all' or (p_status='active' and is_active) or (p_status='archived' and not is_active))
 order by name,id limit greatest(1,least(coalesce(p_limit,100),500)) offset greatest(coalesce(p_offset,0),0)) x;
 return jsonb_build_object('rows',rows1,'total',total1);
end $function$;
CREATE OR REPLACE FUNCTION public.get_delivery_history_filtered(p_branch_id uuid, p_date_from date, p_date_to date, p_shift text DEFAULT 'all'::text, p_audit boolean DEFAULT false, p_limit integer DEFAULT 25, p_offset integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE rows1 jsonb; total1 int; table1 text;
BEGIN
 PERFORM inventory_private.require_branch(p_branch_id,'delivery');
 IF p_audit THEN PERFORM inventory_private.require_admin(); END IF;
 IF p_date_from IS NULL OR p_date_to IS NULL OR p_date_to<p_date_from OR p_shift NOT IN ('all','day','night') THEN RAISE EXCEPTION 'VALIDATION_ERROR: date or shift filter'; END IF;
 table1=CASE WHEN p_audit THEN 'delivery_history' ELSE 'delivery' END;
 EXECUTE format('SELECT count(*) FROM public.%I WHERE branch_id=$1 AND delivery_date BETWEEN $2 AND $3 AND ($4=''all'' OR shift=$4)',table1) INTO total1 USING p_branch_id,p_date_from,p_date_to,p_shift;
 EXECUTE format('SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.delivery_date DESC,x.created_at DESC,x.id),''[]''::jsonb) FROM (SELECT * FROM public.%I WHERE branch_id=$1 AND delivery_date BETWEEN $2 AND $3 AND ($4=''all'' OR shift=$4) ORDER BY delivery_date DESC,created_at DESC,id LIMIT $5 OFFSET $6) x',table1) INTO rows1 USING p_branch_id,p_date_from,p_date_to,p_shift,greatest(1,least(coalesce(p_limit,25),500)),greatest(coalesce(p_offset,0),0);
 RETURN jsonb_build_object('rows',rows1,'total',total1);
END $function$;
CREATE OR REPLACE FUNCTION public.get_operation_context(p_branch_id uuid, p_business_date date, p_shift text, p_module text DEFAULT 'sales'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE s public.shift_sessions; latest uuid; eligible boolean=false;
BEGIN
 IF p_module NOT IN ('dashboard','delivery','sales','expenses','reports') THEN RAISE EXCEPTION 'FORBIDDEN: module'; END IF;
 PERFORM inventory_private.require_branch(p_branch_id,p_module);
 SELECT * INTO s FROM public.shift_sessions WHERE branch_id=p_branch_id AND business_date=p_business_date AND shift=p_shift;
 IF s.id IS NULL THEN RETURN jsonb_build_object('session',null,'can_reopen',false,'can_override_opening',false); END IF;
 SELECT id INTO latest FROM public.shift_sessions WHERE branch_id=p_branch_id ORDER BY business_date DESC,CASE shift WHEN 'night' THEN 1 ELSE 0 END DESC LIMIT 1;
 eligible=inventory_private.is_admin() AND latest=s.id AND NOT EXISTS(SELECT 1 FROM public.stock_movements WHERE branch_id=p_branch_id AND shift_id IS NULL AND created_at>s.closed_at);
 RETURN jsonb_build_object('session',to_jsonb(s),'can_reopen',eligible AND s.status<>'draft','can_override_opening',eligible AND s.status='draft' AND s.submitted_at IS NULL);
END $function$;
CREATE OR REPLACE FUNCTION public.get_records(p_resource text, p_branch_id uuid DEFAULT NULL::uuid, p_parent_id uuid DEFAULT NULL::uuid, p_limit integer DEFAULT 50, p_offset integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare rows1 jsonb; table1 text; filter1 text; total1 int; module1 text;
begin
 perform inventory_private.profile();
 case p_resource
 when 'staff' then perform inventory_private.require_admin(); table1='user_profiles'; filter1='true';
 when 'branches' then perform inventory_private.require_admin(); table1='branches'; filter1='true';
 when 'subcategories' then table1='subcategories'; filter1='branch_id=$1';
 when 'delivery_plans' then table1='delivery_plan'; filter1='branch_id=$1'; module1='delivery';
 when 'delivery_plan_items' then table1='delivery_plan_item'; filter1='branch_id=$1 and plan_id=$2'; module1='delivery';
 when 'deliveries' then table1='delivery'; filter1='branch_id=$1'; module1='delivery';
 when 'delivery_history' then perform inventory_private.require_admin(); table1='delivery_history'; filter1='branch_id=$1';
 when 'expenses' then table1='expenses'; filter1='branch_id=$1 and shift_id=$2 and not is_deleted'; module1='expenses';
 when 'audit' then perform inventory_private.require_admin(); table1='audit_log'; filter1='branch_id=$1';
 when 'sales_lines' then
  perform inventory_private.require_branch(p_branch_id,'reports');
  select coalesce(jsonb_agg(case when inventory_private.is_admin() then to_jsonb(x) else to_jsonb(x)-array['price_snapshot','expected_value','units_sold'] end order by x.product_id),'[]') into rows1
  from (select * from public.end_of_day_sale where branch_id=p_branch_id and shift_id=p_parent_id order by product_id
  limit greatest(1,least(coalesce(p_limit,50),500)) offset greatest(coalesce(p_offset,0),0)) x;
  select count(*) into total1 from public.end_of_day_sale where branch_id=p_branch_id and shift_id=p_parent_id;
  return jsonb_build_object('rows',rows1,'total',total1);
 else raise exception 'VALIDATION_ERROR: resource not supported'; end case;
 if p_resource not in('staff','branches') then perform inventory_private.require_branch(p_branch_id,module1); end if;
 execute format('select count(*) from public.%I where %s',table1,filter1) into total1 using p_branch_id,p_parent_id;
 execute format('select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at desc,x.id),''[]''::jsonb) from
 (select * from public.%I where %s order by created_at desc,id limit $3 offset $4) x',table1,filter1)
 into rows1 using p_branch_id,p_parent_id,greatest(1,least(coalesce(p_limit,50),500)),greatest(coalesce(p_offset,0),0);
 return jsonb_build_object('rows',rows1,'total',total1);
end $function$;
CREATE OR REPLACE FUNCTION public.get_reports(p_branch_id uuid, p_date_from date, p_date_to date, p_limit integer DEFAULT 50, p_offset integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare rows1 jsonb; total1 int; totals jsonb;
begin
 perform inventory_private.require_branch(p_branch_id,'reports');
 if p_date_from is null or p_date_to is null or p_date_to<p_date_from then raise exception 'VALIDATION_ERROR: date range'; end if;
 select count(*) into total1 from public.shift_sessions where branch_id=p_branch_id and business_date between p_date_from and p_date_to;
 select coalesce(jsonb_agg(case when inventory_private.is_admin() then to_jsonb(x) else to_jsonb(x)-'cash' end order by x.business_date desc,x.shift desc),'[]') into rows1
 from (select s.*, s.business_date-((extract(dow from s.business_date)::int-a.week_start+7)%7) week_start,
 (select count(*) from public.shift_openings where shift_id=s.id) product_count,
 case when c.submitted_at is null then 'awaiting_cash_count' else 'submitted' end cash_status,
 case when c.id is null then null else to_jsonb(c) end cash
 from public.shift_sessions s cross join public.app_settings a left join public.daily_cash_report c on c.shift_id=s.id
 where s.branch_id=p_branch_id and s.business_date between p_date_from and p_date_to
 order by s.business_date desc,s.shift desc limit greatest(1,least(coalesce(p_limit,50),500)) offset greatest(coalesce(p_offset,0),0)) x;
 if inventory_private.is_admin() then
  select jsonb_build_object('sales',coalesce(sum(sales_total),0),'expenses',coalesce(sum(expenses_total),0),
  'counted_cash',coalesce(sum(counted_cash) filter(where submitted_at is not null),0),
  'discrepancy',coalesce(sum(discrepancy) filter(where submitted_at is not null),0)) into totals
  from public.daily_cash_report where branch_id=p_branch_id and report_date between p_date_from and p_date_to;
 end if;
 return jsonb_build_object('rows',rows1,'total',total1,'totals',totals);
end $function$;
CREATE OR REPLACE FUNCTION public.get_reports_filtered(p_branch_id uuid, p_date_from date, p_date_to date, p_limit integer DEFAULT 50, p_offset integer DEFAULT 0, p_shift text DEFAULT 'all'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare rows1 jsonb; total1 int; totals jsonb;
begin
 if p_shift not in ('all','day','night') then raise exception 'VALIDATION_ERROR: shift filter'; end if;
 perform inventory_private.require_branch(p_branch_id,'reports');
 if p_date_from is null or p_date_to is null or p_date_to<p_date_from then raise exception 'VALIDATION_ERROR: date range'; end if;
 select count(*) into total1 from public.shift_sessions where branch_id=p_branch_id and business_date between p_date_from and p_date_to and (p_shift='all' or shift=p_shift);
 select coalesce(jsonb_agg(case when inventory_private.is_admin() then to_jsonb(x) else to_jsonb(x)-'cash' end order by x.business_date desc,x.shift desc),'[]') into rows1
 from (select s.*, s.business_date-((extract(dow from s.business_date)::int-a.week_start+7)%7) week_start,
 (select count(*) from public.shift_openings where shift_id=s.id) product_count,
 case when c.submitted_at is null then 'awaiting_cash_count' else 'submitted' end cash_status,
 case when c.id is null then null else to_jsonb(c) end cash
 from public.shift_sessions s cross join public.app_settings a left join public.daily_cash_report c on c.shift_id=s.id
 where s.branch_id=p_branch_id and s.business_date between p_date_from and p_date_to and (p_shift='all' or s.shift=p_shift)
 order by s.business_date desc,s.shift desc limit greatest(1,least(coalesce(p_limit,50),500)) offset greatest(coalesce(p_offset,0),0)) x;
 if inventory_private.is_admin() then
  select jsonb_build_object('sales',coalesce(sum(sales_total),0),'expenses',coalesce(sum(expenses_total),0),
  'counted_cash',coalesce(sum(counted_cash) filter(where submitted_at is not null),0),
  'discrepancy',coalesce(sum(discrepancy) filter(where submitted_at is not null),0)) into totals
  from public.daily_cash_report where branch_id=p_branch_id and report_date between p_date_from and p_date_to and (p_shift='all' or shift=p_shift);
 end if;
 return jsonb_build_object('rows',rows1,'total',total1,'totals',totals);
end $function$;
CREATE OR REPLACE FUNCTION public.get_shift_summary(p_branch_id uuid, p_business_date date, p_shift text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare s public.shift_sessions; c public.daily_cash_report; cash1 jsonb;
begin
 perform inventory_private.require_branch(p_branch_id,'sales');
 select * into s from public.shift_sessions where branch_id=p_branch_id and business_date=p_business_date and shift=p_shift;
 if not found then return jsonb_build_object('session',null,'cash',null,'cash_status','not_started'); end if;
 select * into c from public.daily_cash_report where shift_id=s.id;
 cash1=case when c.id is null then null else to_jsonb(c) end;
 if not inventory_private.is_admin() then cash1=cash1-array['sales_total','expected_total','expenses_total','discrepancy']; end if;
 return jsonb_build_object('session',to_jsonb(s),'cash',cash1,'cash_status',case when c.submitted_at is null then 'awaiting_cash_count' else 'submitted' end);
end $function$;
CREATE OR REPLACE FUNCTION public.get_staff_directory()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE result jsonb;
BEGIN
 PERFORM inventory_private.require_admin();
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',a.id,'email',a.email,'profile',to_jsonb(p)) ORDER BY a.email),'[]'::jsonb) INTO result
 FROM auth.users a LEFT JOIN public.user_profiles p ON p.id=a.id;
 RETURN result;
END $function$;
CREATE OR REPLACE FUNCTION public.get_stock_summary(p_branch_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare rows1 jsonb; totals jsonb;
begin
 perform inventory_private.require_branch(p_branch_id);
 select coalesce(jsonb_agg(case when inventory_private.is_admin() then to_jsonb(x) else to_jsonb(x)-array['price_per_unit','stock_value'] end order by x.name,x.product_id),'[]') into rows1
 from (select p.id product_id,p.name,p.category,p.unit,p.delivery_unit,p.delivery_conversion,p.subcategory_id,p.price_per_unit,l.quantity,l.version,l.updated_date,
 round(l.quantity*p.price_per_unit,2) stock_value from public.products p join public.live_stock l on l.product_id=p.id where p.branch_id=p_branch_id and p.is_active) x;
 select jsonb_build_object('saleable_count',count(*) filter(where p.category='saleable'),'consumable_count',count(*) filter(where p.category='consumable'),
 'saleable_quantity',coalesce(sum(l.quantity) filter(where p.category='saleable'),0),'consumable_quantity',coalesce(sum(l.quantity) filter(where p.category='consumable'),0),
 'quantity_label','Mixed base units','valuation',coalesce(sum(round(l.quantity*p.price_per_unit,2)),0)) into totals
 from public.products p join public.live_stock l on l.product_id=p.id where p.branch_id=p_branch_id and p.is_active;
 if not inventory_private.is_admin() then totals=totals-'valuation'; end if;
 return jsonb_build_object('rows',rows1,'totals',totals);
end $function$;
CREATE OR REPLACE FUNCTION public.get_worksheet(p_branch_id uuid, p_business_date date, p_shift text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare s public.shift_sessions; rows1 jsonb;
begin
 perform inventory_private.require_branch(p_branch_id,'sales');
 select * into s from public.shift_sessions where branch_id=p_branch_id and business_date=p_business_date and shift=p_shift;
 if not found then return jsonb_build_object('session',null,'rows','[]'::jsonb); end if;
 select coalesce(jsonb_agg(case when inventory_private.is_admin() then to_jsonb(x) else to_jsonb(x)-array['price_snapshot','expected_value','units_sold'] end order by x.product_name_snapshot,x.product_id),'[]') into rows1
 from (select o.product_id,o.product_name_snapshot,o.category_snapshot,o.unit_snapshot,o.delivery_unit_snapshot,o.conversion_snapshot,o.price_snapshot,o.opening_qty,
 coalesce((select sum(quantity_in_units) from public.delivery where shift_id=s.id and product_id=o.product_id and not is_reversed),0) delivered_qty,
 sale.closing_stock,coalesce(sale.consumable_checked,false) consumable_checked,sale.units_sold,sale.expected_value,sale.version
 from public.shift_openings o left join public.end_of_day_sale sale on sale.shift_id=o.shift_id and sale.product_id=o.product_id where o.shift_id=s.id) x;
 return jsonb_build_object('session',to_jsonb(s),'rows',rows1);
end $function$;
CREATE OR REPLACE FUNCTION public.open_shift(p_request_id uuid, p_payload jsonb, p_expected_version integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ select inventory_private.mutate('open_shift',p_request_id,p_payload,p_expected_version) $function$;
CREATE OR REPLACE FUNCTION public.remove_expense(p_request_id uuid, p_payload jsonb, p_expected_version integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ select inventory_private.mutate('remove_expense',p_request_id,p_payload,p_expected_version) $function$;
CREATE OR REPLACE FUNCTION public.reopen_shift(p_request_id uuid, p_payload jsonb, p_expected_version integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ select inventory_private.mutate('reopen_shift',p_request_id,p_payload,p_expected_version) $function$;
CREATE OR REPLACE FUNCTION public.reverse_delivery(p_request_id uuid, p_payload jsonb, p_expected_version integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ select inventory_private.mutate('reverse_delivery',p_request_id,p_payload,p_expected_version) $function$;
CREATE OR REPLACE FUNCTION public.save_branch(p_request_id uuid, p_payload jsonb, p_expected_version integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ select inventory_private.mutate('save_branch',p_request_id,p_payload,p_expected_version) $function$;
CREATE OR REPLACE FUNCTION public.save_delivery_plan(p_request_id uuid, p_payload jsonb, p_expected_version integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ select inventory_private.mutate('save_delivery_plan',p_request_id,p_payload,p_expected_version) $function$;
CREATE OR REPLACE FUNCTION public.save_expense(p_request_id uuid, p_payload jsonb, p_expected_version integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ select inventory_private.mutate('save_expense',p_request_id,p_payload,p_expected_version) $function$;
CREATE OR REPLACE FUNCTION public.save_product(p_request_id uuid, p_payload jsonb, p_expected_version integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ select inventory_private.mutate('save_product',p_request_id,p_payload,p_expected_version) $function$;
CREATE OR REPLACE FUNCTION public.save_sales_draft(p_request_id uuid, p_payload jsonb, p_expected_version integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ select inventory_private.mutate('save_sales_draft',p_request_id,p_payload,p_expected_version) $function$;
CREATE OR REPLACE FUNCTION public.save_settings(p_request_id uuid, p_payload jsonb, p_expected_version integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ select inventory_private.mutate('save_settings',p_request_id,p_payload,p_expected_version) $function$;
CREATE OR REPLACE FUNCTION public.save_subcategory(p_request_id uuid, p_payload jsonb, p_expected_version integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ select inventory_private.mutate('save_subcategory',p_request_id,p_payload,p_expected_version) $function$;
CREATE OR REPLACE FUNCTION public.set_opening_stock(p_request_id uuid, p_payload jsonb, p_expected_version integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ select inventory_private.mutate('set_opening_stock',p_request_id,p_payload,p_expected_version) $function$;
CREATE OR REPLACE FUNCTION public.set_staff_access(p_request_id uuid, p_payload jsonb, p_expected_version integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ select inventory_private.mutate('set_staff_access',p_request_id,p_payload,p_expected_version) $function$;
CREATE OR REPLACE FUNCTION public.submit_cash_count(p_request_id uuid, p_payload jsonb, p_expected_version integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ select inventory_private.mutate('submit_cash_count',p_request_id,p_payload,p_expected_version) $function$;
CREATE OR REPLACE FUNCTION public.submit_sales(p_request_id uuid, p_payload jsonb, p_expected_version integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ select inventory_private.mutate('submit_sales',p_request_id,p_payload,p_expected_version) $function$;

-- Triggers
CREATE TRIGGER inventory_touch BEFORE UPDATE ON public.app_settings FOR EACH ROW EXECUTE FUNCTION inventory_private.touch_row();
CREATE TRIGGER inventory_immutable BEFORE DELETE OR UPDATE ON public.audit_log FOR EACH ROW EXECUTE FUNCTION inventory_private.reject_history_change();
CREATE TRIGGER inventory_no_truncate BEFORE TRUNCATE ON public.audit_log FOR EACH STATEMENT EXECUTE FUNCTION inventory_private.reject_history_change();
CREATE TRIGGER inventory_auth_insert AFTER INSERT ON auth.users FOR EACH ROW EXECUTE FUNCTION inventory_private.auth_insert();
CREATE TRIGGER inventory_touch BEFORE UPDATE ON public.branches FOR EACH ROW EXECUTE FUNCTION inventory_private.touch_row();
CREATE TRIGGER inventory_touch BEFORE UPDATE ON public.daily_cash_report FOR EACH ROW EXECUTE FUNCTION inventory_private.touch_row();
CREATE TRIGGER inventory_touch BEFORE UPDATE ON public.delivery FOR EACH ROW EXECUTE FUNCTION inventory_private.touch_row();
CREATE TRIGGER inventory_immutable BEFORE DELETE OR UPDATE ON public.delivery_history FOR EACH ROW EXECUTE FUNCTION inventory_private.reject_history_change();
CREATE TRIGGER inventory_no_truncate BEFORE TRUNCATE ON public.delivery_history FOR EACH STATEMENT EXECUTE FUNCTION inventory_private.reject_history_change();
CREATE TRIGGER inventory_touch BEFORE UPDATE ON public.delivery_plan FOR EACH ROW EXECUTE FUNCTION inventory_private.touch_row();
CREATE TRIGGER inventory_touch BEFORE UPDATE ON public.delivery_plan_item FOR EACH ROW EXECUTE FUNCTION inventory_private.touch_row();
CREATE TRIGGER inventory_touch BEFORE UPDATE ON public.end_of_day_sale FOR EACH ROW EXECUTE FUNCTION inventory_private.touch_row();
CREATE TRIGGER inventory_touch BEFORE UPDATE ON public.expenses FOR EACH ROW EXECUTE FUNCTION inventory_private.touch_row();
CREATE TRIGGER inventory_touch BEFORE UPDATE ON public.live_stock FOR EACH ROW EXECUTE FUNCTION inventory_private.touch_row();
CREATE TRIGGER inventory_immutable BEFORE DELETE OR UPDATE ON public.mutation_requests FOR EACH ROW EXECUTE FUNCTION inventory_private.reject_history_change();
CREATE TRIGGER inventory_no_truncate BEFORE TRUNCATE ON public.mutation_requests FOR EACH STATEMENT EXECUTE FUNCTION inventory_private.reject_history_change();
CREATE TRIGGER inventory_touch BEFORE UPDATE ON public.products FOR EACH ROW EXECUTE FUNCTION inventory_private.touch_row();
CREATE TRIGGER inventory_touch BEFORE UPDATE ON public.shift_openings FOR EACH ROW EXECUTE FUNCTION inventory_private.touch_row();
CREATE TRIGGER inventory_touch BEFORE UPDATE ON public.shift_sessions FOR EACH ROW EXECUTE FUNCTION inventory_private.touch_row();
CREATE TRIGGER inventory_immutable BEFORE DELETE OR UPDATE ON public.stock_movements FOR EACH ROW EXECUTE FUNCTION inventory_private.reject_history_change();
CREATE TRIGGER inventory_no_truncate BEFORE TRUNCATE ON public.stock_movements FOR EACH STATEMENT EXECUTE FUNCTION inventory_private.reject_history_change();
CREATE TRIGGER inventory_touch BEFORE UPDATE ON public.subcategories FOR EACH ROW EXECUTE FUNCTION inventory_private.touch_row();
CREATE TRIGGER inventory_touch BEFORE UPDATE ON public.user_profiles FOR EACH ROW EXECUTE FUNCTION inventory_private.touch_row();
CREATE TRIGGER inventory_touch BEFORE UPDATE ON public.users FOR EACH ROW EXECUTE FUNCTION inventory_private.touch_row();

-- Policies
create policy "admin_read" on public."app_settings" as permissive for select to authenticated using (inventory_private.is_admin());
create policy "admin_read" on public."audit_log" as permissive for select to authenticated using (inventory_private.is_admin());
create policy "admin_read" on public."branches" as permissive for select to authenticated using (inventory_private.is_admin());
create policy "branch_read" on public."branches" as permissive for select to authenticated using (inventory_private.can_read_branch(id));
create policy "admin_read" on public."daily_cash_report" as permissive for select to authenticated using (inventory_private.is_admin());
create policy "admin_read" on public."delivery" as permissive for select to authenticated using (inventory_private.is_admin());
create policy "admin_read" on public."delivery_history" as permissive for select to authenticated using (inventory_private.is_admin());
create policy "admin_read" on public."delivery_plan" as permissive for select to authenticated using (inventory_private.is_admin());
create policy "admin_read" on public."delivery_plan_item" as permissive for select to authenticated using (inventory_private.is_admin());
create policy "admin_read" on public."end_of_day_sale" as permissive for select to authenticated using (inventory_private.is_admin());
create policy "admin_read" on public."expenses" as permissive for select to authenticated using (inventory_private.is_admin());
create policy "admin_read" on public."live_stock" as permissive for select to authenticated using (inventory_private.is_admin());
create policy "stock_read" on public."live_stock" as permissive for select to authenticated using (inventory_private.can_read_branch(branch_id));
create policy "admin_read" on public."products" as permissive for select to authenticated using (inventory_private.is_admin());
create policy "admin_read" on public."shift_openings" as permissive for select to authenticated using (inventory_private.is_admin());
create policy "admin_read" on public."shift_sessions" as permissive for select to authenticated using (inventory_private.is_admin());
create policy "admin_read" on public."stock_movements" as permissive for select to authenticated using (inventory_private.is_admin());
create policy "admin_read" on public."subcategories" as permissive for select to authenticated using (inventory_private.is_admin());
create policy "subcategory_read" on public."subcategories" as permissive for select to authenticated using (inventory_private.can_read_branch(branch_id));
create policy "admin_read" on public."user_profiles" as permissive for select to authenticated using (inventory_private.is_admin());
create policy "own_profile" on public."user_profiles" as permissive for select to authenticated using ((id = auth.uid()));
create policy "admin_read" on public."users" as permissive for select to authenticated using (inventory_private.is_admin());
create policy "own_user" on public."users" as permissive for select to authenticated using ((id = auth.uid()));

-- Grants (client roles get SELECT only; all writes go through the RPCs)
revoke all on all tables in schema public from anon, authenticated;
grant select on public."app_settings" to authenticated;
grant select on public."audit_log" to authenticated;
grant select on public."branches" to authenticated;
grant select on public."daily_cash_report" to authenticated;
grant select on public."delivery" to authenticated;
grant select on public."delivery_history" to authenticated;
grant select on public."delivery_plan" to authenticated;
grant select on public."delivery_plan_item" to authenticated;
grant select on public."end_of_day_sale" to authenticated;
grant select on public."expenses" to authenticated;
grant select on public."live_stock" to authenticated;
grant select on public."products" to authenticated;
grant select on public."shift_openings" to authenticated;
grant select on public."shift_sessions" to authenticated;
grant select on public."stock_movements" to authenticated;
grant select on public."subcategories" to authenticated;
grant select on public."user_profiles" to authenticated;
grant select on public."users" to authenticated;
revoke all on all functions in schema public from public, anon;
grant execute on function public."adjust_stock"(p_request_id uuid, p_payload jsonb, p_expected_version integer) to authenticated;
grant execute on function public."archive_product"(p_request_id uuid, p_payload jsonb, p_expected_version integer) to authenticated;
grant execute on function public."cancel_delivery_plan"(p_request_id uuid, p_payload jsonb, p_expected_version integer) to authenticated;
grant execute on function public."confirm_delivery_plan"(p_request_id uuid, p_payload jsonb, p_expected_version integer) to authenticated;
grant execute on function public."correct_delivery"(p_request_id uuid, p_payload jsonb, p_expected_version integer) to authenticated;
grant execute on function public."correct_shift"(p_request_id uuid, p_payload jsonb, p_expected_version integer) to authenticated;
grant execute on function public."delete_staff_account"(p_request_id uuid, p_payload jsonb, p_expected_version integer) to authenticated;
grant execute on function public."delete_subcategory"(p_request_id uuid, p_payload jsonb, p_expected_version integer) to authenticated;
grant execute on function public."get_app_context"() to authenticated;
grant execute on function public."get_business_clock"() to authenticated;
grant execute on function public."get_catalog"(p_branch_id uuid, p_search text, p_active_only boolean, p_limit integer, p_offset integer) to authenticated;
grant execute on function public."get_catalog_filtered"(p_branch_id uuid, p_search text, p_active_only boolean, p_limit integer, p_offset integer, p_category text, p_subcategory text, p_status text) to authenticated;
grant execute on function public."get_delivery_history_filtered"(p_branch_id uuid, p_date_from date, p_date_to date, p_shift text, p_audit boolean, p_limit integer, p_offset integer) to authenticated;
grant execute on function public."get_operation_context"(p_branch_id uuid, p_business_date date, p_shift text, p_module text) to authenticated;
grant execute on function public."get_records"(p_resource text, p_branch_id uuid, p_parent_id uuid, p_limit integer, p_offset integer) to authenticated;
grant execute on function public."get_reports"(p_branch_id uuid, p_date_from date, p_date_to date, p_limit integer, p_offset integer) to authenticated;
grant execute on function public."get_reports_filtered"(p_branch_id uuid, p_date_from date, p_date_to date, p_limit integer, p_offset integer, p_shift text) to authenticated;
grant execute on function public."get_shift_summary"(p_branch_id uuid, p_business_date date, p_shift text) to authenticated;
grant execute on function public."get_staff_directory"() to authenticated;
grant execute on function public."get_stock_summary"(p_branch_id uuid) to authenticated;
grant execute on function public."get_worksheet"(p_branch_id uuid, p_business_date date, p_shift text) to authenticated;
grant execute on function public."open_shift"(p_request_id uuid, p_payload jsonb, p_expected_version integer) to authenticated;
grant execute on function public."remove_expense"(p_request_id uuid, p_payload jsonb, p_expected_version integer) to authenticated;
grant execute on function public."reopen_shift"(p_request_id uuid, p_payload jsonb, p_expected_version integer) to authenticated;
grant execute on function public."reverse_delivery"(p_request_id uuid, p_payload jsonb, p_expected_version integer) to authenticated;
grant execute on function public."save_branch"(p_request_id uuid, p_payload jsonb, p_expected_version integer) to authenticated;
grant execute on function public."save_delivery_plan"(p_request_id uuid, p_payload jsonb, p_expected_version integer) to authenticated;
grant execute on function public."save_expense"(p_request_id uuid, p_payload jsonb, p_expected_version integer) to authenticated;
grant execute on function public."save_product"(p_request_id uuid, p_payload jsonb, p_expected_version integer) to authenticated;
grant execute on function public."save_sales_draft"(p_request_id uuid, p_payload jsonb, p_expected_version integer) to authenticated;
grant execute on function public."save_settings"(p_request_id uuid, p_payload jsonb, p_expected_version integer) to authenticated;
grant execute on function public."save_subcategory"(p_request_id uuid, p_payload jsonb, p_expected_version integer) to authenticated;
grant execute on function public."set_opening_stock"(p_request_id uuid, p_payload jsonb, p_expected_version integer) to authenticated;
grant execute on function public."set_staff_access"(p_request_id uuid, p_payload jsonb, p_expected_version integer) to authenticated;
grant execute on function public."submit_cash_count"(p_request_id uuid, p_payload jsonb, p_expected_version integer) to authenticated;
grant execute on function public."submit_sales"(p_request_id uuid, p_payload jsonb, p_expected_version integer) to authenticated;
revoke all on all functions in schema inventory_private from public, anon, authenticated;

commit;

-- Installed. Next: edit and run 2_seed_settings.sql.
