using System;
using System.IO;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace NotchDeck.Core;

/// <summary>
/// settings.json as a JSON tree, read and written by dotted path
/// (<see cref="SettingsKeys"/>). Unknown properties are kept, so settings from a
/// newer or older version survive a round trip.
/// </summary>
public sealed class SettingsStore
{
    private static readonly JsonSerializerOptions WriteOptions = new() { WriteIndented = true };

    private readonly Action<string>? _log;

    private SettingsStore(string? filePath, JsonObject root, Action<string>? log)
    {
        FilePath = filePath;
        Root = root;
        _log = log;
    }

    /// <summary>Null for an in-memory store (tests, or before <c>Load</c>).</summary>
    public string? FilePath { get; }

    public JsonObject Root { get; }

    public static SettingsStore InMemory(JsonObject? root = null) =>
        new(null, root ?? new JsonObject { [SettingsKeys.SchemaVersion] = SettingsMigration.CurrentVersion }, null);

    /// <summary>
    /// Opens settings.json. A missing file gives defaults. An unreadable file is kept as
    /// settings.corrupt-&lt;time&gt;.json and defaults are used, instead of silently
    /// losing it. A v1 file is backed up once as settings.v1.json, migrated and saved.
    /// </summary>
    public static SettingsStore Load(string filePath, Action<string>? log = null, DateTime? now = null)
    {
        if (!File.Exists(filePath)) return Fresh(filePath, log);

        JsonObject? root = null;
        try
        {
            root = JsonNode.Parse(File.ReadAllText(filePath)) as JsonObject;
        }
        catch (Exception ex) when (ex is JsonException or IOException or UnauthorizedAccessException)
        {
            log?.Invoke("Couldn't read settings: " + ex.Message);
        }

        if (root is null)
        {
            var stamp = (now ?? DateTime.Now).ToString("yyyyMMdd-HHmmss");
            var backup = Path.Combine(Path.GetDirectoryName(filePath) ?? ".", $"settings.corrupt-{stamp}.json");
            TryCopy(filePath, backup, log);
            log?.Invoke($"Settings were unreadable; kept them as {Path.GetFileName(backup)} and started from defaults.");
            return Fresh(filePath, log);
        }

        var store = new SettingsStore(filePath, root, log);
        if (SettingsMigration.VersionOf(root) < SettingsMigration.CurrentVersion)
        {
            var backup = Path.Combine(Path.GetDirectoryName(filePath) ?? ".", "settings.v1.json");
            if (!File.Exists(backup)) TryCopy(filePath, backup, log);
            int copied = SettingsMigration.Migrate(root);
            log?.Invoke($"Moved {copied} settings to the v2 layout.");
            store.Save();
        }
        return store;
    }

    private static SettingsStore Fresh(string filePath, Action<string>? log) =>
        new(filePath, new JsonObject { [SettingsKeys.SchemaVersion] = SettingsMigration.CurrentVersion }, log);

    /// <summary>The value at <paramref name="path"/>, or <paramref name="fallback"/> if it's missing or the wrong type.</summary>
    public T Get<T>(string path, T fallback)
    {
        if (Find(Root, path) is not JsonValue value) return fallback;
        try
        {
            return value.TryGetValue(out T? result) && result is not null ? result : fallback;
        }
        catch (Exception ex) when (ex is FormatException or InvalidOperationException)
        {
            return fallback;
        }
    }

    public bool Has(string path) => Find(Root, path) is not null;

    /// <summary>Sets a value and saves the file.</summary>
    public void Set<T>(string path, T value)
    {
        Put(Root, path, JsonValue.Create(value));
        Save();
    }

    /// <summary>Writes settings.json atomically (temp file, then replace).</summary>
    public void Save()
    {
        if (FilePath is null) return;
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(FilePath) ?? ".");
            var temp = FilePath + ".tmp";
            File.WriteAllText(temp, Root.ToJsonString(WriteOptions));
            File.Move(temp, FilePath, overwrite: true);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            _log?.Invoke("Couldn't save settings: " + ex.Message);
        }
    }

    internal static JsonNode? Find(JsonObject root, string path)
    {
        JsonNode? node = root;
        foreach (var part in path.Split('.'))
        {
            if (node is not JsonObject obj || !obj.TryGetPropertyValue(part, out node)) return null;
        }
        return node;
    }

    internal static void Put(JsonObject root, string path, JsonNode? value)
    {
        var parts = path.Split('.');
        var obj = root;
        for (int i = 0; i < parts.Length - 1; i++)
        {
            if (obj[parts[i]] is not JsonObject child)
            {
                child = new JsonObject();
                obj[parts[i]] = child;
            }
            obj = child;
        }
        obj[parts[^1]] = value;
    }

    private static void TryCopy(string from, string to, Action<string>? log)
    {
        try
        {
            File.Copy(from, to, overwrite: false);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            log?.Invoke($"Couldn't back up settings to {Path.GetFileName(to)}: {ex.Message}");
        }
    }
}
