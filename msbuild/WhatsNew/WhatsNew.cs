// The What's new window every published Meitou mod shows (GutenStructure docs/whats-new.md). Meitou.WhatsNew.targets compiles this file into each
// mod that keeps a changes.json beside its meitou.json, so it is a shared convention, not a framework: no mod references another for it. The
// types are internal; each mod has its own copy, and only its tests see it (InternalsVisibleTo).
using System.Numerics;
using System.Text.Json;
using Meitou.Content;
using Meitou.Game.Ui;
using Meitou.Localisation;
using Meitou.Modding;

namespace GutenStructure.WhatsNew;

/// <summary>
/// One release's changes as players see them: its version and one line per change.
/// </summary>
internal sealed record WhatsNewRelease(string Version, IReadOnlyList<string> Lines);

/// <summary>
/// The mod's releases from its embedded <c>changes.json</c> (newest first), and the rules for when the window shows and what it lists.
/// </summary>
internal static class WhatsNewChanges
{
    /// <summary>
    /// The embedded resource's name (Meitou.WhatsNew.targets embeds the mod's <c>changes.json</c> under it).
    /// </summary>
    public const string Resource = "GutenStructure.WhatsNew.changes.json";

    /// <summary>
    /// The most releases listed for a player whose last seen version is not known (the window is new to the mod, or the mod to the player).
    /// </summary>
    public const int UnknownShows = 5;

    /// <summary>
    /// How engine-update's own entry starts (GutenStructure scripts/engine_update.py): a release with only such lines changes nothing else.
    /// </summary>
    public const string EngineLine = "Works with Meitou ";

    /// <summary>
    /// Field names in <c>changes.json</c> are lower case.
    /// </summary>
    static readonly JsonSerializerOptions JsonOptions = new() { PropertyNameCaseInsensitive = true };

    /// <summary>
    /// Every release of the mod, newest first.
    /// </summary>
    public static IReadOnlyList<WhatsNewRelease> All { get; } = Load();

    /// <summary>
    /// Reads the embedded <c>changes.json</c>: an array of <c>{"version", "lines"}</c>, newest first.
    /// </summary>
    static List<WhatsNewRelease> Load()
    {
        using var stream = typeof(WhatsNewChanges).Assembly.GetManifestResourceStream(Resource)
            ?? throw new InvalidOperationException("changes.json is not embedded (Meitou.WhatsNew.targets)");

        return Parse(stream);
    }

    /// <summary>
    /// The releases in a <c>changes.json</c>.
    /// </summary>
    public static List<WhatsNewRelease> Parse(Stream json)
    {
        var entries = JsonSerializer.Deserialize<List<Entry>>(json, JsonOptions) ?? [];

        return [.. entries.Select(e => new WhatsNewRelease(e.Version, e.Lines))];
    }

    /// <summary>
    /// One entry as stored in <c>changes.json</c>.
    /// </summary>
    sealed record Entry(string Version, List<string> Lines);

    /// <summary>
    /// The releases of <paramref name="all"/> after <paramref name="seen"/> up to <paramref name="current"/>, newest first; with no
    /// <paramref name="seen"/>, the newest <see cref="UnknownShows"/>.
    /// </summary>
    public static List<WhatsNewRelease> Since(IEnumerable<WhatsNewRelease> all, CodeModVersion? seen, CodeModVersion current)
    {
        var shown = all.Where(r => CodeModVersion.TryParse(r.Version, out var v) && v.CompareTo(current) <= 0
            && (seen is not { } s || v.CompareTo(s) > 0));

        return seen is null ? [.. shown.Take(UnknownShows)] : [.. shown];
    }

    /// <summary>
    /// Whether <paramref name="releases"/> change something besides the Meitou version the mod needs.
    /// </summary>
    public static bool Tell(IEnumerable<WhatsNewRelease> releases) =>
        releases.SelectMany(r => r.Lines).Any(line => !line.StartsWith(EngineLine, StringComparison.Ordinal));

    /// <summary>
    /// What a ready world does with the window: the releases to list (empty: no window), and the version to keep as seen at once (null: none
    /// now; closing the window keeps it). <paramref name="seen"/> is the version kept (empty for none); <paramref name="playedBefore"/> says
    /// whether the loaded save had the mod (null: the mod cannot tell, so a player with nothing kept is shown the newest releases). A player
    /// new to the mod is shown nothing and starts from this version; releases that only change the Meitou version open no window and stay
    /// listed for the next one.
    /// </summary>
    public static (List<WhatsNewRelease> Shown, string? Keep) Plan(IEnumerable<WhatsNewRelease> all, string seen, CodeModVersion current,
        bool? playedBefore)
    {
        bool known = CodeModVersion.TryParse(seen, out var last);
        if (known && current.CompareTo(last) <= 0) return ([], null);
        if (!known && playedBefore == false) return ([], current.ToString());

        var shown = Since(all, known ? last : null, current);
        if (Tell(shown)) return (shown, null);

        return ([], shown.Count == 0 ? current.ToString() : null);
    }
}

