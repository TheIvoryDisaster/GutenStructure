// Tests for a mod's translations (GutenStructure docs/translations.md), compiled into a mod's test project that sets MeitouLocalisationTests:
// every mod assembly beside the tests that carries catalogues (several in a repository that ships packages) is checked.
using System.Reflection;
using System.Text;
using System.Text.RegularExpressions;
using Meitou.Modding;

namespace GutenStructure.Localisation.Tests;

/// <summary>
/// Each mod's catalogues: one per Kenshi language, the same messages in each, placeholders kept, and every text its code marks or its settings
/// show translated.
/// </summary>
public sealed partial class ModTextTests
{
    #region The mods

    /// <summary>
    /// The full name of the catalogue reader compiled into each mod.
    /// </summary>
    const string ReaderType = "GutenStructure.Localisation.ModText";

    /// <summary>
    /// The embedded catalogues' name prefix (ModText.ResourcePrefix).
    /// </summary>
    const string Prefix = "GutenStructure.Locale.";

    /// <summary>
    /// The Kenshi languages (ModText.Languages).
    /// </summary>
    static readonly string[] Languages = ["de_DE", "es_ES", "fr_FR", "it_IT", "ja_JP", "ko_KR", "pt_BR", "ru_RU", "uk_UA", "zh_CN"];

    /// <summary>
    /// The mod assemblies in the test output that carry catalogues and are built from this repository (a framework the lock downloads is
    /// checked in its own).
    /// </summary>
    static readonly Lazy<Assembly[]> Mods = new(FindMods);

    [Fact]
    public void At_least_one_mod_carries_catalogues() => Assert.NotEmpty(Mods.Value);

    static Assembly[] FindMods() =>
    [
        .. Directory.GetFiles(AppContext.BaseDirectory, "*.dll")
            .Select(TryLoad)
            .Where(a => a?.GetType(ReaderType) is not null && a.GetManifestResourceNames().Any(n => n.StartsWith(Prefix, StringComparison.Ordinal)))
            .Cast<Assembly>()
            .Where(a => Project(a) is not null)
            .OrderBy(a => a.GetName().Name, StringComparer.Ordinal),
    ];

    static Assembly? TryLoad(string path)
    {
        try
        {
            return Assembly.Load(AssemblyName.GetAssemblyName(path));
        }
        catch (Exception e) when (e is BadImageFormatException or FileLoadException or FileNotFoundException)
        {
            return null;
        }
    }

    #endregion

    #region Catalogues

    [Fact]
    public void Every_Kenshi_language_has_a_catalogue()
    {
        var missing = Mods.Value
            .SelectMany(mod => Languages.Where(code => mod.GetManifestResourceInfo(Prefix + code + ".json") is null).Select(code => $"{Name(mod)}: {code}"))
            .ToList();

        Assert.True(missing.Count == 0, "No catalogue for: " + string.Join(", ", missing));
    }

    [Fact]
    public void Every_catalogue_holds_the_same_messages()
    {
        var problems = new List<string>();
        foreach (var mod in Mods.Value)
        {
            var all = Languages.SelectMany(code => Catalogue(mod, code).Keys).ToHashSet(StringComparer.Ordinal);
            foreach (var code in Languages)
            {
                var gaps = all.Except(Catalogue(mod, code).Keys, StringComparer.Ordinal).ToList();
                if (gaps.Count > 0) problems.Add($"{Name(mod)} {code} lacks {gaps.Count}: {Quote(gaps)}");
            }
        }

        Assert.True(problems.Count == 0, string.Join("\n", problems));
    }

    [Fact]
    public void Translations_are_not_blank_and_keep_their_placeholders()
    {
        var problems = new List<string>();
        foreach (var mod in Mods.Value)
        {
            foreach (var code in Languages)
            {
                foreach (var (english, translation) in Catalogue(mod, code))
                {
                    if (string.IsNullOrWhiteSpace(translation)) problems.Add($"{Name(mod)} {code}: blank \"{english}\"");
                    else if (!Placeholders(english).SequenceEqual(Placeholders(translation)))
                        problems.Add($"{Name(mod)} {code}: placeholders differ in \"{english}\" -> \"{translation}\"");
                }
            }
        }

        Assert.True(problems.Count == 0, string.Join("\n", problems));
    }

    [Fact]
    public void English_and_unknown_texts_come_back_unchanged()
    {
        foreach (var mod in Mods.Value)
        {
            string any = Catalogue(mod, Languages[0]).Keys.FirstOrDefault() ?? "Close";

            Assert.Equal(any, Lookup(mod, "en_GB", any));
            Assert.Equal("No such text 42", Lookup(mod, Languages[0], "No such text 42"));
        }
    }

    [Fact]
    public void A_language_is_found_by_its_code_or_its_language_part()
    {
        foreach (var mod in Mods.Value)
        {
            var (english, german) = Catalogue(mod, "de_DE").First();

            Assert.Equal(german, Lookup(mod, "DE-de", english));
            Assert.Equal(german, Lookup(mod, "de_AT", english));
        }
    }

    static string[] Placeholders(string text) => [.. PlaceholderPattern().Matches(text).Select(m => m.Value).Order(StringComparer.Ordinal)];

    [GeneratedRegex(@"\{\d+\}")]
    private static partial Regex PlaceholderPattern();

    #endregion

    #region Texts the mod shows

    /// <summary>
    /// <c>ModText.Get</c>, <c>Format</c> or <c>Mark</c> called with plain string literals, alone or joined with <c>+</c> (an <c>@</c> or
    /// interpolated string is not read).
    /// </summary>
    [GeneratedRegex(@"ModText\.(?:Get|Format|Mark)\(\s*((?:""(?:[^""\\\r\n]|\\.)*""\s*\+\s*)*""(?:[^""\\\r\n]|\\.)*"")")]
    private static partial Regex MarkedText();

