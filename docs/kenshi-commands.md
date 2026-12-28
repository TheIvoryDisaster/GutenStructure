# Kenshi commands

PowerShell commands for a mod author's own Windows PC, in [`tools/kenshi-commands`](../tools/kenshi-commands). Each file defines one
command; a profile dot-sources it. They use the PC's `gh` login and store no credentials. Each file's header lists its examples.

| Command | What it does |
| --- | --- |
| `Publish-KenshiMod` | Promotes beta -> main -> release in every repo the [Workshop Watcher](workshop-watcher.md) publishes, when beta holds something no production release has, and merges each promotion PR with the owner's bypass once every check the base branch's rulesets require has reported and passed. Skips, and names the mod, when the version in `meitou.json` already has a release tag. Carries on at main -> release when beta is already in main. |
| `Update-KenshiMod` | Pulls every Kenshi mod repo in the repos folder on its integration branch, then builds and installs the ones that changed. Skips repos with uncommitted work, and doesn't build a pull that only moves the engine pin. |
| `Start-Kenshi` (alias `Run-Kenshi`) | Builds the local MeitouClient clone and starts the game or the launcher. |

## Parameters

- `Publish-KenshiMod`: `-Root` (default `$env:USERPROFILE\source\repos`), `-Stage Main|Release` (default `Release`), `-Only <repo names>`,
  `-DryRun`. Needs `gh` and the Workshop Watcher's `config.json`.
- `Update-KenshiMod`: `-Root` (same default), `-Force` (build unchanged repos too), `-FullSpeed` (no throttling), `-BuildThreads` (default two thirds of the logical processors),
  `-CooldownSeconds` (default 10). Installs into `KENSHI_PATH`, else the default Steam folder.
- `Start-Kenshi`:
  - build: `-Debug` (default Release), `-NoBuild`, `-Launcher`, `-Engine Fork|Upstream|Release|<fork branch>`, `-Path` (default
    `$env:USERPROFILE\source\repos\MeitouClient`);
  - load: `-Save <name or folder>`, `-Continue`, or `-NewGame [-Start <name>]` (not with `-Launcher`);
  - run: `-Windowed`, `-ModsCfg <file>`, `-Log` (not with `-Launcher`), `-Wait`; anything after `--` goes to the game.

## Install

Add these lines to both profiles (`notepad $PROFILE` in Windows PowerShell and in PowerShell 7), with the path of your GutenStructure clone:

```powershell
$kenshiCommands = "$env:USERPROFILE\source\repos\GutenStructure\tools\kenshi-commands"
. "$kenshiCommands\Publish-KenshiMod.ps1"
. "$kenshiCommands\Update-KenshiMod.ps1"
. "$kenshiCommands\Start-Kenshi.ps1"
```

`Update-KenshiMod` pulls GutenStructure too, so the commands stay current; a new PowerShell window loads the change.