/// <summary>
/// The What's new window: once a world is ready, when the mod is newer than the version the player last saw it at, it lists the releases since
/// (<see cref="WhatsNewChanges"/>). Its X, a click outside it or Esc closes it, and the version is then kept as seen in the mod's hidden
/// <c>SeenVersion</c> setting. Several mods' windows open one after another, never on top of each other. Host thread.
/// </summary>
internal sealed class WhatsNewWindow : IUiExtension
{
    #region Setup

    /// <summary>
    /// The settings key every mod keeps its seen version under: a hidden <c>string SeenVersion</c> [Setting] of its settings object.
    /// </summary>
    public const string SeenKey = "SeenVersion";

    /// <summary>
    /// The process-wide slot naming the mod whose window is open (an AppDomain value, so mods share it without referencing each other).
    /// </summary>
    public const string OpenSlot = "meitou.whats-new.open";

    /// <summary>
    /// The mod's id, name and version.
    /// </summary>
    readonly string _modId, _modName;

    /// <summary>
    /// The mod's version now.
    /// </summary>
    readonly CodeModVersion _current;

    /// <summary>
    /// The version last seen ("" for none), and how to keep a new one.
    /// </summary>
    readonly Func<string> _seen;

    /// <summary>
    /// Keeps a version as seen.
    /// </summary>
    readonly Action<string> _keep;

    /// <summary>
    /// Whether a world is ready, and whether its save had the mod (null: not known).
    /// </summary>
    readonly Func<bool> _ready;

    /// <summary>
    /// Whether the loaded save had the mod's data; null when the mod cannot tell.
    /// </summary>
    readonly Func<bool?>? _playedBefore;

    /// <summary>
    /// The releases the window lists.
    /// </summary>
    readonly IReadOnlyList<WhatsNewRelease> _all;

    /// <summary>
    /// Adds the window to the mod: <paramref name="settings"/> is the group <see cref="ModContext.AddSettings"/> returned, holding a hidden
    /// <c>SeenVersion</c>; <paramref name="ready"/> says when a world is ready (default: once the world has ticked); <paramref name="playedBefore"/>
    /// whether the loaded save had the mod (default: not known). During <see cref="IMod.Initialize"/>.
    /// </summary>
    public static WhatsNewWindow Add(ModContext context, ModSettingsGroup settings, Func<bool>? ready = null, Func<bool?>? playedBefore = null)
    {
        var seen = settings.Settings.FirstOrDefault(s => s.Key == SeenKey)
            ?? throw new InvalidOperationException($"{context.Id}: its settings need a hidden string {SeenKey} for the What's new window.");
        var current = context.Manifest.Version ?? throw new InvalidOperationException($"{context.Id}: meitou.json has no version.");
        var window = new WhatsNewWindow(context.Id, context.Name, current, () => seen.Text, version => seen.Set(version),
            ready ?? (() => context.Tick > 0), playedBefore, WhatsNewChanges.All);
        context.AddUi(window);
        return window;
    }

    /// <summary>
    /// A window for the mod <paramref name="modId"/> named <paramref name="modName"/> at <paramref name="current"/>, listing from
    /// <paramref name="all"/>. Keeps the seen version through <paramref name="keep"/>, which must change the registered setting
    /// (<see cref="ModSetting.Set"/>) so the game saves it.
    /// </summary>
    public WhatsNewWindow(string modId, string modName, CodeModVersion current, Func<string> seen, Action<string> keep, Func<bool> ready,
        Func<bool?>? playedBefore, IReadOnlyList<WhatsNewRelease> all)
    {
        _modId = modId;
        _modName = modName;
        _current = current;
        _seen = seen;
        _keep = keep;
        _ready = ready;
        _playedBefore = playedBefore;
        _all = all;
    }

    public string Id => _modId + ".whats-new";

    #endregion

    #region State

    /// <summary>
    /// Whether the decision was made for the world now ready.
    /// </summary>
    bool _decided;

    /// <summary>
    /// The releases to list; empty while there is nothing to show.
    /// </summary>
    List<WhatsNewRelease> _shown = [];

