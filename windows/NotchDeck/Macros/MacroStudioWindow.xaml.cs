using System;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using Microsoft.Win32;
using NotchDeck.Automation;
using NotchDeck.Interop;

namespace NotchDeck.Macros;

/// <summary>A normal window for renaming, tuning, editing, importing and exporting macros.</summary>
public partial class MacroStudioWindow : Window
{
    private readonly MacroService _service;
    private Macro? _editing;

    public MacroStudioWindow(MacroService service)
    {
        _service = service;
        DataContext = service;
        InitializeComponent();
        UpdateEditorVisibility();
        _service.Macros.CollectionChanged += (_, _) => UpdateEditorVisibility();
    }

    public void Select(Macro? macro)
    {
        MacroList.SelectedItem = macro ?? _service.Macros.FirstOrDefault();
        if (MacroList.SelectedItem is not null) MacroList.ScrollIntoView(MacroList.SelectedItem);
    }

    private Macro? Selected => MacroList.SelectedItem as Macro;

    private void MacroList_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_editing is not null && _service.Macros.Contains(_editing)) SaveEditing(quiet: true);
        _editing = Selected;
        UpdateEditorVisibility();
    }

    private void UpdateEditorVisibility()
    {
        bool has = Selected is not null;
        var v = has ? Visibility.Visible : Visibility.Collapsed;
        Properties.Visibility = StepsHeader.Visibility = StepList.Visibility = AddBar.Visibility = ActionBar.Visibility = v;
        EmptyHint.Visibility = has ? Visibility.Collapsed : Visibility.Visible;
    }

    private bool SaveEditing(bool quiet)
    {
        var macro = _editing;
        if (macro is null) return true;
        if (macro.Hotkey is not null && !Hotkey.TryParse(macro.Hotkey, out _))
        {
            if (!quiet) MessageBox.Show(this, $"“{macro.Hotkey}” isn't a valid shortcut. Try something like Ctrl+Alt+1.",
                "Macro Studio", MessageBoxButton.OK, MessageBoxImage.Warning);
            return false;
        }
        _service.Save(macro);
        if (!quiet && !string.IsNullOrEmpty(_service.HotkeyProblems))
            MessageBox.Show(this, _service.HotkeyProblems, "Some shortcuts aren't active", MessageBoxButton.OK, MessageBoxImage.Information);
        return true;
    }

    protected override void OnClosing(CancelEventArgs e)
    {
        SaveEditing(quiet: true);
        base.OnClosing(e);
    }

    // Library buttons

    private void Record_Click(object sender, RoutedEventArgs e)
    {
        WindowState = WindowState.Minimized;
        _service.StartRecording();
    }

    private void Import_Click(object sender, RoutedEventArgs e)
    {
        var dialog = new OpenFileDialog { Filter = "NotchDeck macro (*.json)|*.json|All files|*.*", Multiselect = true };
        if (dialog.ShowDialog(this) != true) return;
        foreach (var file in dialog.FileNames)
        {
            try
            {
                var macro = WorkflowSchema.FromJson(File.ReadAllText(file));
                _service.Add(macro);
                Select(macro);
            }
            catch (Exception ex) when (ex is FormatException or IOException)
            {
                MessageBox.Show(this, $"{Path.GetFileName(file)}: {ex.Message}", "Import failed", MessageBoxButton.OK, MessageBoxImage.Warning);
            }
        }
    }

    private void OpenFolder_Click(object sender, RoutedEventArgs e)
    {
        Directory.CreateDirectory(MacroStore.Folder);
        Process.Start(new ProcessStartInfo(MacroStore.Folder) { UseShellExecute = true });
    }

    // Macro actions

    private void Play_Click(object sender, RoutedEventArgs e)
    {
        if (Selected is not { } macro || !SaveEditing(quiet: false)) return;
        WindowState = WindowState.Minimized; // get out of the way of what the macro clicks
        _service.Play(macro);
    }

    private void Save_Click(object sender, RoutedEventArgs e) => SaveEditing(quiet: false);

    private void Duplicate_Click(object sender, RoutedEventArgs e)
    {
        if (Selected is { } macro) Select(_service.Duplicate(macro));
    }

    private void Export_Click(object sender, RoutedEventArgs e)
    {
        if (Selected is not { } macro) return;
        var safeName = string.Concat(macro.Name.Select(c => Path.GetInvalidFileNameChars().Contains(c) ? '_' : c));
        var dialog = new SaveFileDialog { Filter = "NotchDeck macro (*.json)|*.json", FileName = safeName + ".json" };
        if (dialog.ShowDialog(this) == true) File.WriteAllText(dialog.FileName, WorkflowSchema.ToJson(macro));
    }

    private void DeleteMacro_Click(object sender, RoutedEventArgs e)
    {
        if (Selected is not { } macro) return;
        if (MessageBox.Show(this, $"Delete “{macro.Name}”? This can't be undone.", "Delete macro",
                MessageBoxButton.OKCancel, MessageBoxImage.Warning) != MessageBoxResult.OK) return;
        _editing = null;
        _service.Delete(macro);
        Select(null);
    }

    // Step editing

    private void Delay_LostFocus(object sender, RoutedEventArgs e) => Selected?.NotifyStepsChanged();

    private void DeleteSteps_Click(object sender, RoutedEventArgs e)
    {
        if (Selected is not { } macro) return;
        foreach (var step in StepList.SelectedItems.Cast<MacroStep>().ToList()) macro.Steps.Remove(step);
    }

    private void MoveUp_Click(object sender, RoutedEventArgs e) => MoveSelected(-1);

    private void MoveDown_Click(object sender, RoutedEventArgs e) => MoveSelected(+1);

    private void MoveSelected(int direction)
    {
        if (Selected is not { } macro || StepList.SelectedItem is not MacroStep step) return;
        int from = macro.Steps.IndexOf(step);
        int to = from + direction;
        if (from < 0 || to < 0 || to >= macro.Steps.Count) return;
        macro.Steps.Move(from, to);
        StepList.SelectedItem = step;
        StepList.ScrollIntoView(step);
    }

    private void NewStepKind_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (NewStepValue is null) return;
        (NewStepValue.IsEnabled, NewStepValue.ToolTip) = NewStepKind.SelectedIndex switch
        {
            0 => (true, "Text to type. Use \\n for Enter."),
            1 => (true, "A shortcut like Ctrl+S or Alt+Tab"),
            2 => (false, "The wait is the delay on the left"),
            _ => (true, "A program (notepad.exe), file, folder or URL"),
        };
    }

    private void AddStep_Click(object sender, RoutedEventArgs e)
    {
        if (Selected is not { } macro) return;
        if (!int.TryParse(NewStepDelay.Text, out int delay) || delay < 0) delay = 0;
        string value = NewStepValue.Text;

        MacroStep? step = NewStepKind.SelectedIndex switch
        {
            0 when value.Length > 0 => new TextStep { Text = value.Replace("\\n", "\n") },
            1 when Hotkey.TryParse(value, out var hk) => new HotkeyStep { Keys = hk.ToString() },
            2 => new WaitStep(),
            3 when value.Trim().Length > 0 => new LaunchStep { Target = value.Trim() },
            _ => null,
        };
        if (step is null)
        {
            MessageBox.Show(this, NewStepKind.SelectedIndex == 1
                    ? "That isn't a shortcut NotchDeck understands. Try Ctrl+S, Alt+Tab or Win+D."
                    : "Fill in the box next to “Add step” first.",
                "Add step", MessageBoxButton.OK, MessageBoxImage.Information);
            return;
        }
        step.DelayMs = delay;

        int index = StepList.SelectedItem is MacroStep after ? macro.Steps.IndexOf(after) + 1 : macro.Steps.Count;
        macro.Steps.Insert(index, step);
        StepList.SelectedItem = step;
        StepList.ScrollIntoView(step);
        NewStepValue.Clear();
    }
}
