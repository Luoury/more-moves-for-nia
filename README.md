# More Moves for Nia

Added four （even more!!!） new moves to Nia to make her even cuter!

A move wheel for **nophenia**. Hold `~`, point at a move, release.

## Moves

| Move | Animation |
|---|---|
| DUCK SIT | `duck_sit` |
| V SIT | `v_sit` |
| CHAIR SIT | `chair_sit` |
| HI EVERY NIA | `hi_everynia` |
| SIT | vanilla sit |
| SMILE | vanilla smile |
| STAND | back to normal |

## How to use

Hold `~` (the key left of `1`) for a moment — a translucent wheel opens around the cursor.
Point at a move with the mouse or the right stick, then release to play it. Releasing with no
move selected just closes the wheel. The vanilla `1` sit still works as before, so you can ignore
the wheel entirely if you only want the base game.

## Install

**With the mod manager (recommended)** — get it here: https://github.com/wojtas3422/nophenia-mod-manager/releases/latest — add `MoreMovesForNia.zip`, enable it, done.

**With godot-mod-loader** — grab it here: https://github.com/GodotModding/godot-mod-loader/releases/latest — then drop `MoreMovesForNia.zip` into `<game folder>/mods/`.
The loader unpacks it to `mods-unpacked/nianiania-MoreMovesForNia/` on start. Look for this line
in `modloader.log`:

```
More Moves for Nia ready (moves=7)
```

**Without any loader** — unpack the zip's `mods-unpacked/nianiania-MoreMovesForNia/` folder next to
`nophenia.exe`, then add the autoload entries to `override.cfg` (the game reads it at startup) and
run the mod's `mod_main.gd` as a node yourself. This is the manual path and it is fiddly; the
loader is what this mod is built and tested against.

## Multiplayer

Moves are played by swapping the clip inside an existing game state, so the state name sent to
other players never changes. Someone without this mod still sees a normal sit (or a normal smile)
instead of a frozen character.

## Notes

- Requires the Godot 4.7.2 build of the game.
- If a clip file is missing, that move falls back to the vanilla animation and logs why.
