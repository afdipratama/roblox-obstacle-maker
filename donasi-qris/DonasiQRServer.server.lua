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
