# Donasi QRIS / Link (Saweria) untuk map Roblox

Pemain berdonasi lewat QRIS atau link Saweria Anda, lalu di dalam game langsung muncul:
- notifikasi "Budi donasi Rp 20.000. Terima kasih!" beserta pesannya
- progress target dalam Rupiah
- papan Top Donatur dan Donasi Terbaru
- papan donasi di map, cukup dengan memberi Tag pada sebuah Part

Semua komponennya gratis. Saweria memotong sedikit biaya dari setiap donasi, sedangkan Cloudflare Workers dan Roblox HttpService tidak berbayar.

```
Pemain scan QRIS / buka link ──> Saweria ──webhook──> Cloudflare Worker (gratis)
                                                          │
                                   server Roblox <──cek tiap 15 detik──┘
```

> ⚠️ **Risiko aturan Roblox.** Roblox melarang konten yang mengarahkan pemain keluar dari platform. Gambar QR yang diunggah ke Roblox sering ditolak, bahkan bisa berujung peringatan akun. Yang lebih aman:
> - Taruh **gambar QRIS di deskripsi game, grup, atau Discord**, bukan sebagai Decal di dalam map.
> - Di dalam game cukup tampilkan link sebagai teks (`DonationLink`) dan petunjuk. Link ini pun tetap ada risikonya. Kalau ingin aman sepenuhnya, kosongkan `DonationLink` dan tulis petunjuk seperti "Info donasi ada di deskripsi game".
>
> Keputusan dan risikonya ada di tangan Anda sebagai pemilik game.

## 1. Pasang relay di Cloudflare (gratis, tanpa install apa pun)
1. Daftar di [dash.cloudflare.com](https://dash.cloudflare.com) (gratis).
2. Buka **Storage & Databases → KV → Create**, lalu beri nama `DONASI`.
3. Buka **Workers & Pages → Create → Worker**, beri nama `donasi-relay`, lalu klik **Deploy**.
4. Klik **Edit code**, hapus semua isinya, tempel isi `worker.js`, lalu klik **Deploy**.
5. Buka tab **Settings** pada worker tersebut:
   - Di **Bindings**, pilih **Add → KV namespace**. Isi Variable name `DONASI`, lalu pilih namespace `DONASI`.
   - Di **Variables and Secrets**, tambahkan dua **Secret**:
     - `WEBHOOK_KEY` berisi teks acak panjang, misalnya `k8Fq2...`
     - `FEED_KEY` berisi teks acak panjang lain yang **berbeda** dari WEBHOOK_KEY
6. Catat alamat worker Anda, misalnya `https://donasi-relay.namaanda.workers.dev`.

## 2. Sambungkan Saweria
1. Di dashboard Saweria, buka menu **Integrasi → Webhook**.
2. Isi URL berikut:
   `https://donasi-relay.namaanda.workers.dev/webhook?key=WEBHOOK_KEY_ANDA`
3. Klik tombol kirim tes kalau tersedia. Setelah itu, buka `https://donasi-relay.namaanda.workers.dev/feed?key=FEED_KEY_ANDA` di browser. Donasi tes seharusnya sudah muncul di sana.

## 3. Pasang di Roblox Studio
1. Buka **View → Command Bar**, tempel seluruh isi `InstallDonasiQR.lua`, lalu tekan Enter. Kalau cara ini gagal, pasang manual:

   | File | Jenis objek | Lokasi |
   |---|---|---|
   | `DonasiQRConfig.lua` | ModuleScript `DonasiQRConfig` | ServerScriptService |
   | `DonasiQRServer.server.lua` | Script | ServerScriptService |
   | `DonasiQRClient.client.lua` | LocalScript | StarterPlayer → StarterPlayerScripts |

2. Buka `ServerScriptService.DonasiQRConfig`, lalu isi `FeedUrl`, `FeedKey`, `DonationLink`, `Instruction`, dan `GoalRupiah`.
3. Buka **Game Settings → Security**, lalu nyalakan **Allow HTTP Requests**.
4. **Papan donasi siap pakai:** arahkan kamera Studio ke tempat papan akan dipasang. Tempel isi `BuatPapanDonasi.lua` ke Command Bar, lalu tekan Enter. Papan kayu dengan tiang dan atap akan muncul di depan kamera, menghadap Anda. Setelah itu papan bisa digeser, diputar, atau diduplikat. Isinya (judul, link, progress, dan daftar donatur) baru tampil saat game dijalankan dengan Play.
   - **Papan besar dengan gambar meme:** sebelum menempel `BuatPapanDonasi.lua`, isi tiga baris di bagian atas file itu:
     - `UKURAN = "besar"`
     - `GAMBAR_ID` = ID gambar meme Anda. Dapatkan dengan mengunggah gambar lewat Toolbox, menu Inventory, lalu Upload, atau lewat Asset Manager.
     - `KETERANGAN`, misalnya "Traktir admin mie ayam"

     Hasilnya papan selebar 26 stud: gambar meme di kiri, info donasi di kanan. ID gambar juga bisa diganti belakangan lewat attribute `DonasiImage` pada Part "Papan".
   - Anda juga bisa memakai Part sendiri: cukup beri Tag `DonasiQRBoard`. Kalau tulisannya terlalu besar atau terlalu kecil, ubah attribute `DonasiScale` pada Part itu, misalnya `0.8` atau `1.2`.

## Apakah akan kena moderation?
- **Papan dan teksnya tidak diperiksa moderasi otomatis.** Part dan teks yang dibuat lewat script tidak diunggah sebagai aset, jadi tidak melalui pemeriksaan gambar.
- **Nama dan pesan donatur aman,** karena sudah disaring dengan filter teks Roblox sebelum ditampilkan.
- **Gambar meme biasa** (tanpa QR, tanpa link, tanpa konten terlarang) akan diperiksa moderasi saat diunggah, sama seperti Decal lain. Gunakan gambar buatan sendiri atau gambar yang boleh Anda pakai.
- **Gambar QR berisiko,** karena aset gambar diperiksa moderasi otomatis, dan menurut laporan di forum developer Roblox gambar QR sering ditolak. Taruh QRIS di deskripsi game atau Discord.
- **Link Saweria dalam bentuk teks** tidak ditolak secara otomatis. Tapi kalau ada pemain yang melaporkan game Anda, moderator bisa menganggapnya "mengarahkan pemain keluar dari Roblox". Paling aman, kosongkan `DonationLink` dan tulis `Instruction` seperti "Info donasi ada di deskripsi game".

## Keamanan dan privasi
- `FeedKey` disimpan di ServerScriptService, sehingga tidak bisa dibaca pemain.
- Email donatur dari Saweria tidak disimpan oleh relay.
- Nama dan pesan donatur disaring dulu dengan filter teks Roblox sebelum ditampilkan, sesuai aturan Roblox. Jika game Anda dimiliki Group, isi `FilterUserId` dengan UserId Anda.
- Donasi yang sama tidak akan dihitung dua kali walaupun Saweria mengirim webhook berulang.

## Batas paket gratis
- KV Cloudflare gratis dibatasi 1.000 penulisan per hari (1 donasi = 1 penulisan) dan 100.000 pembacaan per hari.
- Dengan pengecekan setiap 15 detik, satu server Roblox memakai sekitar 5.800 pembacaan per hari. Jadi batas gratis cukup untuk kira-kira 15 server yang aktif bersamaan sepanjang hari. Kalau game Anda ramai, naikkan `PollSeconds`.
