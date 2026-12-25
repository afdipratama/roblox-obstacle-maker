--[[
	DonasiQRConfig (ModuleScript) -> taruh di ServerScriptService (BUKAN ReplicatedStorage,
	karena berisi kunci rahasia FeedKey). Satu-satunya file yang perlu Anda ubah.
]]

return {
	-- Alamat Cloudflare Worker Anda (tanpa garis miring di akhir) dan FEED_KEY-nya.
	FeedUrl = "https://donasi-relay.NAMAANDA.workers.dev",
	FeedKey = "ISI_FEED_KEY_ANDA",

	Title = "Galang Dana Map",
	Description = "Dukung map ini agar terus diperbarui. Terima kasih!",

	-- Link donasi yang ditampilkan di panel (bisa disalin pemain PC).
	-- Kosongkan "" bila hanya ingin menampilkan petunjuk tanpa link.
	DonationLink = "saweria.co/namaanda",
	-- Petunjuk tambahan, mis. "QRIS ada di deskripsi game & Discord kami".
	Instruction = "Scan QRIS di deskripsi game atau buka link di atas.",

	GoalRupiah = 1000000, -- target, 0 = tanpa target
	LeaderboardSize = 10,
	RecentCount = 5, -- jumlah donasi terbaru yang ditampilkan
	PollSeconds = 15, -- seberapa sering cek donasi baru (min 10)

	-- Pesan donatur ikut ditampilkan (sudah disaring filter Roblox).
	ShowMessages = true,
	NotifySoundId = "", -- opsional, mis. "rbxassetid://1234567"

	-- Papan donasi di map: beri Tag ini pada Part mana pun.
	BoardTag = "DonasiQRBoard",

	-- UserId untuk filter teks Roblox. nil = pemilik game (jika game milik akun pribadi).
	-- Isi UserId Anda jika game dimiliki Group.
	FilterUserId = nil,
}
