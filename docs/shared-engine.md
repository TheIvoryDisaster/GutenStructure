# Shared engine clone

[`msbuild/Meitou.SharedEngine.targets`](../msbuild/Meitou.SharedEngine.targets), imported by `Meitou.Frameworks.targets`, so every mod
repository with `build/gutenstructure` has it.

When `MeitouEngineDir` names a standalone MeitouClient clone (fork engine mode, `tools\Use-ForkEngine.ps1` in a mod repository) instead of a
repository's own `engine` submodule, every mod repository builds against that one clone. Then:

- Every project references the clone's **Release** build, whatever its own configuration. A Debug mod build no longer builds a Debug engine.
- The clone is built only when its head has moved (checkout, pull, `Switch-Engine.ps1`) since the last build that built it. That build
  leaves `src/Meitou.Game/obj/Release/meitou-shared-engine.stamp` and prints `building the shared engine`.
- Every other build, in any repository, only reads the clone's outputs and writes nothing in it. Builds in several repositories at once,
  or while the game runs from the clone, no longer fail on locked engine files.
- Play's engine build inside Visual Studio is skipped while the clone is current.

Not covered: the first build after the head moves. Start one build first, or run `Update-KenshiMod`, which builds one repository at a time.
A clone whose `.git` is a file (a worktree) counts as current once stamped: build with `-p:MeitouBuildSharedEngine=true` after changing it.

`-p:MeitouBuildSharedEngine=true` (or the property in `Meitou.user.props`) builds the clone as a project reference in the build's own
configuration every time, as before: for debugging engine code from a mod build.

A repository's own `engine` submodule, and a framework built from source against its consumer's engine, are built as before.
