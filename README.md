<img src="icon.png" alt="Shatterworks icon" width="160">

# Shatterworks

**Realistic vehicle break-apart for Stormworks: Build and Rescue, by NC**

Crash a vehicle, or hit it with a weapon, and it comes apart block by block. How much breaks depends on how hard you hit and where. Anything that depended on a lost block (power, logic, fluids) stops working.

> **You need two things:** the Shatterworks addon from the Steam Workshop, and the helper program `Shatterworks.exe` from this page. The addon cannot break vehicles without the helper.

## Install

1. Subscribe to **Shatterworks** on the Steam Workshop.
2. Download `Shatterworks.exe` from the [latest release](../../releases/latest).
3. Run `Shatterworks.exe` and keep its window open while you play.
4. Create a new world in Stormworks and enable the **Shatterworks** addon.
5. Type `?shw status` in the game chat. It should say that the helper program is **ACTIVE**. (If the game asks for a pairing code, type the one shown in the helper window: `?shw pair ABCD-EFGH`.)
6. Spawn a vehicle from the workbench and crash it.

Start the helper before you spawn a vehicle. If you restart the helper, spawn your vehicles again.

Addon 1.2 and later need `Shatterworks.exe` 1.1 or newer. If you used an older version, close it and download the new one.

## Features

