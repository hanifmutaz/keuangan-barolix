-- Monitoring Keuangan — skema Supabase Free (jalankan sekali di SQL Editor)
-- Dua peran: admin (pengelola) & user (dia). Semua izin ditegakkan RLS + trigger.

-- ===== Profil & peran =====
create table if not exists public.profiles(
  id uuid primary key references auth.users(id) on delete cascade,
  role text not null check (role in ('admin','user')),
  consent boolean not null default false,
  created_at timestamptz not null default now());
create unique index if not exists profiles_one_admin on public.profiles(role) where role='admin';
create unique index if not exists profiles_one_user  on public.profiles(role) where role='user';

create or replace function public.is_admin() returns boolean language sql stable security definer set search_path=public
as $$ select exists(select 1 from profiles where id=auth.uid() and role='admin') $$;
create or replace function public.is_member() returns boolean language sql stable security definer set search_path=public
as $$ select exists(select 1 from profiles where id=auth.uid()) $$;
create or replace function public.set_consent() returns void language sql security definer set search_path=public
as $$ update profiles set consent=true where id=auth.uid() $$;
create or replace function public.jkt_today() returns date language sql stable
as $$ select (now() at time zone 'Asia/Jakarta')::date $$;

-- ===== Data =====
create table if not exists public.settings(
  id int primary key default 1 check (id=1),
  tarif bigint not null default 150000 check (tarif between 0 and 100000000),
  saldo_awal bigint not null default 0 check (saldo_awal between 0 and 10000000000),
  cheat_limit int not null default 2 check (cheat_limit between 0 and 2),   -- aturan: maks 2x/minggu
  cheat_budget bigint not null default 0 check (cheat_budget >= 0),
  work_lat double precision, work_lng double precision,
  work_r int not null default 200 check (work_r between 10 and 5000),
  work_sample boolean not null default true,
  updated_at timestamptz not null default now());
insert into public.settings(id,work_lat,work_lng) values (1,-6.2383,106.9756) on conflict do nothing;

create table if not exists public.attendance(
  day date primary key,
  st text not null check (st in ('YES','NO')),
  src text not null check (src in ('pengelola','dia')),
  ap text not null check (ap in ('pending','ok','rej','redo')),
  submitted_at timestamptz, photo_path text, photo_deleted boolean not null default false,
  face_status text, loc jsonb, late boolean not null default false,
  note text not null default '' check (length(note)<=300),
  reason text not null default '' check (length(reason)<=500),
  ap_at timestamptz, manual boolean not null default false, previous text,
  submitted_by uuid default auth.uid(), updated_at timestamptz not null default now());

create table if not exists public.day_notes(day date primary key, note text not null check (length(note) between 1 and 300));

create table if not exists public.expenses(
  id text primary key, date date not null, cat text not null,
  amt bigint not null check (amt > 0 and amt <= 10000000000),
  funding text not null default 'manager', sent boolean not null default false,
  note text not null default '' check (length(note)<=500), created_at timestamptz not null default now());

create table if not exists public.incomes(
  id text primary key, date date not null, src text not null, from_name text not null default '',
  amt bigint not null check (amt > 0 and amt <= 10000000000),
  note text not null default '' check (length(note)<=500), created_at timestamptz not null default now());

create table if not exists public.debts(
  id text primary key, n text not null check (length(n) between 1 and 60), jenis text not null,
  mode text not null check (mode in ('sched','flex')),
  amt bigint, x int check (x between 1 and 60), d int check (d between 1 and 31), start_idx int, total bigint,
  note text not null default '' check (length(note)<=500),
  check ((mode='sched' and amt>0 and x is not null and d is not null and start_idx is not null) or (mode='flex' and total>0)));

create table if not exists public.debt_payments(
  id text primary key, debt_id text not null references public.debts(id) on delete cascade,
  inst int check (inst >= 0), date date not null,
  amt bigint not null check (amt > 0 and amt <= 10000000000),
  note text not null default '' check (length(note)<=500), created_at timestamptz not null default now(),
  unique (debt_id, inst));                       -- satu cicilan terjadwal tidak bisa dibayar dua kali

create table if not exists public.debt_plans(
  debt_id text not null references public.debts(id) on delete cascade, block int not null,
  amt bigint not null check (amt > 0), primary key (debt_id, block));

