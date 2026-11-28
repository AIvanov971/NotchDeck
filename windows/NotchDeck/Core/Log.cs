using System;
using System.IO;

namespace NotchDeck.Core;

/// <summary>Tiny append-only log at %APPDATA%\NotchDeck\log.txt (kept under ~1 MB).</summary>
public static class Log
{
    private static readonly object Gate = new();
    private static string FilePath => Path.Combine(AppSettings.DataDirectory, "log.txt");

    public static void Write(string message)
    {
        try
        {
            lock (Gate)
            {
                Directory.CreateDirectory(AppSettings.DataDirectory);
                var info = new FileInfo(FilePath);
                if (info.Exists && info.Length > 1_000_000) info.Delete();
                File.AppendAllText(FilePath, $"{DateTime.Now:yyyy-MM-dd HH:mm:ss}  {message}{Environment.NewLine}");
            }
        }
        catch
        {
            // Logging must never take the app down.
        }
    }

    public static void Error(Exception ex) => Write(ex.ToString());
}
