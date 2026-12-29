# DS Troubleshoot

Alat diagnosa untuk Desktop Service (DS) Transmedic yang lambat merespon saat mencetak.
Alat ini hanya membaca: tidak mengubah setting, database, atau antrian printer. Password database tidak dibaca maupun disimpan.

## Cara pakai (di PC Windows yang bermasalah)

1. Salin folder ini ke PC, lalu klik dua kali `Jalankan.bat`.
2. Pilih **1** untuk cek DS, koneksi server, dan printer.
3. Pilih **2**, lalu bekerja dan cetak seperti biasa selama 30 menit. Setiap DS macet, lama dan dugaan penyebabnya dicatat.
4. Kirim isi folder `hasil`. Isinya nama PC, alamat server, dan nama printer, tanpa data pasien.

Mode pantau mengirim permintaan `GET /` ke DS di PC itu sendiri setiap beberapa detik untuk mengukur waktu jawabnya.

## Arti kesimpulan

| Kode | Arti |
|---|---|
| JARINGAN_PUTUS | DS menghubungi alamat yang tidak menjawab |
| JARINGAN_LAMBAT | Koneksi ke server database lambat atau gagal |
| PROSES_BERAT | CPU PC sibuk, misalnya laporan besar |
| MENUNGGU | DS menunggu query database atau printer |

Untuk membedakan query dan printer pada kode MENUNGGU, admin database bisa menjalankan ini di server saat DS macet:

```sql
SELECT pid, client_addr, state, now() - query_start AS lama, left(query, 200) AS query
FROM pg_stat_activity
WHERE state <> 'idle' ORDER BY query_start;
```

Jika ada query dari IP PC tersebut yang lama berjalan, penyebabnya database. Jika tidak ada, curigai printer.

## Tes

`pwsh tests/run.ps1`