create table if not exists public.salary_actual(
  block int primary key, amt bigint not null check (amt > 0 and amt <= 10000000000),
  note text not null default '' check (length(note)<=500));

create table if not exists public.disbursements(
  id text primary key, date date not null, amt bigint not null check (amt > 0 and amt <= 10000000000),
  note text not null default '' check (length(note)<=500), kind text not null check (kind in ('cheat','harian')));

-- ===== Trigger aturan bisnis =====
-- Kehadiran dari user: dipaksa pending, waktu & status telat dari server, tidak bisa tanggal depan.
create or replace function public.tg_attendance() returns trigger language plpgsql security definer set search_path=public as $$
begin
  new.updated_at := now();
  if is_admin() then return new; end if;
  if new.day > jkt_today() then raise exception 'Tidak bisa check-in untuk tanggal yang belum terjadi'; end if;
  if tg_op='UPDATE' and old.ap not in ('rej','redo') then raise exception 'Pengajuan ini sudah diproses atau masih menunggu'; end if;
  new.src:='dia'; new.ap:='pending'; new.ap_at:=null; new.reason:=''; new.manual:=false; new.previous:=null;
  new.submitted_at:=now(); new.submitted_by:=auth.uid(); new.photo_deleted:=false;
  new.late := new.day < jkt_today();
  if new.st='YES' and (new.photo_path is null or split_part(new.photo_path,'/',1) <> auth.uid()::text) then
    raise exception 'Selfie wajib untuk status YES'; end if;
  if new.late and coalesce(trim(new.note),'')='' then raise exception 'Input susulan wajib diberi catatan'; end if;
  return new;
end $$;
drop trigger if exists attendance_guard on public.attendance;
create trigger attendance_guard before insert or update on public.attendance for each row execute function public.tg_attendance();

-- Pembayaran utang: kunci baris utang (anti race), cicilan terjadwal harus sesuai, cicil bebas tidak boleh melebihi sisa.
create or replace function public.tg_payment() returns trigger language plpgsql as $$
declare d public.debts; paid bigint;
begin
  select * into d from public.debts where id=new.debt_id for update;
  if not found then raise exception 'Utang tidak ditemukan'; end if;
  if d.mode='sched' then
    if new.inst is null or new.inst >= d.x then raise exception 'Nomor cicilan tidak valid'; end if;
    if tg_op='INSERT' and new.amt <> d.amt then raise exception 'Nominal cicilan harus %', d.amt; end if;
  elsif tg_op='INSERT' then
    select coalesce(sum(amt),0) into paid from public.debt_payments where debt_id=new.debt_id and id<>new.id;
    if paid + new.amt > d.total then raise exception 'Melebihi sisa utang (sisa %)', d.total-paid; end if;
  end if;
  return new;
end $$;
drop trigger if exists payment_guard on public.debt_payments;
create trigger payment_guard before insert or update on public.debt_payments for each row execute function public.tg_payment();

-- Cheat day: maksimal cheat_limit (<=2) per minggu Senin–Minggu, dikunci per minggu (anti race).
create or replace function public.tg_cheat() returns trigger language plpgsql as $$
declare wk date := date_trunc('week', new.date)::date; n int; lim int;
begin
  if new.kind <> 'cheat' then return new; end if;
  perform pg_advisory_xact_lock(hashtext('cheat-'||wk));
  select cheat_limit into lim from public.settings where id=1;
  select count(*) into n from public.disbursements where kind='cheat' and date_trunc('week',date)::date=wk and id<>new.id;
  if n >= least(coalesce(lim,2),2) then raise exception 'Kuota cheat day minggu ini sudah habis'; end if;
  return new;
end $$;
drop trigger if exists cheat_guard on public.disbursements;
create trigger cheat_guard before insert or update on public.disbursements for each row execute function public.tg_cheat();

-- Pengeluaran yang sudah dikirim tidak bisa dibatalkan atau diubah nominalnya.
create or replace function public.tg_expense() returns trigger language plpgsql as $$
begin
  if old.sent and (not new.sent or new.amt <> old.amt) then raise exception 'Pengeluaran yang sudah dikirim tidak bisa diubah'; end if;
  return new;
end $$;
drop trigger if exists expense_guard on public.expenses;
create trigger expense_guard before update on public.expenses for each row execute function public.tg_expense();

