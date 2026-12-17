#!/usr/bin/env bash
# Menggabungkan src/ObstacleCore.lua + src/PluginMain.lua menjadi satu file plugin.
set -euo pipefail
cd "$(dirname "$0")/.."
out=dist/ObstacleGenerator.lua
{
  echo "-- Obstacle Generator (Roblox Studio plugin) - file hasil build, jangan diedit langsung."
  echo "-- Sumber: src/ObstacleCore.lua + src/PluginMain.lua. Build: scripts/build.sh"
  echo "local ObstacleCore = (function()"
  cat src/ObstacleCore.lua
  echo "end)()"
  echo
  cat src/PluginMain.lua
} > "$out"
echo "Ditulis: $out ($(wc -l < "$out") baris)"
