--[[
	DonasiServer (Script) -> taruh di ServerScriptService
	Memproses pembelian Developer Product donasi, menyimpan total ke DataStore,
	dan menyiarkan papan top donatur + notifikasi ke pemain.

	PENTING: Roblox hanya mengizinkan SATU MarketplaceService.ProcessReceipt per game.
	Jika game Anda sudah punya ProcessReceipt (mis. toko), gabungkan: panggil
	_G.DonasiProcessReceipt(receiptInfo) dari handler Anda untuk produk donasi.
]]

local MarketplaceService = game:GetService("MarketplaceService")
local DataStoreService = game:GetService("DataStoreService")
local MessagingService = game:GetService("MessagingService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")

local Config = require(ReplicatedStorage:WaitForChild("DonasiConfig"))

-- Data uji di Studio dipisah agar tidak mengotori papan donatur asli.
local prefix = (Config.StoreName or "Donasi") .. (RunService:IsStudio() and "_Studio" or "")
local userStore = DataStoreService:GetDataStore(prefix .. "_Users")
local globalStore = DataStoreService:GetDataStore(prefix .. "_Global")
local topStore = DataStoreService:GetOrderedDataStore(prefix .. "_Top")
local GLOBAL_KEY = "Total"
local TOPIC = prefix .. "_Announce"

local products = {}
for _, p in ipairs(Config.Products or {}) do
	if typeof(p.Id) == "number" and p.Id > 0 then
		products[p.Id] = p
	end
end
if next(products) == nil then
	warn("[Donasi] Belum ada ID Developer Product di ReplicatedStorage.DonasiConfig. Tombol donasi belum berfungsi.")
end

-- State yang dibaca client
local state = Instance.new("Folder")
state.Name = "DonasiState"
state:SetAttribute("Total", 0)
state:SetAttribute("Top", "[]")
state:SetAttribute("Ready", false)
local notify = Instance.new("RemoteEvent")
notify.Name = "Notify"
notify.Parent = state
state.Parent = ReplicatedStorage

local function withRetry(fn, tries)
	local lastErr
	for i = 1, tries or 3 do
		local ok, res = pcall(fn)
		if ok then
			return true, res
		end
		lastErr = res
		task.wait(i)
	end
	warn("[Donasi] DataStore gagal: " .. tostring(lastErr))
	return false, lastErr
end

local nameCache = {}
local function nameOf(userId)
	if nameCache[userId] then
		return nameCache[userId]
	end
	local ok, name = pcall(Players.GetNameFromUserIdAsync, Players, userId)
	if ok and name then
		nameCache[userId] = name
		return name
	end
	return "Pemain " .. tostring(userId)
end

-- Tambah `amount` sekali saja per purchaseId (aman bila Roblox mengulang receipt).
local function applyOnce(record, purchaseId, amount, keep)
	if type(record) ~= "table" then
		record = { total = 0, recent = {} }
	end
	record.total = record.total or 0
	record.recent = record.recent or {}
	for _, id in ipairs(record.recent) do
		if id == purchaseId then
			return nil, record, false -- sudah tercatat: batalkan penulisan
		end
	end
	record.total += amount
	table.insert(record.recent, purchaseId)
	while #record.recent > keep do
		table.remove(record.recent, 1)
	end
	return record, record, true
end

local refreshing = false
local function refreshBoard()
	if refreshing then
		return
	end
	refreshing = true
	local ok, pages = pcall(function()
		return topStore:GetSortedAsync(false, math.clamp(Config.LeaderboardSize or 10, 1, 100))
	end)
	if ok then
		local list = {}
		for _, entry in ipairs(pages:GetCurrentPage()) do
			local uid = tonumber(entry.key)
			table.insert(list, { name = uid and nameOf(uid) or entry.key, robux = entry.value })
		end
		state:SetAttribute("Top", HttpService:JSONEncode(list))
	end
	local ok2, g = pcall(function()
		return globalStore:GetAsync(GLOBAL_KEY)
	end)
	if ok2 and type(g) == "table" then
		state:SetAttribute("Total", g.total or 0)
	end
	state:SetAttribute("Ready", true)
	refreshing = false
end

local function showNotify(name, amount)
	notify:FireAllClients(name, amount)
end

local function announce(userId, amount)
	local name = nameOf(userId)
	showNotify(name, amount)
	if Config.AnnounceAllServers then
		pcall(function()
			MessagingService:PublishAsync(TOPIC, { name = name, robux = amount, job = game.JobId })
		end)
	end
end

local function processReceipt(info)
	local product = products[info.ProductId]
	if not product then
		warn("[Donasi] Produk " .. tostring(info.ProductId) .. " bukan produk donasi. Gabungkan ProcessReceipt jika game punya produk lain.")
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	local amount = info.CurrencySpent or product.Robux or 0
	local purchaseId = tostring(info.PurchaseId)
	local userId = info.PlayerId

	local userTotal, isNew = 0, false
	local ok = withRetry(function()
		userStore:UpdateAsync("u_" .. userId, function(old)
			local newRec, rec, applied = applyOnce(old, purchaseId, amount, 50)
			userTotal, isNew = rec.total, applied
			return newRec
		end)
	end)
	if not ok then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	local globalTotal = 0
	ok = withRetry(function()
		globalStore:UpdateAsync(GLOBAL_KEY, function(old)
			local newRec, rec = applyOnce(old, purchaseId, amount, 500)
			globalTotal = rec.total
			return newRec
		end)
	end)
	if not ok then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	ok = withRetry(function()
		topStore:SetAsync(tostring(userId), math.floor(userTotal))
	end)
	if not ok then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	state:SetAttribute("Total", globalTotal)
	if isNew then
		announce(userId, amount)
	end
	task.spawn(refreshBoard)
	return Enum.ProductPurchaseDecision.PurchaseGranted
end

_G.DonasiProcessReceipt = processReceipt
_G.DonasiIsProduct = function(productId)
	return products[productId] ~= nil
end
MarketplaceService.ProcessReceipt = processReceipt

-- Notifikasi dari server lain
if Config.AnnounceAllServers then
	task.spawn(function()
		local ok, err = pcall(function()
			MessagingService:SubscribeAsync(TOPIC, function(msg)
				local d = msg.Data
				if type(d) == "table" and d.job ~= game.JobId then
					showNotify(d.name, d.robux)
					task.delay(5, refreshBoard)
				end
			end)
		end)
		if not ok then
			warn("[Donasi] MessagingService tidak aktif: " .. tostring(err))
		end
	end)
end

-- Cek harga produk sesuai config
task.spawn(function()
	for id, p in pairs(products) do
		local ok, info = pcall(MarketplaceService.GetProductInfo, MarketplaceService, id, Enum.InfoType.Product)
		if not ok then
			warn(string.format("[Donasi] Produk %d tidak ditemukan: %s", id, tostring(info)))
		elseif info.PriceInRobux and info.PriceInRobux ~= p.Robux then
			warn(string.format("[Donasi] Harga produk %d di Roblox R$%d, di DonasiConfig R$%d. Samakan agar label tombol benar.", id, info.PriceInRobux, p.Robux or 0))
		end
	end
end)

task.spawn(function()
	while true do
		refreshBoard()
		task.wait(math.max(Config.RefreshSeconds or 60, 15))
	end
end)
