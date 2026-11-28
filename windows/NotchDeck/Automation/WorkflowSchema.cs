using System;
using System.Collections.ObjectModel;
using System.Linq;
using System.Text.Json;
using NotchDeck.Interop;
using NotchDeck.Macros;

namespace NotchDeck.Automation;

/// <summary>
/// The JSON format macros are saved, imported and exported in. It is also the format an
/// AI provider reads and writes, so <see cref="FromJson"/> validates everything it is given.
/// </summary>
public static class WorkflowSchema
{
    public static string ToJson(Macro macro) => JsonSerializer.Serialize(macro, MacroStore.Json);

    /// <summary>Parses and validates a macro. Always assigns a fresh id and creation time.</summary>
    /// <exception cref="FormatException">The JSON isn't a valid macro.</exception>
    public static Macro FromJson(string json)
    {
        Macro? macro;
        try
        {
            macro = JsonSerializer.Deserialize<Macro>(json, MacroStore.Json);
        }
        catch (JsonException ex)
        {
            throw new FormatException("This isn't a NotchDeck macro: " + ex.Message, ex);
        }
        if (macro is null) throw new FormatException("The file is empty.");

        macro.Id = Guid.NewGuid().ToString("N");
        macro.CreatedAt = DateTimeOffset.Now;
        macro.Steps = new ObservableCollection<MacroStep>(macro.Steps.Where(s => s is not null));

        for (int i = 0; i < macro.Steps.Count; i++)
        {
            var step = macro.Steps[i];
            step.DelayMs = Math.Clamp(step.DelayMs, 0, (int)TimeSpan.FromHours(1).TotalMilliseconds);
            switch (step)
            {
                case HotkeyStep h when !Hotkey.TryParse(h.Keys, out _):
                    throw new FormatException($"Step {i + 1}: \"{h.Keys}\" isn't a valid shortcut.");
                case LaunchStep l when string.IsNullOrWhiteSpace(l.Target):
                    throw new FormatException($"Step {i + 1}: a launch step needs a target.");
            }
        }
        if (macro.Hotkey is not null && !Hotkey.TryParse(macro.Hotkey, out _))
            macro.Hotkey = null;
        return macro;
    }

    /// <summary>A description of the format, ready to paste into a model's system prompt.</summary>
    public const string PromptDescription = """
        A NotchDeck macro is a JSON object:
        {
          "name": string,
          "hotkey": string | null,        // optional global shortcut, e.g. "Ctrl+Alt+1"
          "speed": number,                // playback speed multiplier, 1.0 = recorded speed
          "repeatCount": integer,         // how many times to run, >= 1
          "loopUntilStopped": boolean,
          "steps": [ step, ... ]
        }
        Every step has "type" and "delayMs" (milliseconds to wait before the step runs).
        Prefer the semantic steps, which don't depend on screen layout:
          { "type": "launch",  "delayMs": 0,   "target": "notepad.exe", "arguments": null }   // program, file, folder or URL
          { "type": "text",    "delayMs": 500, "text": "Hello\n" }                           // typed as Unicode; \n presses Enter
          { "type": "hotkey",  "delayMs": 100, "keys": "Ctrl+S" }                            // modifiers: Ctrl, Alt, Shift, Win
          { "type": "wait",    "delayMs": 1000 }
        Raw input steps (what the recorder produces; coordinates are physical screen pixels):
          { "type": "key",   "delayMs": 50, "vk": 65, "scan": 30, "extended": false, "down": true }
          { "type": "move",  "delayMs": 16, "x": 640, "y": 320 }
          { "type": "mouse", "delayMs": 80, "button": "Left", "down": true, "x": 640, "y": 320 }   // Left, Right, Middle, X1, X2
          { "type": "wheel", "delayMs": 30, "delta": -120, "horizontal": false, "x": 640, "y": 320 } // 120 = one notch
        Every "down" must be followed by a matching "up".
        """;
}
