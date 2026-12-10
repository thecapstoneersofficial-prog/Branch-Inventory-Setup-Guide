# Branch Inventory: setup and user guide

Branch Inventory is a FlutterFlow app for businesses with one or more branches. Staff count stock at the end of each shift, the app turns the counts into sales and updates live stock, and the cash drawer is checked against the expected amount. Owners see every branch from one dashboard.

This repository holds everything the app needs besides the FlutterFlow project you bought:

| File | What it is |
|---|---|
| `Branch_Inventory_Setup_Guide.pdf` | This guide as a PDF, with the source code of every file as appendices |
| `sql/1_schema.sql` | The whole database: 19 tables, 56 functions, triggers and security rules |
| `sql/2_seed_settings.sql` | Your business name, currency, language and timezone |
| `sql/3_bootstrap_admin.sql` | Turns your sign-in account into the first administrator |
| `sql/4_verify_install.sql` | Read-only check that confirms the installation is complete |
| `supabase/functions/invite-staff/index.ts` | The Edge Function that emails invitations to new staff |
| `supabase/config.toml` | Settings for deploying the Edge Function with the Supabase CLI |
| `CHECKSUMS.txt` | SHA-256 fingerprints to confirm your files are complete and unchanged |

**Time needed:** about 20 minutes. **Cost:** nothing to start; the Supabase free plan is enough. **Experience needed:** none; every click is listed below.

Every SQL file checks its input first and runs in a single transaction. If something is wrong, it stops with a plain-English message and changes nothing, so you can fix the cause and run it again.

---

## Part A: Setup

### What you need

- A FlutterFlow account with the Branch Inventory project in it (you get it on purchase).
- A free Supabase account: sign up at https://supabase.com.
- These files: on this repository's page click the green **Code** button, then **Download ZIP**, and unzip it on your computer.

### Keys and settings at a glance

You copy two values from Supabase into FlutterFlow and set one secret. Nothing else is needed.

| Value | Where you find it | Where it goes |
|---|---|---|
| Project URL | Supabase > Project Settings > API | FlutterFlow > Settings & Integrations > Supabase |
| anon public key | Supabase > Project Settings > API | FlutterFlow > Settings & Integrations > Supabase |
| `INVITE_REDIRECT_URL` | You create it: your app address + `/reset-password` | Supabase > Edge Functions > Secrets |

Never put the **service_role** key or your database password into FlutterFlow. The Edge Function receives the service_role key from Supabase automatically, on the server.

### Step 1: Create your Supabase project

1. Sign in at https://supabase.com and click **New project**.
2. Enter a name, choose a strong database password (save it somewhere safe) and pick the region closest to your stores.
3. Click **Create new project** and wait about two minutes until it is ready.
4. Open **Project Settings** (gear icon) > **API**.
5. Copy the **Project URL** and the **anon public** key into a note. You need them in Step 4.

### Step 2: Install the database

1. In Supabase, open **SQL Editor** in the left menu and click **New query**.
2. Open `sql/1_schema.sql` in any text editor (Notepad, TextEdit, VS Code), select everything, copy it, paste it into the SQL Editor and click **Run**.
   It finishes with "Success. No rows returned". It takes a few seconds.
3. Open `sql/2_seed_settings.sql`. In the **EDIT HERE** block near the top, change the six values to your business:

   | Value | Example | Rule |
   |---|---|---|
   | `business_name` | `'Juan''s Kitchen'` | Write an apostrophe as two: `''` |
   | `currency_code` | `'PHP'`, `'USD'`, `'EUR'` | Three capital letters |
   | `currency_symbol` | `'₱'`, `'$'`, `'€'` | Shown before amounts |
   | `locale` | `'en_PH'`, `'en_US'` | language_COUNTRY |
   | `timezone` | `'Asia/Manila'`, `'America/New_York'` | Your stores' timezone |
   | `week_start` | `1` | First day of the reporting week: 0 Sunday, 1 Monday ... 6 Saturday |

4. Click **New query**, paste the edited file and click **Run**.

Currency and timezone are locked once the first shift is opened, so set them correctly now.

### Step 3: Set up staff invitations

This lets administrators invite staff by email from inside the app.

