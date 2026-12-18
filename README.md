# proton-bwrap-sandbox

Run Windows games on Linux with Proton inside a [bubblewrap](https://github.com/containers/bubblewrap) sandbox. Useful for games you don't fully trust, such as a download from outside a store, an old installer, or a mod pack with its own .exe.

Inside the sandbox the game:

- **has no network at all.** There is no network device, so nothing can connect out, whatever the .exe tries.
- **can't see your home folder.** Each game gets its own empty home and its own Wine prefix. SSH keys, browser profiles, documents and other games' saves are not there.
- **can't change its own files.** The game folder is mounted read-only, so nothing can be planted in it for next time.
- **can't use a set of kernel calls** that games never need but sandbox escapes do (mounting filesystems, loading kernel modules, new namespaces and more). See [make-seccomp.py](make-seccomp.py).

It still gets the GPU, sound and the display, so games run at normal speed.

## Tested

Each check ran inside the sandbox with GE-Proton 11-19 on Ubuntu with GNOME (Wayland):

| Check | Result |
| --- | --- |
| `dir` of the real home folder | File not found |
| `ping 1.1.1.1` | 100% loss, transmit failed |
| Write a file into the game folder | Access denied, nothing written |
| `Seccomp:` in `/proc/<pid>/status` of Proton | `2` (filter active) |
| Real games (earlier version of this script, same isolation) | Disco Elysium played from the Steam library; Until Dawn (2024) starts and loads Direct3D 12 |

## Setup

1. Install bubblewrap: `sudo apt install bubblewrap` (Fedora/Arch: `bubblewrap`).
2. Get a Proton build. [GE-Proton](https://github.com/GloriousEggroll/proton-ge-custom) works well: unpack it into `~/.steam/root/compatibilitytools.d/`. The folder you pass to the script is the one that contains the `proton` file.
3. Build the seccomp filter (optional, recommended):
   ```bash
   sudo apt install python3-seccomp      # or: pip install pyseccomp
   ./make-seccomp.py                     # writes seccomp-game.bpf next to the script
   ```
4. Optional: install [MangoHud](https://github.com/flightlessmango/MangoHud) for an FPS overlay. The script uses it if it finds it (`--no-mangohud` turns it off).

## Running a game

```bash
./run-game-sandboxed.sh \
  --proton-dir ~/.steam/root/compatibilitytools.d/GE-Proton10-25 \
  --game-dir "/path/to/My Game" \
  --exe MyGame.exe
```

The first start takes a minute while Proton creates the Wine prefix. Later starts are quick.

Useful options (`--help` lists them all):

| Option | Use |
| --- | --- |
| `--appid N` | If the game is also on Steam, pass its real AppID so Proton applies its game fixes. |
| `--name SLUG` | Name of the game's sandbox folder. Defaults to the game folder's name. |
| `--env NAME=...` | Set an environment variable inside the sandbox, for example `--env WINEDEBUG=+loaddll` to see which DLLs a game loads. |
| `--overlay-file SRC:REL` | Add one file into the read-only game folder, for example a fix DLL. |
| `-- ARGS` | Anything after `--` is passed to the game. |

### Installers and redistributables

Some downloads ship a `_CommonRedist` folder (Visual C++, OpenAL and similar) that has to be installed into the prefix first. Run each installer through the same script, pointing `--game-dir` at that folder and keeping the same `--name`, so they land in the game's prefix:

```bash
./run-game-sandboxed.sh --proton-dir ... --game-dir "/path/to/My Game/_CommonRedist" \
  --exe vcredist_x64.exe --name my-game -- /quiet /norestart
```

Skip `dxwebsetup.exe`: it needs the internet, and Proton already provides DirectX.

## Adding it to the Steam library

1. Copy [examples/my-game.sh](examples/my-game.sh), fill in your paths and make it executable (`chmod +x`).
2. In Steam: **Games > Add a Non-Steam Game to My Library > Browse**, set the file type to all files, and pick your script.
3. Right-click the new entry > **Properties**:
   - turn off **Enable the Steam Overlay while in-game**. The overlay does not work inside the sandbox.
   - leave **Compatibility** off. The script starts Proton itself, so Steam must run it as a normal Linux program.
4. Optional: set artwork from the entry's right-click menu (**Manage > Set custom artwork**).

Now **Play** starts the game in the sandbox.

**Steam from the Snap store:** that Steam runs inside its own confinement, where `/usr` is a minimal copy without your Vulkan drivers. The script detects this and uses the real system through snapd's `/var/lib/snapd/hostfs`. It also clears all environment variables Steam passes on (`--clearenv`), because some of them point to paths the sandbox can't see and stop Vulkan from starting.

## Playing in a window

Most games have a **Display mode** or **Window mode** setting: pick Windowed or Borderless. Some games also switch with **Alt+Enter**. If a game has neither, start it with its own command-line flag after `--`, for example `-- -windowed` for Unreal Engine games.

## Where your saves are

Everything the game writes goes into its sandbox folder:

```
~/.local/share/proton-sandbox/<name>/home/
```

Saves are usually under `home/.proton-compatdata/<appid>/pfx/drive_c/users/steamuser/`. Back that folder up before you delete a sandbox. Set `PROTON_SANDBOX_ROOT` to keep sandboxes somewhere else.

## Achievement trackers

The sandbox has no network and no Steam client, so a tracker can only read what a game writes inside its own prefix, from outside the sandbox. If your tracker can watch extra Wine/Proton prefixes, give it the sandbox root:

```
~/.local/share/proton-sandbox
```

It should look for `<name>/home/.proton-compatdata/<appid>/pfx/drive_c` below it. Nothing needs to change in the sandbox, and it stays closed: the tracker reads, the game cannot reach the tracker. A game that writes no achievement file has nothing to show.

## Updates

- **2026-12-18:** the CPU topology (`/sys/devices/system/cpu`) is now visible inside the sandbox. Before this, Wine saw no CPU cores, which could crash games a few minutes in. Update if you use an older copy.

## What this does not protect against

Be honest with yourself about these:

- **The display.** The game connects to Xwayland. An X11 program can read the content and keystrokes of other X11 windows. Native Wayland apps are safe from this, but older apps running through Xwayland are not.
- **Sound includes the microphone.** The PipeWire/PulseAudio socket allows recording as well as playback.
- **Same user, same kernel.** The sandbox uses Linux namespaces, not a virtual machine. A kernel or GPU-driver exploit could still escape. The seccomp filter makes that harder but cannot rule it out.
- **Known malware.** If you have reason to think a file is malicious, don't run it at all, sandbox or not.

## Related

- [libscepad-runtime-missing-fix](https://github.com/prefixwright/libscepad-runtime-missing-fix): fix for "The libScePad runtime is missing" in Sony PC ports. Its script works on the prefixes this sandbox creates.

## License

MIT. See [LICENSE](LICENSE).
