-- Installer Donasi QRIS/Link: tempel SELURUH isi file ini ke Command Bar Studio (View > Command Bar), tekan Enter.
local SOURCES = {}
SOURCES.Config = [=====[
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
]=====]
SOURCES.Server = [=====[
--[[
	DonasiQRServer (Script) -> taruh di ServerScriptService
	Mengambil data donasi QRIS/link dari relay (Cloudflare Worker) lewat HttpService,
	menyaring nama & pesan dengan filter Roblox, lalu meneruskannya ke pemain.
	Wajib: Game Settings -> Security -> Allow HTTP Requests = ON.
]]

local HttpService = game:GetService("HttpService")
local TextService = game:GetService("TextService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(script.Parent:WaitForChild("DonasiQRConfig"))

local state = Instance.new("Folder")
state.Name = "DonasiQRState"
state:SetAttribute("Title", Config.Title or "Donasi")
state:SetAttribute("Description", Config.Description or "")
state:SetAttribute("Link", Config.DonationLink or "")
state:SetAttribute("Instruction", Config.Instruction or "")
state:SetAttribute("Goal", Config.GoalRupiah or 0)
state:SetAttribute("BoardTag", Config.BoardTag or "DonasiQRBoard")
state:SetAttribute("SoundId", Config.NotifySoundId or "")
state:SetAttribute("Total", 0)
state:SetAttribute("Top", "[]")
state:SetAttribute("Recent", "[]")
state:SetAttribute("Ready", false)
local notify = Instance.new("RemoteEvent")
notify.Name = "Notify"
notify.Parent = state
state.Parent = ReplicatedStorage

-- Semua teks dari luar Roblox WAJIB disaring sebelum ditampilkan ke pemain.
local filterCache = {}
local function filterUserId()
	if Config.FilterUserId then
		return Config.FilterUserId
	end
	if game.CreatorType == Enum.CreatorType.User and game.CreatorId > 0 then
		return game.CreatorId
	end
	local p = Players:GetPlayers()[1]
	return p and p.UserId or nil
end

local function filterText(text)
	text = tostring(text or "")
	if text == "" then
		return ""
	end
	if filterCache[text] then
		return filterCache[text]
	end
	local uid = filterUserId()
	if not uid then
		return nil
	end
	local ok, res = pcall(function()
		local r = TextService:FilterStringAsync(text, uid, Enum.TextFilterContext.PublicChat)
		return r:GetNonChatStringForBroadcastAsync()
	end)
	if ok and res then
		filterCache[text] = res
		return res
	end
	return nil
end

local seen = {}
local firstPoll = true
local warned = false

local function poll()
	if Config.FeedUrl == "" or string.find(Config.FeedUrl, "NAMAANDA", 1, true) then
		if not warned then
			warn("[DonasiQR] Isi FeedUrl & FeedKey di ServerScriptService.DonasiQRConfig.")
			warned = true
		end
		return
	end
	local url = Config.FeedUrl .. "/feed?key=" .. HttpService:UrlEncode(Config.FeedKey or "")
	local ok, body = pcall(HttpService.GetAsync, HttpService, url, true)
	if not ok then
		if not warned then
			warn("[DonasiQR] Gagal mengambil data: " .. tostring(body) .. " (Allow HTTP Requests sudah ON? FeedKey benar?)")
			warned = true
		end
		return
	end
	warned = false
	local ok2, data = pcall(HttpService.JSONDecode, HttpService, body)
	if not ok2 or type(data) ~= "table" then
		return
	end

	state:SetAttribute("Total", tonumber(data.total) or 0)

	local top = {}
	for i, t in ipairs(data.top or {}) do
		if i > (Config.LeaderboardSize or 10) then
			break
		end
		table.insert(top, { name = filterText(t.name) or "Donatur", amount = tonumber(t.amount) or 0 })
	end
	state:SetAttribute("Top", HttpService:JSONEncode(top))

	local recent, fresh = {}, {}
	for i, d in ipairs(data.recent or {}) do
		local id = tostring(d.id)
		local isNew = not seen[id]
		if i <= (Config.RecentCount or 5) or (isNew and not firstPoll) then
			local entry = {
				name = filterText(d.name) or "Donatur",
				amount = tonumber(d.amount) or 0,
				message = Config.ShowMessages and (filterText(d.message) or "") or "",
			}
			if i <= (Config.RecentCount or 5) then
				table.insert(recent, entry)
			end
			if isNew and not firstPoll then
				table.insert(fresh, 1, entry) -- urutan lama -> baru
			end
		end
		seen[id] = true
	end
	state:SetAttribute("Recent", HttpService:JSONEncode(recent))
	state:SetAttribute("Ready", true)
	firstPoll = false

	for _, e in ipairs(fresh) do
		notify:FireAllClients(e.name, e.amount, e.message)
		task.wait(2)
	end
end

task.spawn(function()
	while true do
		poll()
		task.wait(math.max(Config.PollSeconds or 15, 10))
	end
end)
]=====]
SOURCES.Client = [=====[
--[[
	DonasiQRClient (LocalScript) -> taruh di StarterPlayer > StarterPlayerScripts
	Panel donasi (link + petunjuk QRIS), progress target, top donatur, donasi terbaru,
	papan di map (Part ber-Tag) dan notifikasi.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")
local HttpService = game:GetService("HttpService")
local TweenService = game:GetService("TweenService")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")
local state = ReplicatedStorage:WaitForChild("DonasiQRState")
local notify = state:WaitForChild("Notify")

local C = {
	bg = Color3.fromRGB(22, 26, 34),
	card = Color3.fromRGB(36, 42, 54),
	accent = Color3.fromRGB(255, 178, 46),
	bar = Color3.fromRGB(72, 200, 120),
	text = Color3.new(1, 1, 1),
	dim = Color3.fromRGB(170, 180, 196),
}

local function rupiah(n)
	local s = tostring(math.floor(n or 0))
	local r = (s:reverse():gsub("(%d%d%d)", "%1.")):reverse()
	if r:sub(1, 1) == "." then
		r = r:sub(2)
	end
	return "Rp " .. r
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

local function decode(attr)
	local ok, v = pcall(HttpService.JSONDecode, HttpService, state:GetAttribute(attr) or "[]")
	return ok and type(v) == "table" and v or {}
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
	local function add(g)
		n += 1
		g.LayoutOrder = n
		return g
	end

	add(label(root, state:GetAttribute("Title"), 24 * s, true, C.accent))
	local desc = state:GetAttribute("Description")
	if desc ~= "" then
		add(label(root, desc, 14 * s, false, C.dim))
	end

	-- link donasi: TextBox read-only agar bisa diseleksi & disalin
	local link = state:GetAttribute("Link")
	if link ~= "" then
		local box = add(Instance.new("TextBox"))
		box.Text = link
		box.TextEditable = false
		box.ClearTextOnFocus = false
		box.Font = Enum.Font.GothamBold
		box.TextSize = 18 * s
		box.TextColor3 = C.bg
		box.BackgroundColor3 = C.accent
		box.Size = UDim2.new(1, 0, 0, 38 * s)
		box.Parent = root
		corner(box, 6 * s)
		box.Focused:Connect(function()
			box.SelectionStart = 1
			box.CursorPosition = #box.Text + 1
		end)
	end
	local instr = state:GetAttribute("Instruction")
	if instr ~= "" then
		add(label(root, instr, 14 * s, false, C.text))
	end

	local bar = add(Instance.new("Frame"))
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

	local function listSection(title)
		add(label(root, title, 18 * s, true))
		local f = add(Instance.new("Frame"))
		f.BackgroundTransparency = 1
		f.Size = UDim2.new(1, 0, 0, 0)
		f.AutomaticSize = Enum.AutomaticSize.Y
		f.Parent = root
		local ll = Instance.new("UIListLayout")
		ll.Padding = UDim.new(0, 4 * s)
		ll.SortOrder = Enum.SortOrder.LayoutOrder
		ll.Parent = f
		return f
	end
	local topList = listSection("Top Donatur")
	local recentList = listSection("Donasi Terbaru")

	local function clear(f)
		for _, c in ipairs(f:GetChildren()) do
			if c:IsA("GuiObject") then
				c:Destroy()
			end
		end
	end

	local function update()
		local total = state:GetAttribute("Total") or 0
		local goal = state:GetAttribute("Goal") or 0
		if goal > 0 then
			fill.Size = UDim2.fromScale(math.clamp(total / goal, 0, 1), 1)
			barText.Text = string.format("%s / %s (%d%%)", rupiah(total), rupiah(goal), math.floor(total / goal * 100))
		else
			fill.Size = UDim2.fromScale(1, 1)
			barText.Text = "Terkumpul " .. rupiah(total)
		end
		local ready = state:GetAttribute("Ready")
		clear(topList)
		local top = decode("Top")
		if #top == 0 then
			label(topList, ready and "Belum ada donatur. Jadilah yang pertama!" or "Memuat...", 14 * s, false, C.dim)
		end
		for i, d in ipairs(top) do
			local r = label(topList, string.format("%d. %s  —  %s", i, tostring(d.name), rupiah(d.amount)), 15 * s, i <= 3, i <= 3 and C.accent or C.text)
			r.LayoutOrder = i
		end
		clear(recentList)
		for i, d in ipairs(decode("Recent")) do
			local text = string.format("%s  %s", tostring(d.name), rupiah(d.amount))
			if d.message and d.message ~= "" then
				text ..= "\n\"" .. d.message .. "\""
			end
			local r = label(recentList, text, 13 * s, false, C.dim)
			r.LayoutOrder = i
		end
	end
	table.insert(updaters, { root = root, fn = update })
	update()
end

for _, attr in ipairs({ "Total", "Top", "Recent", "Ready" }) do
	state:GetAttributeChangedSignal(attr):Connect(runUpdaters)
end

-- Panel di layar ------------------------------------------------------------
local gui = Instance.new("ScreenGui")
gui.Name = "DonasiQRGui"
gui.ResetOnSpawn = false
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

-- Papan di map --------------------------------------------------------------
local boards = {}
local function attachBoard(part)
	if not part:IsA("BasePart") or boards[part] then
		return
	end
	local faceName = part:GetAttribute("DonasiFace")
	local sg = Instance.new("SurfaceGui")
	sg.Adornee = part
	sg.Face = (typeof(faceName) == "string" and Enum.NormalId[faceName]) or Enum.NormalId.Front
	sg.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	sg.PixelsPerStud = 50
	sg.LightInfluence = 0
	sg.ResetOnSpawn = false
	local bg = Instance.new("Frame")
	bg.Size = UDim2.fromScale(1, 1)
	bg.BackgroundColor3 = C.bg
	bg.ClipsDescendants = true
	bg.Parent = sg
	local scale = part:GetAttribute("DonasiScale")
	scale = typeof(scale) == "number" and scale or 1
	local img = part:GetAttribute("DonasiImage")
	if typeof(img) == "number" then
		img = tostring(img)
	end
	if typeof(img) == "string" and img ~= "" then
		-- papan besar: gambar di kiri, info donasi di kanan
		if img:match("^%d+$") then
			img = "rbxassetid://" .. img
		end
		local left = Instance.new("Frame")
		left.BackgroundTransparency = 1
		left.Size = UDim2.fromScale(0.45, 1)
		left.Parent = bg
		local pic = Instance.new("ImageLabel")
		pic.BackgroundTransparency = 1
		pic.Image = img
		pic.ScaleType = Enum.ScaleType.Fit
		pic.AnchorPoint = Vector2.new(0.5, 0)
		pic.Position = UDim2.new(0.5, 0, 0, 16)
		pic.Size = UDim2.new(1, -32, 1, -100)
		pic.Parent = left
		local caption = part:GetAttribute("DonasiCaption")
		if typeof(caption) == "string" and caption ~= "" then
			local cap = Instance.new("TextLabel")
			cap.BackgroundTransparency = 1
			cap.Text = caption
			cap.Font = Enum.Font.GothamBlack
			cap.TextScaled = true
			cap.TextColor3 = C.accent
			cap.AnchorPoint = Vector2.new(0.5, 1)
			cap.Position = UDim2.new(0.5, 0, 1, -12)
			cap.Size = UDim2.new(1, -32, 0, 70)
			cap.Parent = left
		end
		local right = Instance.new("Frame")
		right.BackgroundTransparency = 1
		right.Position = UDim2.fromScale(0.45, 0)
		right.Size = UDim2.fromScale(0.55, 1)
		right.Parent = bg
		buildContent(right, scale)
	else
		buildContent(bg, scale)
	end
	sg.Parent = playerGui
	boards[part] = sg
end
local tag = state:GetAttribute("BoardTag")
for _, p in ipairs(CollectionService:GetTagged(tag)) do
	attachBoard(p)
end
CollectionService:GetInstanceAddedSignal(tag):Connect(attachBoard)
CollectionService:GetInstanceRemovedSignal(tag):Connect(function(part)
	if boards[part] then
		boards[part]:Destroy()
		boards[part] = nil
	end
end)

-- Notifikasi ----------------------------------------------------------------
local holder = Instance.new("Frame")
holder.BackgroundTransparency = 1
holder.AnchorPoint = Vector2.new(0.5, 0)
holder.Position = UDim2.new(0.5, 0, 0, 60)
holder.Size = UDim2.new(0, 440, 0, 0)
holder.AutomaticSize = Enum.AutomaticSize.Y
holder.Parent = gui
local hl = Instance.new("UIListLayout")
hl.Padding = UDim.new(0, 6)
hl.HorizontalAlignment = Enum.HorizontalAlignment.Center
hl.Parent = holder

notify.OnClientEvent:Connect(function(name, amount, message)
	local text = string.format("%s donasi %s. Terima kasih!", tostring(name), rupiah(amount))
	if message and message ~= "" then
		text ..= "\n\"" .. message .. "\""
	end
	local t = Instance.new("TextLabel")
	t.Text = text
	t.Font = Enum.Font.GothamBold
	t.TextSize = 18
	t.TextWrapped = true
	t.TextColor3 = C.bg
	t.BackgroundColor3 = C.accent
	t.Size = UDim2.new(1, 0, 0, 0)
	t.AutomaticSize = Enum.AutomaticSize.Y
	t.TextTransparency = 1
	t.BackgroundTransparency = 1
	t.Parent = holder
	corner(t, 8)
	local p = Instance.new("UIPadding")
	p.PaddingTop, p.PaddingBottom = UDim.new(0, 8), UDim.new(0, 8)
	p.PaddingLeft, p.PaddingRight = UDim.new(0, 10), UDim.new(0, 10)
	p.Parent = t
	local info = TweenInfo.new(0.3)
	TweenService:Create(t, info, { TextTransparency = 0, BackgroundTransparency = 0 }):Play()
	local soundId = state:GetAttribute("SoundId")
	if soundId and soundId ~= "" then
		local snd = Instance.new("Sound")
		snd.SoundId = soundId
		snd.Parent = gui
		snd:Play()
		snd.Ended:Connect(function()
			snd:Destroy()
		end)
	end
	task.delay(6, function()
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
local rec = CHS:TryBeginRecording("Pasang Donasi QRIS")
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
local cfg = install(ServerScriptService, "ModuleScript", "DonasiQRConfig", SOURCES.Config, true)
install(ServerScriptService, "Script", "DonasiQRServer", SOURCES.Server)
install(StarterPlayerScripts, "LocalScript", "DonasiQRClient", SOURCES.Client)
if rec then
	CHS:FinishRecording(rec, Enum.FinishRecordingOperation.Commit)
end
game:GetService("Selection"):Set({ cfg })
print("[DonasiQR] Terpasang! Buka ServerScriptService > DonasiQRConfig lalu isi FeedUrl, FeedKey, dan link donasi.")
