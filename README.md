# Loose Ends

**Your fingerprints stay on the bodies you touched.**

A single-player mod for GTA VI on PC.

<!-- Screenshots go here -->

> **Work in progress.** It is playable, but some things are not solved yet. See [Still to fix](#still-to-fix).

Punch, grab, search or carry someone with bare hands, and if they are dead or die later, your prints are on them. If the body is found, the police know who you are, whatever you wear.

## Features

- **Wear the game's bandana**: black gloves come with it, and gloves leave no prints.
- **Or get rid of the body**: deep water, fire, a sunk or burned car, or wild animals.
- A passerby who finds the body needs about 12 seconds to call it in. That is your time to stop them.
- The police keep your prints for one day of game time.
- A fingerprint joins the game's own row of red icons when you are identified.

Works with [Undercover](https://github.com/CluckinDev/undercover-gta6) and [Pickpocket](https://github.com/CluckinDev/pickpocket-gta6) when they are installed.

## Requirements

- GTA VI **1.0.2.1**. Other versions are not supported.
- [VISE](https://github.com/letilav0/VISE). Developed with a lightly modified 0.9.5, and not tested yet with the standard version.
- Linux with **PengVIn**.

## Install

### Linux (PengVIn)

1. Download `loose-ends-0.4.5-pengvin.zip` from the **Releases** page.
2. Extract the `loose_ends` folder into PengVIn's `mods` folder, usually `~/.local/share/PengVIn/mods`.
3. Turn on VISE and Loose Ends in PengVIn, then restart the game.

### Windows

Not supported for now. Part of this mod is a native Linux module, and it would need a Windows version of that module.

## Settings

Settings are at the top of the scripts. The names and comments in the code are in French.

- `loose_ends/scripts/affaires.luau`: How long a body goes unnoticed (`OUBLI`), how long the police remember (`DOSSIER`), and the stars (`ETOILES`).

## Still to fix

- The red outfit icon can stay lit next to the fingerprint, when only your identity should be known.

If you solve one of these, a pull request is very welcome.

## Build from source

`./build.sh` compiles the small native module with any C compiler and puts the archives in `dist/`.

## Make it yours

Fork it, take it apart, fix what bothers you, or use it as the starting point for your own mod. You do not need to ask. The licence only asks that you keep the credits and share your version's source under the same terms.

## Credits

- [Kerosene](https://github.com/ACDevkit/Kerosene) (MIT): clothing references
- PengVIn (GPL-3.0): `pengvin_mod.h`, the mod interface
- [VISE](https://github.com/letilav0/VISE) by letilav0 (MIT): the script engine this mod runs on

Vibe-coded with Claude, tested in the game by hand.

## Licence

[GPL-3.0-or-later](LICENSE). Third-party notices are in [`licenses`](licenses).

This is an unofficial fan project, not affiliated with Rockstar Games or Take-Two Interactive. It contains no game files.
