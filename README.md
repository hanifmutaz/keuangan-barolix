# Monitoring Keuangan — Production (GitHub Pages + Supabase Free)

UI = mockup v20 (1:1). Data, login, foto, sinkronisasi pindah ke Supabase.

## 1. Supabase (Free)
1. Buat project baru di supabase.com (plan Free).
2. Authentication > Providers > Email: aktif. Authentication > Settings: **matikan "Allow new users to sign up"**.
3. Authentication > Users > Add user: buat 2 akun (pengelola & dia), centang auto-confirm.
4. SQL Editor: jalankan `supabase/schema.sql`, lalu edit email di `supabase/seed.sql` dan jalankan.
5. Authentication > URL Configuration: Site URL = `https://USERNAME.github.io/NAMA-REPO/`.

## 2. Frontend (GitHub Pages)
1. Isi `config.js` (Project Settings > API: Project URL + anon public key). Anon key aman dipublikasikan; data dijaga RLS.
2. Push folder ini ke repo GitHub → Settings > Pages > Deploy from branch `main` / root.
3. Buka `https://USERNAME.github.io/NAMA-REPO/` (HTTPS wajib untuk kamera & GPS).

## 3. Pembagian peran (ditegakkan di database, bukan cuma tombol)
| Aksi | Pengelola | Dia |
|---|---|---|
| Lihat semua data | ✓ | ✓ |
| Check-in (selfie + lokasi) | ✓ | ✓ → selalu `pending` (dipaksa trigger) |
| Tarik pengajuan pending miliknya | ✓ | ✓ |
| Approve / tolak / minta ulang | ✓ | ✗ |
| Gaji cair, pemasukan, pengeluaran, utang, cheat day, setting | ✓ | ✗ |

## 4. Proteksi aturan bisnis di server
- Cicilan terjadwal: unik per (utang, cicilan) → tidak bisa dobel bayar; nominal harus = cicilan.
- Cicil bebas: baris utang dikunci (`FOR UPDATE`), total bayar tidak boleh melebihi sisa.
- Cheat day: maks 2x per minggu (Senin–Minggu), dikunci per minggu (anti klik ganda / 2 device).
- Pengeluaran terkirim tidak bisa dibatalkan / diubah nominalnya.
- Check-in dia: tanggal masa depan ditolak; waktu & status susulan dihitung jam server (WIB).
- ID transaksi = UUID dari client + upsert → retry/jaringan putus tidak membuat data dobel.
- Saldo tidak disimpan sebagai angka; selalu dihitung dari baris transaksi. `saldo_aktual(tanggal)` di server untuk cek silang (ikut di export).

## 5. Foto selfie
Bucket privat `selfies`, maks 1 MB. Foto yang **sudah disetujui** > 30 hari dihapus otomatis saat pengelola membuka aplikasi (tanpa server/worker). Foto pending tidak dihapus. Baris kehadiran tetap ada (`photo_deleted = true`).

## 6. Export
Tombol **Export** (pengelola) → `backup.json` (semua tabel + saldo server) dan `transaksi.csv` (bisa dibuka di Excel).

## 7. Checklist uji setelah deploy
- [ ] Login pengelola & dia; dia tidak melihat toggle mode / Export.
- [ ] Dia check-in YES (selfie) → muncul pending di HP pengelola tanpa refresh.
- [ ] Approve → gaji estimasi bertambah; gaji cair dicatat → saldo aktual bertambah.
- [ ] Cheat day ke-3 di minggu yang sama ditolak, juga dari 2 device bersamaan.
- [ ] Cicil bebas melebihi sisa ditolak; cicilan terjadwal tidak bisa dobel.
- [ ] Dari akun dia, panggil API langsung untuk ubah `expenses` → harus ditolak RLS.
- [ ] Export menghasilkan JSON + CSV.
