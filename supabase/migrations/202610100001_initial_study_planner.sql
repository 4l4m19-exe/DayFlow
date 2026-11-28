-- Advanced Study Planner initial schema
-- Run this migration once in Supabase SQL Editor.
-- All user-owned tables are protected by Row Level Security.

create extension if not exists pgcrypto;

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  username text unique,
  display_name text not null default 'Student',
  university text,
  department text,
  semester text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint username_format check (username is null or username ~ '^[a-z0-9_]{3,24}$')
);

create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (id, username, display_name)
  values (
    new.id,
    lower(nullif(new.raw_user_meta_data ->> 'username', '')),
    coalesce(nullif(new.raw_user_meta_data ->> 'display_name', ''), 'Student')
  )
  on conflict (id) do update set
    username = excluded.username,
    display_name = excluded.display_name;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
after insert on auth.users
for each row execute procedure public.handle_new_user();

create table if not exists public.study_tasks (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  title text not null,
  subject text not null default '',
  description text not null default '',
  chapter text,
  topic text,
  teacher text,
  priority text not null default 'medium' check (priority in ('low','medium','high')),
  scheduled_at timestamptz,
  estimated_minutes integer not null default 25 check (estimated_minutes between 1 and 1440),
  status text not null default 'planned' check (status in ('planned','in_progress','completed','skipped')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.assignments (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  title text not null,
  subject text not null default '',
  description text not null default '',
  priority text not null default 'medium' check (priority in ('low','medium','high')),
  due_at timestamptz,
  status text not null default 'pending' check (status in ('pending','in_progress','completed','submitted')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.exams (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  title text not null,
  subject text not null default '',
  description text not null default '',
  starts_at timestamptz not null,
  location text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.study_sessions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  task_id uuid references public.study_tasks(id) on delete set null,
  title text not null default 'Focus session',
  started_at timestamptz not null default now(),
  ended_at timestamptz,
  duration_seconds integer not null default 0 check (duration_seconds >= 0),
  notes text,
  created_at timestamptz not null default now()
);

create index if not exists study_tasks_user_schedule_idx on public.study_tasks(user_id, scheduled_at);
create index if not exists assignments_user_due_idx on public.assignments(user_id, due_at);
create index if not exists exams_user_starts_idx on public.exams(user_id, starts_at);
create index if not exists study_sessions_user_started_idx on public.study_sessions(user_id, started_at desc);

alter table public.profiles enable row level security;
alter table public.study_tasks enable row level security;
alter table public.assignments enable row level security;
alter table public.exams enable row level security;
alter table public.study_sessions enable row level security;

drop policy if exists "Users can view own profile" on public.profiles;
create policy "Users can view own profile" on public.profiles for select to authenticated using (auth.uid() = id);
drop policy if exists "Users can insert own profile" on public.profiles;
create policy "Users can insert own profile" on public.profiles for insert to authenticated with check (auth.uid() = id);
drop policy if exists "Users can update own profile" on public.profiles;
create policy "Users can update own profile" on public.profiles for update to authenticated using (auth.uid() = id) with check (auth.uid() = id);

drop policy if exists "Users manage own study tasks" on public.study_tasks;
create policy "Users manage own study tasks" on public.study_tasks for all to authenticated using (auth.uid() = user_id) with check (auth.uid() = user_id);
drop policy if exists "Users manage own assignments" on public.assignments;
create policy "Users manage own assignments" on public.assignments for all to authenticated using (auth.uid() = user_id) with check (auth.uid() = user_id);
drop policy if exists "Users manage own exams" on public.exams;
create policy "Users manage own exams" on public.exams for all to authenticated using (auth.uid() = user_id) with check (auth.uid() = user_id);
drop policy if exists "Users manage own study sessions" on public.study_sessions;
create policy "Users manage own study sessions" on public.study_sessions for all to authenticated using (auth.uid() = user_id) with check (auth.uid() = user_id);

grant usage on schema public to authenticated;
grant select, insert, update, delete on public.profiles to authenticated;
grant select, insert, update, delete on public.study_tasks, public.assignments, public.exams, public.study_sessions to authenticated;
