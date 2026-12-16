#!/usr/bin/env bash
# One small wrapper per game. Copy this, change the paths, and add the copy
# to Steam as a non-Steam game (see the README).
set -euo pipefail
exec /path/to/proton-bwrap-sandbox/run-game-sandboxed.sh \
  --proton-dir "$HOME/.steam/root/compatibilitytools.d/GE-Proton10-25" \
  --game-dir "/path/to/My Game" \
  --exe "MyGame.exe" \
  --name "my-game"
