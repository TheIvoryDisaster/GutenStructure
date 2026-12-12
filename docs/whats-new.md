# What's new window

Every mod published on the Steam Workshop shows players what changed since the version they last played, in one shared window. The code is
`msbuild/WhatsNew/WhatsNew.cs`, compiled into each mod by `msbuild/Meitou.WhatsNew.targets`: a convention, not a framework, so no mod
depends on another for it and no lock file names it.

## What players see

- Once a world is ready, when the mod is newer than the version the player last saw, a window titled `<Mod> <version>: what's new` lists
  each release since, newest first. Its X, a click outside it or Esc closes it, and the version is kept as seen.
- With no version kept (the window is new to the mod), the newest 5 releases are listed. A mod that can tell the loaded save never had it
  passes `playedBefore`; such a new player gets no window and starts from this version.
- A release whose only line is engine-update's "Works with Meitou X.Y.Z" opens no window; it is listed with the next real change.
- Several mods' windows open one after another, never on top of each other (the process-wide slot `meitou.whats-new.open`).

## Adding it to a mod

1. **Directory.Build.targets** imports the targets beside `Meitou.Frameworks.targets`:
   `<Import Project="build/gutenstructure/msbuild/Meitou.WhatsNew.targets" Condition="Exists('...')" />`.
2. `<Mod>/changes.json` beside `meitou.json`: an array of `{"version": "X.Y.Z", "lines": ["..."]}`, newest first, the first entry the
   manifest's version. The targets embed it and compile the window in (only into a project that has both files).
3. The mod's settings object gets a hidden string setting `SeenVersion`:
   `[Setting("What's new seen at", VisibleWhen = nameof(Hidden))] public string SeenVersion { get; set; } = "";` with
   `public bool Hidden => false;`. A mod with no settings adds an object holding only that.
4. In `Initialize`: `WhatsNewWindow.Add(context, context.AddSettings(settings));` (`using GutenStructure.WhatsNew;`). Optional
   `ready` (default: the world has ticked) and `playedBefore` (default: not known).
5. The test project sets `<MeitouWhatsNewTests>true</MeitouWhatsNewTests>`: the shared tests check the mod's list (newest entry = manifest
   version, newest first, no empty line), its hidden setting and the window's rules. The targets show the mod's internals to
   `<AssemblyName>.Tests`.

Each version bump that changes what players get adds an entry at the top of `changes.json`; [engine-update](engine-update.md) adds its own
when it bumps the version. Lines are for players: what changed in the game, no dashes or semicolons where a mod's style rules ban them.
A mod that ships several packages (Kenshi Races) gives the window to the package players always have, which names changes in the others.
