using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
using NotchDeck.Macros;

namespace NotchDeck.Automation;

/// <summary>
/// The seam for AI-driven automation. Nothing implements this yet: it fixes the contract
/// so a provider (Claude, a local model, …) can be added without touching the recorder,
/// the player or the UI.
///
/// A provider turns a plain-language request into a <see cref="Macro"/>, using the step
/// format described in <see cref="WorkflowSchema.PromptDescription"/>, and the existing
/// <see cref="MacroService"/> plays it like any recorded macro.
/// </summary>
public interface IAutomationProvider
{
    /// <summary>Shown in Settings, e.g. "Claude".</summary>
    string Name { get; }

    /// <summary>Builds a new macro from an instruction such as "open Notepad and type today's date".</summary>
    Task<Macro> GenerateAsync(AutomationRequest request, CancellationToken cancellationToken);

    /// <summary>Explains in plain language what a (recorded) macro does.</summary>
    Task<string> ExplainAsync(Macro macro, CancellationToken cancellationToken);

    /// <summary>
    /// Rewrites a raw recording into something sturdier: key presses become text and
    /// shortcut steps, pointless moves are dropped, fixed waits are tidied up.
    /// </summary>
    Task<Macro> RefineAsync(Macro macro, string? instruction, CancellationToken cancellationToken);
}

/// <param name="Instruction">What the user asked for, in their own words.</param>
/// <param name="ExistingMacros">The library, so a provider can reuse or chain macros.</param>
/// <param name="ActiveWindowTitle">Title of the window in front when the request was made, if known.</param>
public sealed record AutomationRequest(
    string Instruction,
    IReadOnlyList<Macro> ExistingMacros,
    string? ActiveWindowTitle);