- Whole blocks break off; no block is cut in half
- Large hulls can split into sections
- Weapons break off the blocks around the hit, on the hull and on turrets; repeated hits on the same spot break more, so armour can be worn down
- Adjustable weapon damage, from off to extra strong for heavily armoured vehicles
- Debris, smoke and fire, depending on the crash and on the fuel or batteries on board
- Switches, levers, keypads and existing damage normally keep their values on the wreck (see [Known limits](#known-limits))
- Very hard crashes cut the electrical power of the wreck, so motorised pivots do not keep spinning it
- Optional NPC passengers: depending on the crash, they can be thrown out, injured or killed
- Works with vehicles you build and save yourself
- Your original vehicle files are never changed

## Commands

| Command | What it does | Default |
|---|---|---|
| `?shw help` | Lists all commands, one per line | |
| `?shw status` | Shows the version, whether the helper program is active, and the current settings | |
| `?shw npc full/half/<number>/clear` | Puts NPCs in all empty seats, in up to half of the seats or in that many random seats, or removes them | |
| `?shw message show/hide` | Shows or hides the texts after a crash | show |
| `?shw threshold <m/s>` | Impact speed at which vehicles start to break | 4 |
| `?shw power <0.2-4>` | How much breaks | 2 |
| `?shw weapons <0-5>` | How strongly weapons break vehicles (0 = off, 3-5 for heavy armour) | 1 |
| `?shw scatter <0-3>` | How far pieces are thrown | 1 |
| `?shw debris <0-5>` | Amount of small debris | 5 |
| `?shw fire <0-3>` | How easily fires start | 3 |
| `?shw auto on/off` | Break vehicles automatically in a crash | on |
| `?shw explode <force>` | Breaks a vehicle on command, for example `?shw explode 30` | |
| `?shw spawn <vehicle>` | Spawns a saved vehicle | |
| `?shw drop <vehicle> <meters>` | Drops a saved vehicle from a height | |
| `?shw clear` | Removes the pieces, the vehicles spawned by the addon, the NPCs **and the hidden original vehicle** | |
| `?shw pair <code>` | Connects to the helper by hand, only if the game asks for it | |

## What the helper program does

- It reads your saved vehicles and the game's block definitions, and works out which blocks break off.
- When a vehicle breaks, it reads the state file the game writes for that vehicle, so that levers can keep their position. It never changes that file.
- It writes temporary vehicle files into the addon's own `dump` folder (or `data\shatterworks_temp`) and deletes them again. Only if the game cannot read that folder does it use the `vehicles` folder.
- It only accepts connections from your own computer (`127.0.0.1:8734`) and does not connect to the internet.
- It does not need administrator rights.

### Your files are safe

The helper never overwrites a file, and it only deletes a file whose name, size and content all match one that it created itself:

- Every temporary file gets a name with a random session ID, such as `_shw_3f9c…_12_kaza.xml`, and is created only if no file with that name exists.
- Once the file has been created, its name, size and SHA-256 are written to a small log in `data\shatterworks_sessions`. Before deleting a file, the helper checks all of them again. If anything differs, the file is left alone.
- If the helper is closed unexpectedly, the next start reads that log and removes only the files that pass the same check. A file that was only half written, or that could not be logged, is left in place. If the log cannot be written, the helper window says so.

Versions before 1.1 deleted everything named `_kopma_*.xml*`. If such files are left from an old version, the new one does not touch them; you can delete them yourself.

### The local connection

Each time it starts, the helper makes a new random session key. Every request that does any work must carry it, so the key is part of the requests that the addon sends over the local connection on your own computer; only the two requests used to connect work without it. Normally the addon first gets the key from a short-lived temporary vehicle file, and the helper does not send it as a reply. If that fails and you type `?shw pair` with the code from the helper window, the helper answers the correct code with the key, over the same local connection; the number of tries is limited. Requests from web browsers are refused, all input is checked, and the number of requests is limited.

What this does **not** protect against: a program that already runs under your own Windows account can read your files, including that key file, and could change your vehicles without this helper. No local key can prevent that. The game's addon interface has no encrypted connection or secret storage.

Windows may show a warning because the program is not signed. You can compare your download with the SHA-256 value in `Shatterworks.exe.sha256.txt`:

```powershell
Get-FileHash .\Shatterworks.exe
```

## Known limits

- Windows only
- Tested in single player; multiplayer and dedicated servers have not been tested
- Vehicles with more than 25,000 blocks or more than 60 separate parts are not supported
- Wheel and pivot joints do not break
- Levers go back to their starting position when an attached extra part breaks together with the main vehicle, or when the game does not write the vehicle's state file in time. At most 200 switched-on buttons are carried over.
- Engine speed, seat control axes and microcontroller memory reset after a break, so a running engine may have to be started again
- Weapon damage was measured in the game with the machine gun, light autocannon and rocket launcher; the largest cannons and warheads are still estimates
- The first hit on a turret or other separately moving part does not count; breaking starts with the next one. Light bullets do not count on such parts while the vehicle is moving.
- Pieces that have already broken off do not break again
- Some small pieces can still sink into the ground; most of them are brought back or removed automatically
- Many seated NPCs lower the frame rate. The game itself causes this; use a smaller number if it slows down
- The power cut may not work if infinite batteries are turned on in the world settings (not tested)
- After `?reload_scripts`, spawn your vehicles again

## Troubleshooting

- **"Could not reach the helper program"**: start `Shatterworks.exe`, then type `?shw status`.
- **"Stormworks was not found"**: paste the game's install folder into the helper window when it asks.
- **"Could not open port 8734"**: the helper is already running in another window.
- **"This version of the addon needs Shatterworks.exe 1.1 or newer"**: your helper is outdated. Close it and download the [latest release](../../releases/latest).
- **"The Shatterworks addon is an old version"**: let Steam update the addon, then create a new world.
- **"Could not connect to the helper automatically"**: type the pairing code from the helper window: `?shw pair ABCD-EFGH`.

## Source code

Everything is in the [`source`](source) folder. The code comments are in Turkish.

| File | What it is |
|---|---|
| `source/kopma_yardimci.py` | The helper program (Python 3.10, standard library only). `Shatterworks.exe` 1.1 is built from this file. |
| `source/eklenti/script.lua` | The Stormworks addon. The Workshop version is the same code without comments. |
| `source/paketle.py` | Builds the addon folder and the `.exe` |
| `source/sinama/guvenlik.py` | Security tests: file safety and the local connection. They only use temporary folders. |

To run the helper from source instead of using the `.exe`, install Python and run:

```powershell
py source\kopma_yardimci.py
```

To build the `.exe` yourself, install PyInstaller and run this in the `source` folder:

```powershell
py paketle.py python build
```

## License

Copyright (c) 2026 NC. Shatterworks is free software under the [GNU General Public License v3](LICENSE). You may use, change and share it. If you share a changed version, keep the copyright notice, say that you changed it, and publish its source code under the same license.

`Shatterworks.exe` also contains the Python runtime, which has its own licenses. See [THIRD_PARTY_LICENSES.txt](THIRD_PARTY_LICENSES.txt).

Shatterworks is an unofficial fan-made mod and is not affiliated with the developers of Stormworks.
