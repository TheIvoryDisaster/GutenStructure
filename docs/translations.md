# Translations

Every published mod shows its text in each language Kenshi ships: English plus German (`de_DE`), Spanish (`es_ES`), French (`fr_FR`),
Italian (`it_IT`), Japanese (`ja_JP`), Korean (`ko_KR`), Brazilian Portuguese (`pt_BR`), Russian (`ru_RU`) and Simplified Chinese (`zh_CN`),
and in Ukrainian (`uk_UA`), which Meitou adds as a tenth language (picked in the launcher). Ukrainian text writes the apostrophe as `'` and quotes with
`""`: the game's fonts have neither `ʼ` nor `« »`.
The code is `msbuild/Localisation/ModText.cs`, compiled into each mod by `msbuild/Meitou.Localisation.targets`: a convention, not a
framework, so no mod depends on another for it.

## How it works

- `<Mod>/Locale/<code>.json` beside `meitou.json` holds one catalogue per language: English text to translation, `{1}`-style placeholders
  kept. The targets embed them in the mod's assembly, so they ship in the mod's DLL.
- `ModText.Get(english)` and `ModText.Format(english, args)` give the text in the game's language (`Loc.Language`), English when a catalogue
  or a message is missing. They work in the data phase too: record names, descriptions and dialogue lines are translated where the mod makes
  them, as Meitou translates no record a mod adds.
- `ModText.Register(context)` in `Initialize` gives the catalogue to the engine (`ModContext.AddTranslations`, every Meitou release since
  0.23.0), which then shows the mod's settings, menu rows, squad AI options, building panel buttons, key actions and window texts through it.
  `ModText.Mark(english)` returns the text unchanged: it marks a text the engine translates this way, so the tests require it.
- The What's new window's title is translated by the window itself; the change lines stay English.

## Adding it to a mod

1. **Directory.Build.targets** imports the targets beside the others:
   `<Import Project="build/gutenstructure/msbuild/Meitou.Localisation.targets" Condition="Exists('...')" />`.
2. Add `<Mod>/Locale/<code>.json` for the ten languages.
3. In `Initialize`: `ModText.Register(context);` (`using GutenStructure.Localisation;`).
4. Pass each text a player sees through `ModText.Get`, `Format` or `Mark`, with the English as plain string literals (joining them with `+` is fine). Build a sentence from
   a whole template (`ModText.Format("{1} has given birth.", name)`), never by joining translated pieces, so a language can reorder it.
5. The test project sets `<MeitouLocalisationTests>true</MeitouLocalisationTests>`. The shared tests check every mod assembly in the test
   output that carries catalogues and is built from the repository (each package of a repository that ships several; a locked framework is
   checked in its own): a catalogue for each language, the same messages in each, no blank translation, the same placeholders, and every
   text the code passes to `ModText` as a literal and every setting's label, hint, sub-group, choice and button present.

Texts kept in a constant or read from data files are not found by the source scan: the mod's own tests list them.

## Writing translations

Keep the mod's terms the same across its catalogues, translate whole sentences in context and keep numbers, units, names of game items and
key names as the game shows them in that language. Dialogue keeps the mod's voice and style rules (no dashes or semicolons where the mod bans
them). Record names other mods or the console find by name stay English: only the shown name is translated.
