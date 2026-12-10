-- =============================================================================
-- Branch Inventory | 2_seed_settings.sql | Your business settings
-- =============================================================================
-- What it does : Saves your business name, currency, language and timezone.
-- Where to run : Supabase Dashboard > SQL Editor > New query, after
--                1_schema.sql has finished.
-- How to use   : 1. Change the six values in the EDIT HERE block below.
--                2. Paste the whole file into the SQL Editor and click Run.
-- Safe to run  : Every value is checked before anything is saved. You can run
--                it again to change the settings until the first shift opens;
--                after that, currency and timezone are locked to protect your
--                history (change the business name in the app instead).
-- Next step    : Deploy the invite-staff Edge Function (setup guide, step 3).
-- =============================================================================

begin;

do $settings$
declare
  -- ===== EDIT HERE ==========================================================
  business_name   text := 'My Business';  -- shown in the app
  currency_code   text := 'PHP';          -- 3 capital letters: PHP, USD, EUR, GBP
  currency_symbol text := '₱';            -- shown before amounts: ₱, $, €, £
  locale          text := 'en_PH';        -- language_COUNTRY: en_PH, en_US, en_GB
  timezone        text := 'Asia/Manila';  -- your stores' timezone, e.g. America/New_York
  week_start      int  := 1;              -- first day of the reporting week: 0 = Sunday, 1 = Monday ... 6 = Saturday
  -- ==========================================================================
  current_row public.app_settings;
begin
  business_name := trim(business_name);
  currency_code := upper(trim(currency_code));
  currency_symbol := trim(currency_symbol);
  locale := trim(locale);
  timezone := trim(timezone);

  if business_name = '' then
    raise exception 'Enter a business name.';
  end if;
  if currency_code !~ '^[A-Z]{3}$' then
    raise exception 'Currency code must be 3 letters, for example PHP or USD (got "%").', currency_code;
  end if;
  if currency_symbol = '' then
    raise exception 'Enter a currency symbol, for example ₱ or $.';
  end if;
  if locale !~ '^[a-z]{2,3}(_[A-Z]{2})?$' then
    raise exception 'Locale must look like en_PH or en_US (got "%").', locale;
  end if;
  if not exists (select 1 from pg_timezone_names where name = timezone) then
    raise exception 'Unknown timezone "%". Use a name such as Asia/Manila or America/New_York.', timezone;
  end if;
  if week_start not between 0 and 6 then
    raise exception 'week_start must be 0 (Sunday) to 6 (Saturday) (got %).', week_start;
  end if;

  select * into current_row from public.app_settings where id = 1;
  if found and exists (select 1 from public.shift_sessions)
     and (current_row.currency_code <> currency_code or current_row.timezone <> timezone) then
    raise exception 'Currency and timezone are locked because shifts already exist. Change other settings in the app under More > Business settings.';
  end if;

  insert into public.app_settings (id, business_name, currency_code, currency_symbol, locale, timezone, week_start)
  values (1, business_name, currency_code, currency_symbol, locale, timezone, week_start)
  on conflict (id) do update set
    business_name   = excluded.business_name,
    currency_code   = excluded.currency_code,
    currency_symbol = excluded.currency_symbol,
    locale          = excluded.locale,
    timezone        = excluded.timezone,
    week_start      = excluded.week_start;

  raise notice 'Settings saved for "%" (%, %, week starts on day %).', business_name, currency_code, timezone, week_start;
end
$settings$;

commit;
