#!/usr/bin/env bash
# Run a Windows game with Proton inside a bubblewrap sandbox: no network,
# no access to your real home folder, game folder read-only.
#
# Usage:
#   ./run-game-sandboxed.sh --game-dir DIR --exe NAME.exe [options] [-- GAME ARGS]
#
# Required:
#   --game-dir DIR        folder that contains the game's .exe (mounted read-only)
#   --exe NAME            the .exe, relative to --game-dir
#
# Options:
#   --proton-dir DIR      Proton build to use (or set PROTON_DIR)
#   --name SLUG           name of this game's sandbox folder (default: from --game-dir)
#   --appid NUMBER        Steam AppID handed to Proton; use the real one if the
#                         game is on Steam so protonfixes can apply its fixes
#                         (default: a stable number made from --name)
#   --env NAME=VALUE      extra environment variable inside the sandbox (repeatable)
#   --overlay-file SRC:REL
#                         add one file into the read-only game folder at REL
#                         (repeatable)
#   --seccomp FILE        seccomp filter to apply (default: seccomp-game.bpf next
#                         to this script, if it exists; see make-seccomp.py)
#   --no-seccomp          don't apply a seccomp filter
#   --no-mangohud         don't start MangoHud even if it is installed
#
# Sandboxes live in $PROTON_SANDBOX_ROOT (default ~/.local/share/proton-sandbox).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SANDBOX_ROOT="${PROTON_SANDBOX_ROOT:-${XDG_DATA_HOME:-$HOME/.local/share}/proton-sandbox}"

GAME_DIR="" EXE="" NAME="" APPID=""
PROTON_DIR="${PROTON_DIR:-}"
SECCOMP_BPF="$SCRIPT_DIR/seccomp-game.bpf"
USE_SECCOMP=1 USE_MANGOHUD=1
GAME_ARGS=() EXTRA_ENV=() OVERLAY_FILES=()

die() { echo "error: $*" >&2; exit 1; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --game-dir) GAME_DIR="$2"; shift 2 ;;
    --exe) EXE="$2"; shift 2 ;;
    --proton-dir) PROTON_DIR="$2"; shift 2 ;;
    --name) NAME="$2"; shift 2 ;;
    --appid) APPID="$2"; shift 2 ;;
    --env) EXTRA_ENV+=("$2"); shift 2 ;;
    --overlay-file) OVERLAY_FILES+=("$2"); shift 2 ;;
    --seccomp) SECCOMP_BPF="$2"; shift 2 ;;
    --no-seccomp) USE_SECCOMP=0; shift ;;
    --no-mangohud) USE_MANGOHUD=0; shift ;;
    -h|--help) sed -n '2,27p' "$0"; exit 0 ;;
    --) shift; GAME_ARGS+=("$@"); break ;;
    *) die "unknown option: $1 (see --help)" ;;
  esac
done

[[ -n "$GAME_DIR" && -n "$EXE" ]] || die "--game-dir and --exe are required (see --help)"
GAME_DIR="$(cd "$GAME_DIR" && pwd)"
[[ -f "$GAME_DIR/$EXE" ]] || die "'$EXE' not found in '$GAME_DIR'"
[[ -n "$PROTON_DIR" ]] || die "pass --proton-dir or set PROTON_DIR (the folder that contains the 'proton' script)"
[[ -f "$PROTON_DIR/proton" ]] || die "no 'proton' script in '$PROTON_DIR'"
command -v bwrap >/dev/null || die "bubblewrap (bwrap) is not installed"

[[ -n "$NAME" ]] || NAME="$(basename "$GAME_DIR" | tr 'A-Z ' 'a-z-' | tr -cd 'a-z0-9-')"
if [[ -z "$APPID" ]]; then
  # Proton needs a numeric folder name; derive a stable one so re-runs reuse the prefix.
  APPID=$(( ( $(printf '%s' "$NAME" | cksum | cut -d' ' -f1) % 900000000 ) + 100000000 ))
fi

SANDBOX_HOME="$SANDBOX_ROOT/$NAME/home"
mkdir -p "$SANDBOX_HOME/.proton-compatdata/$APPID" "$SANDBOX_HOME/.dxvk-cache"

RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
DISPLAY="${DISPLAY:-:0}"
XAUTHORITY="${XAUTHORITY:-$HOME/.Xauthority}"
WAYLAND_SOCKET="$RUNTIME_DIR/${WAYLAND_DISPLAY:-wayland-0}"

# Inside the Steam snap, /usr and /etc are the snap's own minimal copies
# (no Vulkan drivers, no MangoHud). The real system is reachable under
# snapd's hostfs, so bind that instead.
HOSTFS=""
[[ -d /var/lib/snapd/hostfs/usr/bin ]] && HOSTFS="/var/lib/snapd/hostfs"

LAUNCH_CMD=(python3 /opt/proton/proton waitforexitandrun "/home/sandbox/game/$EXE" "${GAME_ARGS[@]+"${GAME_ARGS[@]}"}")
if [[ "$USE_MANGOHUD" -eq 1 && -x "$HOSTFS/usr/bin/mangohud" ]]; then
  LAUNCH_CMD=(mangohud "${LAUNCH_CMD[@]}")
fi

SECCOMP_ARGS=()
if [[ "$USE_SECCOMP" -eq 1 && -f "$SECCOMP_BPF" ]]; then
  exec {SECCOMP_FD}<"$SECCOMP_BPF"
  SECCOMP_ARGS=(--seccomp "$SECCOMP_FD")