    /// <summary>
    /// Whether the window is open (another mod's window may hold it back while it waits).
    /// </summary>
    public bool IsOpen => _shown.Count > 0 && Owns();

    /// <summary>
    /// The releases waiting to be listed or listed now.
    /// </summary>
    public IReadOnlyList<WhatsNewRelease> Shown => _shown;

    /// <summary>
    /// Once a world is ready (again after one was not): decides whether to list releases, or keeps this version as seen at once.
    /// </summary>
    public void Decide()
    {
        if (!_ready())
        {
            _decided = false;
            return;
        }

        if (_decided) return;

        _decided = true;
        var (shown, keep) = WhatsNewChanges.Plan(_all, _seen(), _current, _playedBefore?.Invoke());
        _shown = shown;
        if (keep is not null) _keep(keep);
    }

    /// <summary>
    /// Closes the window and keeps the version as seen.
    /// </summary>
    public void Close()
    {
        if (_shown.Count == 0) return;

        _shown = [];
        _keep(_current.ToString());
        if (Owns()) AppDomain.CurrentDomain.SetData(OpenSlot, null);
    }

    /// <summary>
    /// Whether this window holds the shared slot, taking it when no other mod's window does.
    /// </summary>
    bool Owns()
    {
        var holder = AppDomain.CurrentDomain.GetData(OpenSlot) as string;
        if (holder == _modId) return true;
        if (holder is not null) return false;

        AppDomain.CurrentDomain.SetData(OpenSlot, _modId);
        return true;
    }

    #endregion

    #region Window

    /// <summary>
    /// The window's size, pixels.
    /// </summary>
    const float Width = 620, Height = 440, Margin = 18;

    /// <summary>
    /// The most characters a row of a change holds (labels do not wrap by themselves).
    /// </summary>
    public const int WrapAt = 70;

    /// <summary>
    /// The registered styles and close action.
    /// </summary>
    string _dim = "", _panel = "", _title = "", _head = "", _text = "", _close = "", _action = "";

    /// <summary>
    /// Registers the styles, the close action, Esc and the control, in the HUD's overlay.
    /// </summary>
    public void Register(UiRegistration registration)
    {
        _dim = registration.RegisterStyle("whats-new-dim", new UiStyle { Background = new Vector4(0, 0, 0, 0.45f) });
        _panel = registration.RegisterStyle("whats-new-panel", new UiStyle { Background = new Vector4(0.07f, 0.07f, 0.06f, 0.97f) });
        _title = registration.RegisterStyle("whats-new-title", Label(new Vector4(0.95f, 0.85f, 0.55f, 1), 1.15f));
        _head = registration.RegisterStyle("whats-new-head", Label(new Vector4(0.85f, 0.75f, 0.5f, 1), 1));
        _text = registration.RegisterStyle("whats-new-text", Label(new Vector4(0.92f, 0.92f, 0.88f, 1), 0.95f) with { TextAlign = "Left Top" });
        _close = registration.RegisterStyle("whats-new-close", new UiStyle
        {
            Background = new Vector4(0.24f, 0.21f, 0.16f, 1),
            Hover = new Vector4(0.36f, 0.31f, 0.22f, 1),
            Text = new Vector4(0.95f, 0.92f, 0.85f, 1),
            TextAlign = "Center",
        });
        _action = registration.RegisterAction("whats-new-close", _ => Close());
        registration.AddKeyInput(Key);
        string control = registration.RegisterControl("whats-new", _ => Frame());
        registration.Contribute(UiSlots.Overlay, frame => frame.CreateControl(control), order: 30);
    }

    /// <summary>
    /// Esc closes the window while it is open.
    /// </summary>
    bool Key(UiKeyInput input)
    {
        if (!input.Cancel || !IsOpen) return false;

        Close();
        return true;
    }

    /// <summary>
    /// The window this frame: first, once a world is ready, whether to open it.
    /// </summary>
    UiNode Frame()
    {
        Decide();
        if (!IsOpen) return new UiNode("whats-new") { Visible = false };

        return Build();
    }

