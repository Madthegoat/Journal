# Mad Trading

Mad Trading is a pip-based trading journal. It has two built-in workspaces (**Main Account** and **Backtesting**) plus as many custom account tabs as you want (for example **Eval 50K** or **Funded 100K**). Every tab has its own trades, settings and stats. It also has a monochrome PnL calendar, pip-based risk math, chart screenshots, a landing page and email + username accounts.

The whole app is one standalone file: **`index.html`**. It opens directly in Chrome. With Supabase keys added, it becomes a private multi-user cloud app that you can deploy for free.

## Files

| File | Purpose |
| --- | --- |
| `index.html` | The complete app (HTML, CSS, JS). Open it in a browser or deploy it as-is. |
| `supabase/schema.sql` | Run once in the Supabase SQL Editor. Creates tables, Row Level Security, signup trigger, username check and the screenshot storage bucket. |
| `README.md` | Setup and deployment steps. |

## Preview mode (no setup)

Find the `window.MAD_CONFIG` block near the bottom of `index.html` (search for `MAD_CONFIG`). Until you replace the placeholder values, the app runs in **Preview mode**:

- Accounts and data stay in this browser's `localStorage`.
- Click **Get Started Free** to create a local account, or log in with the demo account: `demo@madtrading.app` / `demo1234`.
- Every feature works, including screenshots, exports and imports. Data does not sync between devices.

After you add real keys, the app switches to cloud mode automatically.

## 1. Set up Supabase (free)

1. Go to <https://supabase.com> and create a free project. Wait for it to finish provisioning.
2. In the dashboard, open **SQL Editor → New query**. Paste the full contents of `supabase/schema.sql` and click **Run**. You should see "Success". If you used an older version of the app, run the new script again: it adds the `workspaces` table and opens the workspace column so custom tabs can sync. It is safe to run again.
3. Open **Authentication → Sign In / Providers** (older dashboards call it **Providers**) and click **Email**:
   - Keep **Enable Email provider** ON.
   - Turn **Confirm email** **OFF**. New users are then logged in straight after sign-up, with no "check your inbox" step.
   - Turn **Secure email change** OFF too if you do not need it.
   - Keep the minimum password length at 8 or lower, because the form requires at least 8 characters.
4. Open **Authentication → URL Configuration**:
   - **Site URL**: `https://matt-trading.vercel.app` (use your own live URL if it is different).
   - **Redirect URLs**: add these lines:
     - `https://matt-trading.vercel.app/**`
     - `https://matt-trading.vercel.app/`
     - `http://localhost:3000/**` (optional, only for local testing)
     - Any custom domain or Vercel preview URL you use, for example `https://matt-trading-*.vercel.app/**`
   - The app sends the current page (`window.location.origin + pathname`) as `redirect_to` for sign-up and password reset links. Supabase only accepts that URL if it matches the list above. If it does not match, Supabase uses the **Site URL** instead, which is why links can land on the wrong page or on localhost.
5. Open **Authentication → Rate Limits**:
   - Supabase's built-in email sender allows only a few emails per hour. If **Confirm email** is ON, sign-up sends an email and can return a "Too many attempts" error even on the first try.
   - With **Confirm email** OFF, sign-up sends no email, so this limit does not block it.
   - If you want confirmation emails, connect your own SMTP server under **Authentication → Emails → SMTP Settings** (for example Resend) and then raise **Rate limit for sending emails**.
   - Keep the sign-up and sign-in rate limits at their defaults unless you need to change them. The app cannot bypass these limits; Supabase enforces them on the server.
6. Existing unconfirmed test account: if you signed up while **Confirm email** was ON and login says "invalid login credentials" or "email not confirmed", delete that user in **Authentication → Users** (or confirm the user there), then sign up again with the same email and username.
7. Open **Storage** and confirm the bucket **`trade-screenshots`** exists and is public. The SQL script creates it.
8. Open **Project Settings → API** and copy:
   - **Project URL** (looks like `https://abcdefgh.supabase.co`)
   - **anon public** key

   The anon key is safe in a browser. **Never** put the `service_role` key in `index.html`.
9. Open `index.html` in a text editor and edit the config block near the end of the file:

```html
window.MAD_CONFIG = {
  SUPABASE_URL: 'https://YOUR-PROJECT-REF.supabase.co',
  SUPABASE_ANON_KEY: 'YOUR-SUPABASE-ANON-PUBLIC-KEY',
  STORAGE_BUCKET: 'trade-screenshots'
};
```

Replace the URL and the anon key with your values. Save the file.

### Auth troubleshooting

- **"Too many attempts" on the first sign-up:** Supabase is rate-limiting emails because **Confirm email** is still ON, or an earlier attempt already used the small hourly email quota. Turn **Confirm email** OFF (step 3). The app waits 30 seconds after a rate-limit error and disables the submit button while a request is running, so it cannot spam Supabase from the browser.
- **Confirmation link goes nowhere:** the link returns to the **Site URL**. Set it to your live URL and add that URL to **Redirect URLs** (step 4). Links created before the change keep the old URL; request a new link.
- **Login says "invalid credentials" right after sign-up:** the account was created but never confirmed because **Confirm email** was ON. Delete the unconfirmed user in **Authentication → Users** (or turn confirmation OFF first), then sign up again.
- **Do not edit the SQL to bypass confirmation.** Email confirmation and rate limits are server settings in the Supabase Dashboard, not table rules. The app already signs a user in straight after sign-up whenever the project allows it.

