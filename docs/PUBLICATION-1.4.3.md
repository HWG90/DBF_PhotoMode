# War Journalist 1.4.3 publication record

Published 13 December 2026 from Linux for Steam game build 27243501 (game update 8.0.1). The Lua 5.1 (FFI-free) package for Boot Mod Loader and Chef Shared Loader 1.4.0 or newer. Handed over by the 8.0.1 port session ("push everything and hand releases to the release sessions"); the coordinating session confirmed the release is the Lua 5.1 line only (the Proton/LuaJIT line `indev/wj-proton-no-pin` and `WJ-LuaJIT` were left alone). The user's go-ahead: "Publish all".

## Source and package

- Release commit `36d07d0` on `main`, annotated tag `v1.4.3`. `main` moved by fast-forward from `c9a0540` over `255173b`, the merge of `indev/wj-bml-27243501` `7a7a97b` (1.4.3-dev.1): WJL helper 1.3.5 (`13aaf560…`) without the exe/game.dll SHA-256 lock, render contract regenerated from 27243501 (render config unchanged, `589e1f95…`).
- `War-Journalist-1.4.3.zip`, SHA-256 `7d3a9683984e77b061fc8b81a031506108ea899eb3c1904c53aac6db153fd349`, 2,037,137 bytes. Built from the clean release worktree with `tools/build_package.py --release`, checked with `tools/test_package.py --zip … --release`.
  - Add-on `mods/goose/war_journalist`: SHA-256 `021e1d58…`, 95 modules, build label `20261213.1733-36d07d0`, release mode. Assets: the 1.3.0 bytes, as in 1.4.2.
  - Superseded builds (not published): `519815f` / `9ad3f591…` (before the Lua 5.1 wording) and a `36d07d0+` build made with an untracked file in the tree, both in `dist/review/superseded-519815f/`.

## Tests

- Isolated Lua 5.1 fixtures (`test_steam_port`): passed; 1 skip (LLL reference fixture: submodule not checked out). DBF-MCM fixtures ran.
- Package proofs (`test_package --release`, `--zip`): Chef sandboxes, Boot Mod Loader 0.13.4 start-up, size cap, dev reload absent.
- Live, development lineage on 27243501, Boot Mod Loader 0.13.4, Lua5.1 profile (Proton), harness session 22, 2026-12-12 18:45–19:38: dev.1 `7a7a97b` (same code and helper as the release apart from release mode and the build label). Log: "WJL helper ready", Photo Mode opened and closed, `Subject discovery: … listed 108 nodes x1`, Freeze skeleton captured, game fonts and blur. Title screen only: that profile has no harness agent to leave it.
- Not run in game before publishing: the exact release ZIP; ship or mission with the Lua 5.1 build; Chef on 27243501; native Windows. The harness final pass 7 (ship + mission, `photo_mode_open_close` pass) ran the Proton/LuaJIT War Journalist, not this package.

## Destinations

| Site | State |
|---|---|
| GitHub | https://github.com/HWG90/DBF_PhotoMode/releases/tag/v1.4.3, Latest. Assets: the ZIP and `SHA256SUMS.txt`; API digests and a fresh download match. Notes: `docs/RELEASE-1.4.3.md`. |
| Nexus 17248 | File 77159, "War Journalist 1.4.3 - Boot Mod Loader and Chef", version 1.4.3, uploaded as an update of the 1.4.2 file (76320) with "Archive existing file" and "Update mod version"; changelog added. Short description and NEW IN 1.4.3 block spliced; header version line, notes link, version paragraph and install line changed; the user's own header lines kept; 8 photos before and after. Virus scan in progress at 12:53. The session had expired; the user signed in. |
| Ayaka 4948 | Version 1.4.3, update https://ayakamods.com/mods/war-journalist-helldivers-2-photo-mode.4948/update/9997/ ("1.4.3 — Game update 8.0.1"), download URL the GitHub v1.4.3 release. Overview: title line, NEW IN block, notes link, version and install lines changed; 6 description images (9 in the rendered body) before and after. Tag line: "1.4.3 (Lua 5.1): works with game update 8.0.1. The helper starts again on Boot Mod Loader." |
| Discord | Thread title "🪿War Journalist 1.4.3 — Game Update 8.0.1" (was "… 1.4.2 — Game Update 8.0.0"); starter replaced (1,592 characters), its image kept. No announcement, no mentions. |

Copy follows the user's rules: one download first, Chef section, "Developed on Linux via Proton.", no "not tested" lines, and "Lua 5.1 version" on every page. Proof screenshots: `dist/releases/1.4.3/NEXUS-PUBLISHED.jpg`, `AYAKA-PUBLISHED.jpg`, `DISCORD-PUBLISHED.jpg` (not committed). Page copy: `dist/releases/1.4.3/copy/`. Published through Chromium with Claude in Chrome.

## Local Arsenal

Release files unpacked to `~/.config/hd2arsenal/mods/War-Journalist-1.4.3`, all 18 `FILES-SHA256.txt` lines verified. The library record of `7020a1c8` (path, label "War Journalist 1.4.3", the release description, luaPaths, version) was switched from `War-Journalist-1.4.3-dev.1-27243501` to that folder, editing the record as text. Backup: `repair-backups/hd2a_data-before-wj-1.4.3-release-20261213-124651.json`. The dev.1 folder stays as rollback. It reaches the game on the next Deploy of profile Lua5.1.

## Pending

- Nexus virus scan result.
- A cold start of the exact ZIP on Boot Mod Loader; Chef on 27243501; native Windows reports.
