<img src="docs/banner.png" alt="SLCLauncher" width="100%">

**Starts your World of Warcraft tools when the game launches, and can close them when it exits.**

[![Support me on Ko-fi](https://img.shields.io/badge/Ko--fi-Support%20me-FF5E5B?logo=ko-fi&logoColor=white)](https://ko-fi.com/laxxz)

SLCLauncher starts [Archon](https://www.archon.gg/), [WowUp](https://wowup.io/),
[CurseForge](https://www.curseforge.com/), the [Raider.IO](https://raider.io/)
client, WowUtils Bridge, [wowaudit](https://wowaudit.com/),
[Guilds of WoW](https://guildsofwow.com/), the
[TSM](https://tradeskillmaster.com/) desktop app and any program of your own
when WoW starts. You pick
them in one small settings window, and an invisible background watcher does the
rest. Part of the SLC family of WoW tools, alongside the SimpleLootCouncil addon.

![The SLCLauncher settings window](docs/SLCLauncher_2ObvSg6DMd.png)

- **Starts only what you pick.** Apps that aren't installed are skipped, and
  apps already open are left alone.
- **Your own programs too.** Add any program, script or other file.
- **Optionally closes them with the game.** That includes apps that hide in the tray.
- **No tray icon, no window, tiny footprint.** One PowerShell process polling
  once a second, about 0.03% CPU.
- **Tells you when there's a new version.** Once a day at most, and installs it
  in one click without touching your settings.

## Contents

- [Install](#install)
- [The settings window](#the-settings-window)
- [Supported apps](#supported-apps)
- [Your own programs](#your-own-programs)
- [Closing them with the game](#closing-them-with-the-game)
- [Updates](#updates)
- [Configuration](#configuration)
- [Troubleshooting](#troubleshooting)
- [How it works](#how-it-works)
- [Uninstall](#uninstall)
- [Support](#support)
- [License](#license)

## Install

Windows 10 or 11. You don't need administrator rights or anything else installed first.

1. Download **`SLCLauncher-Setup-<version>.exe`** from
   [Releases](https://github.com/Laxxzz/SLCLauncher/releases) and run it.
2. Leave **Open SLCLauncher to choose your apps** ticked on the last page.
3. Tick your apps and click **Save**.

The installer is unsigned, so Windows may say *"Windows protected your PC"*.
Click **More info → Run anyway**. Running a newer Setup later removes the old
version cleanly, installs the new one and keeps your settings; see
[Updates](#updates) for the one-click way.

**Without the installer:** extract the release zip and double-click
**`Install.cmd`**. It installs exactly the same thing.

Either way you get the watcher in `%LOCALAPPDATA%\SLCLauncher`, started at once
and at every logon by a hidden scheduled task. The settings app is built on your
PC and added to the Start menu.

## The settings window

Open **SLCLauncher** from the Start menu. Tick the apps to start, add your own
programs, and choose whether they close with WoW. **Save** takes effect from the
next game launch. You never need to reinstall or restart anything.

### One tab per game version

The header has a tab for each version of WoW installed on your PC: **Retail**,
**Forever**, **MoP** and **Anniversary**. Each tab has its own apps, programs and
**When WoW closes** setting, so Anniversary can start TSM without Retail doing the
same. **Updates** is shared by all of them.

A version is found by its folder under your World of Warcraft folder
(`_retail_`, `_forever_`, `_classic_`, `_anniversary_`) with the game in it. Test
realms count as the version they test. Classic Era has no tab, and nothing is
started for it. An app two running versions both use is started once, and is
left open while either is still running.

## Supported apps

| App | Notes |
| --- | --- |
| [Archon](https://www.archon.gg/) | Archon's own "launch with game" only works while Archon is already running. See [why](#why-archon-needs-this). |
| [WowUp](https://wowup.io/) | WowUp-CF or the older WowUp. |
| [CurseForge](https://www.curseforge.com/) | The standalone app only. The Overwolf version has no program of its own to start. |
| [Raider.IO](https://raider.io/) client | |
| WowUtils Bridge | |
| [wowaudit](https://wowaudit.com/) | The wowaudit desktop client. |
| [Guilds of WoW](https://guildsofwow.com/) | The GoW Sync App, from the Microsoft Store. |
| [TSM](https://tradeskillmaster.com/) desktop app | The TradeSkillMaster Application, not its updater. |

All are found automatically and ticked by default. A ticked app you don't have is
simply skipped. Addon managers may update your `AddOns` folder mid-session, so
you'll need a `/reload` to see the changes.

## Your own programs

**Add program...** adds any file. The tick box turns it on and off, and **×**
removes it.

- A program (`.exe`) is run as it is. Scripts are run rather than opened in an
  editor: `.ps1` with PowerShell (whatever the execution policy), `.bat` and
  `.cmd` with cmd, `.vbs`, `.js` and `.wsf` with Windows Script Host, each from
  its own folder. Any other file is opened as a double-click would.
- It isn't searched for. If the file moves, add it again.
- "Already running" means, for a program, any process with the same file name.
  Pick the program itself, not a launcher that starts it, or it will be started
  again at every launch. Discord is the usual case: leave it running from boot
  instead. A script is running while its host has that script's full path on its
  command line. Other files are opened again at each launch, unless the program
  started for them is still up.
- **Tray** starts a script or other file minimised: it has no tray icon.
- With **Close them all**, a script is closed only while it is still running,
  along with whatever it started. Anything it left behind after finishing stays,
  and so does a file opened in another program.

## Closing them with the game

With **Close them all when WoW closes** ticked, each app is first asked to close,
just as clicking **X** would. Anything still running after `QuitGraceSeconds`
(default 5) is stopped outright, because some apps treat **X** as "hide to tray".
Your own programs are closed only if SLCLauncher started them for that game.

Tick **Keep open** beside an app, or beside a program of your own, to leave it
running when the game closes. Each version has its own choice.

Set `QuitGraceSeconds` to `0` to only ever ask. A forced stop can interrupt an
addon manager halfway through an update.

## Starting them in the tray

Tick **Tray** beside an app, or beside a program of your own, and when
SLCLauncher starts it its window is closed, as **X** would, the moment it
appears, so it waits in the tray instead of covering the screen. Each version
has its own choice. Apps that were already open are left alone. An app with
no tray icon quits when closed; it is started again, left open, and not
closed again until the watcher restarts.

CurseForge is started with its own `--minimized` switch instead, so no window
appears. Set its **When I close CurseForge** to **Hide CurseForge**, not
**Exit CurseForge**, so that closing it later leaves it in the tray. Guilds of
WoW shows its window again once it has loaded, so it is closed a second time.

Archon's window is hidden rather than closed, since only its own **X** sends
it to the tray. Fixed-size splash, login and update windows are left alone:
closing Raider.IO's would shut it down, and it starts in its own tray anyway
unless you've turned that off in its settings.

## Updates

The top right of the settings window says **Up to date** or, in orange,
**Update available**. Click **Update available** to download the new Setup from
this repository's Releases, check it against the SHA-256 checksum GitHub
publishes for it, and install it. Your settings are kept. When a new version
comes out you also get one Windows notification about it.

To find out, SLCLauncher asks GitHub for the latest release number at most once a
day, and never while WoW is running. Nothing about you, your PC or your settings
is sent. Untick **Check for a new version once a day** to stop it. Clicking the
status line still checks on demand.

Every update removes the old version before installing the new one, and keeps
`config.json` throughout.

## Configuration

Everything lives in `%LOCALAPPDATA%\SLCLauncher\config.json`. The watcher reloads
it within a second of a save. Keys the settings window doesn't show are kept.

| Key | Default | Meaning |
| --- | --- | --- |
| `Versions` | defaults | One object per version (`Retail`, `Forever`, `MoP`, `Anniversary`) holding the keys below. |
| ↳ `LaunchArchon` … `LaunchTSM` | `true` for Retail, else `false` | Start that app with this version. |
| ↳ `TrayApps` | none | Launch keys (`LaunchWowUp`, …) of the apps this version starts in the tray. |
| ↳ `KeepOpenApps` | none | Launch keys of the apps `QuitWithWow` leaves running. |
| ↳ `CustomApps` | none | Your own programs: `Name`, `Path`, `Enabled`, `InTray`, `KeepOpen`. |
| ↳ `QuitWithWow` | `false` | Close the apps when this version exits. |
| `ArchonExe` … `TSMExe` | auto | Full path, only if auto-detection misses the app. |
| `GamePattern` | `^Wow(Classic\|T\|B)?$` | Regex for the game's process name. |
| `PollSeconds` | `1` | Seconds between checks. |
| `LaunchDelaySeconds` | `3` | Wait after spotting the game. |
| `QuitGraceSeconds` | `5` | Time to close before being stopped. |
| `CheckForUpdates` | `true` | Check GitHub for a new version once a day. |

A `config.json` from before versions, with those keys at the top level, is read
as Retail's settings and moved into `Versions` the next time you save. A version
with no settings of its own starts nothing, except Retail, which starts every app. An invalid save is logged and ignored. `config.example.json` lists every key. A
`config.json` placed next to `Install.cmd` is applied on each install.

`Install.ps1` also takes `-NoArchon`, `-NoWowUp`, `-NoCurseForge`,
`-NoRaiderIO`, `-NoWowUtilsBridge`, `-NoWowAudit`, `-NoGuildsOfWow`, `-NoTSM`
and `-QuitWithWow`. Setup also installs silently with `/VERYSILENT`, and
`/RELAUNCH` opens SLCLauncher once it is done. The uninstaller,
`%LOCALAPPDATA%\SLCLauncher\unins000.exe`, takes `/KEEPSETTINGS` to leave
`config.json` behind.

## Troubleshooting

Run **`ViewLog.cmd`** from `%LOCALAPPDATA%\SLCLauncher`. It shows the installed
version, whether the watcher is running, and recent activity. Its startup block
lists every app it manages and where it found it.

- **Nothing logged when WoW starts:** the game's process name doesn't match
  `GamePattern`. Check its `.exe` name in Task Manager → Details.
- **`not installed - skipping` for an app you have:** set its `*Exe` path in
  `config.json`.
- **An app starts but stays behind the game:** it did start. Alt-tab out of
  exclusive fullscreen to see it.
- **"The watcher is not running right now":** it restarts itself within 5
  minutes, or reinstall to start it at once.
- **Setup couldn't finish:** it rolls back. The reason is in
  `%LOCALAPPDATA%\SLCLauncher\install.log`.

## How it works

- **The watcher** (`SLCWatcher.ps1`) checks for the game once a second and starts
  your apps when a new game process appears. A scheduled task starts it at logon
  and revives it every 5 minutes if it has stopped. It runs through a small
  `wscript` shim so no console window ever flashes.
- **The settings app** (`SLCLauncher.exe`) only edits `config.json`. It is
  compiled on your PC from `SLCLauncher.cs` and `SLCTheme.cs` by the C# compiler
  built into Windows. A program built locally from readable source draws less
  suspicion from SmartScreen and antivirus than a downloaded one.
- **Apps are found** from your `config.json` path, then the app's uninstall
  registry entry, then a running copy, then the usual install folders. A
  Microsoft Store app (Guilds of WoW) is found as a Store package and started
  through the shell, as its Start menu tile would be.
- **Update checks** are one request to GitHub's public
  `releases/latest` address, made by the watcher or the settings window,
  whichever comes first that day. The answer is kept in `update.json`.
- **The installer** is an [Inno Setup](https://jrsoftware.org/isinfo.php)
  wrapper around `Install.ps1` and `Uninstall.ps1`. To build it, install Inno Setup 6
  (`winget install --id JRSoftware.InnoSetup -e --scope user`) and run
  `installer\Build-Installer.ps1`. The result goes to `dist\`. An update
  copies `config.json` to `%LOCALAPPDATA%\SLCLauncher-update-backup`, runs the
  old uninstaller, puts the settings back and installs. The copy is deleted
  once the install succeeds.

Nothing here modifies or injects into WoW or any app. It only starts and closes them.

### Why Archon needs this

Archon's "launch with game" setting only brings up the window of an Archon that
is already running. Its game detection lives inside the app, so with Archon
closed nothing is watching for the game. SLCLauncher starts it for you.

## Uninstall

Go to **Settings → Apps → Installed apps → SLCLauncher → Uninstall**. If you
installed from the zip, run `Uninstall.cmd` instead. Either way it removes the
task, the watcher, the Start menu entry and `%LOCALAPPDATA%\SLCLauncher`,
including your settings. The apps it started are not touched.

## Support

SLCLauncher is free. If it saves you some clicks, you can support its
development on [Ko-fi](https://ko-fi.com/laxxz).

<a href="https://ko-fi.com/laxxz"><img src="docs/kofi.png" alt="Support Laxx on Ko-fi" width="600"></a>

## License

Copyright (c) 2026 Laxx. All rights reserved. You may install and use SLCLauncher
and privately modify your own copy. Redistributing it, republishing it or
reusing its source needs permission first. See [LICENSE](LICENSE). Copies of
earlier versions released under CC0 (public domain) stay that way.
