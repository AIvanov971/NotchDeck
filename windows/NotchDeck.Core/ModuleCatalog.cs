using System;
using System.Collections.Generic;
using System.Linq;

namespace NotchDeck.Core;

/// <summary>
/// Permanent module IDs, the same as on macOS. They're part of settings keys
/// (<c>modules.&lt;id&gt;.enabled</c>), so an ID is never renamed. The canonical list is
/// <c>shared/modules.json</c>; tests check this file against it.
/// </summary>
public static class ModuleIds
{
    public const string NowPlaying = "nowPlaying";
    public const string Calendar = "calendar";
    public const string Shelf = "shelf";
    public const string Clipboard = "clipboard";
    public const string Macros = "macros";
    public const string Timer = "timer";
    public const string Battery = "battery";
}

/// <summary>Where a module shows up.</summary>
[Flags]
public enum ModulePlacement
{
    None = 0,
    /// <summary>A card on the Home tab.</summary>
    HomeCard = 1 << 0,
    /// <summary>Its own tab in the open island.</summary>
    Tab = 1 << 1,
    /// <summary>A small badge in the open island's header.</summary>
    HeaderBadge = 1 << 2,
    /// <summary>Content beside the island while it's closed.</summary>
    LiveActivity = 1 << 3,
    /// <summary>Works without any view (global shortcuts).</summary>
    Background = 1 << 4,
}

/// <summary>Everything known about a module without running it.</summary>
/// <param name="LegacyEnabledKey">The v1 settings.json property for the on/off switch (migrated once).</param>
public sealed record ModuleDescriptor(
    string Id,
    string DisplayName,
    ModulePlacement Placements,
    bool DefaultEnabled,
    string? LegacyEnabledKey)
{
    /// <summary>The placement names used in shared/modules.json, in its order.</summary>
    public IReadOnlyList<string> PlacementNames =>
        PlacementOrder.Where(p => Placements.HasFlag(p.Placement)).Select(p => p.Name).ToList();

    private static readonly (string Name, ModulePlacement Placement)[] PlacementOrder =
    {
        ("homeCard", ModulePlacement.HomeCard), ("tab", ModulePlacement.Tab),
        ("headerBadge", ModulePlacement.HeaderBadge), ("liveActivity", ModulePlacement.LiveActivity),
        ("background", ModulePlacement.Background),
    };
}

/// <summary>The built-in Windows modules, in the order they appear in the island and in Settings.</summary>
public static class ModuleCatalog
{
    public static readonly ModuleDescriptor NowPlaying =
        new(ModuleIds.NowPlaying, "Now Playing", ModulePlacement.HomeCard | ModulePlacement.LiveActivity, true, "showNowPlaying");
    public static readonly ModuleDescriptor Calendar =
        new(ModuleIds.Calendar, "Calendar", ModulePlacement.HomeCard, true, "showCalendar");
    public static readonly ModuleDescriptor Shelf =
        new(ModuleIds.Shelf, "File shelf", ModulePlacement.Tab, true, "showShelf");
    public static readonly ModuleDescriptor Clipboard =
        new(ModuleIds.Clipboard, "Clipboard history", ModulePlacement.Tab, true, "showClipboard");
    public static readonly ModuleDescriptor Macros =
        new(ModuleIds.Macros, "Macros", ModulePlacement.Tab | ModulePlacement.LiveActivity | ModulePlacement.Background, true, "showMacros");
    public static readonly ModuleDescriptor Timer =
        new(ModuleIds.Timer, "Timer", ModulePlacement.Tab | ModulePlacement.LiveActivity, true, "showTimer");
    public static readonly ModuleDescriptor Battery =
        new(ModuleIds.Battery, "Battery", ModulePlacement.HeaderBadge, true, "showBattery");

    public static IReadOnlyList<ModuleDescriptor> All { get; } =
        new[] { NowPlaying, Calendar, Shelf, Clipboard, Macros, Timer, Battery };

    public static ModuleDescriptor? Find(string id) => All.FirstOrDefault(m => m.Id == id);
}