fi

EXTRA_SETENV_ARGS=()
for kv in "${EXTRA_ENV[@]+"${EXTRA_ENV[@]}"}"; do
  EXTRA_SETENV_ARGS+=(--setenv "${kv%%=*}" "${kv#*=}")
done

# bwrap can't create a new file inside a read-only bind, so for each target
# folder: put a tmpfs over it, bind every original entry back read-only, then
# bind the new file on top. Only that folder changes; the game stays read-only.
OVERLAY_ARGS=()
declare -A OVERLAY_DONE=()
for spec in "${OVERLAY_FILES[@]+"${OVERLAY_FILES[@]}"}"; do
  src="${spec%%:*}" rel="${spec#*:}"
  [[ -f "$src" ]] || die "overlay source not found: $src"
  rel_dir="$(dirname "$rel")"
  if [[ -z "${OVERLAY_DONE[$rel_dir]:-}" ]]; then
    OVERLAY_DONE[$rel_dir]=1
    OVERLAY_ARGS+=(--tmpfs "/home/sandbox/game/$rel_dir")
    for f in "$GAME_DIR/$rel_dir"/*; do
      [[ -e "$f" ]] && OVERLAY_ARGS+=(--ro-bind "$f" "/home/sandbox/game/$rel_dir/$(basename "$f")")
    done
  fi
  OVERLAY_ARGS+=(--ro-bind "$src" "/home/sandbox/game/$rel")
done

GPU_ARGS=(--dev-bind-try /dev/dri /dev/dri)
for dev in /dev/nvidia0 /dev/nvidiactl /dev/nvidia-modeset /dev/nvidia-uvm /dev/nvidia-uvm-tools; do
  GPU_ARGS+=(--dev-bind-try "$dev" "$dev")
done

echo "Game:     $NAME ($GAME_DIR/$EXE, read-only)"
echo "AppID:    $APPID"
echo "Sandbox:  $SANDBOX_HOME"
echo "Proton:   $PROTON_DIR"
if [[ ${#SECCOMP_ARGS[@]} -gt 0 ]]; then echo "Seccomp:  $SECCOMP_BPF"; else echo "Seccomp:  off"; fi
echo

# /sys/devices/system/cpu matters: without it Wine can't count the CPU cores,
# and engines that size their threads from that (Unreal) can crash in game.
# --clearenv matters: a launcher like Steam passes LD_LIBRARY_PATH,
# VK_ICD_FILENAMES and similar that point at paths the sandbox can't see,
# which breaks Vulkan. PROTON_USE_XALIA=0 avoids an accessibility helper
# that crashes without a session bus.
exec bwrap \
  "${SECCOMP_ARGS[@]}" \
  --unshare-all \
  --unshare-net \
  --die-with-parent \
  --new-session \
  --proc /proc \
  --dev /dev \
  --ro-bind-try /sys/devices/system/cpu /sys/devices/system/cpu \
  --ro-bind-try /sys/class/drm /sys/class/drm \
  --ro-bind-try /sys/bus/pci /sys/bus/pci \
  "${GPU_ARGS[@]}" \
  --ro-bind "$HOSTFS/usr" /usr \
  --symlink /usr/bin /bin \
  --symlink /usr/sbin /sbin \
  --symlink /usr/lib /lib \
  --symlink /usr/lib64 /lib64 \
  --ro-bind-try "$HOSTFS/etc/fonts" /etc/fonts \
  --ro-bind-try "$HOSTFS/etc/ld.so.cache" /etc/ld.so.cache \
  --ro-bind-try "$HOSTFS/etc/alternatives" /etc/alternatives \
  --ro-bind "$PROTON_DIR" /opt/proton \
  --bind "$SANDBOX_HOME" /home/sandbox \
  --ro-bind "$GAME_DIR" /home/sandbox/game \
  "${OVERLAY_ARGS[@]}" \
  --tmpfs /tmp \
  --tmpfs /dev/shm \
  --ro-bind-try /tmp/.X11-unix /tmp/.X11-unix \
  --ro-bind-try "$XAUTHORITY" "$XAUTHORITY" \
  --bind-try "$RUNTIME_DIR/pipewire-0" "$RUNTIME_DIR/pipewire-0" \
  --bind-try "$RUNTIME_DIR/pulse" "$RUNTIME_DIR/pulse" \
  --bind-try "$WAYLAND_SOCKET" "$WAYLAND_SOCKET" \
  --clearenv \
  --setenv HOME /home/sandbox \
  --setenv PATH /usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
  --setenv STEAM_COMPAT_DATA_PATH "/home/sandbox/.proton-compatdata/$APPID" \
  --setenv STEAM_COMPAT_CLIENT_INSTALL_PATH /home/sandbox \
  --setenv STEAM_COMPAT_INSTALL_PATH /home/sandbox/game \
  --setenv SteamAppId "$APPID" \
  --setenv SteamGameId "$APPID" \
  --setenv DISPLAY "$DISPLAY" \
  --setenv XAUTHORITY "$XAUTHORITY" \
  --setenv XDG_RUNTIME_DIR "$RUNTIME_DIR" \
  --setenv PULSE_SERVER "$RUNTIME_DIR/pulse/native" \
  --setenv DXVK_STATE_CACHE_PATH /home/sandbox/.dxvk-cache \
  --setenv PROTON_USE_XALIA 0 \
  "${EXTRA_SETENV_ARGS[@]}" \
  --chdir /home/sandbox/game \
  -- \
  "${LAUNCH_CMD[@]}"
