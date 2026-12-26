// A mod's translations (GutenStructure docs/translations.md), compiled into each mod by Meitou.Localisation.targets: the catalogues in the
// mod's Locale folder, one per Kenshi language, travel in its assembly.
using System.Collections.Concurrent;
using System.Text.Json;
using Meitou.Localisation;
using Meitou.Modding;

namespace GutenStructure.Localisation;

/// <summary>
/// The mod's own text in the language picked in Kenshi: its embedded catalogues (English text to translation), English when a catalogue or a
/// message is missing.
/// </summary>
internal static class ModText
{
    /// <summary>
    /// The prefix of each catalogue's embedded name, followed by the language code and <c>.json</c>.
    /// </summary>
    public const string ResourcePrefix = "GutenStructure.Locale.";

    /// <summary>
    /// The languages Kenshi ships besides English, by the codes of its <c>locale</c> folder, and Ukrainian, which Meitou adds; every mod
    /// keeps a catalogue for each.
    /// </summary>
    public static readonly string[] Languages = ["de_DE", "es_ES", "fr_FR", "it_IT", "ja_JP", "ko_KR", "pt_BR", "ru_RU", "uk_UA", "zh_CN"];

    /// <summary>
    /// The catalogues read so far, by the language asked for.
    /// </summary>
    static readonly ConcurrentDictionary<string, IReadOnlyDictionary<string, string>> Catalogues = new(StringComparer.OrdinalIgnoreCase);

    /// <summary>
    /// <paramref name="english"/> in the game's language.
    /// </summary>
    public static string Get(string english) => Lookup(Loc.Language.Code, english);

    /// <summary>
    /// <paramref name="english"/> in the game's language with its <c>{1}</c>, <c>{2}</c>... placeholders filled, as <see cref="Loc.Format"/>.
    /// </summary>
    public static string Format(string english, params object?[] args) => Loc.Format(Get(english), args);

    /// <summary>
    /// <paramref name="english"/> unchanged: marks a text the engine translates itself through the catalogue <see cref="Register"/> gave it
    /// (a setting's label, a menu row, a building button), so the shared tests require it in every catalogue.
    /// </summary>
    public static string Mark(string english) => english;

    /// <summary>
    /// <paramref name="english"/> in <paramref name="language"/>: its catalogue's translation, else the text unchanged.
    /// </summary>
    public static string Lookup(string language, string english) => Catalogue(language).GetValueOrDefault(english, english);

    /// <summary>
    /// The catalogue of <paramref name="language"/>: the one named by the code (ignoring case, <c>-</c> as <c>_</c>), else the first of the
    /// same language part (<c>de</c> of <c>de_AT</c>); empty for English and any language the mod has none for.
    /// </summary>
    public static IReadOnlyDictionary<string, string> Catalogue(string language) => Catalogues.GetOrAdd(language.Replace('-', '_'), Find);

    /// <summary>
    /// Gives the game's language's catalogue to the engine, which then shows the mod's settings, menu rows, squad AI options, building panel
    /// buttons, key actions and window texts through it (MeitouClient docs/modding.md "Translations"). False when there is none. During
    /// <see cref="IMod.Initialize"/>.
    /// </summary>
    public static bool Register(ModContext context)
    {
        var catalogue = Catalogue(context.Language);
        return catalogue.Count > 0 && context.AddTranslations(context.Language, catalogue);
    }

    static IReadOnlyDictionary<string, string> Find(string language)
    {
        string part = language.Split('_')[0];
        string? code = Languages.FirstOrDefault(c => c.Equals(language, StringComparison.OrdinalIgnoreCase))
            ?? Languages.FirstOrDefault(c => c.Split('_')[0].Equals(part, StringComparison.OrdinalIgnoreCase));
        return code is null ? new Dictionary<string, string>() : Read(code);
    }

    static IReadOnlyDictionary<string, string> Read(string code)
    {
        using var stream = typeof(ModText).Assembly.GetManifestResourceStream(ResourcePrefix + code + ".json");
        if (stream is null) return new Dictionary<string, string>();

        return JsonSerializer.Deserialize<Dictionary<string, string>>(stream) ?? [];
    }
}
