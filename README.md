# Project Zomboid graphics fix for Snapdragon PCs

If you play Project Zomboid on a Windows on Arm PC with a Snapdragon X processor (a Surface Laptop 7 or
another Copilot+ PC, for example), the world may render as garbage: sprite sheets where the map should be,
black patches, red and white checkerboards, or a freeze at "Click to start" / "Press to play". This script
fixes that.

I tested it on a Surface Laptop 7 (Snapdragon X Elite, Adreno X1-85) with Project Zomboid build 42.

## Why it happens

Snapdragon PCs have no native OpenGL driver, so Windows translates the game's OpenGL calls into Direct3D 12.
On that path, texture creation starts failing once the game uses about 4 GB of graphics memory. Project
Zomboid needs more than that while it loads the world, and each texture that fails to load shows up as
corrupted graphics.

The fix swaps in a different OpenGL: Mesa's zink driver, built for Windows by the
[mesa-dist-win](https://github.com/pal1000/mesa-dist-win) project. Zink runs OpenGL on Qualcomm's own
Vulkan driver, which doesn't have the 4 GB problem.

## What the script changes

It copies two files from the official mesa-dist-win release, `opengl32.dll` and `libgallium_wgl.dll`, into
the game folder. Before using them it checks the download against fixed SHA256 hashes. It doesn't touch
system files, the registry or any global setting.

You also add one line to the game's Launch Options in Steam yourself (step 4 below).

## Requirements

- Windows 11 on Arm with a Snapdragon (Qualcomm Adreno) GPU.
- Project Zomboid from Steam.
- An internet connection while installing, because the script downloads Mesa from GitHub.

Current graphics drivers help, so check Windows Update and your PC maker's or Qualcomm's driver page.

## Install

1. Close Project Zomboid.
2. Download `PZ-Snapdragon-Fix.ps1`, right-click it, choose Properties, tick Unblock and click OK.
3. Open PowerShell in the folder with the script and run:
   ```
   powershell -ExecutionPolicy Bypass -File .\PZ-Snapdragon-Fix.ps1
   ```
   The script finds the game through Steam. If the game is installed somewhere it can't find, add
   `-GameDir "D:\path\to\ProjectZomboid"`.
4. In Steam, open Project Zomboid's Properties (the gear icon) and paste this line into Launch Options.
   The script has already copied it to your clipboard.
   ```
   cmd /c "set GALLIUM_DRIVER=zink&& set mesa_glthread=true&& %command%"
   ```
   A command window will flash for a moment when the game starts.
5. Start the game from Steam.

If you skip step 4, the game won't use the fix and may look wrong or run slowly.

## Checking, undoing and reinstalling

To see whether the fix is installed:
```
powershell -ExecutionPolicy Bypass -File .\PZ-Snapdragon-Fix.ps1 -Action Status
```

To remove it, run the command below and then clear the Launch Options in Steam. Uninstall only deletes
files that match the ones the script installed.
```
powershell -ExecutionPolicy Bypass -File .\PZ-Snapdragon-Fix.ps1 -Action Uninstall
```

A game update or "Verify integrity of game files" in Steam can remove the two files. If that happens, run
the install command again.

## Known issues

The first few minutes are choppy while Mesa compiles and caches shaders. It gets smoother as you play and
in later sessions. The game and Mesa both run under Windows' x64 emulation, so frame rates will be lower
than on a PC with an Intel or AMD processor.

Other games are not affected: the files are in the Project Zomboid folder, and the setting is in its
Launch Options.

## Credits and licenses

- Mesa is MIT-licensed and made by the Mesa project. The Windows builds come from
  [pal1000/mesa-dist-win](https://github.com/pal1000/mesa-dist-win), version 26.3.1. The script
  downloads them from that project's GitHub releases rather than bundling them.
- The fix itself was found and shared by u/SenatorOfBiscuits in the Reddit post
  [Instructions for ARM64 users (Snapdragon, Win11)](https://www.reddit.com/r/projectzomboid/comments/1yas0y2/instructions_for_arm64_users_snapdragon_win11/)
  on r/projectzomboid: using mesa-dist-win's x64 `opengl32.dll` and `libgallium_wgl.dll` with
  `GALLIUM_DRIVER=zink` and `mesa_glthread=true`, and starting the game through Steam's Launch Options.
  All credit for the method goes to u/SenatorOfBiscuits; this script only automates their steps.
- This script and README: MIT license, copyright (c) 2026 the PZ-Snapdragon-Fix contributors. See `LICENSE` in the
  repository.
