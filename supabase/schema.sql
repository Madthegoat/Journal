-- ============================================================================
-- Mad Trading — Supabase schema, Row Level Security and Storage setup
-- ----------------------------------------------------------------------------
-- HOW TO USE
--   1. Open your Supabase project → SQL Editor → New query.
--   2. Paste this whole file and click Run.
--   3. Run it again any time you need to re-apply policies (it is idempotent).
--
-- What this script creates:
--   • public.profiles  — one row per auth user with a unique username
--   • public.workspaces — custom account tabs per user (id + name)
--   • public.settings  — settings per user and workspace
--     (built-in: 'main' / 'backtesting'; custom tabs use their workspaces.id)
--   • public.trades    — pip-based trades per user and workspace
--   • Strict Row Level Security so users only touch their own rows
--   • Signup trigger that creates the profile and enforces unique usernames
--   • RPC username_available(candidate) used by the sign-up form
--   • Storage bucket 'trade-screenshots' (public read) with per-user write policies
-- ============================================================================

create extension if not exists pgcrypto;

-- ============================================================================
-- 1. PROFILES (linked 1:1 to auth.users, unique username)
-- ============================================================================
create table if not exists public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  username text not null,
  created_at timestamptz not null default now(),
  constraint profiles_username_format check (username ~ '^[a-z0-9_]{3,20}$')
);

-- Usernames are unique regardless of letter case.
create unique index if not exists profiles_username_lower_unique
  on public.profiles (lower(username));

alter table public.profiles enable row level security;

drop policy if exists "Profiles: owner can read" on public.profiles;
create policy "Profiles: owner can read"
  on public.profiles for select
  to authenticated
  using (auth.uid() = id);

drop policy if exists "Profiles: owner can insert" on public.profiles;
create policy "Profiles: owner can insert"
  on public.profiles for insert
  to authenticated
  with check (auth.uid() = id);

drop policy if exists "Profiles: owner can update" on public.profiles;
create policy "Profiles: owner can update"
  on public.profiles for update
  to authenticated
  using (auth.uid() = id)
  with check (auth.uid() = id);

-- No delete policy: profiles are removed only by the auth.users cascade.

revoke all on table public.profiles from anon;
grant select, insert, update on table public.profiles to authenticated;

-- ============================================================================
-- 2. SIGNUP TRIGGER — create a profile from username metadata, reject duplicates
-- ============================================================================
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  desired text;
begin
  desired := lower(coalesce(new.raw_user_meta_data ->> 'username', ''));
  desired := regexp_replace(trim(desired), '^@+', '');

  if desired !~ '^[a-z0-9_]{3,20}$' then
    raise exception 'invalid_username: username must be 3-20 lowercase letters, numbers or underscores'
      using errcode = '22023';
  end if;

  if exists (select 1 from public.profiles p where lower(p.username) = desired) then
    raise exception 'username_taken: that username is already in use'
      using errcode = '23505';
  end if;

  insert into public.profiles (id, username) values (new.id, desired);
  return new;
exception
  when unique_violation then
    raise exception 'username_taken: that username is already in use'
      using errcode = '23505';
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

revoke all on function public.handle_new_user() from public, anon, authenticated;

