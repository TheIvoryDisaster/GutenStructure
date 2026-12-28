// Tests for the What's new window (GutenStructure docs/whats-new.md), compiled into a mod's test project that sets MeitouWhatsNewTests: the
// mod's own changes.json and settings, and the window's shared rules.
using System.Reflection;
using System.Text;
using GutenStructure.WhatsNew;
using Meitou.Content;
using Meitou.Modding;

namespace GutenStructure.WhatsNew.Tests;

/// <summary>
/// The What's new window: the mod's list, its hidden seen version, when the window shows and what it lists.
/// </summary>
public sealed class WhatsNewTests
{
    #region The mod's list

    /// <summary>
    /// The mod's assembly (the one the window is compiled into).
    /// </summary>
    static readonly Assembly ModAssembly = typeof(WhatsNewChanges).Assembly;

    [Fact]
    public void The_newest_release_is_the_mods_version()
    {
        string version = ModAssembly.GetCustomAttribute<AssemblyInformationalVersionAttribute>()!.InformationalVersion.Split('+')[0];

        Assert.Equal(version, WhatsNewChanges.All[0].Version);
    }

    [Fact]
    public void Every_release_has_a_version_and_lines_newest_first()
    {
        var versions = WhatsNewChanges.All.Select(r => V(r.Version)).ToList();

        Assert.All(WhatsNewChanges.All, r => Assert.NotEmpty(r.Lines));
        Assert.All(WhatsNewChanges.All.SelectMany(r => r.Lines), line => Assert.False(string.IsNullOrWhiteSpace(line)));
        Assert.Equal(versions.OrderDescending(), versions);
        Assert.Equal(versions.Count, versions.Distinct().Count());
    }

    [Fact]
    public void The_mod_keeps_the_seen_version_in_a_hidden_string_setting()
    {
        var seen = ModAssembly.GetTypes()
            .Select(t => t.GetProperty(WhatsNewWindow.SeenKey, BindingFlags.Public | BindingFlags.Instance))
            .SingleOrDefault(p => p?.GetCustomAttribute<SettingAttribute>() is not null);

        Assert.NotNull(seen);
        Assert.Equal(typeof(string), seen.PropertyType);
        Assert.NotEmpty(seen.GetCustomAttribute<SettingAttribute>()!.VisibleWhen);
    }

    #endregion

    #region The title

    [Theory]
    [InlineData("en_GB", "Storage 1.2.0: what's new")]
    [InlineData("de_DE", "Storage 1.2.0: Was ist neu")]
    [InlineData("pt-BR", "Storage 1.2.0: novidades")]
    [InlineData("ru", "Storage 1.2.0: что нового")]
    [InlineData("uk", "Storage 1.2.0: що нового")]
    [InlineData("xx_YY", "Storage 1.2.0: what's new")]
    public void The_title_is_in_the_games_language(string language, string title) =>
        Assert.Equal(title, WhatsNewTitle.For(language, "Storage", "1.2.0"));

    [Fact]
    public void The_title_has_every_Kenshi_language()
    {
        string[] kenshi = ["en_GB", "de_DE", "es_ES", "fr_FR", "it_IT", "ja_JP", "ko_KR", "pt_BR", "ru_RU", "uk_UA", "zh_CN"];

        Assert.Equal(kenshi.Order(), WhatsNewTitle.Patterns.Keys.Order());
        Assert.All(WhatsNewTitle.Patterns.Values, p => Assert.True(p.Contains("{1}") && p.Contains("{2}"), p));
    }

    #endregion

    #region Shared rules

    /// <summary>
    /// A list of releases 0.1.1 to 0.1.8; 0.1.8 and 0.1.7 only move the Meitou version.
    /// </summary>
    static readonly List<WhatsNewRelease> Sample =
    [
        new("0.1.8", [WhatsNewChanges.EngineLine + "0.27.1 and newer (it needs that version now)."]),
        new("0.1.7", [WhatsNewChanges.EngineLine + "0.27.0 and newer (it needs that version now)."]),
        new("0.1.6", ["Six."]),
        new("0.1.5", ["Five."]),
        new("0.1.4", ["Four."]),
        new("0.1.3", ["Three."]),
        new("0.1.2", ["Two."]),
        new("0.1.1", ["One."]),
    ];

    [Fact]
    public void It_lists_the_releases_after_the_one_seen_newest_first()
    {
        var (shown, keep) = WhatsNewChanges.Plan(Sample, "0.1.4", V("0.1.6"), playedBefore: true);

        Assert.Equal(["0.1.6", "0.1.5"], shown.Select(r => r.Version));
        Assert.Null(keep);
    }

    [Fact]
    public void It_shows_nothing_once_this_version_was_seen()
    {
        Assert.Empty(WhatsNewChanges.Plan(Sample, "0.1.6", V("0.1.6"), playedBefore: true).Shown);
        Assert.Empty(WhatsNewChanges.Plan(Sample, "0.1.7", V("0.1.6"), playedBefore: true).Shown);
    }

    [Fact]
    public void Releases_that_only_move_the_Meitou_version_wait_for_the_next_real_change()
    {
        var (shown, keep) = WhatsNewChanges.Plan(Sample, "0.1.6", V("0.1.8"), playedBefore: true);
        Assert.Empty(shown);
        Assert.Null(keep);

        Assert.Equal(["0.1.8", "0.1.7", "0.1.6"], WhatsNewChanges.Plan(Sample, "0.1.5", V("0.1.8"), playedBefore: true).Shown.Select(r => r.Version));
    }

