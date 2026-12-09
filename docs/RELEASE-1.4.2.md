# War Journalist 1.4.2 — Game update 8.0.0

Stop the action. Find your angle. Build the shot.

**A HUGE THANK YOU to everyone sharing photos, testing builds and reporting bugs.** Thanks to **Devist8er** for the bone posing report behind one of these fixes. Keep the shots coming!

**One download for both loaders.** The same ZIP works with **Boot Mod Loader** and with **Chef's Shared Loader** 1.4.0 or newer. There's no separate Chef version to pick: whichever loader you use, this is the only file you need.

1.4.2 works with game update 8.0.0 (8 December 2026). That update changed the Helldiver's skeleton, so 1.4.1 can't pose, pick or freeze your Helldiver any more. This version can.

## New

- **Works with game update 8.0.0.** Poses, bone posing, Freeze, subject picking and the Follow cameras work with the new Helldiver again.
- **Handycam aiming down sights.** Handycam now hands over to the game's own sights when you aim, even when the game misses your mouse click.

## Fixed

- **Bone posing no longer freezes everything.** Moving a bone (mostly the hands) into a position the Helldiver can't hold used to freeze the game and take away Reset edits and the sliders. Now the pose is let go on the spot, your edits stay in the editor, and the next change applies them again.
- **Photo Mode opens in big missions** with Handycam hiding on. Before, it could refuse with "POV outfit discovery exceeds bound".
- **Double-click picks the character you meant.** It only picks someone within 200 m of the camera, and the nearest one wins.
- **Shift, Ctrl and Alt bindings** stay on the same key every time the game starts.
- **Freeze** leaves the game's new gear slot on your Helldiver's back alone.

## On Chef's Shared Loader: read this first

War Journalist on Chef is more limited than on Boot Mod Loader:

- **No helper.** Chef doesn't let mods start programs, so the helper that Boot Mod Loader uses can't run. That means:
  - **your keys still reach the game while Photo Mode is open**, which is why the camera moves with the arrow keys instead of W/A/S/D;
  - **screenshots are DDS files, not PNG.** They're saved in the game's settings folder (`%APPDATA%\Arrowhead\Helldivers2`). Open them with an image viewer that reads DDS, or convert them.
- **Double-click focus and Center auto-focus need Chef 1.5.1 or newer.** On older versions, use Manual focus.
- **War Journalist needs Chef 1.4.0 or newer.** On older versions it stays off.
- Keys: P opens Photo Mode, the arrow keys move the camera and the panel, and Shift with Left or Right changes tabs. Change keys in F9 > War Journalist or in the panel.

All the known bugs from 1.4.1 are still there: the cape sometimes comes loose, picking a subject sometimes fails, some Hide options miss things, AI control is gone for now, and depth shaders don't work (Native DoF does). See the [known issues](https://github.com/HWG90/DBF_PhotoMode/blob/main/docs/KNOWN-ISSUES.md).

## Install

Import the ZIP into HD2 Arsenal and make sure **War Journalist** is switched on. It's the same ZIP for [Boot Mod Loader](https://www.nexusmods.com/helldivers2/mods/17754) and [Chef's Shared Loader](https://www.nexusmods.com/helldivers2/mods/17760) 1.4.0 or newer. Deploy with the game closed, then start the game.

It replaces 1.4.1, and your keys, settings, presets, saved poses and screenshots are kept. Run only one copy of War Journalist. You need game update 8.0.0. Boot Mod Loader 0.13.4 may say it wasn't made for this game version; War Journalist still starts with it.

Developed on Linux via Proton.

## Reporting bugs

Tell me your loader and its version, and send these files from `%APPDATA%\Arrowhead\Helldivers2\`, with anything private removed:

- Boot Mod Loader: `boot_mod_loader.log`, `war_journalist_lua51.log`, and `%LOCALAPPDATA%\WJL\Helldivers2\Steam\service.log`
- Chef's Shared Loader: `chef_loader.log` and `war_journalist_chef.log`
