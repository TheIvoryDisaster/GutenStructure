# Kenshi commands

PowerShell commands for a mod author's own Windows PC, in [`tools/kenshi-commands`](../tools/kenshi-commands). Each file defines one
command; a profile dot-sources it. They use the PC's `gh` login and store no credentials. Each file's header lists its examples.

| Command | What it does |
| --- | --- |
| `Publish-KenshiMod` | Promotes beta -> main -> release in every repo the [Workshop Watcher](workshop-watcher.md) publishes and every extra repo (`-Repo`), when beta holds something no production release has, and merges each promotion PR once every check the base branch's rulesets require has reported and passed: as is where no approval is needed, else with your bypass if you have one (otherwise the PR waits for a reviewer). Skips, and names the mod, when the version in `meitou.json` already has a release tag. Carries on at main -> release when beta is already in main. |
| `Update-KenshiMod` | Pulls every Kenshi mod repo in the repos folder on its integration branch, then builds and installs the ones that changed. A repo counts when it is a Meitou mod repo (an engine submodule from MeitouClient, or a top-level folder with `meitou.json`), belongs to one of the owners (`-Owner`), or is GutenStructure. Skips repos with uncommitted work, and doesn't build a pull that only moves the engine pin. In fork engine mode the first repo builds the shared MeitouClient clone and the rest only read it ([shared engine](shared-engine.md)). Refuses to start while your own game runs, but not for a test copy (a game folder with a `meitou-test-copy` file beside `MeitouClient.exe`); a mod whose installed DLL is still in use is skipped and named in the summary. |
| `Update-SteamWorkshop` | Runs the installed Workshop Watcher now instead of at its next scheduled run; arguments go to its `run` command (`-DryRun`, `-Force -ItemId <id>`). |
| `Start-Kenshi` (alias `Run-Kenshi`) | Builds the local MeitouClient clone and starts the game or the launcher. |

## Parameters

- `Publish-KenshiMod`: `-Root` (default `$env:USERPROFILE\source\repos`), `-Stage Main|Release` (default `Release`), `-Only <repo names>`,
  `-Repo <owner/name>` (repos the Workshop Watcher doesn't list; default the `KENSHI_PUBLISH_REPOS` environment variable, comma
  separated), `-DryRun`. Needs `gh`, and the Workshop Watcher's `config.json` or extra repos. A repo whose release is published by a
  hand-run workflow still needs that run after the promotion. Names each mod clone under `-Root` of a listed owner that neither list
  includes.
- `Update-KenshiMod`: `-Root` (same default), `-Owner <GitHub owners>` (default the `KENSHI_MOD_OWNERS` environment variable, comma
  separated, else `Meitou-Modding-Ecosystem`), `-Force` (build unchanged repos too), `-FullSpeed` (no throttling), `-BuildThreads` (default two thirds of the logical processors),
  `-CooldownSeconds` (default 10). Installs into `KENSHI_PATH`, else the default Steam folder.
- `Start-Kenshi`:
  - build: `-Debug` (default Release), `-NoBuild`, `-Launcher`, `-Engine Fork|Upstream|Release|<fork branch>`, `-Path` (default
    `$env:USERPROFILE\source\repos\MeitouClient`);
  - load: `-Save <name or folder>`, `-Continue`, or `-NewGame [-Start <name>]` (not with `-Launcher`);
  - run: `-Windowed`, `-ModsCfg <file>`, `-Log` (not with `-Launcher`), `-Wait`; anything after `--` goes to the game.

## Install

Needs Git, the [.NET SDK](https://dotnet.microsoft.com/download) the mods build with, and the GitHub CLI signed in (`gh auth login`).
`Publish-KenshiMod` and `Update-SteamWorkshop` also need the [Workshop Watcher](workshop-watcher.md) installed.

From a mod repo made from MeitouModTemplate, run `powershell -ExecutionPolicy Bypass -File tools\Install-KenshiCommands.ps1`: it clones
GutenStructure beside the repo when there is none, then runs the installer below. From a GutenStructure clone:

```powershell
powershell -ExecutionPolicy Bypass -File tools\kenshi-commands\Install-KenshiCommands.ps1
```

It adds one marked block to both shells' profiles (`profile.ps1` in `Documents\WindowsPowerShell` and `Documents\PowerShell`) that loads
the four commands from that clone; open a new PowerShell window to use them. `-Uninstall` removes the block. A profile that already loads
`tools\kenshi-commands` by hand is left as it is.

`Update-KenshiMod` pulls GutenStructure too, so the commands stay current; a new PowerShell window loads the change.
