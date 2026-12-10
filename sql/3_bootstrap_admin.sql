-- =============================================================================
-- Branch Inventory | 3_bootstrap_admin.sql | Your first administrator
-- =============================================================================
-- What it does : Turns one existing Supabase sign-in account into the first
--                Branch Inventory administrator. Every later account is created
--                inside the app (More > Staff access > Invite staff).
-- Before you run it:
--   1. Supabase Dashboard > Authentication > Users > Add user > Create new user.
--      Enter your email and a password and tick "Auto Confirm User".
--   2. Click the new user and copy its User UID.
--   3. Below, replace <AUTH_USER_UUID> with that UID. Keep the single quotes:
--        admin_uid text := '3f2a9c1e-0b7d-4c55-9a31-7e2f1c0d4b88';
-- Where to run : Supabase Dashboard > SQL Editor > New query > Run.
-- Safe to run  : It stops with a clear message if the UID is missing or wrong,
--                if the account's email is not confirmed, or if an
--                administrator already exists. Never put a password here.
-- Check        : Run 4_verify_install.sql afterwards; every row should say PASS.
-- =============================================================================

BEGIN;
DO $$
DECLARE
  admin_uid text := '<AUTH_USER_UUID>';   -- <== paste the User UID here
  admin_id uuid;
BEGIN
  admin_uid := trim(admin_uid);
  IF admin_uid !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
    RAISE EXCEPTION 'Replace <AUTH_USER_UUID> with the User UID from Authentication > Users (it looks like 3f2a9c1e-0b7d-4c55-9a31-7e2f1c0d4b88).';
  END IF;
  admin_id := admin_uid::uuid;
  PERFORM pg_advisory_xact_lock(742693081);
  IF EXISTS(SELECT 1 FROM public.user_profiles WHERE role='admin' AND is_active) THEN
    RAISE EXCEPTION 'An administrator already exists. Add more administrators in the app: More > Staff access > Manage access.';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM auth.users WHERE id=admin_id) THEN
    RAISE EXCEPTION 'No sign-in account has the UID %. Copy it again from Authentication > Users.', admin_id;
  END IF;
  IF NOT EXISTS(SELECT 1 FROM auth.users WHERE id=admin_id AND email_confirmed_at IS NOT NULL) THEN
    RAISE EXCEPTION 'The account % has not confirmed its email. Recreate it with "Auto Confirm User" ticked, or confirm it first.', admin_id;
  END IF;
  IF EXISTS(SELECT 1 FROM public.user_profiles WHERE id=admin_id) THEN
    RAISE EXCEPTION 'This account already has a Branch Inventory profile. Use a new sign-in account for the first administrator.';
  END IF;
  INSERT INTO public.users(id,email,full_name)
    SELECT id,email,raw_user_meta_data->>'full_name' FROM auth.users WHERE id=admin_id
    ON CONFLICT(id) DO NOTHING;
  INSERT INTO public.user_profiles(id,email,full_name,role,is_active,can_access_dashboard,
      can_access_delivery,can_access_sales,can_access_expenses,can_access_reports)
    SELECT id,email,full_name,'admin',true,true,true,true,true,true FROM public.users WHERE id=admin_id;
  INSERT INTO public.audit_log(entity_type,entity_id,action,actor_id,reason)
    VALUES('user_profiles',admin_id,'bootstrap_admin',admin_id,'Privileged first administrator setup');
  RAISE NOTICE 'Administrator created. Sign in to the app with this account.';
END $$;
COMMIT;
