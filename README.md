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

Moves are played by swapping the clip inside an existing game state, so the state name sent to other players never changes — someone without this mod still sees a normal sit (or a normal smile) instead of a frozen character.
