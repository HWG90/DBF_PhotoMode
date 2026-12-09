# War Journalist 1.4.2 publication record

Published 9 December 2026 from Linux, the day after Steam game build 26926980 (game update 8.0.0) arrived. One package for Boot Mod Loader and Chef Shared Loader 1.4.0 or newer. The user asked: "Then publish release on git, nexus, and ayaka". Discord was updated afterwards, when the user asked.

## Source and package

- Release commit `219952f` on `main`, annotated tag `v1.4.2`. `main` moved by fast-forward from `917fbe1` over `indev/wj-bml-26926980` `a6ff4aa` (1.4.1-dev.4): `c51f628` bone-edit recovery, `24e0dfe` renderer contract for 26926980, `424f8e3` outfit world limit, `3dc6e80`/`1228150`/`0a374e1` Handycam ADS entry, `3eea8e4` 200 m pick, `5c47b8d` modifier order, `a6ff4aa` 108-node Helldiver.
- `War-Journalist-1.4.2.zip`, SHA-256 `1f521f0f1d9fb693b983534dd9e7f1b61b070e980624faee1458a77860b68944`, 2,037,934 bytes. Built from the clean release worktree with `tools/build_package.py --release`, checked with `tools/test_package.py --zip … --release`.
  - Add-on `mods/goose/war_journalist`: 2,748,833 bytes, SHA-256 `71c8ed06…`, 95 modules, build label `20261209.1603-219952f`, release mode. Assets: the 1.3.0 bytes, identical to 1.4.1 and to the live-tested dev.4 folder.

## Tests

- Isolated Lua 5.1 fixtures: passed; 14 skipped (LLL reference fixture: submodule not checked out; 13 DBF-MCM fixtures: the Windows drive could not be mounted from this session). Fixture groups and subject_rig checks against both 107- and 108-node game layouts passed.
- Package proofs (`test_package --release`, `--zip`): Chef sandboxes 1.4.0 to 1.5.1, Boot Mod Loader 0.13.4 start-up checks, size cap, dev reload absent.
- Live, development lineage on 26926980, Boot Mod Loader 0.13.4, Lua5.1 profile (Proton), 2026-12-09 10:38–10:43: dev.4 `a6ff4aa` (same code as the release apart from release mode and the build label). Log: WJL helper ready, PNG screenshots selected, `Subject discovery: … listed 108 nodes x1`, Freeze with `attach_utility_slot` given back, pose save, slow motion, no Lua errors, no crash. User: "seems to work". Boot Mod Loader warned "NOT THIS GAME VERSION" and started it.
- Not run in game before publishing: the exact release ZIP, fixed-pose Apply, double-click pick, Pause screenshot, Chef on 26926980, native Windows. The headless helper launch test was not run (helper unchanged since 1.4.1; the game was running).

## Destinations

| Site | State |
|---|---|
| GitHub | https://github.com/HWG90/DBF_PhotoMode/releases/tag/v1.4.2, Latest. Assets: the ZIP and `SHA256SUMS.txt`; API digests and a fresh download match. Notes: `docs/RELEASE-1.4.2.md`. |
| Nexus 17248 | File 76320, "War Journalist 1.4.2 - Boot Mod Loader and Chef", version 1.4.2, uploaded as an update of the 1.4.1 file (73696) with "Archive existing file" and "Update mod version"; changelog added. Mod version 1.4.2, short description and NEW IN 1.4.2 block; header and version lines changed; the user's own header lines kept; 8 photos before and after. Virus scan: Safe to use. |
| Ayaka 4948 | Version 1.4.2, update https://ayakamods.com/mods/war-journalist-helldivers-2-photo-mode.4948/update/9861/ ("1.4.2 — Game update 8.0.0"), download URL the GitHub v1.4.2 release. Overview NEW IN block and version lines changed; 6 inline images and 11 gallery attachments before and after. Tag line: "1.4.2: works with game update 8.0.0. Posing, Freeze and picking work again." |
| Discord | Updated later the same day at the user's request ("Update the discord post"): thread title "🪿War Journalist 1.4.2 — Game Update 8.0.0" (was "… 1.4.1 — All-Bones & Natural Limits"); starter replaced (1,890 characters), its image kept. No announcement, no mentions. |

Copy follows the user's rules: one download first, Chef section, "Developed on Linux via Proton.", no "not tested" lines. Thanks to Devist8er on every page. Proof screenshots: `dist/releases/1.4.2/NEXUS-PUBLISHED.jpg`, `AYAKA-PUBLISHED.jpg`, `DISCORD-PUBLISHED.jpg` (not committed). Page copy: `dist/releases/1.4.2/copy/`. Published through Chromium with Claude in Chrome.

## Local Arsenal

Release files unpacked to `~/.config/hd2arsenal/mods/War-Journalist-1.4.2`, all 18 `FILES-SHA256.txt` lines verified. The library record of `7020a1c8` (label "War Journalist 1.4.2", the release description, path, luaPaths) was switched to that folder at 11:58 local, after the game exited and LuaJIT Proton was redeployed (the user's normal profile, deployed). Backup: `repair-backups/hd2a_data-before-wj-1.4.2-release-20261209-115847.json`. The dev.4 folder stays as rollback. It reaches the game on the next Deploy of profile Lua5.1.

## Pending

- Chef Shared Loader on 26926980, and native Windows reports.
