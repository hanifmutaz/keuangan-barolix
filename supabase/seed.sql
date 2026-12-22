-- Data awal utang (dari v20). Blok gaji: Des 2026 = 24323, Jan 2027 = 24324.
insert into public.debts(id,n,jenis,mode,amt,x,d,start_idx,total,note) values
 ('yv2','Yovan','Pinjol','sched',450000,2,21,24323,null,'21 Des & 21 Jan (sesuai skema awal)'),
 ('tika','Tika','Pinjol','sched',780000,4,5,24324,null,'5 Jan s/d 5 Apr'),
 ('yv1','Yovan','Pinjol','sched',780000,2,18,24324,null,'18 Jan & 18 Feb'),
 ('dana','Dana','Teman','flex',null,null,null,null,150000,'Skema awal: bayar setengah dulu'),
 ('nisa','Nisa','Teman','flex',null,null,null,null,100000,'Skema awal: bayar setengah dulu'),
 ('hendra','Hendra','Teman','flex',null,null,null,null,200000,'Skema awal: bayar setengah dulu'),
 ('yuni','Yuni','Teman','flex',null,null,null,null,50000,'Skema awal: langsung lunas')
on conflict (id) do nothing;
insert into public.debt_plans(debt_id,block,amt) values
 ('dana',24323,75000),('nisa',24323,50000),('hendra',24323,100000),('yuni',24323,50000)
on conflict do nothing;

-- Daftarkan 2 akun (buat dulu di Authentication > Users), ganti emailnya:
insert into public.profiles(id,role) select id,'admin' from auth.users where email='EMAIL-PENGELOLA@contoh.com' on conflict (id) do nothing;
insert into public.profiles(id,role) select id,'user'  from auth.users where email='EMAIL-DIA@contoh.com'       on conflict (id) do nothing;
