# Macros, workflows and AI

This page describes the macro format and the seam that AI automation will plug into.

## How a macro runs

```
 recorder (hooks) ─┐
 Macro Studio ─────┼──► Macro (JSON) ──► MacroService ──► MacroPlayer ──► SendInput / Process.Start
 import / AI ──────┘
```

Everything that produces a macro produces the same thing, a `Macro` object, which serialises to the JSON below. Playback doesn't care where a macro came from.

## The JSON format

```json
{
  "name": "Daily standup note",
  "hotkey": "Ctrl+Alt+1",
  "speed": 1.0,
  "repeatCount": 1,
  "loopUntilStopped": false,
  "steps": [
    { "type": "launch", "delayMs": 0,   "target": "notepad.exe" },
    { "type": "wait",   "delayMs": 800 },
    { "type": "text",   "delayMs": 0,   "text": "Yesterday:\n- \nToday:\n- \n" },
    { "type": "hotkey", "delayMs": 200, "keys": "Ctrl+S" }
  ]
}
```

Every step waits `delayMs` before it runs.

| `type` | Fields | What it does |
|---|---|---|
| `launch` | `target`, `arguments?` | Opens a program, file, folder or URL (like typing it in Win+R). |
| `text` | `text` | Types the text as Unicode, whatever the keyboard layout. `\n` presses Enter, `\t` presses Tab. |
| `hotkey` | `keys` | Presses a shortcut: modifiers `Ctrl`, `Alt`, `Shift`, `Win`, plus one key (`S`, `F5`, `Tab`, `Delete`, `Left`…). |
| `wait` | (none) | Only waits. |
| `key` | `vk`, `scan`, `extended`, `down` | One raw key press or release (recorded). |
| `move` | `x`, `y` | Moves the pointer (physical screen pixels). |
| `mouse` | `button`, `down`, `x`, `y` | Presses or releases `Left`, `Right`, `Middle`, `X1` or `X2`. |
| `wheel` | `delta`, `horizontal`, `x`, `y` | Scrolls. 120 = one notch; positive is up/right. |

`WorkflowSchema.FromJson` validates input. It rejects invalid shortcuts and empty launch targets, clamps delays to 0–1 h, and accepts `"type"` anywhere in a step.

## The AI seam

[`Automation/IAutomationProvider.cs`](../NotchDeck/Automation/IAutomationProvider.cs) defines what an AI provider does:

| Method | Purpose |
|---|---|
| `GenerateAsync(request)` | Plain-language request → new macro ("rename every screenshot on my desktop by date"). |
| `ExplainAsync(macro)` | Recorded macro → a sentence describing what it does. |
| `RefineAsync(macro, instruction)` | Clean up a raw recording: key presses → `text`/`hotkey` steps, drop stray moves, tidy waits. |

[`WorkflowSchema.PromptDescription`](../NotchDeck/Automation/WorkflowSchema.cs) is a ready-made description of the format for a model's system prompt. A provider asks the model for JSON, passes it through `WorkflowSchema.FromJson`, and hands the result to `MacroService.Add` / `Play`.

### Suggested next steps

1. **Provider + key storage.** Implement `IAutomationProvider` against the Claude API, with the API key stored with Windows DPAPI (`ProtectedData`), not in `settings.json`.
2. **"Ask" box in the Macros tab.** Type a request, preview the generated steps in Macro Studio, then run them. Never run a generated macro without showing it first.
3. **Semantic targets.** Add a step that clicks a control by its UI Automation name ("the Save button in Notepad") instead of by coordinates, so AI-written and recorded macros survive window moves.
4. **Read-the-screen steps.** Steps that wait for a window title or a control to appear, so workflows don't rely on fixed delays.
5. **Safety rails.** A confirmation before `launch` steps from AI, a per-macro "allowed apps" list, and the existing Esc kill switch.
