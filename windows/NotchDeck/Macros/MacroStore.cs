using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;
using NotchDeck.Core;

namespace NotchDeck.Macros;

/// <summary>Macros are stored one per file in %APPDATA%\NotchDeck\Macros\&lt;id&gt;.json.</summary>
public sealed class MacroStore
{
    public static string Folder { get; } = Path.Combine(AppSettings.DataDirectory, "Macros");

    public static readonly JsonSerializerOptions Json = new()
    {
        WriteIndented = true,
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        PropertyNameCaseInsensitive = true,
        // Hand-written or AI-written JSON may put "type" anywhere in a step.
        AllowOutOfOrderMetadataProperties = true,
    };

    public List<Macro> LoadAll()
    {
        var result = new List<Macro>();
        if (!Directory.Exists(Folder)) return result;
        foreach (var file in Directory.EnumerateFiles(Folder, "*.json"))
        {
            try
            {
                var macro = JsonSerializer.Deserialize<Macro>(File.ReadAllText(file), Json);
                if (macro is not null) result.Add(macro);
            }
            catch (Exception ex)
            {
                Log.Write($"Skipping unreadable macro {Path.GetFileName(file)}: {ex.Message}");
            }
        }
        return result.OrderByDescending(m => m.CreatedAt).ToList();
    }

    public void Save(Macro macro)
    {
        try
        {
            Directory.CreateDirectory(Folder);
            var path = PathFor(macro);
            var temp = path + ".tmp";
            File.WriteAllText(temp, JsonSerializer.Serialize(macro, Json));
            File.Move(temp, path, overwrite: true);
        }
        catch (Exception ex)
        {
            Log.Error(ex);
        }
    }

    public void Delete(Macro macro)
    {
        try
        {
            var path = PathFor(macro);
            if (File.Exists(path)) File.Delete(path);
        }
        catch (Exception ex)
        {
            Log.Error(ex);
        }
    }

    private static string PathFor(Macro macro)
    {
        // Ids are generated as hex GUIDs, but imported files could carry anything.
        var safe = string.Concat(macro.Id.Where(c => char.IsLetterOrDigit(c) || c is '-' or '_'));
        if (safe.Length == 0) macro.Id = safe = Guid.NewGuid().ToString("N");
        return Path.Combine(Folder, safe + ".json");
    }
}
