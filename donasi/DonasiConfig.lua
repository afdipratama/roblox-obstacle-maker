--[[
	DonasiConfig (ModuleScript) -> taruh di ReplicatedStorage
	Satu-satunya file yang perlu Anda ubah.

	Cara dapat ID produk:
	  Creator Dashboard -> pilih game -> Monetization -> Developer Products
	  -> Create a Developer Product (isi nama & harga) -> salin ID-nya ke bawah.
]]

return {
	Title = "Galang Dana Map",
	Description = "Dukung pengembangan map ini agar terus diperbarui. Terima kasih!",

	-- Target galang dana dalam Robux. Isi 0 untuk tanpa target (hanya total).
	GoalRobux = 10000,

	-- Daftar tombol donasi. Robux = harga produk di Roblox (untuk label tombol).
	Products = {
		{ Id = 0, Robux = 10 },
		{ Id = 0, Robux = 50 },
		{ Id = 0, Robux = 100 },
		{ Id = 0, Robux = 500 },
		{ Id = 0, Robux = 1000 },
		{ Id = 0, Robux = 5000 },
	},

	LeaderboardSize = 10, -- jumlah top donatur yang ditampilkan
	RefreshSeconds = 60, -- seberapa sering papan diperbarui
	AnnounceAllServers = true, -- notifikasi donasi ke semua server
	NotifySoundId = "", -- opsional, mis. "rbxassetid://1234567"

	-- Papan donasi di map: beri Tag ini (Properties -> Tags) pada Part mana pun.
	-- Opsional: attribute "DonasiFace" = "Back"/"Left"/... untuk sisi tampilan.
	BoardTag = "DonationBoard",

	-- Nama penyimpanan data. Ganti hanya jika ingin mulai dari nol.
	StoreName = "Donasi",
}
