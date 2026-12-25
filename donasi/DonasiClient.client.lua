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
