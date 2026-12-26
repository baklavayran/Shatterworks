<img src="icon.png" alt="Shatterworks icon" width="160">

# Shatterworks

**Realistic vehicle break-apart for Stormworks: Build and Rescue, by NC**

Crash a vehicle and it comes apart block by block. How much breaks depends on how hard you hit and where. Anything that depended on a lost block (power, logic, fluids) stops working.

> **You need two things:** the Shatterworks addon from the Steam Workshop, and the helper program `Shatterworks.exe` from this page. The addon cannot break vehicles without the helper.

## Install

1. Subscribe to **Shatterworks** on the Steam Workshop.
2. Download `Shatterworks.exe` from the [latest release](../../releases/latest).
3. Run `Shatterworks.exe` and keep its window open while you play.
4. Create a new world in Stormworks and enable the **Shatterworks** addon.
5. Type `?shw status` in the game chat. It should say that the helper is connected.
6. Spawn a vehicle from the workbench and crash it.

Start the helper before you spawn a vehicle. If you restart the helper, spawn your vehicles again.

## Features

- Whole blocks break off; no block is cut in half
- Large hulls can split into sections
- Debris, smoke and fire, depending on the crash and on the fuel or batteries on board
- Switches and existing damage carry over to the pieces
- Works with vehicles you build and save yourself
- Your original vehicle files are never changed

## Commands

| Command | What it does | Default |
|---|---|---|
| `?shw status` | Shows the connection and the current settings | |
| `?shw threshold <m/s>` | Impact speed at which vehicles start to break | 4 |
| `?shw power <0.2-4>` | How much breaks | 2 |
| `?shw scatter <0-3>` | How far pieces are thrown | 1 |
| `?shw debris <0-5>` | Amount of small debris | 5 |
| `?shw fire <0-3>` | How easily fires start | 3 |
| `?shw auto on/off` | Break vehicles automatically in a crash | on |
| `?shw explode <force>` | Breaks a vehicle on command, for example `?shw explode 30` | |
| `?shw spawn <vehicle>` | Spawns a saved vehicle | |
| `?shw drop <vehicle> <meters>` | Drops a saved vehicle from a height | |
| `?shw clear` | Removes the pieces **and the hidden original vehicle** | |

## What the helper program does

- It reads your saved vehicles and the game's block definitions, and works out which blocks break off.
- It writes temporary vehicle files whose names start with `_kopma_`, and deletes them again.
- It only accepts connections from your own computer (`127.0.0.1:8734`) and does not connect to the internet.

Windows may show a warning because the program is not signed. You can compare your download with the SHA-256 value in `Shatterworks.exe.sha256.txt`:

```powershell
Get-FileHash .\Shatterworks.exe
```

## Known limits

- Windows only
- Tested in single player; multiplayer and dedicated servers have not been tested
- Vehicles with more than 25,000 blocks or more than 60 separate parts are not supported
- Wheel and pivot joints do not break
- Levers, keypads, engine speed and microcontroller memory reset after a break
- After `?reload_scripts`, spawn your vehicles again

## Troubleshooting

- **"Could not reach the helper program"**: start `Shatterworks.exe`, then type `?shw status`.
- **"Stormworks was not found"**: paste the game's install folder into the helper window when it asks.
- **"Could not open port 8734"**: the helper is already running in another window.

## License

Copyright (c) 2026 NC. All rights reserved. Free to use; do not reupload, redistribute or publish modified copies without permission. See [LICENSE](LICENSE).

Shatterworks is an unofficial fan-made mod and is not affiliated with the developers of Stormworks.