1. Decide your app's web address. If you publish the web app from FlutterFlow it looks like `https://your-project.flutterflow.app`. Your reset address is that plus `/reset-password`, for example `https://your-project.flutterflow.app/reset-password`.
2. Deploy the Edge Function, either:
   - **From FlutterFlow (easiest):** open **Settings & Integrations > Supabase > Edge Functions**, select `invite-staff` and click **Deploy**; or
   - **With the Supabase CLI**, from the folder you unzipped: `supabase login`, then `supabase link --project-ref YOUR_PROJECT_REF`, then `supabase functions deploy invite-staff`. The included `supabase/config.toml` applies the right settings.
3. In Supabase open **Edge Functions > Secrets**, click **Add new secret**, enter the name `INVITE_REDIRECT_URL` and paste your reset address as the value. Click **Save**.
4. In Supabase open **Authentication > URL Configuration**:
   - set **Site URL** to your app's web address
   - under **Redirect URLs** click **Add URL** and add your reset address

### Step 4: Connect FlutterFlow to your Supabase project

1. In FlutterFlow open **Settings & Integrations > Integrations > Supabase**.
2. Paste the **Project URL** and **anon public** key from Step 1 and click **Get Schema**. The 19 tables appear in the list.
3. Open **Settings & Integrations > Authentication** and check that Supabase is the provider and **Email** sign-in is on.
4. Open **Custom Code > Custom Actions > `inventoryAuth`**. Find the line that starts with `const redirect=` and replace the address with your reset address from Step 3. Click **Save**.
5. Open **Custom Code > Custom Widgets > `InventoryOperations`**. Find `_demoNoAccountDeletion = true` and change `true` to `false`, so administrators can delete staff accounts. Click **Save**.
6. Optional: on the **Authentication** page, delete the "Try the live demo" card. It only exists for the Marketplace demo.

### Step 5: Create your first administrator

1. In Supabase open **Authentication > Users** and click **Add user > Create new user**.
2. Enter your email and a password, tick **Auto Confirm User**, and click **Create user**.
3. Click the new user and copy its **User UID** (a long code like `3f2a9c1e-0b7d-4c55-9a31-7e2f1c0d4b88`).
4. Open `sql/3_bootstrap_admin.sql`. Find the line `admin_uid text := '<AUTH_USER_UUID>';` and replace `<AUTH_USER_UUID>` with the UID. Keep the single quotes.
5. Paste the file into a new SQL Editor query and click **Run**.

This works once: after the first administrator exists, add more administrators inside the app.

### Step 6: Check the installation

1. Paste `sql/4_verify_install.sql` into a new SQL Editor query and click **Run**.
2. You see six rows. Every row should say **PASS**. A **TODO** row names the step that is still open; a **FAIL** row means `1_schema.sql` did not finish: create a new Supabase project and start again from Step 2.

### Step 7: Run the app and add your first data

1. In FlutterFlow click **Test** or **Run**, and sign in with the administrator email and password from Step 5.
2. Go to **More > Branches > Add Branch**. Enter the branch name and address, and turn on night shifts if the branch has them.
3. Optional: go to **More > Products > Manage subcategories** to create groups such as Drinks or Snacks.
4. Go to **More > Products** and add each product: name, category (saleable or consumable), unit, price per unit, and a delivery unit such as "case of 24" if you buy in packs.
5. Go to **Inventory**, tap each product, tap **Adjust stock** and enter how many you have now.

The app is ready for daily use.

---

## Part B: Using the app

### Who sees what

- **Administrators** see every branch, every module and all money figures. They can correct history and work on any date.
- **Staff** see only their assigned branch and the modules an administrator enabled for them. They work on today's shift only, and do not see sales totals or stock values.

### A normal shift

1. **Home:** check that the right branch, date and shift (Day or Night) are selected.
2. **Sales > Sales worksheet:** this opens the shift. Opening stock is filled in automatically from current stock.
3. **Deliveries:** when stock arrives, open **More > Delivery plans**, choose the plan and tap **Prepare and receive**. Tick each item as you check it, then confirm. Receipts must be confirmed before you submit sales.
4. **Expenses:** record any cash paid out during the shift under **More > Expenses**.
5. **End of shift:** go back to the **Sales worksheet** and enter the closing count of every product. Count packs and loose units separately; the app does the maths. Leave a product blank only if you did not count it; enter `0` if it is empty. Tap **Submit**.
6. **Cash reconciliation** (also **More > Cash close**): count the drawer and enter bills and coins. The app shows **Balanced**, **Short** or **Over** against the expected cash. Submit to close the shift.

Closed shifts are locked. Only an administrator can reopen one to fix a mistake.

### Shift rules

