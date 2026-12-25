-- Installer Sistem Donasi: tempel SELURUH isi file ini ke Command Bar Studio (View > Command Bar), tekan Enter.
local SOURCES = {}
SOURCES.Config = [=====[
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
]=====]
SOURCES.Server = [=====[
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
]=====]
SOURCES.Client = [=====[
--[[
	DonasiClient (LocalScript) -> taruh di StarterPlayer > StarterPlayerScripts
	Tombol "Donasi", panel donasi, papan donasi di map (Part ber-Tag), dan notifikasi.
]]

local Players = game:GetService("Players")
local MarketplaceService = game:GetService("MarketplaceService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")
local HttpService = game:GetService("HttpService")
local TweenService = game:GetService("TweenService")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")
local Config = require(ReplicatedStorage:WaitForChild("DonasiConfig"))
local state = ReplicatedStorage:WaitForChild("DonasiState")
local notify = state:WaitForChild("Notify")

local C = {
	bg = Color3.fromRGB(22, 26, 34),
	card = Color3.fromRGB(36, 42, 54),
	accent = Color3.fromRGB(255, 178, 46),
	bar = Color3.fromRGB(72, 200, 120),
	text = Color3.new(1, 1, 1),
	dim = Color3.fromRGB(170, 180, 196),
}

local products = {}
for _, p in ipairs(Config.Products or {}) do
	if typeof(p.Id) == "number" and p.Id > 0 then
		table.insert(products, p)
	end
end

local function fmt(n)
	local s = tostring(math.floor(n or 0))
	local r = (s:reverse():gsub("(%d%d%d)", "%1."))
	r = r:reverse()
	if r:sub(1, 1) == "." then
		r = r:sub(2)
	end
	return r
end

local function corner(p, r)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, r or 8)
	c.Parent = p
end

local function label(parent, text, size, bold, color)
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.Text = text
	l.TextSize = size
	l.Font = bold and Enum.Font.GothamBold or Enum.Font.Gotham
	l.TextColor3 = color or C.text
	l.TextWrapped = true
	l.TextXAlignment = Enum.TextXAlignment.Left
	l.Size = UDim2.new(1, 0, 0, 0)
	l.AutomaticSize = Enum.AutomaticSize.Y
	l.Parent = parent
	return l
end

local updaters = {}
local function runUpdaters()
	for i = #updaters, 1, -1 do
		local u = updaters[i]
		if u.root.Parent then
			u.fn()
		else
			table.remove(updaters, i)
		end
	end
end

-- Isi panel/papan donasi (dipakai di layar & di Part)
local function buildContent(root, s)
	s = s or 1
	local pad = Instance.new("UIPadding")
	for _, k in ipairs({ "PaddingTop", "PaddingBottom", "PaddingLeft", "PaddingRight" }) do
		pad[k] = UDim.new(0, 14 * s)
	end
	pad.Parent = root
	local layout = Instance.new("UIListLayout")
	layout.Padding = UDim.new(0, 8 * s)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = root

	local n = 0
	local function nextOrder(g)
		n += 1
		g.LayoutOrder = n
		return g
	end

	nextOrder(label(root, Config.Title or "Donasi", 24 * s, true, C.accent))
	nextOrder(label(root, Config.Description or "", 14 * s, false, C.dim))

	-- progress
	local bar = nextOrder(Instance.new("Frame"))
	bar.Size = UDim2.new(1, 0, 0, 26 * s)
	bar.BackgroundColor3 = C.card
	bar.Parent = root
	corner(bar, 6 * s)
	local fill = Instance.new("Frame")
	fill.Size = UDim2.fromScale(0, 1)
	fill.BackgroundColor3 = C.bar
	fill.Parent = bar
	corner(fill, 6 * s)
	local barText = Instance.new("TextLabel")
	barText.BackgroundTransparency = 1
	barText.Size = UDim2.fromScale(1, 1)
	barText.Font = Enum.Font.GothamBold
	barText.TextSize = 14 * s
	barText.TextColor3 = C.text
	barText.ZIndex = 2
	barText.Parent = bar

	-- tombol donasi
	local grid = nextOrder(Instance.new("Frame"))
	grid.BackgroundTransparency = 1
	grid.Size = UDim2.new(1, 0, 0, 0)
	grid.AutomaticSize = Enum.AutomaticSize.Y
	grid.Parent = root
	local gl = Instance.new("UIGridLayout")
	gl.CellSize = UDim2.new(1 / 3, -6 * s, 0, 38 * s)
	gl.CellPadding = UDim2.new(0, 8 * s, 0, 8 * s)
	gl.SortOrder = Enum.SortOrder.LayoutOrder
	gl.Parent = grid
	if #products == 0 then
		nextOrder(label(root, "(Tombol donasi belum diatur oleh pembuat map)", 13 * s, false, C.dim))
	end
	for i, p in ipairs(products) do
		local b = Instance.new("TextButton")
		b.LayoutOrder = i
		b.Text = "R$ " .. fmt(p.Robux)
		b.Font = Enum.Font.GothamBold
		b.TextSize = 16 * s
		b.TextColor3 = C.bg
		b.BackgroundColor3 = C.accent
		b.AutoButtonColor = true
		b.Parent = grid
		corner(b, 6 * s)
		b.Activated:Connect(function()
			MarketplaceService:PromptProductPurchase(player, p.Id)
		end)
	end

	-- top donatur
	nextOrder(label(root, "Top Donatur", 18 * s, true))
	local list = nextOrder(Instance.new("Frame"))
	list.BackgroundTransparency = 1
	list.Size = UDim2.new(1, 0, 0, 0)
	list.AutomaticSize = Enum.AutomaticSize.Y
	list.Parent = root
	local ll = Instance.new("UIListLayout")
	ll.Padding = UDim.new(0, 4 * s)
	ll.SortOrder = Enum.SortOrder.LayoutOrder
	ll.Parent = list

	local function update()
		local total = state:GetAttribute("Total") or 0
		local goal = Config.GoalRobux or 0
		if goal > 0 then
			local pct = math.clamp(total / goal, 0, 1)
			fill.Size = UDim2.fromScale(pct, 1)
			barText.Text = string.format("R$ %s / R$ %s (%d%%)", fmt(total), fmt(goal), math.floor(total / goal * 100))
		else
			fill.Size = UDim2.fromScale(1, 1)
			barText.Text = "Terkumpul R$ " .. fmt(total)
		end

		for _, c in ipairs(list:GetChildren()) do
			if c:IsA("GuiObject") then
				c:Destroy()
			end
		end
		local ok, top = pcall(HttpService.JSONDecode, HttpService, state:GetAttribute("Top") or "[]")
		if not ok or #top == 0 then
			local e = label(list, state:GetAttribute("Ready") and "Belum ada donatur. Jadilah yang pertama!" or "Memuat...", 14 * s, false, C.dim)
			e.LayoutOrder = 1
			return
		end
		for i, d in ipairs(top) do
			local row = label(list, string.format("%d. %s  —  R$ %s", i, tostring(d.name), fmt(d.robux)), 15 * s, i <= 3, i <= 3 and C.accent or C.text)
			row.LayoutOrder = i
		end
	end
	table.insert(updaters, { root = root, fn = update })
	update()
end

for _, attr in ipairs({ "Total", "Top", "Ready" }) do
	state:GetAttributeChangedSignal(attr):Connect(runUpdaters)
end

-- Panel di layar ------------------------------------------------------------
local gui = Instance.new("ScreenGui")
gui.Name = "DonasiGui"
gui.ResetOnSpawn = false
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.Parent = playerGui

local openBtn = Instance.new("TextButton")
openBtn.Text = "Donasi"
openBtn.Font = Enum.Font.GothamBold
openBtn.TextSize = 18
openBtn.TextColor3 = C.bg
openBtn.BackgroundColor3 = C.accent
openBtn.Size = UDim2.new(0, 110, 0, 42)
openBtn.Position = UDim2.new(0, 12, 0.5, -21)
openBtn.Parent = gui
corner(openBtn, 10)

local panel = Instance.new("Frame")
panel.AnchorPoint = Vector2.new(0.5, 0.5)
panel.Position = UDim2.fromScale(0.5, 0.5)
panel.Size = UDim2.new(0, 340, 0, 0)
panel.AutomaticSize = Enum.AutomaticSize.Y
panel.BackgroundColor3 = C.bg
panel.Visible = false
panel.Parent = gui
corner(panel, 12)

local content = Instance.new("Frame")
content.BackgroundTransparency = 1
content.Size = UDim2.new(1, 0, 0, 0)
content.AutomaticSize = Enum.AutomaticSize.Y
content.Parent = panel
buildContent(content, 1)

local closeBtn = Instance.new("TextButton")
closeBtn.Text = "X"
closeBtn.Font = Enum.Font.GothamBold
closeBtn.TextSize = 16
closeBtn.TextColor3 = C.text
closeBtn.BackgroundColor3 = C.card
closeBtn.Size = UDim2.new(0, 28, 0, 28)
closeBtn.AnchorPoint = Vector2.new(1, 0)
closeBtn.Position = UDim2.new(1, -8, 0, 8)
closeBtn.ZIndex = 3
closeBtn.Parent = panel
corner(closeBtn, 6)

openBtn.Activated:Connect(function()
	panel.Visible = not panel.Visible
end)
closeBtn.Activated:Connect(function()
	panel.Visible = false
end)

-- Papan donasi di map (Part dengan Tag) -------------------------------------
local boards = {}
local function attachBoard(part)
	if not part:IsA("BasePart") or boards[part] then
		return
	end
	local faceName = part:GetAttribute("DonasiFace")
	local sg = Instance.new("SurfaceGui")
	sg.Name = "DonasiBoard"
	sg.Adornee = part
	sg.Face = (typeof(faceName) == "string" and Enum.NormalId[faceName]) or Enum.NormalId.Front
	sg.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	sg.PixelsPerStud = 40
	sg.LightInfluence = 0
	sg.ResetOnSpawn = false
	local bg = Instance.new("Frame")
	bg.Size = UDim2.fromScale(1, 1)
	bg.BackgroundColor3 = C.bg
	bg.ClipsDescendants = true
	bg.Parent = sg
	buildContent(bg, 1.3)
	sg.Parent = playerGui
	boards[part] = sg
end
local function detachBoard(part)
	if boards[part] then
		boards[part]:Destroy()
		boards[part] = nil
	end
end
local tag = Config.BoardTag or "DonationBoard"
for _, p in ipairs(CollectionService:GetTagged(tag)) do
	attachBoard(p)
end
CollectionService:GetInstanceAddedSignal(tag):Connect(attachBoard)
CollectionService:GetInstanceRemovedSignal(tag):Connect(detachBoard)

-- Notifikasi donasi ---------------------------------------------------------
local toastHolder = Instance.new("Frame")
toastHolder.BackgroundTransparency = 1
toastHolder.AnchorPoint = Vector2.new(0.5, 0)
toastHolder.Position = UDim2.new(0.5, 0, 0, 60)
toastHolder.Size = UDim2.new(0, 420, 0, 0)
toastHolder.AutomaticSize = Enum.AutomaticSize.Y
toastHolder.Parent = gui
local tl = Instance.new("UIListLayout")
tl.Padding = UDim.new(0, 6)
tl.HorizontalAlignment = Enum.HorizontalAlignment.Center
tl.Parent = toastHolder

notify.OnClientEvent:Connect(function(name, amount)
	local t = Instance.new("TextLabel")
	t.Text = string.format("%s berdonasi R$ %s. Terima kasih!", tostring(name), fmt(amount))
	t.Font = Enum.Font.GothamBold
	t.TextSize = 18
	t.TextColor3 = C.bg
	t.BackgroundColor3 = C.accent
	t.Size = UDim2.new(1, 0, 0, 40)
	t.TextTransparency = 1
	t.BackgroundTransparency = 1
	t.Parent = toastHolder
	corner(t, 8)
	local info = TweenInfo.new(0.3)
	TweenService:Create(t, info, { TextTransparency = 0, BackgroundTransparency = 0 }):Play()
	if Config.NotifySoundId and Config.NotifySoundId ~= "" then
		local snd = Instance.new("Sound")
		snd.SoundId = Config.NotifySoundId
		snd.Parent = gui
		snd:Play()
		snd.Ended:Connect(function()
			snd:Destroy()
		end)
	end
	task.delay(5, function()
		local tw = TweenService:Create(t, info, { TextTransparency = 1, BackgroundTransparency = 1 })
		tw:Play()
		tw.Completed:Wait()
		t:Destroy()
	end)
end)
]=====]
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local StarterPlayerScripts = game:GetService("StarterPlayer"):WaitForChild("StarterPlayerScripts")
local CHS = game:GetService("ChangeHistoryService")
local rec = CHS:TryBeginRecording("Pasang Sistem Donasi")
local function install(parent, class, name, source, keepExisting)
	local old = parent:FindFirstChild(name)
	if old and keepExisting then
		print("[Donasi] " .. name .. " sudah ada, tidak ditimpa (ID produk Anda aman).")
		return old
	end
	if old then
		old.Parent = nil
	end
	local s = Instance.new(class)
	s.Name = name
	s.Source = source
	s.Parent = parent
	return s
end
local cfg = install(ReplicatedStorage, "ModuleScript", "DonasiConfig", SOURCES.Config, true)
install(ServerScriptService, "Script", "DonasiServer", SOURCES.Server)
install(StarterPlayerScripts, "LocalScript", "DonasiClient", SOURCES.Client)
if rec then
	CHS:FinishRecording(rec, Enum.FinishRecordingOperation.Commit)
end
game:GetService("Selection"):Set({ cfg })
print("[Donasi] Terpasang! Buka ReplicatedStorage > DonasiConfig lalu isi ID Developer Product Anda.")
