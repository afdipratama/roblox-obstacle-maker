-- Buat Papan Donasi: tempel ke Command Bar Studio (View > Command Bar), tekan Enter.
-- Papan muncul di depan kamera, menghadap Anda. Bisa dijalankan berkali-kali untuk beberapa papan.
-- Isi papan (judul, link, progress, top donatur) diisi otomatis oleh DonasiQRClient saat game berjalan.
local CHS = game:GetService("ChangeHistoryService")
local CollectionService = game:GetService("CollectionService")
local cam = workspace.CurrentCamera
local rec = CHS:TryBeginRecording("Buat Papan Donasi")

-- ===== PENGATURAN =====
local UKURAN = "besar" -- "besar" (gambar meme + info donasi) atau "kecil" (info donasi saja)
local GAMBAR_ID = "" -- ID gambar meme Anda, mis. "1234567890" (Decal/Image yang Anda unggah sendiri)
local KETERANGAN = "Traktir admin mie ayam" -- teks besar di bawah gambar
-- =======================

local WOOD = Color3.fromRGB(105, 72, 45)
local BOARD_W, BOARD_H, LIFT = 10, 15, 3
if UKURAN == "besar" then
	BOARD_W, BOARD_H, LIFT = 26, 15, 4
end

-- titik tanah 25 stud di depan kamera
local look = Vector3.new(cam.CFrame.LookVector.X, 0, cam.CFrame.LookVector.Z)
if look.Magnitude < 1e-3 then
	look = Vector3.new(0, 0, -1)
end
look = look.Unit
local guess = cam.CFrame.Position + look * 25
local hit = workspace:Raycast(guess + Vector3.new(0, 200, 0), Vector3.new(0, -1000, 0))
local ground = hit and hit.Position or Vector3.new(guess.X, 0, guess.Z)
-- Front papan (-Z) menghadap kamera
local base = CFrame.lookAt(ground, ground - look)

local model = Instance.new("Model")
model.Name = "PapanDonasi"

local function part(name, size, offset, color, material)
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.CFrame = base * offset
	p.Color = color
	p.Material = material or Enum.Material.Wood
	p.Anchored = true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = model
	return p
end

local midY = LIFT + BOARD_H / 2
local board = part("Papan", Vector3.new(BOARD_W, BOARD_H, 0.4), CFrame.new(0, midY, 0), Color3.fromRGB(22, 26, 34), Enum.Material.SmoothPlastic)
CollectionService:AddTag(board, "DonasiQRBoard")
board:SetAttribute("DonasiFace", "Front")
board:SetAttribute("DonasiScale", 1)
if UKURAN == "besar" then
	board:SetAttribute("DonasiImage", GAMBAR_ID)
	board:SetAttribute("DonasiCaption", KETERANGAN)
end
part("Bingkai", Vector3.new(BOARD_W + 0.8, BOARD_H + 0.8, 0.4), CFrame.new(0, midY, 0.35), WOOD)
part("Atap", Vector3.new(BOARD_W + 2, 0.6, 2), CFrame.new(0, LIFT + BOARD_H + 0.7, 0.3), WOOD)
local postH = LIFT + BOARD_H + 0.4
local posts = { -(BOARD_W / 2 + 0.6), BOARD_W / 2 + 0.6 }
if UKURAN == "besar" then
	table.insert(posts, 0) -- tiang tengah untuk papan lebar
end
for _, x in ipairs(posts) do
	part("Tiang", Vector3.new(0.8, postH, 0.8), CFrame.new(x, postH / 2, 0.35), WOOD)
end

model.PrimaryPart = board
model.Parent = workspace
if rec then
	CHS:FinishRecording(rec, Enum.FinishRecordingOperation.Commit)
end
game:GetService("Selection"):Set({ model })
print("[DonasiQR] Papan donasi dibuat di Workspace.PapanDonasi. Geser/putar sesuka Anda; isinya tampil saat Play.")
if UKURAN == "besar" and GAMBAR_ID == "" then
	print("[DonasiQR] Belum ada gambar. Pilih Part 'Papan', lalu isi attribute DonasiImage dengan ID gambar meme Anda.")
end