    [Fact]
    public void With_nothing_kept_a_returning_player_sees_the_newest_releases_and_a_new_player_none()
    {
        Assert.Equal(WhatsNewChanges.UnknownShows, WhatsNewChanges.Plan(Sample, "", V("0.1.8"), playedBefore: true).Shown.Count);
        Assert.Equal(WhatsNewChanges.UnknownShows, WhatsNewChanges.Plan(Sample, "", V("0.1.8"), playedBefore: null).Shown.Count);

        var (shown, keep) = WhatsNewChanges.Plan(Sample, "", V("0.1.8"), playedBefore: false);
        Assert.Empty(shown);
        Assert.Equal("0.1.8", keep);
    }

    [Fact]
    public void A_list_is_read_from_changes_json()
    {
        using var json = new MemoryStream(Encoding.UTF8.GetBytes("""[{"version": "1.2.3", "lines": ["A change."]}]"""));

        var release = Assert.Single(WhatsNewChanges.Parse(json));

        Assert.Equal("1.2.3", release.Version);
        Assert.Equal(["A change."], release.Lines);
    }

    [Fact]
    public void A_long_line_wraps_between_words()
    {
        Assert.Equal(["one two", "three", "four five"], WhatsNewWindow.Wrap("one two three four five", 9));
        Assert.All(WhatsNewChanges.All.SelectMany(r => r.Lines).SelectMany(l => WhatsNewWindow.Wrap(l, WhatsNewWindow.WrapAt)),
            row => Assert.True(row.Length <= WhatsNewWindow.WrapAt || !row.Contains(' ')));
    }

    #endregion

    #region The window

    [Fact]
    public void Closing_keeps_the_version_through_the_setting_so_the_game_saves_it()
    {
        var target = new Seen();
        var group = Group(target);
        var changed = new List<string>();
        group.Changed += s => changed.Add(s.Key);
        var setting = group.Settings.Single(s => s.Key == WhatsNewWindow.SeenKey);
        var window = Window("test.a", "0.1.6", () => setting.Text, v => setting.Set(v));

        window.Decide();
        Assert.True(window.IsOpen);
        window.Close();

        Assert.Equal([WhatsNewWindow.SeenKey], changed);
        Assert.Equal("0.1.6", target.SeenVersion);
        Assert.False(window.IsOpen);
        Assert.Null(AppDomain.CurrentDomain.GetData(WhatsNewWindow.OpenSlot));
    }

    [Fact]
    public void Two_mods_windows_open_one_after_the_other()
    {
        string a = "", b = "";
        var first = Window("test.first", "0.1.6", () => a, v => a = v);
        var second = Window("test.second", "0.1.6", () => b, v => b = v);
        first.Decide();
        second.Decide();

        Assert.True(first.IsOpen);
        Assert.False(second.IsOpen);

        first.Close();
        Assert.True(second.IsOpen);
        second.Close();
        Assert.Equal(("0.1.6", "0.1.6"), (a, b));
    }

    [Fact]
    public void The_window_titles_itself_and_lists_every_line()
    {
        string seen = "0.1.4";
        var window = Window("test.c", "0.1.6", () => seen, v => seen = v);
        window.Decide();

        var root = window.Build();
        var texts = Texts(root).ToList();

        Assert.Contains("Test 0.1.6: what's new", texts);
        Assert.Contains("• Six.", texts);
        Assert.Contains("• Five.", texts);
        Assert.DoesNotContain("• Four.", texts);
        window.Close();
    }

    /// <summary>
    /// A window over <see cref="Sample"/> for mod <paramref name="id"/> at <paramref name="current"/>, its world ready.
    /// </summary>
    static WhatsNewWindow Window(string id, string current, Func<string> seen, Action<string> keep) =>
        new(id, "Test", V(current), seen, keep, () => true, () => true, Sample);

    /// <summary>
    /// Every text under <paramref name="node"/>.
    /// </summary>
    static IEnumerable<string> Texts(Meitou.Game.Ui.UiNode node) =>
        node.Children.SelectMany(Texts).Prepend(node.Text ?? "").Where(t => t.Length > 0);

    /// <summary>
    /// A settings object holding only the hidden seen version, as a mod without other settings keeps it.
    /// </summary>
    public sealed class Seen
    {
        /// <summary>
        /// The version whose window the player closed.
        /// </summary>
        [Setting("What's new seen at", VisibleWhen = nameof(Hidden))]
        public string SeenVersion { get; set; } = "";

        /// <summary>
        /// Always false: hides <see cref="SeenVersion"/>.
        /// </summary>
        public bool Hidden => false;
    }

    /// <summary>
    /// The settings group the game makes for <paramref name="target"/> (its constructor is the engine's own).
    /// </summary>
    static ModSettingsGroup Group(object target) =>
        (ModSettingsGroup)Activator.CreateInstance(typeof(ModSettingsGroup), BindingFlags.Instance | BindingFlags.NonPublic, null,
            ["test.mod", "Test", target], null)!;

    #endregion

    /// <summary>
    /// A version from text.
    /// </summary>
    static CodeModVersion V(string text) => CodeModVersion.TryParse(text, out var v) ? v : throw new ArgumentException(text);
}
