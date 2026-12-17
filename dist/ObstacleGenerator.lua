-- Obstacle Generator (Roblox Studio plugin) - file hasil build, jangan diedit langsung.
-- Sumber: src/ObstacleCore.lua + src/PluginMain.lua. Build: scripts/build.sh
local ObstacleCore = (function()
--[[
	ObstacleCore
	Logika murni (tanpa API Roblox) untuk Obstacle Generator:
	  * PRNG deterministik (xorshift32) -> seed sama = hasil sama di semua versi Studio
	  * Fisika lompatan karakter (WalkSpeed, JumpHeight/JumpPower, Gravity)
	  * Perencana jalur pijakan dari titik awal ke titik akhir
	Semua posisi berupa angka biasa agar modul ini bisa dites di Luau standalone.
]]

local Core = {}
Core.VERSION = "1.0.0"

---------------------------------------------------------------------------
-- PRNG deterministik
---------------------------------------------------------------------------
local TWO32 = 4294967296

local function mul32(a, b)
	local ah, al = bit32.rshift(a, 16), bit32.band(a, 0xFFFF)
	return ((ah * b) % 65536 * 65536 + al * b) % TWO32
end

-- FNV-1a atas teks seed, jadi "123", 123, atau "gunung-1" semuanya valid.
function Core.hashSeed(seed)
	local s = tostring(seed)
	local h = 2166136261
	for i = 1, #s do
		h = bit32.bxor(h, string.byte(s, i))
		h = mul32(h, 16777619)
	end
	if h == 0 then
		h = 0x9E3779B9
	end
	return h
end

local Rng = {}
Rng.__index = Rng

function Core.newRng(seed, stream)
	local s = Core.hashSeed(tostring(seed) .. "#" .. tostring(stream or 0))
	local self = setmetatable({ s = s }, Rng)
	for _ = 1, 8 do
		self:nextU32()
	end
	return self
end

function Rng:nextU32()
	local x = self.s
	x = bit32.bxor(x, bit32.lshift(x, 13))
	x = bit32.bxor(x, bit32.rshift(x, 17))
	x = bit32.bxor(x, bit32.lshift(x, 5))
	self.s = x
	return x
end

function Rng:next()
	return self:nextU32() / TWO32
end

function Rng:range(a, b)
	return a + (b - a) * self:next()
end

function Rng:int(a, b)
	local v = a + math.floor(self:next() * (b - a + 1))
	if v > b then
		v = b
	end
	return v
end

-- items: array, weightOf(item) -> angka >= 0. Mengembalikan item, index.
function Rng:weighted(items, weightOf)
	local total = 0
	for _, it in ipairs(items) do
		total += math.max(weightOf(it), 0)
	end
	if total <= 0 then
		local i = self:int(1, #items)
		return items[i], i
	end
	local r = self:next() * total
	for i, it in ipairs(items) do
		r -= math.max(weightOf(it), 0)
		if r < 0 then
			return it, i
		end
	end
	return items[#items], #items
end

---------------------------------------------------------------------------
-- Fisika lompatan
---------------------------------------------------------------------------
--[[
	Humanoid Roblox:
	  UseJumpPower = true  -> kecepatan awal vertikal v0 = JumpPower
	  UseJumpPower = false -> tinggi puncak H = JumpHeight, v0 = sqrt(2 g H)
	Posisi vertikal: y(t) = v0 t - g t^2 / 2. Waktu mendarat di ketinggian dh
	(cabang turun): t = (v0 + sqrt(v0^2 - 2 g dh)) / g.
	Jangkauan horizontal maksimum = WalkSpeed * t.
]]
function Core.jumpProfile(c)
	local g = math.max(tonumber(c.gravity) or 196.2, 1)
	local v0, H
	if c.useJumpPower then
		v0 = math.max(tonumber(c.jumpPower) or 50, 0)
		H = v0 * v0 / (2 * g)
	else
		H = math.max(tonumber(c.jumpHeight) or 7.2, 0)
		v0 = math.sqrt(2 * g * H)
	end
	return { g = g, v0 = v0, H = H, speed = math.max(tonumber(c.walkSpeed) or 16, 0) }
end

function Core.airTime(p, dh)
	local disc = p.v0 * p.v0 - 2 * p.g * dh
	if disc < 0 then
		return nil
	end
	return (p.v0 + math.sqrt(disc)) / p.g
end

-- Jarak tepi-ke-tepi terjauh yang bisa dilompati untuk beda tinggi dh.
function Core.maxGap(p, dh)
	local t = Core.airTime(p, dh)
	return t and p.speed * t or 0
end

-- Batas mutlak "pasti terjangkau" (dipakai validasi & tidak pernah dilampaui).
Core.SAFETY = { gap = 0.9, rise = 0.82 }

Core.DIFFICULTY_ORDER = { "Mudah", "Sedang", "Sulit", "Ekstrem" }
-- gapMin/gapMax : fraksi dari jangkauan maksimum untuk beda tinggi tsb.
-- riseMax       : fraksi dari tinggi lompat H untuk naik per lompatan.
-- dropMax       : kelipatan H untuk turun per lompatan.
-- sizeBias      : >0 lebih sering memilih pijakan kecil.
Core.DIFFICULTY = {
	Mudah = { gapMin = 0.30, gapMax = 0.50, riseMax = 0.40, dropMax = 1.0, minGap = 2.0, jitter = 10, sizeBias = -0.5, variation = 0.25 },
	Sedang = { gapMin = 0.40, gapMax = 0.65, riseMax = 0.55, dropMax = 1.5, minGap = 2.5, jitter = 18, sizeBias = 0.0, variation = 0.35 },
	Sulit = { gapMin = 0.55, gapMax = 0.78, riseMax = 0.68, dropMax = 2.0, minGap = 3.0, jitter = 25, sizeBias = 0.5, variation = 0.45 },
	Ekstrem = { gapMin = 0.68, gapMax = 0.88, riseMax = 0.78, dropMax = 3.0, minGap = 3.5, jitter = 32, sizeBias = 1.0, variation = 0.5 },
}

---------------------------------------------------------------------------
-- Geometri pijakan
---------------------------------------------------------------------------
--[[
	Record pijakan (rec):
	  x, y, z  : titik tengah permukaan atas yang bisa dipijak (world)
	  yaw      : rotasi sumbu Y (radian), sama seperti CFrame.Angles(0, yaw, 0)
	  hx, hz   : setengah ukuran permukaan pijak (lokal X / Z)
	  box      : AABB world seluruh model {minX,maxX,minY,maxY,minZ,maxZ}
	Template (t), koordinat relatif titik pivot model, sumbu sejajar world:
	  tcx, tcz, topY, hx, hz : pusat & ukuran permukaan pijak
	  minX..maxZ             : bounding box seluruh model
]]

-- Setengah lebar rec searah vektor satuan (dx, dz).
function Core.support(rec, dx, dz)
	local c, s = math.cos(rec.yaw or 0), math.sin(rec.yaw or 0)
	return rec.hx * math.abs(dx * c - dz * s) + rec.hz * math.abs(dx * s + dz * c)
end

function Core.placedBox(t, rec)
	local c, s = math.cos(rec.yaw), math.sin(rec.yaw)
	local minX, maxX, minZ, maxZ = math.huge, -math.huge, math.huge, -math.huge
	for _, lx in ipairs({ t.minX - t.tcx, t.maxX - t.tcx }) do
		for _, lz in ipairs({ t.minZ - t.tcz, t.maxZ - t.tcz }) do
			local wx = rec.x + lx * c + lz * s
			local wz = rec.z - lx * s + lz * c
			minX, maxX = math.min(minX, wx), math.max(maxX, wx)
			minZ, maxZ = math.min(minZ, wz), math.max(maxZ, wz)
		end
	end
	return {
		minX = minX,
		maxX = maxX,
		minZ = minZ,
		maxZ = maxZ,
		minY = rec.y + (t.minY - t.topY),
		maxY = rec.y + (t.maxY - t.topY),
	}
end

local function overlap1(a0, a1, b0, b1)
	return a0 < b1 and b0 < a1
end

local function boxesOverlap(a, b, m, yPadA)
	m = m or 0
	yPadA = yPadA or 0
	return overlap1(a.minX - m, a.maxX + m, b.minX, b.maxX)
		and overlap1(a.minZ - m, a.maxZ + m, b.minZ, b.maxZ)
		and overlap1(a.minY - yPadA, a.maxY + yPadA, b.minY, b.maxY)
end
Core.boxesOverlap = boxesOverlap

-- Hitung ulang jarak tepi-ke-tepi & beda tinggi antar dua pijakan.
function Core.measureLink(a, b)
	local dx, dz = b.x - a.x, b.z - a.z
	local D = math.sqrt(dx * dx + dz * dz)
	local ux, uz = 0, 1
	if D > 1e-6 then
		ux, uz = dx / D, dz / D
	end
	local gap = D - Core.support(a, ux, uz) - Core.support(b, ux, uz)
	return math.max(gap, 0), b.y - a.y, ux, uz
end

function Core.linkReachable(profile, gap, dh)
	if dh > profile.H * Core.SAFETY.rise then
		return false
	end
	return gap <= Core.maxGap(profile, dh) * Core.SAFETY.gap
end

local function clamp(v, a, b)
	if v < a then
		return a
	elseif v > b then
		return b
	end
	return v
end

---------------------------------------------------------------------------
-- Perencana jalur
---------------------------------------------------------------------------
--[[
	opts = {
	  profile, difficulty (nama), seed,
	  templates = { template... }   -- hanya template pijakan
	  start, finish                  -- rec (yaw 0) dari objek titik awal/akhir
	  corridor = 40                  -- setengah lebar koridor zig-zag (studs)
	  maxSteps = 300,
	  isBlocked = function(rec, template) -> bool   (opsional, cek dunia)
	}
	return { platforms = {rec...}, links = {...}, reached = bool, message = string }
]]
function Core.plan(opts)
	local profile = opts.profile
	local diff = Core.DIFFICULTY[opts.difficulty] or Core.DIFFICULTY.Sedang
	local rng = Core.newRng(opts.seed, "path")
	local templates = opts.templates
	local start, finish = opts.start, opts.finish
	local maxSteps = opts.maxSteps or 300
	local corridor = math.max(opts.corridor or 40, 8)

	local result = { platforms = {}, links = {}, reached = false, message = "" }
	if #templates == 0 then
		result.message = "Tidak ada model pijakan."
		return result
	end
	if profile.H <= 0.5 or profile.speed <= 0.5 then
		result.message = "WalkSpeed / tinggi lompat terlalu kecil."
		return result
	end

	local H = profile.H
	local riseMax = math.min(H * diff.riseMax, H * Core.SAFETY.rise)
	local dropMax = H * diff.dropMax
	local gapMaxFrac = math.min(diff.gapMax, Core.SAFETY.gap)
	local clearance = H + 6.5 -- ruang kepala: tinggi karakter + tinggi lompat

	-- Bobot template (difficulty memengaruhi preferensi ukuran)
	local avgArea = 0
	for _, t in ipairs(templates) do
		avgArea += t.hx * t.hz * 4
	end
	avgArea /= #templates
	local function weightOf(t)
		local area = math.max(t.hx * t.hz * 4, 0.01)
		return (t.weight or 1) * (area / avgArea) ^ -diff.sizeBias
	end

	local lineDx, lineDz = finish.x - start.x, finish.z - start.z
	local lineLen = math.sqrt(lineDx * lineDx + lineDz * lineDz)
	local lux, luz = 0, 1
	if lineLen > 1e-6 then
		lux, luz = lineDx / lineLen, lineDz / lineLen
	end

	local placed = {}
	local side = rng:next() < 0.5 and 1 or -1
	local cur = start

	local function conflicts(rec)
		local b = rec.box
		-- titik awal/akhir: cukup tidak boleh menembus
		if boxesOverlap(b, start.box, cur == start and -0.25 or 0.5) then
			return true
		end
		if boxesOverlap(b, finish.box, 0.5) then
			return true
		end
		for _, e in ipairs(placed) do
			if e == cur then
				if boxesOverlap(b, e.box, -0.25) then
					return true
				end
			elseif boxesOverlap(b, e.box, 1.5, clearance) then
				return true
			end
		end
		return false
	end

	for _ = 1, maxSteps do
		local dx, dz = finish.x - cur.x, finish.z - cur.z
		local D = math.sqrt(dx * dx + dz * dz)
		local ux, uz = lux, luz
		if D > 1e-6 then
			ux, uz = dx / D, dz / D
		end
		local Y = finish.y - cur.y

		-- Bisa langsung lompat ke titik akhir?
		local gapEnd = math.max(D - Core.support(cur, ux, uz) - Core.support(finish, ux, uz), 0)
		if Y <= riseMax and Y >= -dropMax and gapEnd <= Core.maxGap(profile, Y) * gapMaxFrac then
			table.insert(result.links, { from = cur, to = finish })
			result.reached = true
			break
		end

		-- Zig-zag: balik arah bila sudah terlalu jauh dari garis awal->akhir
		local lat = (cur.x - start.x) * -luz + (cur.z - start.z) * lux
		local riseTarget = riseMax * 0.85
		local dropTarget = dropMax * 0.85
		local vcap = Y >= 0 and riseTarget or dropTarget
		local midGap = Core.maxGap(profile, 0) * (diff.gapMin + gapMaxFrac) / 2
		local avgHalf = math.sqrt(avgArea) / 2
		local sEst = midGap + Core.support(cur, ux, uz) + avgHalf
		local stepsH = math.max(1, D / sEst)
		local nV = math.abs(Y) / vcap
		local theta = 0
		if nV > stepsH then
			theta = math.acos(clamp(stepsH / nV, 0, 1))
		end
		if theta < math.rad(75) and side * lat > corridor then
			side = -side
		end

		local base = clamp(Y / stepsH, -dropTarget, riseTarget)
		local chosen = nil
		for attempt = 1, 36 do
			local t, ti = rng:weighted(templates, weightOf)

			local dh = clamp(base + (rng:next() * 2 - 1) * diff.variation * riseMax, -dropMax, riseMax)
			if attempt > 18 then
				dh = clamp(dh * 0.5, -dropMax, riseMax)
			end

			local maxG = Core.maxGap(profile, dh)
			local gap = maxG * rng:range(diff.gapMin, gapMaxFrac)
			if gap < diff.minGap then
				if maxG * gapMaxFrac >= diff.minGap then
					gap = diff.minGap
				else
					dh = math.min(dh, 0)
					maxG = Core.maxGap(profile, dh)
					gap = math.max(maxG * diff.gapMin, math.min(diff.minGap, maxG * gapMaxFrac))
				end
			end

			local a = side * theta + math.rad(rng:range(-diff.jitter, diff.jitter))
			if attempt > 1 then
				local k = math.ceil((attempt - 1) / 2)
				a += math.rad(17) * k * (attempt % 2 == 0 and 1 or -1)
			end
			local dirx = ux * math.cos(a) - uz * math.sin(a)
			local dirz = ux * math.sin(a) + uz * math.cos(a)

			local yaw = math.atan2(dirx, dirz) + math.rad(rng:range(-diff.jitter, diff.jitter)) * 0.5
			local rec = { kind = "platform", template = ti, yaw = yaw, hx = t.hx, hz = t.hz }
			local L = gap + Core.support(cur, dirx, dirz) + Core.support(rec, dirx, dirz)
			rec.x = cur.x + dirx * L
			rec.z = cur.z + dirz * L
			rec.y = cur.y + dh
			rec.box = Core.placedBox(t, rec)

			-- Validasi ulang dengan pengukuran sebenarnya
			local g2, dh2 = Core.measureLink(cur, rec)
			if Core.linkReachable(profile, g2, dh2) and not conflicts(rec) and not (opts.isBlocked and opts.isBlocked(rec, t)) then
				chosen = rec
				break
			end
		end

		if not chosen then
			result.message = string.format(
				"Berhenti di pijakan #%d: tidak ada posisi aman (tabrakan/ruang sempit). Coba seed lain, perbesar koridor, atau tambah variasi model.",
				#placed
			)
			break
		end
		table.insert(placed, chosen)
		table.insert(result.links, { from = cur, to = chosen })
		cur = chosen
	end

	if not result.reached and result.message == "" then
		result.message = string.format("Batas %d pijakan tercapai sebelum sampai titik akhir.", maxSteps)
	end

	-- Statistik & validasi akhir setiap lompatan
	local worst = 0
	local allOk = true
	for _, l in ipairs(result.links) do
		local gap, dh = Core.measureLink(l.from, l.to)
		l.gap, l.dh = gap, dh
		l.maxGap = Core.maxGap(profile, dh)
		l.ok = Core.linkReachable(profile, gap, dh)
		l.ratio = l.maxGap > 0 and gap / l.maxGap or math.huge
		if not l.ok then
			allOk = false
		end
		worst = math.max(worst, l.ratio)
	end
	result.platforms = placed
	result.allReachable = allOk
	result.worstRatio = worst
	return result
end

return Core
end)()

--[[
	Obstacle Generator - bagian plugin Roblox Studio.
	`ObstacleCore` disisipkan oleh scripts/build.sh di atas file ini.

	Prinsip:
	  * Hanya meng-clone model dari folder sumber; tidak membuat Part baru.
	  * Hasil selalu di satu folder milik plugin (ditandai attribute).
	  * Objek lain hanya dibaca (raycast/overlap), tidak pernah diubah.
	  * Generate / Preview / Hapus dibungkus ChangeHistoryService (Undo).
]]

local ChangeHistoryService = game:GetService("ChangeHistoryService")
local Selection = game:GetService("Selection")
local RunService = game:GetService("RunService")
local CoreGui = game:GetService("CoreGui")
local StarterPlayer = game:GetService("StarterPlayer")

local Core = ObstacleCore

local OUTPUT_TAG = "ObstacleGeneratorOutput"
local PREVIEW_TAG = "ObstacleGeneratorPreview"
local SETTINGS_KEY = "ObstacleGeneratorSettings_v1"

---------------------------------------------------------------------------
-- State & pengaturan tersimpan
---------------------------------------------------------------------------
local state = {
	source = nil,
	startPos = nil, -- Vector3, dipilih dengan klik di map
	finishPos = nil,
	difficulty = "Sedang",
	seed = "12345",
	propDensity = 0.6,
	corridor = 40,
	maxSteps = 300,
	walkSpeed = StarterPlayer.CharacterWalkSpeed,
	jumpHeight = StarterPlayer.CharacterJumpHeight,
	jumpPower = StarterPlayer.CharacterJumpPower,
	useJumpPower = StarterPlayer.CharacterUseJumpPower,
	outputName = "ObstacleCourse",
}

do
	local ok, saved = pcall(function()
		return plugin:GetSetting(SETTINGS_KEY)
	end)
	if ok and type(saved) == "table" then
		for k, v in pairs(saved) do
			if state[k] ~= nil and type(state[k]) == type(v) then
				state[k] = v
			end
		end
	end
end

local function saveSettings()
	local t = {}
	for k, v in pairs(state) do
		local tv = type(v)
		if tv == "number" or tv == "string" or tv == "boolean" then
			t[k] = v
		end
	end
	pcall(function()
		plugin:SetSetting(SETTINGS_KEY, t)
	end)
end

---------------------------------------------------------------------------
-- Analisis model
---------------------------------------------------------------------------
local function collectParts(inst)
	local parts = {}
	if inst:IsA("BasePart") then
		table.insert(parts, inst)
	end
	for _, d in ipairs(inst:GetDescendants()) do
		if d:IsA("BasePart") then
			table.insert(parts, d)
		end
	end
	return parts
end

local CORNERS = {}
for _, sx in ipairs({ -1, 1 }) do
	for _, sy in ipairs({ -1, 1 }) do
		for _, sz in ipairs({ -1, 1 }) do
			table.insert(CORNERS, Vector3.new(sx, sy, sz))
		end
	end
end

-- AABB setiap part relatif `origin` (sumbu sejajar world).
local function partBoxes(parts, origin)
	local boxes = {}
	local all = { min = Vector3.new(math.huge, math.huge, math.huge), max = Vector3.new(-math.huge, -math.huge, -math.huge) }
	for _, p in ipairs(parts) do
		local half = p.Size / 2
		local mn, mx = Vector3.new(math.huge, math.huge, math.huge), Vector3.new(-math.huge, -math.huge, -math.huge)
		for _, c in ipairs(CORNERS) do
			local w = p.CFrame:PointToWorldSpace(c * half) - origin
			mn, mx = mn:Min(w), mx:Max(w)
		end
		table.insert(boxes, { min = mn, max = mx, part = p })
		all.min, all.max = all.min:Min(mn), all.max:Max(mx)
	end
	return boxes, all
end

-- Permukaan pijak = part tertinggi (luas atas >= 4 stud^2) yang menutupi titik tengah.
-- Bagian dasar = part terendah yang menutupi titik tengah (untuk kontak prop).
local function findSurfaces(boxes, all)
	local cx, cz = (all.min.X + all.max.X) / 2, (all.min.Z + all.max.Z) / 2
	local top, bottom
	for _, b in ipairs(boxes) do
		local covers = b.min.X <= cx and b.max.X >= cx and b.min.Z <= cz and b.max.Z >= cz
		if covers then
			local area = (b.max.X - b.min.X) * (b.max.Z - b.min.Z)
			if area >= 4 and (not top or b.max.Y > top.max.Y) then
				top = b
			end
			if not bottom or b.min.Y < bottom.min.Y then
				bottom = b
			end
		end
	end
	return top or all, bottom or all
end

local ROLE_ALIASES = {
	platform = "platform", platforms = "platform", pijakan = "platform", jalur = "platform",
	prop = "prop", props = "prop", hias = "prop", hiasan = "prop", dekorasi = "prop", decoration = "prop", decor = "prop",
}

local function analyzeTemplate(item, forcedRole, index)
	if not item.Archivable then
		return nil, item:GetFullName() .. " Archivable=false (tidak bisa di-clone)"
	end
	local parts = collectParts(item)
	if #parts == 0 then
		return nil, item:GetFullName() .. " tidak berisi BasePart"
	end
	local pivot = item:GetPivot()
	local origin = pivot.Position
	local boxes, all = partBoxes(parts, origin)
	local top, bottom = findSurfaces(boxes, all)
	local size = all.max - all.min

	local t = {
		item = item,
		name = item.Name,
		order = index,
		refToPivot = CFrame.new(origin):ToObjectSpace(pivot),
		minX = all.min.X, maxX = all.max.X,
		minY = all.min.Y, maxY = all.max.Y,
		minZ = all.min.Z, maxZ = all.max.Z,
		-- permukaan pijak
		tcx = (top.min.X + top.max.X) / 2,
		tcz = (top.min.Z + top.max.Z) / 2,
		topY = top.max.Y,
		hx = (top.max.X - top.min.X) / 2,
		hz = (top.max.Z - top.min.Z) / 2,
		-- untuk prop
		bcx = (all.min.X + all.max.X) / 2,
		bcz = (all.min.Z + all.max.Z) / 2,
		baseHx = (bottom.max.X - bottom.min.X) / 2,
		baseHz = (bottom.max.Z - bottom.min.Z) / 2,
		fhx = size.X / 2,
		fhz = size.Z / 2,
		sizeY = size.Y,
		weight = tonumber(item:GetAttribute("Weight")) or 1,
	}

	local role = forcedRole
	local attr = item:GetAttribute("ObstacleRole")
	if type(attr) == "string" and ROLE_ALIASES[string.lower(attr)] then
		role = ROLE_ALIASES[string.lower(attr)]
	end
	if not role then
		-- heuristik: permukaan atas lebar & model tidak menjulang -> pijakan
		local minSide = math.min(t.hx, t.hz) * 2
		local isFlat = (t.maxY - t.topY) <= 1.5
		role = (minSide >= 3 and isFlat and size.Y <= math.max(size.X, size.Z) * 1.5) and "platform" or "prop"
	end
	t.role = role

	local alignAttr = item:GetAttribute("AlignToSurface")
	if type(alignAttr) == "boolean" then
		t.align = alignAttr
	else
		t.align = size.Y <= 4
	end
	return t
end

local function sortedChildren(inst)
	local list = inst:GetChildren()
	-- urutan stabil agar seed selalu menghasilkan hal yang sama
	table.sort(list, function(a, b)
		if a.Name ~= b.Name then
			return a.Name < b.Name
		end
		if a.ClassName ~= b.ClassName then
			return a.ClassName < b.ClassName
		end
		local pa, pb = a:IsA("PVInstance") and a:GetPivot().Position or Vector3.zero, b:IsA("PVInstance") and b:GetPivot().Position or Vector3.zero
		if pa.X ~= pb.X then
			return pa.X < pb.X
		end
		if pa.Y ~= pb.Y then
			return pa.Y < pb.Y
		end
		return pa.Z < pb.Z
	end)
	return list
end

local function gatherTemplates(folder)
	local platforms, props, warnings = {}, {}, {}
	local index = 0
	local function visit(container, forcedRole)
		for _, child in ipairs(sortedChildren(container)) do
			if child:IsA("Folder") then
				local alias = ROLE_ALIASES[string.lower(child.Name)]
				visit(child, alias or forcedRole)
			elseif child:IsA("Model") or child:IsA("BasePart") then
				index += 1
				local t, warning = analyzeTemplate(child, forcedRole, index)
				if t then
					if t.role == "platform" then
						if math.min(t.hx, t.hz) * 2 < 1.5 then
							table.insert(warnings, child.Name .. ": permukaan pijak < 1.5 stud, dilewati")
						else
							table.insert(platforms, t)
						end
					else
						table.insert(props, t)
					end
				elseif warning then
					table.insert(warnings, warning)
				end
			end
		end
	end
	visit(folder, nil)
	return platforms, props, warnings
end

-- Record titik awal/akhir dari titik yang diklik di map.
-- Karakter berdiri di titik itu; anggap pijakannya selebar badan karakter.
local function pointRecord(p, kind)
	return {
		kind = kind, x = p.X, y = p.Y, z = p.Z, yaw = 0, hx = 1, hz = 1,
		box = { minX = p.X - 1, maxX = p.X + 1, minY = p.Y - 2, maxY = p.Y, minZ = p.Z - 1, maxZ = p.Z + 1 },
	}
end

---------------------------------------------------------------------------
-- Query dunia (hanya membaca)
---------------------------------------------------------------------------
local function isSolidSurface(inst)
	if inst == workspace.Terrain then
		return true
	end
	return inst:IsA("BasePart") and inst.CanCollide and inst.Transparency < 0.95
end

-- Raycast yang menembus part tak terlihat / non-collide.
local function castSurface(origin, direction, params)
	local remaining = direction.Magnitude
	local unit = direction.Unit
	for _ = 1, 8 do
		if remaining <= 0 then
			return nil
		end
		local r = workspace:Raycast(origin, unit * remaining, params)
		if not r then
			return nil
		end
		if isSolidSurface(r.Instance) then
			if r.Material == Enum.Material.Water then
				return nil
			end
			return r
		end
		local step = r.Distance + 0.05
		origin += unit * step
		remaining -= step
	end
	return nil
end

local function terrainOccupied(box)
	local ok, occupied = pcall(function()
		local mn = Vector3.new(box.minX + 1, box.minY + 1, box.minZ + 1)
		local mx = Vector3.new(box.maxX - 1, box.maxY - 1, box.maxZ - 1)
		if mx.X <= mn.X or mx.Y <= mn.Y or mx.Z <= mn.Z then
			return false
		end
		local region = Region3.new(mn, mx):ExpandToGrid(4)
		local s = region.Size / 4
		if s.X * s.Y * s.Z > 200000 then
			return false
		end
		local materials, occupancies = workspace.Terrain:ReadVoxels(region, 4)
		local size = materials.Size
		for x = 1, size.X do
			for y = 1, size.Y do
				for z = 1, size.Z do
					local m = materials[x][y][z]
					if m ~= Enum.Material.Air and m ~= Enum.Material.Water and occupancies[x][y][z] > 0.5 then
						return true
					end
				end
			end
		end
		return false
	end)
	return ok and occupied
end

local function anySolidHit(hits)
	for _, h in ipairs(hits) do
		if h ~= workspace.Terrain and h.CanCollide then
			return true
		end
	end
	return false
end

---------------------------------------------------------------------------
-- Penempatan
---------------------------------------------------------------------------
local function platformPivot(t, rec)
	return CFrame.new(rec.x, rec.y, rec.z) * CFrame.Angles(0, rec.yaw, 0) * CFrame.new(-t.tcx, -t.topY, -t.tcz) * t.refToPivot
end

local function spawnClone(t, pivotCF, parent)
	local c = t.item:Clone()
	if not c then
		return nil
	end
	for _, p in ipairs(collectParts(c)) do
		p.Anchored = true
	end
	c:PivotTo(pivotCF)
	c.Parent = parent
	return c
end

local function distToSegmentXZ(px, pz, a, b)
	local vx, vz = b.x - a.x, b.z - a.z
	local wx, wz = px - a.x, pz - a.z
	local len2 = vx * vx + vz * vz
	local t = len2 > 0 and math.clamp((wx * vx + wz * vz) / len2, 0, 1) or 0
	local dx, dz = wx - vx * t, wz - vz * t
	return math.sqrt(dx * dx + dz * dz)
end

-- Prop hanya ditaruh bila raycast mengenai permukaan & seluruh alasnya menempel.
local function tryPlaceProp(t, px, pz, originY, depth, yaw, ctx)
	local hit = castSurface(Vector3.new(px, originY, pz), Vector3.new(0, -depth, 0), ctx.rayParams)
	if not hit then
		return nil
	end
	local n = hit.Normal
	local slope = math.deg(math.acos(math.clamp(n.Y, -1, 1)))
	local align = t.align
	if slope > (align and 35 or 15) then
		return nil
	end
	local up = Vector3.yAxis
	local rot = CFrame.identity
	if align and slope > 0.5 then
		up = n
		rot = CFrame.fromAxisAngle(Vector3.yAxis:Cross(n).Unit, math.acos(math.clamp(n.Y, -1, 1)))
	end
	local baseCF = CFrame.new(hit.Position) * rot * CFrame.Angles(0, yaw, 0)

	-- Uji kontak: 4 titik alas harus menyentuh permukaan (tidak menggantung di tepi)
	local hx, hz = math.max(t.baseHx * 0.8, 0.2), math.max(t.baseHz * 0.8, 0.2)
	local slopeTol = align and 0 or math.tan(math.rad(slope)) * math.max(hx, hz)
	for _, s in ipairs({ { 1, 1 }, { 1, -1 }, { -1, 1 }, { -1, -1 } }) do
		local pt = baseCF:PointToWorldSpace(Vector3.new(s[1] * hx, 0, s[2] * hz))
		local r = castSurface(pt + up * (1 + slopeTol), -up * (2 + slopeTol * 2), ctx.rayParams)
		if not r then
			return nil
		end
		if math.abs(r.Distance - (1 + slopeTol)) > 0.75 + slopeTol then
			return nil
		end
	end

	-- Tidak boleh menabrak objek lain / pijakan / prop lain
	local lift = 0.25 + slopeTol
	local boxCF = baseCF * CFrame.new(0, lift + (t.sizeY - lift) / 2, 0)
	local boxSize = Vector3.new(math.max(t.fhx * 2 - 0.2, 0.1), math.max(t.sizeY - lift - 0.1, 0.1), math.max(t.fhz * 2 - 0.2, 0.1))
	if anySolidHit(workspace:GetPartBoundsInBox(boxCF, boxSize, ctx.overlapParams)) then
		return nil
	end

	local pivotCF = CFrame.new(-up * 0.05) * baseCF * CFrame.new(-t.bcx, -t.minY, -t.bcz) * t.refToPivot
	return pivotCF
end

local function placeProps(ctx, plan, path, propFolder)
	local props = ctx.props
	if #props == 0 or state.propDensity <= 0 then
		return 0
	end
	local rng = Core.newRng(state.seed, "props")
	local density = math.clamp(state.propDensity, 0, 3)
	local count = 0

	local function laneClear(px, pz, radius, i)
		for j = math.max(1, i - 3), math.min(#path - 1, i + 3) do
			if distToSegmentXZ(px, pz, path[j], path[j + 1]) < radius + 2 then
				return false
			end
		end
		return true
	end

	local function rollCount(expected)
		local n = math.floor(expected)
		if rng:next() < expected - n then
			n += 1
		end
		return n
	end

	local function attempt(i, onPlatform)
		local rec = path[i]
		local t = rng:weighted(props, function(p)
			return p.weight
		end)
		local yaw = rng:range(0, math.pi * 2)
		local px, pz, originY, depth
		if onPlatform then
			local u = rng:range(-0.8, 0.8) * rec.hx
			local v = rng:range(-0.8, 0.8) * rec.hz
			local c, s = math.cos(rec.yaw), math.sin(rec.yaw)
			px, pz = rec.x + u * c + v * s, rec.z - u * s + v * c
			originY, depth = rec.y + 3, 8
		else
			local nxt = path[i + 1] or path[i - 1]
			local dx, dz = nxt.x - rec.x, nxt.z - rec.z
			local len = math.max(math.sqrt(dx * dx + dz * dz), 1e-6)
			local sideSign = rng:next() < 0.5 and -1 or 1
			local dist = rng:range(6, 22) + math.max(rec.hx, rec.hz)
			local along = rng:range(-0.5, 0.5)
			px = rec.x + (-dz / len) * dist * sideSign + dx * along
			pz = rec.z + (dx / len) * dist * sideSign + dz * along
			originY, depth = rec.y + 5, 600
		end
		local radius = math.max(t.fhx, t.fhz)
		if not laneClear(px, pz, radius, i) then
			return
		end
		local cf = tryPlaceProp(t, px, pz, originY, depth, yaw, ctx)
		if cf then
			if spawnClone(t, cf, propFolder) then
				count += 1
			end
		end
	end

	for i = 2, #path - 1 do
		local rec = path[i]
		if rec.hx * rec.hz * 4 >= 30 then
			for _ = 1, rollCount(density * 1.0) do
				attempt(i, true)
			end
		end
		for _ = 1, rollCount(density * 0.8) do
			attempt(i, false)
		end
	end
	return count
end

---------------------------------------------------------------------------
-- Visual preview (busur lompatan) - di CoreGui, bukan di Workspace
---------------------------------------------------------------------------
local arcFolder = nil
local function clearArcs()
	if arcFolder then
		arcFolder:Destroy()
		arcFolder = nil
	end
end

local function drawArcs(plan, profile)
	clearArcs()
	arcFolder = Instance.new("Folder")
	arcFolder.Name = "ObstacleGeneratorArcs"
	arcFolder.Archivable = false
	for _, l in ipairs(plan.links) do
		local _, _, ux, uz = Core.measureLink(l.from, l.to)
		local sa = Core.support(l.from, ux, uz)
		local x0, y0, z0 = l.from.x + ux * sa, l.from.y + 0.3, l.from.z + uz * sa
		local tEnd = Core.airTime(profile, l.dh) or 0
		local color
		if not l.ok then
			color = Color3.fromRGB(255, 60, 60)
		elseif l.ratio < 0.6 then
			color = Color3.fromRGB(80, 220, 110)
		elseif l.ratio < 0.8 then
			color = Color3.fromRGB(240, 210, 60)
		else
			color = Color3.fromRGB(255, 140, 40)
		end
		local prev = Vector3.new(x0, y0, z0)
		local N = 14
		for k = 1, N do
			local tt = tEnd * k / N
			local h = profile.v0 * tt - 0.5 * profile.g * tt * tt
			local d = profile.speed * tt
			local p = Vector3.new(x0 + ux * d, y0 + h, z0 + uz * d)
			if (p - prev).Magnitude > 1e-3 then
				local line = Instance.new("LineHandleAdornment")
				line.Adornee = workspace.Terrain
				line.CFrame = CFrame.lookAt(prev, p)
				line.Length = (p - prev).Magnitude
				line.Thickness = 4
				line.Color3 = color
				line.AlwaysOnTop = false
				line.Parent = arcFolder
			end
			prev = p
		end
	end
	arcFolder.Parent = CoreGui
end

---------------------------------------------------------------------------
-- Folder hasil
---------------------------------------------------------------------------
local function findTagged(name, tag)
	local f = workspace:FindFirstChild(name)
	if f and f:GetAttribute(tag) == true then
		return f
	end
	return nil, f
end

local function previewName()
	return state.outputName .. "_Preview"
end

local function removeInstance(inst)
	-- Parent=nil (bukan Destroy) agar bisa di-Undo
	if inst then
		inst.Parent = nil
	end
end

local function withUndo(name, fn)
	if not RunService:IsEdit() then
		return false, "Hentikan mode Play/Run terlebih dahulu."
	end
	local id = ChangeHistoryService:TryBeginRecording(name)
	if not id then
		return false, "Tidak bisa memulai rekaman Undo (ada operasi lain berjalan)."
	end
	local ok, err = pcall(fn)
	ChangeHistoryService:FinishRecording(id, ok and Enum.FinishRecordingOperation.Commit or Enum.FinishRecordingOperation.Cancel)
	if not ok then
		return false, tostring(err)
	end
	return true, err
end

---------------------------------------------------------------------------
-- Generate
---------------------------------------------------------------------------
local function validateInputs()
	if not state.source or not state.source.Parent then
		return "Pilih folder model terlebih dahulu."
	end
	if not state.startPos then
		return "Tentukan titik awal: klik tombol Titik awal, lalu klik di map."
	end
	if not state.finishPos then
		return "Tentukan titik akhir: klik tombol Titik akhir, lalu klik di map."
	end
	if (state.startPos - state.finishPos).Magnitude < 2 then
		return "Titik awal dan akhir terlalu dekat."
	end
	if state.outputName == "" then
		return "Nama folder hasil kosong."
	end
	local _, clash = findTagged(state.outputName, OUTPUT_TAG)
	if clash then
		return "Sudah ada objek '" .. state.outputName .. "' yang bukan milik plugin. Ganti nama folder hasil."
	end
	local _, clashP = findTagged(previewName(), PREVIEW_TAG)
	if clashP then
		return "Sudah ada objek '" .. previewName() .. "' yang bukan milik plugin. Ganti nama folder hasil."
	end
	return nil
end

local function build(isPreview)
	local err = validateInputs()
	if err then
		return false, err
	end

	local platforms, props, warnings = gatherTemplates(state.source)
	if #platforms == 0 then
		return false, "Folder tidak berisi model pijakan. Beri attribute ObstacleRole=\"Platform\" atau taruh di subfolder 'Pijakan'."
	end
	local startRec = pointRecord(state.startPos, "start")
	local finishRec = pointRecord(state.finishPos, "finish")

	local profile = Core.jumpProfile({
		walkSpeed = state.walkSpeed,
		jumpHeight = state.jumpHeight,
		jumpPower = state.jumpPower,
		useJumpPower = state.useJumpPower,
		gravity = workspace.Gravity,
	})

	local label = isPreview and "Obstacle Generator: Preview" or "Obstacle Generator: Generate"
	local report
	local ok, msg = withUndo(label, function()
		-- 1. kosongkan hasil lama milik plugin (preview & hasil)
		clearArcs()
		removeInstance((findTagged(previewName(), PREVIEW_TAG)))
		removeInstance((findTagged(state.outputName, OUTPUT_TAG)))

		-- 2. rencanakan jalur (dunia hanya dibaca)
		local excluded = { state.source }
		local overlapParams = OverlapParams.new()
		overlapParams.FilterType = Enum.RaycastFilterType.Exclude
		overlapParams.FilterDescendantsInstances = excluded

		local plan = Core.plan({
			profile = profile,
			difficulty = state.difficulty,
			seed = state.seed,
			templates = platforms,
			start = startRec,
			finish = finishRec,
			corridor = state.corridor,
			maxSteps = state.maxSteps,
			isBlocked = function(rec, t)
				local cf = CFrame.new(rec.x, rec.y, rec.z)
					* CFrame.Angles(0, rec.yaw, 0)
					* CFrame.new((t.minX + t.maxX) / 2 - t.tcx, (t.minY + t.maxY) / 2 - t.topY, (t.minZ + t.maxZ) / 2 - t.tcz)
				local size = Vector3.new(t.maxX - t.minX, t.maxY - t.minY, t.maxZ - t.minZ) - Vector3.new(0.3, 0.3, 0.3)
				size = size:Max(Vector3.new(0.1, 0.1, 0.1))
				if anySolidHit(workspace:GetPartBoundsInBox(cf, size, overlapParams)) then
					return true
				end
				return terrainOccupied(rec.box)
			end,
		})

		-- 3. buat folder hasil & clone model
		local root = Instance.new("Folder")
		root.Name = isPreview and previewName() or state.outputName
		root:SetAttribute(isPreview and PREVIEW_TAG or OUTPUT_TAG, true)
		root:SetAttribute("Seed", state.seed)
		root:SetAttribute("Difficulty", state.difficulty)
		root:SetAttribute("GeneratorVersion", Core.VERSION)
		if isPreview then
			root.Archivable = false -- tidak ikut tersimpan ke file place
		end
		local platFolder = Instance.new("Folder")
		platFolder.Name = "Pijakan"
		platFolder.Parent = root
		local propFolder = Instance.new("Folder")
		propFolder.Name = "Hiasan"
		propFolder.Parent = root
		root.Parent = workspace

		for i, rec in ipairs(plan.platforms) do
			local t = platforms[rec.template]
			local c = spawnClone(t, platformPivot(t, rec), platFolder)
			if c then
				c.Name = string.format("%03d_%s", i, t.name)
			end
		end

		-- 4. prop hias: raycast ke permukaan (pijakan, terrain, dunia)
		local rayParams = RaycastParams.new()
		rayParams.FilterType = Enum.RaycastFilterType.Exclude
		rayParams.FilterDescendantsInstances = { state.source, propFolder }
		rayParams.IgnoreWater = false
		local path = { startRec }
		for _, r in ipairs(plan.platforms) do
			table.insert(path, r)
		end
		table.insert(path, finishRec)
		local propCount = placeProps({ props = props, rayParams = rayParams, overlapParams = overlapParams }, plan, path, propFolder)

		if isPreview then
			drawArcs(plan, profile)
		end

		local climb = finishRec.y - startRec.y
		local lines = {
			string.format("%s selesai.", isPreview and "Preview" or "Generate"),
			string.format("Pijakan: %d | Hiasan: %d | Lompatan: %d", #plan.platforms, propCount, #plan.links),
			string.format("Tinggi lompat %.1f stud, jangkauan datar %.1f stud (g=%.1f)", profile.H, Core.maxGap(profile, 0), profile.g),
			string.format("Beda tinggi awal->akhir: %.1f stud | lompatan terberat %d%% dari batas", climb, math.floor(plan.worstRatio * 100 + 0.5)),
		}
		if plan.reached then
			table.insert(lines, "Jalur SAMPAI ke titik akhir.")
		else
			table.insert(lines, "PERINGATAN: " .. plan.message)
		end
		if not plan.allReachable then
			table.insert(lines, "PERINGATAN: ada lompatan melebihi batas aman (merah di preview).")
		end
		for i = 1, math.min(#warnings, 5) do
			table.insert(lines, "• " .. warnings[i])
		end
		report = table.concat(lines, "\n")
		Selection:Set({ root })
	end)
	if not ok then
		return false, msg
	end
	return true, report
end

local function clearAll()
	return withUndo("Obstacle Generator: Hapus", function()
		clearArcs()
		local a = findTagged(previewName(), PREVIEW_TAG)
		local b = findTagged(state.outputName, OUTPUT_TAG)
		removeInstance(a)
		removeInstance(b)
		if not a and not b then
			error("Tidak ada hasil untuk dihapus.", 0)
		end
	end)
end

---------------------------------------------------------------------------
-- UI
---------------------------------------------------------------------------
local toolbar = plugin:CreateToolbar("Obstacle Generator")
local toggleButton = toolbar:CreateButton("ObstacleGenerator", "Buka panel Obstacle Generator", "", "Obstacle Gen")
toggleButton.ClickableWhenViewportHidden = true

local widget = plugin:CreateDockWidgetPluginGui(
	"ObstacleGeneratorPanel",
	DockWidgetPluginGuiInfo.new(Enum.InitialDockState.Right, false, false, 330, 680, 280, 320)
)
widget.Title = "Obstacle Generator"
widget.Name = "ObstacleGeneratorPanel"

toggleButton.Click:Connect(function()
	widget.Enabled = not widget.Enabled
end)
widget:GetPropertyChangedSignal("Enabled"):Connect(function()
	toggleButton:SetActive(widget.Enabled)
end)

local themed = {}
local function theme(inst, prop, styleColor, modifier)
	table.insert(themed, { inst, prop, styleColor, modifier })
	inst[prop] = settings().Studio.Theme:GetColor(styleColor, modifier)
end
settings().Studio.ThemeChanged:Connect(function()
	for _, e in ipairs(themed) do
		e[1][e[2]] = settings().Studio.Theme:GetColor(e[3], e[4])
	end
end)

local SC = Enum.StudioStyleGuideColor

local scroll = Instance.new("ScrollingFrame")
scroll.Size = UDim2.fromScale(1, 1)
scroll.BorderSizePixel = 0
scroll.ScrollBarThickness = 6
scroll.CanvasSize = UDim2.new()
scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
theme(scroll, "BackgroundColor3", SC.MainBackground)
scroll.Parent = widget

local layout = Instance.new("UIListLayout")
layout.Padding = UDim.new(0, 6)
layout.SortOrder = Enum.SortOrder.LayoutOrder
layout.Parent = scroll
local pad = Instance.new("UIPadding")
pad.PaddingTop, pad.PaddingBottom = UDim.new(0, 8), UDim.new(0, 8)
pad.PaddingLeft, pad.PaddingRight = UDim.new(0, 8), UDim.new(0, 14)
pad.Parent = scroll

local order = 0
local function nextOrder()
	order += 1
	return order
end

local function makeText(class, text, parent)
	local t = Instance.new(class)
	t.Text = text
	t.Font = Enum.Font.SourceSans
	t.TextSize = 15
	t.BorderSizePixel = 0
	t.Parent = parent
	return t
end

local function section(title)
	local l = makeText("TextLabel", title, scroll)
	l.Size = UDim2.new(1, 0, 0, 22)
	l.Font = Enum.Font.SourceSansBold
	l.TextXAlignment = Enum.TextXAlignment.Left
	l.BackgroundTransparency = 1
	l.LayoutOrder = nextOrder()
	theme(l, "TextColor3", SC.BrightText)
end

local function row(labelText)
	local f = Instance.new("Frame")
	f.Size = UDim2.new(1, 0, 0, 26)
	f.BackgroundTransparency = 1
	f.LayoutOrder = nextOrder()
	f.Parent = scroll
	local l = makeText("TextLabel", labelText, f)
	l.Size = UDim2.new(0.42, -4, 1, 0)
	l.TextXAlignment = Enum.TextXAlignment.Left
	l.BackgroundTransparency = 1
	l.TextTruncate = Enum.TextTruncate.AtEnd
	theme(l, "TextColor3", SC.MainText)
	return f
end

local function styledButton(text, parent)
	local b = makeText("TextButton", text, parent)
	b.AutoButtonColor = true
	theme(b, "BackgroundColor3", SC.Button)
	theme(b, "TextColor3", SC.ButtonText)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, 4)
	c.Parent = b
	return b
end

local function textField(labelText, key, isNumber)
	local f = row(labelText)
	local box = makeText("TextBox", tostring(state[key]), f)
	box.Size = UDim2.new(0.58, 0, 1, 0)
	box.Position = UDim2.new(0.42, 0, 0, 0)
	box.ClearTextOnFocus = false
	box.TextXAlignment = Enum.TextXAlignment.Left
	theme(box, "BackgroundColor3", SC.InputFieldBackground)
	theme(box, "TextColor3", SC.MainText)
	local p = Instance.new("UIPadding")
	p.PaddingLeft = UDim.new(0, 4)
	p.Parent = box
	box.FocusLost:Connect(function()
		if isNumber then
			local n = tonumber(box.Text)
			if n then
				state[key] = n
			end
			box.Text = tostring(state[key])
		else
			state[key] = box.Text
		end
		saveSettings()
	end)
	return box
end

local status -- label status, dibuat di bawah

local function setStatus(text)
	if status then
		status.Text = text
	end
end

local function rowButton(labelText, text)
	local f = row(labelText)
	local b = styledButton(text, f)
	b.Size = UDim2.new(0.58, 0, 1, 0)
	b.Position = UDim2.new(0.42, 0, 0, 0)
	b.TextTruncate = Enum.TextTruncate.AtEnd
	return b
end

-- Folder model: dipilih dari daftar folder yang berisi model ---------------
local function isPluginOutput(inst)
	local cur = inst
	while cur and cur ~= game do
		if cur:GetAttribute(OUTPUT_TAG) or cur:GetAttribute(PREVIEW_TAG) then
			return true
		end
		cur = cur.Parent
	end
	return false
end

local function countModels(folder)
	local n = 0
	for _, c in ipairs(folder:GetChildren()) do
		if c:IsA("Model") or c:IsA("BasePart") then
			n += 1
		elseif c:IsA("Folder") then
			for _, cc in ipairs(c:GetChildren()) do
				if cc:IsA("Model") or cc:IsA("BasePart") then
					n += 1
				end
			end
		end
	end
	return n
end

local function folderCandidates()
	local list = {}
	local roots = {
		game:GetService("ServerStorage"),
		game:GetService("ReplicatedStorage"),
		workspace,
		game:GetService("ReplicatedFirst"),
		game:GetService("Lighting"),
	}
	for _, root in ipairs(roots) do
		for _, d in ipairs(root:GetDescendants()) do
			if d:IsA("Folder") and not isPluginOutput(d) then
				local n = countModels(d)
				if n > 0 then
					table.insert(list, { folder = d, count = n, path = d:GetFullName() })
				end
			end
			if #list >= 300 then
				break
			end
		end
	end
	table.sort(list, function(x, y)
		return x.path < y.path
	end)
	return list
end

local function folderField()
	local b = rowButton("Folder model", "Pilih folder ▾")
	local listFrame = Instance.new("Frame")
	listFrame.Size = UDim2.new(1, 0, 0, 0)
	listFrame.AutomaticSize = Enum.AutomaticSize.Y
	listFrame.BorderSizePixel = 0
	listFrame.Visible = false
	listFrame.LayoutOrder = nextOrder()
	theme(listFrame, "BackgroundColor3", SC.InputFieldBackground)
	listFrame.Parent = scroll
	local ll = Instance.new("UIListLayout")
	ll.Padding = UDim.new(0, 2)
	ll.SortOrder = Enum.SortOrder.LayoutOrder
	ll.Parent = listFrame

	local function refresh()
		local o = state.source
		b.Text = (o and o.Parent) and ("✓ " .. o.Name .. "  ▾") or "Pilih folder ▾"
	end

	local function close()
		listFrame.Visible = false
		for _, c in ipairs(listFrame:GetChildren()) do
			if c:IsA("GuiObject") then
				c:Destroy()
			end
		end
	end

	b.Activated:Connect(function()
		if listFrame.Visible then
			close()
			return
		end
		local items = folderCandidates()
		if #items == 0 then
			local l = makeText("TextLabel", "Tidak ada Folder berisi Model/MeshPart. Buat Folder (mis. di ServerStorage) lalu isi dengan model Anda.", listFrame)
			l.Size = UDim2.new(1, 0, 0, 0)
			l.AutomaticSize = Enum.AutomaticSize.Y
			l.TextWrapped = true
			l.BackgroundTransparency = 1
			theme(l, "TextColor3", SC.DimmedText)
		end
		for i, it in ipairs(items) do
			local item = makeText("TextButton", string.format("%s  (%d model)", it.path, it.count), listFrame)
			item.Size = UDim2.new(1, 0, 0, 22)
			item.LayoutOrder = i
			item.TextXAlignment = Enum.TextXAlignment.Left
			item.TextTruncate = Enum.TextTruncate.AtStart
			item.BackgroundTransparency = 1
			theme(item, "TextColor3", it.folder == state.source and SC.LinkText or SC.MainText)
			local p = Instance.new("UIPadding")
			p.PaddingLeft = UDim.new(0, 6)
			p.Parent = item
			item.Activated:Connect(function()
				state.source = it.folder
				refresh()
				close()
				setStatus("Folder model = " .. it.path .. " (" .. it.count .. " model)")
			end)
		end
		listFrame.Visible = true
	end)
	refresh()
end

-- Titik awal/akhir: klik tombol, lalu klik di map --------------------------
local markers = {}
local function setMarker(key, pos, color)
	if markers[key] then
		markers[key]:Destroy()
		markers[key] = nil
	end
	if not pos then
		return
	end
	local s = Instance.new("SphereHandleAdornment")
	s.Name = "ObstacleGenerator_" .. key
	s.Archivable = false
	s.Adornee = workspace.Terrain
	s.CFrame = CFrame.new(pos + Vector3.new(0, 1.2, 0))
	s.Radius = 1.2
	s.Color3 = color
	s.Transparency = 0.15
	s.AlwaysOnTop = true
	s.ZIndex = 5
	s.Parent = CoreGui
	markers[key] = s
end

local picking = nil
local function stopPicking()
	if picking then
		picking.conn:Disconnect()
		local refresh = picking.refresh
		picking = nil
		refresh()
	end
end
plugin.Deactivation:Connect(stopPicking)

local function pointField(labelText, key, color)
	local idle = "Klik, lalu klik di map"
	local b = rowButton(labelText, idle)
	local function refresh()
		local p = state[key]
		b.Text = p and string.format("✓ (%.0f, %.0f, %.0f)", p.X, p.Y, p.Z) or idle
	end
	b.Activated:Connect(function()
		if picking and picking.key == key then
			plugin:Deactivate() -- klik tombol lagi = batal
			setStatus("Pemilihan " .. labelText .. " dibatalkan.")
			return
		end
		stopPicking()
		plugin:Activate(true)
		local mouse = plugin:GetMouse()
		b.Text = "Klik di map... (klik di sini = batal)"
		setStatus("Arahkan kursor ke viewport 3D dan klik permukaan untuk " .. labelText .. ".")
		local conn = mouse.Button1Down:Connect(function()
			local ray = mouse.UnitRay
			local params = RaycastParams.new()
			params.FilterType = Enum.RaycastFilterType.Exclude
			local ignore = {}
			for _, name in ipairs({ state.outputName, previewName() }) do
				local f = workspace:FindFirstChild(name)
				if f and (f:GetAttribute(OUTPUT_TAG) or f:GetAttribute(PREVIEW_TAG)) then
					table.insert(ignore, f)
				end
			end
			params.FilterDescendantsInstances = ignore
			local hit = castSurface(ray.Origin, ray.Direction * 10000, params)
			if not hit then
				setStatus("Klik tidak mengenai permukaan apa pun. Coba klik tanah/part di map.")
				return
			end
			state[key] = hit.Position
			setMarker(key, hit.Position, color)
			local msg = string.format("%s = (%.1f, %.1f, %.1f) di %s", labelText, hit.Position.X, hit.Position.Y, hit.Position.Z, hit.Instance.Name)
			if hit.Normal.Y < 0.6 then
				msg ..= "\nPerhatian: permukaan yang diklik curam/tegak. Sebaiknya klik permukaan datar tempat karakter berdiri."
			end
			setStatus(msg)
			plugin:Deactivate()
		end)
		picking = { key = key, conn = conn, refresh = refresh }
	end)
	refresh()
end

-- Isi panel ----------------------------------------------------------------

section("1. Sumber & titik")
folderField()
pointField("Titik awal", "startPos", Color3.fromRGB(60, 200, 90))
pointField("Titik akhir", "finishPos", Color3.fromRGB(230, 70, 70))

section("2. Aturan")
do
	local f = row("Kesulitan")
	local b = styledButton(state.difficulty, f)
	b.Size = UDim2.new(0.58, 0, 1, 0)
	b.Position = UDim2.new(0.42, 0, 0, 0)
	b.MouseButton1Click:Connect(function()
		local idx = table.find(Core.DIFFICULTY_ORDER, state.difficulty) or 1
		state.difficulty = Core.DIFFICULTY_ORDER[idx % #Core.DIFFICULTY_ORDER + 1]
		b.Text = state.difficulty
		saveSettings()
	end)
end
do
	local box = textField("Seed", "seed", false)
	box.Size = UDim2.new(0.58, -54, 1, 0)
	local r = styledButton("Acak", box.Parent)
	r.Size = UDim2.new(0, 50, 1, 0)
	r.Position = UDim2.new(1, -50, 0, 0)
	r.MouseButton1Click:Connect(function()
		state.seed = tostring(math.random(1, 999999))
		box.Text = state.seed
		saveSettings()
	end)
end
textField("Kepadatan hiasan", "propDensity", true)
textField("Lebar koridor (stud)", "corridor", true)
textField("Maks. pijakan", "maxSteps", true)
textField("Nama folder hasil", "outputName", false)

section("3. Karakter")
local wsBox = textField("WalkSpeed", "walkSpeed", true)
local jhBox = textField("JumpHeight", "jumpHeight", true)
local jpBox = textField("JumpPower", "jumpPower", true)
local useJpButton
do
	local f = row("Pakai JumpPower")
	useJpButton = styledButton(state.useJumpPower and "Ya" or "Tidak", f)
	useJpButton.Size = UDim2.new(0.58, 0, 1, 0)
	useJpButton.Position = UDim2.new(0.42, 0, 0, 0)
	useJpButton.MouseButton1Click:Connect(function()
		state.useJumpPower = not state.useJumpPower
		useJpButton.Text = state.useJumpPower and "Ya" or "Tidak"
		saveSettings()
	end)
end
do
	local b = styledButton("Baca dari StarterPlayer", scroll)
	b.Size = UDim2.new(1, 0, 0, 26)
	b.LayoutOrder = nextOrder()
	b.MouseButton1Click:Connect(function()
		state.walkSpeed = StarterPlayer.CharacterWalkSpeed
		state.jumpHeight = StarterPlayer.CharacterJumpHeight
		state.jumpPower = StarterPlayer.CharacterJumpPower
		state.useJumpPower = StarterPlayer.CharacterUseJumpPower
		wsBox.Text, jhBox.Text, jpBox.Text = tostring(state.walkSpeed), tostring(state.jumpHeight), tostring(state.jumpPower)
		useJpButton.Text = state.useJumpPower and "Ya" or "Tidak"
		saveSettings()
	end)
end

section("4. Aksi")
do
	local f = Instance.new("Frame")
	f.Size = UDim2.new(1, 0, 0, 32)
	f.BackgroundTransparency = 1
	f.LayoutOrder = nextOrder()
	f.Parent = scroll
	local grid = Instance.new("UIGridLayout")
	grid.CellSize = UDim2.new(1 / 3, -4, 1, 0)
	grid.CellPadding = UDim2.new(0, 6, 0, 0)
	grid.SortOrder = Enum.SortOrder.LayoutOrder
	grid.Parent = f

	local function action(text, idx, fn)
		local b = styledButton(text, f)
		b.LayoutOrder = idx
		b.Font = Enum.Font.SourceSansBold
		b.MouseButton1Click:Connect(function()
			status.Text = "Memproses..."
			task.defer(function()
				local ok, msg = fn()
				status.Text = (ok and "" or "Gagal: ") .. tostring(msg or "")
				if not ok then
					warn("[Obstacle Generator] " .. tostring(msg))
				else
					print("[Obstacle Generator]\n" .. tostring(msg))
				end
			end)
		end)
	end
	action("Preview", 1, function()
		return build(true)
	end)
	action("Generate", 2, function()
		return build(false)
	end)
	action("Hapus", 3, function()
		local ok, msg = clearAll()
		return ok, ok and "Hasil dihapus (Ctrl+Z untuk mengembalikan)." or msg
	end)
end

status = makeText("TextLabel", "Pilih folder model dari daftar, lalu klik tombol Titik awal / Titik akhir dan klik lokasinya di map.", scroll)
status.Size = UDim2.new(1, 0, 0, 0)
status.AutomaticSize = Enum.AutomaticSize.Y
status.TextWrapped = true
status.TextXAlignment = Enum.TextXAlignment.Left
status.TextYAlignment = Enum.TextYAlignment.Top
status.BackgroundTransparency = 1
status.LayoutOrder = nextOrder()
theme(status, "TextColor3", SC.DimmedText)

plugin.Unloading:Connect(function()
	clearArcs()
	setMarker("startPos", nil)
	setMarker("finishPos", nil)
end)