    /// <summary>
    /// The window's nodes: a dim backdrop over the screen (a click on it closes the window) under the panel, which lists each release.
    /// </summary>
    public UiNode Build()
    {
        var root = new UiNode("whats-new") { Pickable = false };
        root.Children.Add(new UiNode("whats-new-backdrop", UiNodeKind.Button) { Style = _dim, Action = _action });
        var placement = new UiPlacement(Width, Height, Left: new UiLength(-Width / 2, 0.5f), Top: new UiLength(-Height / 2, 0.5f));
        var panel = new UiNode("whats-new-panel") { Placement = placement, Style = _panel };
        string title = WhatsNewTitle.For(Loc.Language.Code, _modName, _current.ToString());
        panel.Children.Add(Text("whats-new-title", title, Margin, 12, Width - Margin * 2 - 40, 28, _title));
        panel.Children.Add(new UiNode("whats-new-x", UiNodeKind.Button)
        {
            Placement = new UiPlacement(30, 28, Left: Width - Margin - 30, Top: 12),
            Style = _close,
            Text = "×",
            Action = _action,
        });

        panel.Children.Add(List());
        root.Children.Add(panel);
        return root;
    }

    /// <summary>
    /// The scrolling list: each release's version, then its lines, wrapped.
    /// </summary>
    UiNode List()
    {
        var list = new UiNode("whats-new-list", UiNodeKind.ScrollView)
        {
            Placement = new UiPlacement(Width - Margin * 2, Height - 60 - Margin, Left: Margin, Top: 52),
            ScrollStep = 48,
        };

        float y = 0;
        int n = 0;
        foreach (var release in _shown)
        {
            list.Children.Add(Text($"whats-new-v{n++}", release.Version, 0, y, Width - Margin * 2 - 20, 24, _head));
            y += 26;
            foreach (string line in release.Lines)
            {
                bool first = true;
                foreach (string row in Wrap(line, WrapAt))
                {
                    list.Children.Add(Text($"whats-new-l{n++}", (first ? "• " : "   ") + row, 8, y, Width - Margin * 2 - 30, 20, _text));
                    first = false;
                    y += 20;
                }

                y += 2;
            }

            y += 10;
        }

        return list;
    }

    /// <summary>
    /// <paramref name="text"/> in rows of at most <paramref name="width"/> characters, broken between words (a longer word gets a row of its own).
    /// </summary>
    public static IEnumerable<string> Wrap(string text, int width)
    {
        var row = new System.Text.StringBuilder();
        foreach (string word in text.Split(' ', StringSplitOptions.RemoveEmptyEntries))
        {
            if (row.Length > 0 && row.Length + 1 + word.Length > width)
            {
                yield return row.ToString();
                row.Clear();
            }

            if (row.Length > 0) row.Append(' ');
            row.Append(word);
        }

        if (row.Length > 0) yield return row.ToString();
    }

    /// <summary>
    /// A text node.
    /// </summary>
    static UiNode Text(string id, string text, float left, float top, float width, float height, string style) =>
        new(id, UiNodeKind.Label) { Placement = new UiPlacement(width, height, Left: left, Top: top), Style = style, Text = text };

    /// <summary>
    /// A label style.
    /// </summary>
    static UiStyle Label(Vector4 colour, float scale) => new() { Text = colour, TextScale = scale, TextAlign = "Left VCenter" };

    #endregion
}

/// <summary>
/// The window's title in each Kenshi language (docs/translations.md); the window's only text of its own besides the mod's lines.
/// </summary>
internal static class WhatsNewTitle
{
    /// <summary>
    /// The title pattern by language code: <c>{1}</c> the mod's name, <c>{2}</c> its version.
    /// </summary>
    public static readonly IReadOnlyDictionary<string, string> Patterns = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase)
    {
        ["en_GB"] = "{1} {2}: what's new",
        ["de_DE"] = "{1} {2}: Was ist neu",
        ["es_ES"] = "{1} {2}: novedades",
        ["fr_FR"] = "{1} {2} : quoi de neuf",
        ["it_IT"] = "{1} {2}: novità",
        ["ja_JP"] = "{1} {2}：更新内容",
        ["ko_KR"] = "{1} {2}: 새로운 소식",
        ["pt_BR"] = "{1} {2}: novidades",
        ["ru_RU"] = "{1} {2}: что нового",
        ["uk_UA"] = "{1} {2}: що нового",
        ["zh_CN"] = "{1} {2}：更新内容",
    };

    /// <summary>
    /// The title in <paramref name="language"/> (its code, else its language part), English for any other.
    /// </summary>
    public static string For(string language, string mod, string version)
    {
        string code = language.Replace('-', '_');
        string part = code.Split('_')[0];
        string pattern = Patterns.GetValueOrDefault(code)
            ?? Patterns.FirstOrDefault(p => p.Key.Split('_')[0].Equals(part, StringComparison.OrdinalIgnoreCase)).Value
            ?? Patterns["en_GB"];
        return Loc.Format(pattern, mod, version);
    }
}
