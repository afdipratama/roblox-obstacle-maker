# Obstacle Generator — plugin Roblox Studio

Plugin ini menyusun jalur rintangan (obby) untuk map pendakian gunung. Rintangan diambil **hanya dari model di folder milik Anda**, dan jarak serta tinggi setiap lompatan dihitung supaya **pasti terjangkau** oleh karakter.

File plugin siap pakai: **`dist/ObstacleGenerator.lua`**

## Cara pasang

**Cara A — file ke folder Plugins (paling cepat)**
1. Unduh `dist/ObstacleGenerator.lua`.
2. Di Roblox Studio, buka tab **Plugins → Plugins Folder**. Folder plugin lokal akan terbuka:
   - Windows: `%LOCALAPPDATA%\Roblox\Plugins`
   - macOS: `~/Documents/Roblox/Plugins`
3. Salin `ObstacleGenerator.lua` ke folder tersebut, lalu restart Studio.
4. Toolbar **Obstacle Generator** akan muncul di tab Plugins. Klik **Obstacle Gen** untuk membuka panel.

**Cara B — Save as Local Plugin**
1. Di Studio, buat sebuah `Script` di `ServerStorage`, lalu tempel seluruh isi `dist/ObstacleGenerator.lua` ke dalamnya.
2. Klik kanan Script tersebut → **Save as Local Plugin…** → Save.
3. Setelah itu Script di ServerStorage boleh dihapus.

## Menyiapkan folder model

Taruh model Anda (Model, MeshPart, atau Part hasil buatan Anda) di dalam satu Folder, misalnya di `ServerStorage`. Peran setiap model (sebagai pijakan atau hiasan) ditentukan dengan urutan prioritas berikut:

1. Attribute `ObstacleRole` = `"Platform"`/`"Pijakan"` atau `"Prop"`/`"Hias"`.
2. Subfolder bernama `Pijakan` / `Platforms` atau `Hiasan` / `Props` / `Dekorasi`.
3. Kalau keduanya tidak ada, plugin menebak sendiri: model yang permukaan atasnya lebar dan datar dianggap pijakan, sisanya dianggap hiasan.

Attribute tambahan (opsional) yang bisa dipasang di model:

| Attribute | Tipe | Fungsi |
|---|---|---|
| `Weight` | number | Peluang model terpilih (default 1) |
| `AlignToSurface` | bool | Hiasan dimiringkan mengikuti permukaan. Default: ya untuk model setinggi ≤ 4 stud (batu, rumput), tidak untuk model tinggi (pohon) |

Permukaan pijak sebuah model = part tertinggi yang menutupi titik tengah model dan luasnya minimal 2×2 stud. Jadi tiang atau bendera kecil di atas pijakan tidak dihitung sebagai permukaan.

## Pemakaian

1. Klik tombol **Folder model ▾**. Akan muncul daftar semua Folder yang berisi model (dari ServerStorage, ReplicatedStorage, Workspace, dan lainnya). Klik folder yang ingin dipakai.
2. Klik tombol **Titik awal**, lalu klik lokasinya langsung di map (viewport 3D). Lokasi itu akan ditandai bola hijau. Lakukan hal yang sama untuk **Titik akhir**, yang ditandai bola merah. Untuk membatalkan, klik tombolnya sekali lagi. Sebaiknya klik permukaan datar tempat karakter berdiri.
3. Atur **Kesulitan** (Mudah / Sedang / Sulit / Ekstrem), **Seed**, kepadatan hiasan, dan lebar koridor zig-zag.
4. Isi data **Karakter**, atau klik **Baca dari StarterPlayer** untuk mengambil nilai dari game Anda.
5. Klik **Preview** untuk melihat hasil beserta busur lompatan. Warna busur menunjukkan seberapa berat lompatan itu:
   - hijau: kurang dari 60% batas
   - kuning: 60–80%
   - oranye: di atas 80%
   - merah: melebihi batas aman
6. Klik **Generate** untuk hasil final, atau **Hapus** untuk membersihkan. Semua aksi bisa di-**Undo** (Ctrl+Z).