    /// <summary>
    /// One string literal of a marked text that the code joins with <c>+</c>.
    /// </summary>
    [GeneratedRegex(@"""((?:[^""\\\r\n]|\\.)*)""")]
    private static partial Regex Literal();

    [Fact]
    public void Every_text_the_code_marks_is_in_the_catalogues()
    {
        var problems = new List<string>();
        foreach (var mod in Mods.Value)
        {
            var catalogue = Catalogue(mod, Languages[0]);
            var missing = SourceTexts(mod).Where(text => !catalogue.ContainsKey(text)).Distinct().ToList();
            if (missing.Count > 0) problems.Add($"{Name(mod)} lacks {missing.Count}: {Quote(missing)}");
        }

        Assert.True(problems.Count == 0, string.Join("\n", problems));
    }

    [Fact]
    public void Every_setting_text_is_in_the_catalogues()
    {
        var problems = new List<string>();
        foreach (var mod in Mods.Value)
        {
            var catalogue = Catalogue(mod, Languages[0]);
            var missing = SettingTexts(mod).Where(text => !catalogue.ContainsKey(text)).Distinct().ToList();
            if (missing.Count > 0) problems.Add($"{Name(mod)} lacks {missing.Count}: {Quote(missing)}");
        }

        Assert.True(problems.Count == 0, string.Join("\n", problems));
    }

    /// <summary>
    /// The texts the mod's source marks: the folder holding <c>&lt;assembly name&gt;.csproj</c> under the repository.
    /// </summary>
    static IEnumerable<string> SourceTexts(Assembly mod)
    {
        string folder = Path.GetDirectoryName(Project(mod))!;
        var files = Directory.EnumerateFiles(folder, "*.cs", SearchOption.AllDirectories)
            .Where(f => !f.Contains($"{Path.DirectorySeparatorChar}obj{Path.DirectorySeparatorChar}", StringComparison.Ordinal)
                && !f.Contains($"{Path.DirectorySeparatorChar}bin{Path.DirectorySeparatorChar}", StringComparison.Ordinal));
        return files.SelectMany(f => MarkedText().Matches(File.ReadAllText(f)).Select(m => Joined(m.Groups[1].Value)));
    }

    /// <summary>
    /// A marked text's literals joined, as the code joins them: <c>"a" + "b"</c> is <c>ab</c>.
    /// </summary>
    static string Joined(string literals)
    {
        return string.Concat(Literal().Matches(literals).Select(l => Unescape(l.Groups[1].Value)));
    }

    /// <summary>
    /// The project <c>&lt;assembly name&gt;.csproj</c> under the repository, outside the engine and GutenStructure submodules; null for none.
    /// </summary>
    static string? Project(Assembly mod)
    {
        char s = Path.DirectorySeparatorChar;
        return Directory.EnumerateFiles(RepositoryRoot(), mod.GetName().Name + ".csproj", SearchOption.AllDirectories)
            .FirstOrDefault(p => !p.Contains($"{s}engine{s}", StringComparison.Ordinal) && !p.Contains($"{s}build{s}", StringComparison.Ordinal));
    }

    /// <summary>
    /// The labels, hints, sub-groups, choices and buttons of every <see cref="SettingAttribute"/> in the mod, but the What's new window's
    /// hidden <c>SeenVersion</c>, which no player sees.
    /// </summary>
    static IEnumerable<string> SettingTexts(Assembly mod)
    {
        const BindingFlags all = BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Instance | BindingFlags.Static;
        var settings = mod.GetTypes()
            .SelectMany(t => t.GetMembers(all))
            .Where(m => m.Name != "SeenVersion")
            .Select(m => m.GetCustomAttribute<SettingAttribute>())
            .OfType<SettingAttribute>();
        foreach (var s in settings)
        {
            yield return s.Label;
            foreach (var text in new[] { s.Hint, s.SubGroup, s.Button }.Concat(s.Options))
            {
                if (text.Length > 0) yield return text;
            }
        }
    }

    static string Unescape(string literal)
    {
        var text = new StringBuilder(literal.Length);
        for (int i = 0; i < literal.Length; i++)
        {
            if (literal[i] != '\\' || i + 1 == literal.Length)
            {
                text.Append(literal[i]);
                continue;
            }

            char next = literal[++i];
            text.Append(next switch { 'n' => '\n', 't' => '\t', 'r' => '\r', '0' => '\0', _ => next });
        }

        return text.ToString();
    }

    /// <summary>
    /// The repository the tests were built from (Meitou.Localisation.targets stamps it as assembly metadata).
    /// </summary>
    static string RepositoryRoot() =>
        typeof(ModTextTests).Assembly.GetCustomAttributes<AssemblyMetadataAttribute>().Single(a => a.Key == "MeitouRepositoryRoot").Value!;

    #endregion

    #region Reading a mod's catalogues

    static string Name(Assembly mod) => mod.GetName().Name!;

    static IReadOnlyDictionary<string, string> Catalogue(Assembly mod, string language) =>
        (IReadOnlyDictionary<string, string>)Reader(mod).GetMethod("Catalogue")!.Invoke(null, [language])!;

    static string Lookup(Assembly mod, string language, string english) =>
        (string)Reader(mod).GetMethod("Lookup")!.Invoke(null, [language, english])!;

    static Type Reader(Assembly mod) => mod.GetType(ReaderType, throwOnError: true)!;

    static string Quote(IEnumerable<string> texts) => string.Join(" | ", texts.Take(40).Select(t => $"\"{t}\""));

    #endregion
}
