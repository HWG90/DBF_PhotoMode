# War Journalist 1.4.3 release protocol

Status: patch release of the Lua 5.1 (FFI-free) one-package line (Boot Mod Loader and Chef Shared Loader) for Steam game build 27243501 (game update 8.0.1). Handed over by the 8.0.1 port session on 2026-12-13 ("push everything and hand releases to the release sessions").

## Release boundary

- One ZIP, `War-Journalist-1.4.3.zip`, GUID `7020a1c8-01ed-4a9d-874f-f778916eb067`, option "War Journalist". Players upgrade from 1.4.2.
- Source: `indev/wj-bml-27243501` `7a7a97b` (1.4.3-dev.1) merged onto `origin/main` `c9a0540` (`255173b`, docs-only side), release commit `36d07d0`:
  - WJL helper 1.3.5 (`13aaf560…`, MSVC 14.44 under wine): the exe/game.dll SHA-256 lock is gone; it checks both are Windows images and logs the hashes as labels.
  - Render contract regenerated from the 27243501 install (render config unchanged, `589e1f95…`).
  - No Lua feature changes besides the helper startup label.
- Proton/LuaJIT line (`indev/wj-proton-no-pin`, `WJ-LuaJIT`): not part of this release (coordinating session, 2026-12-13: "the WJ release is for the Lua5.1 version", answer yes).
- Not in this release: `claude/wj-ui-style` (HellForge-only restyle), Proton-only features.
- Every page keeps the one-download statement, the Chef section and the known bugs.
- Keep all photos: Nexus 8 in the description, Ayaka 6 inline and 11 gallery attachments, Discord starter image.

## 1. Lock source and package

- [x] Release worktree `~/Worktrees/linux-hd2/wj-release-1.4.3` (`release/1.4.3`); gitignored Chef sandboxes and BML boot copied from the 1.4.2 worktree.
- [x] `test_steam_port` (1 skip: LLL submodule), `test_package --release`.
- [x] `build_package.py --release`, `test_package --zip … --release`. ZIP `7d3a9683984e77b061fc8b81a031506108ea899eb3c1904c53aac6db153fd349`, 2,037,137 bytes; add-on `021e1d58…`, 95 modules, label `20261213.1733-36d07d0`.

## 2. Verify the distributable

- [x] Release files unpacked to `~/.config/hd2arsenal/mods/War-Journalist-1.4.3`, 18 `FILES-SHA256.txt` lines verified.
- [x] Arsenal entry `7020a1c8` switched from the dev.1 folder to the release folder (label, description, path).
- [x] Live by development lineage: dev.1 `7a7a97b` under Boot Mod Loader 0.13.4 on 27243501, harness session 22 (2026-12-12 18:45–19:38): WJL helper ready, Photo Mode opened and closed, 108-node Helldiver listed, Freeze captured, game fonts and blur. Title screen only (the BML profile has no harness agent to leave it).
- Not run in game: the exact release ZIP; ship or mission on the BML build; Chef on 27243501.
- The harness final pass 7 (ship + mission, `photo_mode_open_close` pass) ran the Proton/LuaJIT War Journalist, not this package.

## 3. Update every destination

- [x] GitHub: push `main`, tag `v1.4.3`, release Latest with the ZIP + `SHA256SUMS.txt`, digests and download verified.
- [x] Nexus 17248: update of file 76320 (1.4.2) with "Archive existing file" and "Update mod version"; changelog, short description, NEW IN block spliced (keep the user's header lines).
- [x] Ayaka 4948: 1.4.3 update linking the GitHub release; overview NEW IN block; tag line.
- [x] Discord: thread title and starter.

## Publication record

`PUBLICATION-1.4.3.md`.