New cloud accounts start with one sample trade in Main Account and one in Backtesting. Use **Settings → Clear sample data** to remove them when you are ready to start fresh. Progress logs on sign-out, so each user sees only their own data.

## Custom tabs

- Click **+ Add tab** next to Main Account and Backtesting in the top bar.
- Enter a name (up to 32 characters). The new tab opens with its own starting balance, trades, win rate, PnL curve, calendar and analytics. Nothing mixes between tabs.
- Click the small gear button on a custom tab to rename or delete it. Main Account and Backtesting cannot be renamed or deleted.
- Custom tabs and their trades sync to Supabase when you are signed in, and load again when you sign back in. In Preview mode they stay in this browser.
- JSON backup export and import include all custom tabs.

## 2. Put the project on GitHub

```bash
git init
git add index.html supabase/schema.sql README.md
git commit -m "Mad Trading: pip-based trading journal with Supabase auth"
git branch -M main
git remote add origin https://github.com/YOUR-USERNAME/mad-trading.git
git push -u origin main
```

Create the empty repository on GitHub first. The Supabase anon key is public by design, but you can also keep your live keys out of git by editing them after deploy.

## 3. Deploy for free

### Option A — Vercel

1. Go to <https://vercel.com> and log in with GitHub.
2. Click **Add New → Project** and import your `mad-trading` repository.
3. Framework preset: **Other**. Build command: leave empty. Output directory: `./` (root).
4. Click **Deploy**. Your app is live at `https://your-project.vercel.app`.
5. Go back to Supabase → **Authentication → URL Configuration** and set **Site URL** and **Redirect URLs** to your new Vercel URL.

### Option B — Cloudflare Pages

1. Go to <https://dash.cloudflare.com> → **Workers & Pages → Create → Pages → Connect to Git**.
2. Pick your repository.
3. Framework preset: **None**. Build command: leave empty. Build output directory: `/`.
4. Click **Save and Deploy**. Your app is live at `https://your-project.pages.dev`.
5. Update **Site URL** and **Redirect URLs** in Supabase to the Pages URL.

Any static host works the same way, because the app has no build step.

## How pip math works

- **R:R** = Take Profit (pips) ÷ Stop Loss (pips)
- **Risk $** = Account balance × Risk % ÷ 100
- **Hit TP** = + Risk $ × R:R
- **Hit SL** = − Risk $
- **Break-Even** = $0.00
- **Custom Pips** = Risk $ × (actual exit pips ÷ SL pips)
- **Return %** = PnL ÷ Account balance × 100

Example: balance $10,000, risk 15% = $1,500. SL 55.5 pips, TP 88.5 pips gives R:R = 1.59R. Hit TP = +$1,500 × 1.59 = **+$2,391.89** and **+23.92%** return.

Account balance is stored on each trade. It defaults to the workspace's Starting Account Balance in Settings, so each workspace can have a different balance and its own settings.

## Pairs

All 27 pairs are available in the trade form, History filter and Analytics filter:

- **Forex:** GBPNZD, AUDCAD, EURAUD, NZDUSD, USDCAD, EURCAD, EURGBP, AUDCHF, GBPCAD, EURUSD, GBPUSD, USDJPY, NZDCAD, AUDJPY, USDCHF, AUDUSD, NZDJPY, GBPJPY, EURJPY, CADJPY
- **Metals / Commodities:** XAUUSD
- **Crypto:** SOLUSDT.P, XRPUSD, XLMUSDT, HBARUSDT.P, BTCUSD
- **Other / Indices / Stocks:** SPCX

The pair picker has a search box and a custom entry option. Custom symbols are saved with the trade and then appear in the filter dropdowns.

## Data and security notes

- **Row Level Security** is enabled on `profiles`, `workspaces`, `settings` and `trades`. Each user can only read, create, update or delete rows where `user_id = auth.uid()`.
- **Usernames** are stored lowercase and unique by a unique index on `lower(username)`. The sign-up form checks availability through the `username_available` function, and the signup trigger rejects duplicates.
- **Screenshots** upload to `trade-screenshots/<user_id>/<trade_id>-before.png` (and `-after`). Storage policies only allow a signed-in user to write inside their own `user_id` folder. Files are compressed and resized in the browser before upload.
- **Workspaces** are separate in the cloud: `main` for Main Account, `backtesting` for Backtesting, and the custom tab's uuid for each custom tab. The tab name is stored in `workspaces`.
- **Local cache**: cloud mode keeps a best-effort copy in `localStorage` so the journal opens quickly and partly offline. The cloud is the source of truth.

## Keyboard shortcuts

`N` new trade · `D` dashboard · `H` history · `A` analytics · `S` settings · `?` shortcut help · `Esc` close panel, modal or menu. In the screenshot viewer, use `←` and `→`.