-- ============================================================================
-- 3. USERNAME AVAILABILITY RPC (safe pre-check before sign-up)
-- ============================================================================
create or replace function public.username_available(candidate text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select
    case
      when candidate is null then false
      when lower(regexp_replace(trim(candidate), '^@+', '')) !~ '^[a-z0-9_]{3,20}$' then false
      else not exists (
        select 1 from public.profiles p
        where lower(p.username) = lower(regexp_replace(trim(candidate), '^@+', ''))
      )
    end;
$$;

revoke all on function public.username_available(text) from public;
grant execute on function public.username_available(text) to anon, authenticated;

-- ============================================================================
-- 3b. WORKSPACES (custom account tabs created by the user)
--     The built-in tabs (Main Account and Backtesting) stay in code and are
--     stored as workspace 'main' and 'backtesting'. Each custom tab has a uuid
--     id, and that same id is used as settings.workspace and trades.workspace.
-- ============================================================================
create table if not exists public.workspaces (
  id uuid primary key,
  user_id uuid not null references auth.users (id) on delete cascade,
  name text not null check (char_length(name) between 1 and 32),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists workspaces_user_created_idx
  on public.workspaces (user_id, created_at asc);

alter table public.workspaces enable row level security;

drop policy if exists "Workspaces: owner can read" on public.workspaces;
create policy "Workspaces: owner can read"
  on public.workspaces for select
  to authenticated
  using (auth.uid() = user_id);

drop policy if exists "Workspaces: owner can insert" on public.workspaces;
create policy "Workspaces: owner can insert"
  on public.workspaces for insert
  to authenticated
  with check (auth.uid() = user_id);

drop policy if exists "Workspaces: owner can update" on public.workspaces;
create policy "Workspaces: owner can update"
  on public.workspaces for update
  to authenticated
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

drop policy if exists "Workspaces: owner can delete" on public.workspaces;
create policy "Workspaces: owner can delete"
  on public.workspaces for delete
  to authenticated
  using (auth.uid() = user_id);

revoke all on table public.workspaces from anon;
grant select, insert, update, delete on table public.workspaces to authenticated;

-- ============================================================================
-- 4. SETTINGS (one row per user + workspace)
--    Local workspace ids map to: main -> 'main', backtest -> 'backtesting',
--    custom tab -> the tab's uuid (same as workspaces.id)
-- ============================================================================
create table if not exists public.settings (
  user_id uuid not null references auth.users (id) on delete cascade,
  workspace text not null,
  starting_balance numeric(14, 2) not null default 25000 check (starting_balance > 0),
  risk_per_trade numeric(8, 4) not null default 1 check (risk_per_trade >= 0 and risk_per_trade <= 100),
  daily_loss_value numeric(14, 2) not null default 500 check (daily_loss_value >= 0),
  daily_loss_mode text not null default 'dollar' check (daily_loss_mode in ('dollar', 'percent')),
  default_pairs text[] not null default '{}'::text[],
  timezone text not null default 'local',
  updated_at timestamptz not null default now(),
  primary key (user_id, workspace)
);

-- Older installs limited workspace to ('main', 'backtesting'). Custom tabs need
-- any uuid, so drop that check. Safe to run again.
alter table public.settings drop constraint if exists settings_workspace_check;

alter table public.settings enable row level security;

drop policy if exists "Settings: owner can read" on public.settings;
create policy "Settings: owner can read"
  on public.settings for select
  to authenticated
  using (auth.uid() = user_id);

drop policy if exists "Settings: owner can insert" on public.settings;
create policy "Settings: owner can insert"
  on public.settings for insert
  to authenticated
  with check (auth.uid() = user_id);

drop policy if exists "Settings: owner can update" on public.settings;
create policy "Settings: owner can update"
  on public.settings for update
  to authenticated
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

drop policy if exists "Settings: owner can delete" on public.settings;
create policy "Settings: owner can delete"
  on public.settings for delete
  to authenticated
  using (auth.uid() = user_id);

revoke all on table public.settings from anon;
grant select, insert, update, delete on table public.settings to authenticated;

-- ============================================================================
-- 5. TRADES (pip-based journal entries)
-- ============================================================================
create table if not exists public.trades (
  id uuid primary key,
  user_id uuid not null references auth.users (id) on delete cascade,
  workspace text not null,
  pair text not null check (char_length(pair) between 1 and 24),
  direction text not null check (direction in ('long', 'short')),
  timeframe text not null default '15m',
  entry_time timestamptz not null,
  exit_time timestamptz not null,
  sl_pips numeric(14, 4) not null check (sl_pips > 0),
  tp_pips numeric(14, 4) not null check (tp_pips > 0),
  outcome_mode text not null default 'tp' check (outcome_mode in ('tp', 'sl', 'be', 'custom')),
  exit_pips numeric(14, 4),
  risk_pct numeric(8, 4) not null check (risk_pct > 0 and risk_pct <= 100),
  account_balance numeric(14, 2) not null check (account_balance > 0),
  rr numeric(12, 6),
  pnl numeric(14, 2) not null,
  pnl_pct numeric(12, 6) not null,
  outcome text not null check (outcome in ('win', 'loss', 'be')),
  strategy text not null default 'Unclassified',
  checklist jsonb not null default '{}'::jsonb,
  checklist_score integer not null default 0 check (checklist_score between 0 and 100),
  notes text not null default '',
  sentiment jsonb,
  before_url text,
  after_url text,
  is_sample boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- Remove the old workspace check so custom tab ids can be stored.
alter table public.trades drop constraint if exists trades_workspace_check;

create index if not exists trades_user_workspace_created_idx
  on public.trades (user_id, workspace, created_at desc);

alter table public.trades enable row level security;

drop policy if exists "Trades: owner can read" on public.trades;
create policy "Trades: owner can read"
  on public.trades for select
  to authenticated
  using (auth.uid() = user_id);

drop policy if exists "Trades: owner can insert" on public.trades;
create policy "Trades: owner can insert"
  on public.trades for insert
  to authenticated
  with check (auth.uid() = user_id);

drop policy if exists "Trades: owner can update" on public.trades;
create policy "Trades: owner can update"
  on public.trades for update
  to authenticated
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

drop policy if exists "Trades: owner can delete" on public.trades;
create policy "Trades: owner can delete"
  on public.trades for delete
  to authenticated
  using (auth.uid() = user_id);

revoke all on table public.trades from anon;
grant select, insert, update, delete on table public.trades to authenticated;

-- ============================================================================
-- 6. STORAGE — trade-screenshots bucket, scoped by user id folder
--    Files are stored as: <user_id>/<trade_id>-before.png and -after.png
--    The bucket is public for reading so saved screenshot URLs render directly.
-- ============================================================================
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'trade-screenshots',
  'trade-screenshots',
  true,
  15728640, -- 15 MB
  array['image/png', 'image/jpeg', 'image/webp', 'image/gif', 'image/svg+xml']
)
on conflict (id) do update
  set public = excluded.public,
      file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "Trade screenshots: public read" on storage.objects;
create policy "Trade screenshots: public read"
  on storage.objects for select
  using (bucket_id = 'trade-screenshots');

drop policy if exists "Trade screenshots: owner uploads" on storage.objects;
create policy "Trade screenshots: owner uploads"
  on storage.objects for insert
  to authenticated
  with check (
    bucket_id = 'trade-screenshots'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

drop policy if exists "Trade screenshots: owner updates" on storage.objects;
create policy "Trade screenshots: owner updates"
  on storage.objects for update
  to authenticated
  using (
    bucket_id = 'trade-screenshots'
    and (storage.foldername(name))[1] = auth.uid()::text
  )
  with check (
    bucket_id = 'trade-screenshots'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

drop policy if exists "Trade screenshots: owner deletes" on storage.objects;
create policy "Trade screenshots: owner deletes"
  on storage.objects for delete
  to authenticated
  using (
    bucket_id = 'trade-screenshots'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

-- ============================================================================
-- DONE. Next steps in the Supabase dashboard (server-side settings; the app
-- cannot change these from code):
--   • Authentication → Sign In / Providers → Email:
--       - Keep "Enable Email provider" ON.
--       - Turn "Confirm email" OFF so sign-up logs the user in immediately.
--         When it is ON, sign-up sends an email (which hits Supabase's small
--         built-in email quota and can show "Too many attempts" at once)
--         and sign-in fails until the user confirms.
--   • Authentication → URL Configuration:
--       - Site URL: https://matt-trading.vercel.app (your live URL).
--       - Redirect URLs: add https://matt-trading.vercel.app/** and
--         https://matt-trading.vercel.app/ (plus any preview or custom URL).
--         Email links fall back to the Site URL when redirect_to is not listed.
--   • Authentication → Rate Limits: if you keep confirmation ON, connect your
--     own SMTP server (Authentication → Emails → SMTP Settings) and raise the
--     email rate limit. Sign-up rate limits apply on the server only.
--   • Repeat sign-ups while Confirm email was ON can leave an unconfirmed
--     auth.users row. Delete it in Authentication → Users, then sign up again.
--     Optional cleanup for old unconfirmed test users (not run automatically):
--       delete from auth.users
--       where email_confirmed_at is null
--         and created_at < now() - interval '1 day';
--   • Storage: confirm the 'trade-screenshots' bucket exists and is public.
--   • Project Settings → API: copy the Project URL and anon public key into
--     window.MAD_CONFIG near the top of the app script in index.html.
-- ============================================================================