Hasil masuk ke `Workspace/ObstacleCourse` (nama folder bisa diganti), dengan subfolder `Pijakan` dan `Hiasan`. Preview masuk ke `ObstacleCourse_Preview`, yang tidak ikut tersimpan ke file place. Plugin hanya akan menghapus atau mengganti folder yang memiliki attribute penanda miliknya. Objek lain di dunia hanya dibaca untuk raycast dan cek tabrakan, tidak pernah diubah. Model sumber juga tidak diubah; plugin hanya meng-clone-nya.

## Cara kerja

**Fisika lompatan**
- Gravitasi `g` diambil dari `Workspace.Gravity`.
- Tinggi lompat dihitung `H = JumpPower² / 2g` jika memakai JumpPower, atau `H = JumpHeight` jika tidak.
- Lama di udara untuk mendarat di beda tinggi `dh`: `t = (v0 + √(v0² − 2g·dh)) / g`.
- Jangkauan maksimum = `WalkSpeed × t`, diukur dari tepi ke tepi permukaan pijak.
- Batas aman yang tidak pernah dilampaui: celah ≤ 90% jangkauan, dan naik ≤ 82% dari `H`. Tingkat kesulitan hanya bergeser di bawah batas ini. Contohnya, pada tingkat Mudah celah 30–50% jangkauan dan naik ≤ 40% `H`.
- Setiap lompatan diukur ulang setelah posisi pijakan ditetapkan, untuk memastikan semuanya tetap dalam batas.

**Perencanaan jalur**
- Jalur bergerak ke arah titik akhir. Jika tanjakan terlalu curam untuk ditempuh lurus, jalur otomatis berbelok zig-zag di dalam koridor, atau memutar (spiral) bila titik akhir hampir tegak lurus di atas.
- Pijakan tidak boleh tumpang tindih. Juga harus ada ruang kepala (`H` + 6.5 stud) di atas pijakan lain, supaya pemain tidak terbentur saat melompat.
- Pijakan boleh melayang, tetapi tidak boleh menembus Part atau Terrain yang sudah ada.

**Penempatan hiasan**
- Setiap hiasan ditaruh lewat raycast ke bawah, ke permukaan nyata: pijakan, Terrain, atau objek dunia.
- Keempat titik alasnya harus ikut menyentuh permukaan, jadi hiasan tidak menggantung di tepi.
- Hiasan juga tidak boleh menabrak objek lain, tidak boleh berada di jalur lompatan, dan tidak ditaruh di air maupun di permukaan yang terlalu miring.
- Part yang transparan atau CanCollide=false ditembus oleh raycast.

**Seed**
- Seed menggunakan PRNG milik plugin sendiri (xorshift32), sehingga hasilnya sama di semua versi Studio.
- Seed berupa teks apa pun juga valid.
- Jalur pijakan dan hiasan memakai aliran acak terpisah, jadi mengubah kepadatan hiasan tidak menggeser posisi pijakan.
- Seed yang sama akan menghasilkan jalur yang sama, selama folder model, titik awal/akhir, pengaturan, dan objek di sekitar jalur juga sama.

## Batasan

- Jika titik akhir terhalang Terrain gunung yang sangat rapat, jalur bisa berhenti di tengah. Panel akan menampilkan peringatan dan jumlah pijakan yang berhasil dibuat. Solusinya: coba seed lain, perbesar koridor, atau letakkan titik akhir di sisi gunung yang terbuka.
- Plugin tidak menjalankan simulasi karakter sungguhan. Jaminan "terjangkau" berasal dari rumus balistik di atas ditambah margin aman, jadi tetap disarankan mencoba jalurnya dengan Play.

## Pengembangan

```
src/ObstacleCore.lua    logika murni: PRNG, fisika, perencana jalur
src/PluginMain.lua      UI, clone model, raycast, Undo
scripts/build.sh        menggabungkan keduanya -> dist/ObstacleGenerator.lua
tests/core_test.luau    tes perencana (Luau standalone): luau tests/core_test.luau
```

Tes mencakup 288 kombinasi skenario (lereng, menara, datar jauh, turunan) × 3 profil karakter × 4 tingkat kesulitan × 6 seed. Yang diperiksa: hasil deterministik, jalur sampai ke titik akhir, semua lompatan terjangkau, dan tidak ada pijakan yang bertabrakan.
