#!/usr/bin/env bash
# Membuat donasi/InstallDonasi.lua: tempel ke Command Bar Studio untuk memasang semua script.
set -euo pipefail
cd "$(dirname "$0")/../donasi"
for f in DonasiConfig.lua DonasiServer.server.lua DonasiClient.client.lua; do
  if grep -q ']=====]' "$f"; then echo "$f mengandung ]=====]" >&2; exit 1; fi
done
{
  echo '-- Installer Sistem Donasi: tempel SELURUH isi file ini ke Command Bar Studio (View > Command Bar), tekan Enter.'
  echo 'local SOURCES = {}'
  echo 'SOURCES.Config = [=====['; cat DonasiConfig.lua; echo ']=====]'
  echo 'SOURCES.Server = [=====['; cat DonasiServer.server.lua; echo ']=====]'
  echo 'SOURCES.Client = [=====['; cat DonasiClient.client.lua; echo ']=====]'
  cat <<'LUA'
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
LUA
} > InstallDonasi.lua
echo "Ditulis: donasi/InstallDonasi.lua"