- A branch has one open shift at a time: close the current shift in Cash reconciliation before opening the next.
- Shifts open in date order. You cannot open an earlier date after a later one.
- A night shift opens after that date's day shift is closed. Turn night shifts on per branch in **More > Branches**.
- A branch needs at least one active product before its first shift.

### Days the branch is closed

Nothing special is needed. Skip the day and open the next date as usual. Reports show the gap as a "Day off" row.

### Administrator tasks

- **Plan deliveries:** More > Delivery plans > **Plan for [date]**, add quantities per product, save. Staff then receive it.
- **Correct a delivery:** More > Delivery history, open the receipt, and correct or reverse it. A reason is required and both versions are kept.
- **Correct a closed shift:** Reports > find the shift > **Review / correct**, change the counts, then redo Cash reconciliation. Only the latest shift of a branch can be reopened.
- **Correct opening stock:** from the worksheet, **Correct opening stock** (only before the shift's first submission).
- **Stock adjustments:** Inventory > product > **Adjust stock** for breakage, loss or a recount. A reason is required and recorded.

### Reports

- **Reports:** choose a date range and shift. You see totals for sales, expenses, submitted cash and net discrepancy, plus charts of sales, sales by shift and expenses. Tap **Product counts** on any shift to see what was counted.
- **Sales history:** daily sales bars and every past shift.
- **Discrepancies:** over and short amounts per day, to spot cash problems quickly.

### Staff accounts

1. More > Staff access > **Invite staff**. Enter the person's name and email and choose their branch. They receive an email to set a password.
2. New staff start with access to the Dashboard only. Open the person > **Manage access** to switch on the modules they need (Delivery, Sales, Expenses, Reports), or change their role to administrator.
3. To remove someone's access, switch the account to inactive. Their history stays intact.

### Branches and settings

- **More > Branches:** add, edit, deactivate or reactivate a branch. Branches cannot be deleted, because their stock and history must stay; deactivate them instead.
- **More > Business settings:** business name, currency, locale, timezone and reporting week. Currency and timezone are locked after the first shift.
- **More > Appearance:** System, Light or Dark theme.

---

## Customising

- **Colours and fonts:** FlutterFlow > Theme Settings. Every screen uses the theme, so one change updates the whole app.
- **Background images:** FlutterFlow > Media Assets: `BG_1_Light_Mode.svg` and `BG_1_Dark_Mode.svg`.
- **App name, icon and splash screen:** FlutterFlow > Settings & Integrations > App Details and App Assets.
- **Server rules:** the tables, functions and security policies in `1_schema.sql` match this version of the app. If you change them, test every workflow again.

---

## Troubleshooting

| Problem | Fix |
|---|---|
| `1_schema.sql`: "already installed, or these tables already exist" | The project is not empty. Create a new Supabase project and run it there. |
| `2_seed_settings.sql`: "Unknown timezone" or "Currency code must be 3 letters" | Correct the value in the EDIT HERE block and run it again. |
| `3_bootstrap_admin.sql`: "Replace <AUTH_USER_UUID>" | Paste the User UID between the quotes (Step 5.4). |
| `3_bootstrap_admin.sql`: "has not confirmed its email" | Recreate the user with **Auto Confirm User** ticked. |
| "Your account does not have access" after sign-in | Step 5 has not been run for this account, or the account is inactive. Run `4_verify_install.sql`. |
| "Configure INVITE_REDIRECT_URL" when inviting staff | Add the secret in Step 3.3. |
| Invitation or password emails do not arrive | The built-in Supabase mailer sends only a few emails per hour. For real use, add your own email service under Supabase > Authentication > SMTP Settings. |
| The reset-password link opens the wrong page | The address in Step 3 and Step 4.4 must match exactly, and be listed in Supabase's Redirect URLs. |
| Lists are empty or "Could not refresh" | Check the Project URL and anon key in Step 4 and click **Get Schema** again. |
| "close previous shift first" | Close the open shift in Cash reconciliation, then open the next one. |
| "This record changed" when saving | Someone else saved the same record first. Reload and enter the change again. |

## Verifying your download

`CHECKSUMS.txt` lists a SHA-256 fingerprint for every file. To check one on Windows, run `certutil -hashfile sql\1_schema.sql SHA256`; on macOS or Linux, `shasum -a 256 sql/1_schema.sql`. The result must match the list.

## Support

Questions or stuck on setup? Email **thecapstoneers.official@gmail.com**.
