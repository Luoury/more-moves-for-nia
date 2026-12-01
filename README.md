# More Moves for Nia

Added four new moves to Nia to make her even cuter! A move wheel for **nophenia** — hold `~`, point at a move, release.

# Installation

## Mod manager (recommended)

Download the [nophenia mod manager](https://github.com/wojtas3422/nophenia-mod-manager/releases/latest) and install `MoreMovesForNia.zip` from there.

## Manual

1. Install [godot-mod-loader](https://github.com/GodotModding/godot-mod-loader/releases/latest).
2. Drop `MoreMovesForNia.zip` into `<game folder>/mods/`.
3. Launch the game — `modloader.log` should show `More Moves for Nia ready (moves=7)`.

# Moves

| Move | Animation |
|---|---|
| DUCK SIT | `duck_sit` |
| V SIT | `v_sit` |
| CHAIR SIT | `chair_sit` |
| HI EVERY NIA | `hi_everynia` |
| SIT | vanilla sit |
| SMILE | vanilla smile |
| STAND | back to normal |

# Usage

Hold `~` (the key left of `1`) for a moment — a translucent wheel opens around the cursor. Point at a move with the mouse or the right stick, then release to play it. Releasing with no move selected just closes the wheel. The vanilla `1` sit still works as before.

# Multiplayer

Moves travel as one extra chat message (`DO:MOVENIA:<move>`). The move is only a state name, and it is applied to that one body only:

- Both of you have the mod — each body plays its owner's own move, so you see their duck sit and they see yours.
- They don't have the mod — their client does not know the state, so their copy of you simply keeps standing. Nothing breaks, nobody gets frozen, and everyone keeps walking.
- Nothing is ever applied to the local player by a remote message, so your own pose is only ever what you picked.
- An older version of this mod without that clip also just stands still instead of guessing.
