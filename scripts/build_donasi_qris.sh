#!/usr/bin/env bash
# Membuat donasi-qris/InstallDonasiQR.lua: tempel ke Command Bar Studio untuk memasang semua script.
set -euo pipefail
cd "$(dirname "$0")/../donasi-qris"
for f in DonasiQRConfig.lua DonasiQRServer.server.lua DonasiQRClient.client.lua; do
  if grep -q ']=====]' "$f"; then echo "$f mengandung ]=====]" >&2; exit 1; fi
done
{
  echo '-- Installer Donasi QRIS/Link: tempel SELURUH isi file ini ke Command Bar Studio (View > Command Bar), tekan Enter.'
  echo 'local SOURCES = {}'
  echo 'SOURCES.Config = [=====['; cat DonasiQRConfig.lua; echo ']=====]'
  echo 'SOURCES.Server = [=====['; cat DonasiQRServer.server.lua; echo ']=====]'
  echo 'SOURCES.Client = [=====['; cat DonasiQRClient.client.lua; echo ']=====]'
  cat <<'LUA'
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
LUA
} > InstallDonasiQR.lua
echo "Ditulis: donasi-qris/InstallDonasiQR.lua"
