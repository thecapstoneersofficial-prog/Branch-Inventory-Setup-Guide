-- =============================================================================
-- Branch Inventory | 4_verify_install.sql | Installation check (read-only)
-- =============================================================================
-- What it does : Checks that the installation is complete. It only reads; it
--                never changes anything, so you can run it at any time.
-- Where to run : Supabase Dashboard > SQL Editor > New query > Run.
-- Result       : One row per check. Every row should say PASS. A row that says
--                TODO tells you which setup step is still open.
-- =============================================================================

with app_tables(name) as (
  values ('app_settings'),('branches'),('audit_log'),('shift_sessions'),('daily_cash_report'),
         ('subcategories'),('products'),('delivery_plan'),('delivery_plan_item'),('delivery'),
         ('delivery_history'),('shift_openings'),('end_of_day_sale'),('expenses'),('live_stock'),
         ('mutation_requests'),('stock_movements'),('user_profiles'),('users')
),
found_tables as (
  select t.name, c.relrowsecurity as rls
  from app_tables t
  join pg_class c on c.relname = t.name and c.relkind = 'r'
  join pg_namespace n on n.oid = c.relnamespace and n.nspname = 'public'
),
fn as (
  select count(*) as total
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname in ('public', 'inventory_private')
    and p.prokind = 'f'
    and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
),
checks(sort, check_name, status, detail) as (
  select 1, 'Tables installed (1_schema.sql)',
         case when (select count(*) from found_tables) = 19 then 'PASS' else 'FAIL' end,
         (select count(*) from found_tables) || ' of 19 tables found'
  union all
  select 2, 'Row-level security on every table',
         case when (select count(*) from found_tables where rls) = 19 then 'PASS' else 'FAIL' end,
         (select count(*) from found_tables where rls) || ' of 19 tables protected'
  union all
  select 3, 'Functions installed',
         case when (select total from fn) >= 56 then 'PASS' else 'FAIL' end,
         (select total from fn) || ' functions found (56 expected)'
  union all
  select 4, 'New sign-ins are linked to the app',
         case when exists (select 1 from pg_trigger where tgname = 'inventory_auth_insert' and tgrelid = to_regclass('auth.users')) then 'PASS' else 'FAIL' end,
         'trigger inventory_auth_insert on auth.users'
  union all
  select 5, 'Business settings (2_seed_settings.sql)',
         case when to_regclass('public.app_settings') is not null and exists (select 1 from public.app_settings where id = 1) then 'PASS' else 'TODO' end,
         coalesce((select business_name || ' | ' || currency_code || ' ' || currency_symbol || ' | ' || locale || ' | ' || timezone from public.app_settings where id = 1), 'run 2_seed_settings.sql')
  union all
  select 6, 'First administrator (3_bootstrap_admin.sql)',
         case when exists (select 1 from public.user_profiles where role = 'admin' and is_active) then 'PASS' else 'TODO' end,
         coalesce((select string_agg(email, ', ') from public.user_profiles where role = 'admin' and is_active), 'run 3_bootstrap_admin.sql')
)
select check_name, status, detail from checks order by sort;
