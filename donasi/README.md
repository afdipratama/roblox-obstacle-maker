# Sistem Galang Dana (Robux) untuk map Roblox

Sistem ini memakai pembayaran resmi Roblox (Developer Product), jadi aman dari aturan "mengarahkan pemain keluar dari Roblox". Isinya:
- tombol **Donasi** dengan beberapa nominal
- progress target galang dana
- papan **Top Donatur** yang tersimpan permanen di DataStore
- notifikasi "X berdonasi R$ ..." yang muncul di semua server
- papan donasi di map: cukup beri Tag pada Part mana pun

Gratis dipasang. Roblox memotong 30% dari setiap pembelian, dan Robux bisa dicairkan ke rupiah lewat DevEx kalau syaratnya terpenuhi.

## 1. Buat Developer Product
Map harus sudah dipublish ke Roblox.
1. Buka [create.roblox.com](https://create.roblox.com), lalu Creations dan pilih game Anda.
2. Masuk ke **Monetization → Developer Products → Create a Developer Product**.
3. Buat satu produk untuk setiap nominal, misalnya "Donasi 10" seharga 10 Robux, "Donasi 50" seharga 50 Robux, dan seterusnya.
4. Salin **ID** setiap produk.

## 2. Pasang script
**Cara cepat (installer):**
1. Di Studio, buka **View → Command Bar**.
2. Salin seluruh isi `InstallDonasi.lua`, tempel ke Command Bar, lalu tekan Enter.
3. Tiga script akan terpasang otomatis, dan bisa di-Undo dengan Ctrl+Z.

**Cara manual:**

| File | Jenis objek | Lokasi |
|---|---|---|
| `DonasiConfig.lua` | ModuleScript bernama `DonasiConfig` | ReplicatedStorage |
| `DonasiServer.server.lua` | Script | ServerScriptService |
| `DonasiClient.client.lua` | LocalScript | StarterPlayer → StarterPlayerScripts |

## 3. Atur
1. Buka `ReplicatedStorage.DonasiConfig`.
2. Isi `Id` setiap produk dan pastikan `Robux` sama dengan harganya di Roblox. Kalau berbeda, server akan menampilkan peringatan di Output.
3. Atur juga `Title`, `Description`, dan `GoalRobux` (target galang dana).

## 4. Aktifkan
1. Buka **Game Settings → Security**, lalu nyalakan **Enable Studio Access to API Services** supaya DataStore bisa dipakai saat tes di Studio.
2. (Opsional) Untuk membuat papan donasi di map, pilih sebuah Part, lalu di Properties tambahkan Tag `DonationBoard`. Papan tampil di sisi Front Part. Kalau ingin sisi lain, beri attribute `DonasiFace` berisi `Back`, `Left`, `Right`, atau `Top`.

## Tes
- Tekan Play di Studio, lalu klik **Donasi**. Pembelian di Studio adalah pembelian uji, jadi tidak memakai Robux sungguhan.
- Data uji dari Studio disimpan terpisah (dengan akhiran `_Studio`), jadi tidak tercampur dengan papan donatur di game asli.

## Catatan penting
- Roblox hanya mengizinkan **satu** `ProcessReceipt` per game. Kalau game Anda sudah punya toko dengan Developer Product lain, jangan pasang dua handler. Di handler yang sudah ada, teruskan produk donasi ke sistem ini:
  ```lua
  if _G.DonasiIsProduct and _G.DonasiIsProduct(receiptInfo.ProductId) then
      return _G.DonasiProcessReceipt(receiptInfo)
  end
  ```
  Lalu hapus baris `MarketplaceService.ProcessReceipt = processReceipt` di DonasiServer.
- Setiap pembelian dicatat sekali saja menurut `PurchaseId`, jadi tidak terhitung dobel walaupun Roblox mengulang proses pembelian.