-- ===== Saldo aktual versi server (untuk cek silang & export) =====
-- Rumus sama dengan v20: saldo awal + gaji AKTUAL + pemasukan - terkirim - cheat - bayar utang (mulai 1 Jan 2027).
create or replace function public.saldo_aktual(p_until date) returns bigint language sql stable security invoker as $$
  with i as (select (extract(year from p_until)::int*12 + extract(month from p_until)::int - 1) as idx),
       g as (select least(greatest((select idx from i)-1, 2026*12+11), 2027*12+10) as blk)
  select (select saldo_awal from settings where id=1)
   + coalesce((select sum(amt) from salary_actual where block between 2026*12+11 and (select blk from g)),0)
   + coalesce((select sum(amt) from incomes where date between '2027-01-01' and (date_trunc('month',p_until)+interval '1 month - 1 day')::date),0)
   - coalesce((select sum(amt) from expenses where sent and funding<>'allowance' and date between '2027-01-01' and (date_trunc('month',p_until)+interval '1 month - 1 day')::date),0)
   - coalesce((select sum(amt) from disbursements where kind='cheat' and date between '2027-01-01' and (date_trunc('month',p_until)+interval '1 month - 1 day')::date),0)
   - coalesce((select sum(amt) from debt_payments where date between '2027-01-01' and (date_trunc('month',p_until)+interval '1 month - 1 day')::date),0)
$$;

-- ===== RLS =====
alter table public.profiles enable row level security;
drop policy if exists p_sel on public.profiles;
create policy p_sel on public.profiles for select using (is_member());

do $$ declare t text; begin
  foreach t in array array['settings','expenses','incomes','debts','debt_payments','debt_plans','salary_actual','disbursements'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('drop policy if exists r on public.%I', t);
    execute format('drop policy if exists w on public.%I', t);
    execute format('create policy r on public.%I for select using (is_member())', t);
    execute format('create policy w on public.%I for all using (is_admin()) with check (is_admin())', t);
  end loop; end $$;

alter table public.attendance enable row level security;
drop policy if exists a_sel on public.attendance; drop policy if exists a_ins on public.attendance;
drop policy if exists a_upd on public.attendance; drop policy if exists a_del on public.attendance;
create policy a_sel on public.attendance for select using (is_member());
create policy a_ins on public.attendance for insert with check (is_admin() or (is_member() and ap='pending' and src='dia' and submitted_by=auth.uid()));
create policy a_upd on public.attendance for update
  using (is_admin() or (submitted_by=auth.uid() and ap in ('rej','redo')))
  with check (is_admin() or (submitted_by=auth.uid() and ap='pending'));
create policy a_del on public.attendance for delete using (is_admin() or (submitted_by=auth.uid() and ap='pending'));

alter table public.day_notes enable row level security;
drop policy if exists n_sel on public.day_notes; drop policy if exists n_ins on public.day_notes; drop policy if exists n_adm on public.day_notes;
create policy n_sel on public.day_notes for select using (is_member());
create policy n_ins on public.day_notes for insert with check (is_member());       -- user hanya menambah catatan baru
create policy n_adm on public.day_notes for all using (is_admin()) with check (is_admin());

-- ===== Storage selfie (privat, maks 1 MB, JPEG) =====
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values ('selfies','selfies',false,1048576,array['image/jpeg']) on conflict (id) do nothing;
drop policy if exists s_ins on storage.objects; drop policy if exists s_sel on storage.objects; drop policy if exists s_del on storage.objects;
create policy s_ins on storage.objects for insert to authenticated
  with check (bucket_id='selfies' and public.is_member() and (storage.foldername(name))[1]=auth.uid()::text);
create policy s_sel on storage.objects for select to authenticated
  using (bucket_id='selfies' and (public.is_admin() or (storage.foldername(name))[1]=auth.uid()::text));
create policy s_del on storage.objects for delete to authenticated
  using (bucket_id='selfies' and (public.is_admin() or (storage.foldername(name))[1]=auth.uid()::text));

-- ===== Realtime =====
do $$ declare t text; begin
  foreach t in array array['settings','attendance','day_notes','expenses','incomes','debts','debt_payments','debt_plans','salary_actual','disbursements'] loop
    begin execute format('alter publication supabase_realtime add table public.%I', t);
    exception when duplicate_object then null; end;
  end loop; end $$;
