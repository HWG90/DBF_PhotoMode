# War Journalist 1.4.3 — Game update 8.0.1

Stop the action. Find your angle. Build the shot.

**A HUGE THANK YOU to everyone sharing photos, testing builds and reporting bugs.** Keep the shots coming!

This is the **Lua 5.1 version** of War Journalist.

**One download for both loaders.** The same ZIP works with **Boot Mod Loader** and with **Chef's Shared Loader** 1.4.0 or newer. There's no separate Chef version to pick: whichever loader you use, this is the only file you need.

1.4.3 works with game update 8.0.1. On 8.0.1, 1.4.2's helper won't start under Boot Mod Loader, so your keys reach the game while Photo Mode is open and screenshots are DDS files instead of PNG. This version fixes that.

## Fixed

- **The helper starts again on game update 8.0.1.** Keys stay in Photo Mode and screenshots are PNG again on Boot Mod Loader.
- **Small game updates shouldn't stop the helper any more.** It no longer refuses to start just because the game was updated.

Everything else is the same as 1.4.2.

## On Chef's Shared Loader: read this first

War Journalist on Chef is more limited than on Boot Mod Loader:

- **No helper.** Chef doesn't let mods start programs, so the helper that Boot Mod Loader uses can't run. That means:
  - **your keys still reach the game while Photo Mode is open**, which is why the camera moves with the arrow keys instead of W/A/S/D;
  - **screenshots are DDS files, not PNG.** They're saved in the game's settings folder (`%APPDATA%\Arrowhead\Helldivers2`). Open them with an image viewer that reads DDS, or convert them.
- **Double-click focus and Center auto-focus need Chef 1.5.1 or newer.** On older versions, use Manual focus.
- **War Journalist needs Chef 1.4.0 or newer.** On older versions it stays off.
- Keys: P opens Photo Mode, the arrow keys move the camera and the panel, and Shift with Left or Right changes tabs. Change keys in F9 > War Journalist or in the panel.

All the known bugs from 1.4.2 are still there: the cape sometimes comes loose, picking a subject sometimes fails, some Hide options miss things, AI control is gone for now, and depth shaders don't work (Native DoF does). See the [known issues](https://github.com/HWG90/DBF_PhotoMode/blob/main/docs/KNOWN-ISSUES.md).

## Install

Import the ZIP into HD2 Arsenal and make sure **War Journalist** is switched on. It's the same ZIP for [Boot Mod Loader](https://www.nexusmods.com/helldivers2/mods/17754) and [Chef's Shared Loader](https://www.nexusmods.com/helldivers2/mods/17760) 1.4.0 or newer. Deploy with the game closed, then start the game.

It replaces 1.4.2, and your keys, settings, presets, saved poses and screenshots are kept. Run only one copy of War Journalist. You need game update 8.0.1. Boot Mod Loader 0.13.4 may say it wasn't made for this game version; War Journalist still starts with it.

Developed on Linux via Proton.

## Reporting bugs

Tell me your loader and its version, and send these files from `%APPDATA%\Arrowhead\Helldivers2\`, with anything private removed:

- Boot Mod Loader: `boot_mod_loader.log`, `war_journalist_lua51.log`, and `%LOCALAPPDATA%\WJL\Helldivers2\Steam\service.log`
- Chef's Shared Loader: `chef_loader.log` and `war_journalist_chef.log`
