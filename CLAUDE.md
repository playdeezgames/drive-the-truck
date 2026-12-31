# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project

**Drive the Truck** (working name) is a browser game: drive a loaded truck 400 miles down an empty
wireframe highway in real time and back in to the dock. The third of the box games, after Boxes in Boxes and
Load the Truck. Odin compiled to `js_wasm32`. Started December 10, 2026. `DESIGN.md` separates the user's
decisions from provisional choices; record any new rule there with the date. It is boring on purpose: do
not add events, traffic, hazards or a way to skip the drive.

## Layout

- `game/`: rules and state (speed, lanes, the dock, save values) and the road's closed-form curves, hills
  and overpass spots. No JS, no `core:os`. `game_test.odin` is `#+build !js`, including a whole 400-mile
  trip driven at 65. The last stretch is a flat yard: `dist` past `TRIP` is metres in reverse, `DONE` is the dock, and
  `yard_pose` gives the tractor and trailer anywhere in it.
- `src/web/main.odin` (`#+build js`): the renderer (road sampled every 3 m relative to the camera, filled
  ground strips far to near, roadside objects, the cab and gauges) and the exports; imports `dtt:game`
  through `-collection:dtt=.`.
- `web/index.html`: the canvas shim (shapes, m5x7 text, `SOUNDS` ordered like `game.Sound`, the engine
  drone, `localStorage` under `drive-the-truck`), key, pointer and gamepad input mapped to `game.Command`,
  footer back links. No LootLocker feedback link yet.

## Build and run

```bash
tools/test.sh
tools/build.sh      # --size for shipping
python3 -m http.server -d build/web 8064
```

The browser pane throttles frames between tool calls; `memory.exports.qa_advance(secs)` steps the game and
draws, and `memory.exports.qa_jump(metres_left)` moves the truck that far short of where it stops to
back in (negative: that far into backing).

## External resources

- **Vault:** `/home/yermom/git/bok-of-splorr/splorr` (read `Home.md` first for the standing rules, then
  `Tech/Odin wasm recipe.md`, `Tech/Release standard.md`, `Gotchas.md`). This game's note is
  `Games/Drive the Truck.md`.

## Release and safety rules (from the vault's `Home.md`)

- Never `git push` or ship unless the user says so ("push" means `git push`; "ship" means itch.io).
- GitHub Pages: the repo is public (https://github.com/playdeezgames/drive-the-truck) and Pages serves `main`
  `/docs` at https://playdeezgames.github.io/drive-the-truck/ (since December 10, 2026). To update it, run
  `tools/pages.sh`, commit `docs/`, and push only when the user says push.
- itch.io: no page yet; the first release is booked in Coxswain (76) for January 6, 2027. `tools/ship.sh` (TARGET `thegrumpygamedev/drive-the-truck:html`)
  and the `shippit.sh` wrapper push only with `--push`, only on the user's "ship", after `ship_today` in
  Coxswain.
