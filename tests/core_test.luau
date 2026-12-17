-- Jalankan: luau tests/core_test.luau  (dari root repo)
local Core = require("../src/ObstacleCore")

local function tmpl(w, d, h, topW, topD, weight)
	topW, topD = topW or w, topD or d
	return { tcx = 0, tcz = 0, topY = h, hx = topW / 2, hz = topD / 2,
		minX = -w / 2, maxX = w / 2, minY = 0, maxY = h, minZ = -d / 2, maxZ = d / 2, weight = weight or 1 }
end
local templates = { tmpl(6, 6, 2), tmpl(4, 4, 6), tmpl(10, 5, 3), tmpl(8, 8, 12, 5, 5), tmpl(3, 3, 1.5) }

local function pointRec(x, y, z, hx, hz)
	return { x = x, y = y, z = z, yaw = 0, hx = hx, hz = hz,
		box = { minX = x - hx, maxX = x + hx, minY = y - 4, maxY = y, minZ = z - hz, maxZ = z + hz } }
end

local fails, runs = 0, 0
local function check(cond, msg) if not cond then fails += 1; print("FAIL: " .. msg) end end

local function serialize(r)
	local out = {}
	for _, p in ipairs(r.platforms) do
		table.insert(out, string.format("%d:%.4f,%.4f,%.4f,%.4f", p.template, p.x, p.y, p.z, p.yaw))
	end
	return table.concat(out, ";")
end

local scenarios = {
	{ name = "lereng", s = pointRec(0, 0, 0, 4, 4), f = pointRec(150, 120, 220, 6, 6) },
	{ name = "menara", s = pointRec(0, 0, 0, 4, 4), f = pointRec(15, 180, 10, 6, 6) },
	{ name = "datar-jauh", s = pointRec(0, 50, 0, 4, 4), f = pointRec(0, 55, 400, 6, 6) },
	{ name = "turun", s = pointRec(0, 200, 0, 4, 4), f = pointRec(120, 60, 80, 8, 8) },
}
local chars = {
	{ walkSpeed = 16, jumpHeight = 7.2, useJumpPower = false, gravity = 196.2 },
	{ walkSpeed = 16, jumpPower = 50, useJumpPower = true, gravity = 196.2 },
	{ walkSpeed = 24, jumpPower = 60, useJumpPower = true, gravity = 196.2 },
}

for _, sc in ipairs(scenarios) do
	for _, c in ipairs(chars) do
		local profile = Core.jumpProfile(c)
		for _, diff in ipairs(Core.DIFFICULTY_ORDER) do
			for seed = 1, 6 do
				runs += 1
				local opts = { profile = profile, difficulty = diff, seed = seed, templates = templates,
					start = sc.s, finish = sc.f, corridor = 40, maxSteps = 400 }
				local r1 = Core.plan(opts)
				local r2 = Core.plan(opts)
				local tag = string.format("%s/%s/seed%d/ws%d", sc.name, diff, seed, c.walkSpeed)
				check(serialize(r1) == serialize(r2), tag .. " tidak deterministik")
				check(r1.reached, tag .. " tidak sampai: " .. r1.message)
				check(r1.allReachable, tag .. " ada lompatan tak terjangkau")
				-- tidak ada tumpang tindih fisik antar pijakan
				for i = 1, #r1.platforms do
					for j = i + 1, #r1.platforms do
						if Core.boxesOverlap(r1.platforms[i].box, r1.platforms[j].box, -0.25) then
							check(false, tag .. string.format(" pijakan %d & %d bertabrakan", i, j))
						end
					end
				end
			end
		end
	end
end

-- seed berbeda harus menghasilkan layout berbeda
local p = Core.jumpProfile(chars[1])
local a = Core.plan({ profile = p, difficulty = "Sedang", seed = 1, templates = templates, start = scenarios[1].s, finish = scenarios[1].f })
local b = Core.plan({ profile = p, difficulty = "Sedang", seed = 2, templates = templates, start = scenarios[1].s, finish = scenarios[1].f })
check(serialize(a) ~= serialize(b), "seed beda menghasilkan layout sama")

-- fisika: JumpHeight 7.2, g 196.2, WalkSpeed 16 -> ~8.67 stud di dh=0
check(math.abs(Core.maxGap(p, 0) - 8.672) < 0.01, "maxGap dh=0 salah: " .. Core.maxGap(p, 0))
check(Core.airTime(p, 8) == nil, "dh di atas tinggi lompat harus mustahil")

print(string.format("%d skenario, %d gagal. contoh: %d pijakan, rasio terberat %.2f", runs, fails, #a.platforms, a.worstRatio))
if fails > 0 then error("tes gagal") end
