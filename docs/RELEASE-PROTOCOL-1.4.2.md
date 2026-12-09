# War Journalist 1.4.2 release protocol

Status: patch release of the one-package line (Boot Mod Loader and Chef Shared Loader) for Steam game build 26926980 (game update 8.0.0, 2026-12-08). The user asked on 2026-12-09: "Then publish release on git, nexus, and ayaka". Discord is not part of this release.

## Release boundary

- One ZIP, `War-Journalist-1.4.2.zip`, GUID `7020a1c8-01ed-4a9d-874f-f778916eb067`, option "War Journalist". Players upgrade from 1.4.1.
- Source: `indev/wj-bml-26926980` at `a6ff4aa` (1.4.1-dev.4), fast-forwarded onto `origin/main` `917fbe1`:
  - `c51f628` a bone edit that cannot be held never strands the editor (Devist8er, Discord);
  - `24e0dfe` renderer contract and build identity for 26926980;
  - `424f8e3` outfit scan world limit 16384 → 131072;
  - `3dc6e80`, `1228150`, `0a374e1` Handycam ADS entry without a click, polled ADS buttons;
  - `3eea8e4` 200 m double-click pick; `5c47b8d` modifier key-code order;
  - `a6ff4aa` the 108-node Helldiver of 8.0.0, Freeze gives `attach_utility_slot` back.
- Not in this release: the Proton-only items (FFI AI control, MCM hosting, native aim lock, hover control), `claude/wj-ui-style` (HellForge-only restyle).
- Every page keeps the one-download statement, the Chef section and the known bugs, in the voice of `listing-copy.md`.
- Keep all photos: Nexus 8 in the description, Ayaka 6 inline and 11 gallery attachments.

## 1. Lock source and package

- [x] Release worktree `~/Worktrees/linux-hd2/wj-release-1.4.2` (`release/1.4.2`), `--ff-only` to `a6ff4aa`; gitignored Chef sandboxes and BML boot copied.
- [x] `test_steam_port`, `test_package --release`.
- [x] `build_package.py --release`, `test_package --zip … --release`.

## 2. Verify the distributable

- [ ] Arsenal entry `7020a1c8` on the release folder, checksums verified, label and description updated (after the game closes).
- [x] Live acceptance by development lineage: dev.4 `a6ff4aa` under Boot Mod Loader 0.13.4 on 26926980 (user: "seems to work").

## 3. Update every destination

- [x] GitHub `v1.4.2`, Latest, ZIP + `SHA256SUMS.txt`, digests and download verified.
- [x] Nexus 17248: update of the 1.4.1 file with "Archive existing file" and "Update mod version"; changelog, short description, NEW IN block.
- [x] Ayaka 4948: 1.4.2 update linking the GitHub release; overview NEW IN block; tag line.

## Publication record

`PUBLICATION-1.4.2.md`.
