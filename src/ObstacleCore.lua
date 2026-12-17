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
