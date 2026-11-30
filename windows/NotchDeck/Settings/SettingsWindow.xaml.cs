using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Windows;
using NotchDeck.Core;
using NotchDeck.Macros;

namespace NotchDeck.Settings;

public partial class SettingsWindow : Window
{
    private const string RepoUrl = "https://github.com/AIvanov971/NotchDeck";
    private readonly MacroService _macros;

    public SettingsWindow(MacroService macros)
    {
        _macros = macros;
        DataContext = AppSettings.Current;
        InitializeComponent();

        var version = Assembly.GetExecutingAssembly().GetName().Version;
        VersionText.Text = $"NotchDeck for Windows {version?.ToString(3)} · free and open source (MIT). Updates use Velopack (MIT).";

        AddModuleSwitches();
        UpdateHotkeyProblems();
        _macros.PropertyChanged += OnMacrosChanged;
        UpdateService.Current.PropertyChanged += OnUpdatesChanged;
        Closed += (_, _) =>
        {
            _macros.PropertyChanged -= OnMacrosChanged;
            UpdateService.Current.PropertyChanged -= OnUpdatesChanged;
        };
        ShowUpdateState();
    }

    /// <summary>
    /// One switch per module, in island order. A module added to ModuleCatalog gets its
    /// switch here without editing this window.
    /// </summary>
    private void AddModuleSwitches()
    {
        var settings = AppSettings.Current;
        foreach (var module in ModuleCatalog.All)
        {
            var box = new System.Windows.Controls.CheckBox
            {
                Content = module.DisplayName,
                IsChecked = settings.IsModuleEnabled(module.Id),
            };
            var id = module.Id;
            box.Checked += (_, _) => settings.SetModuleEnabled(id, true);
            box.Unchecked += (_, _) => settings.SetModuleEnabled(id, false);
            ModuleSwitches.Children.Add(box);
        }
    }

    private void OnUpdatesChanged(object? sender, PropertyChangedEventArgs e) => ShowUpdateState();

    private void ShowUpdateState()
    {
        var updates = UpdateService.Current;
        UpdateStatus.Text = updates.Status;
        UpdateStatus.Visibility = string.IsNullOrEmpty(updates.Status) ? Visibility.Collapsed : Visibility.Visible;
        CheckUpdatesButton.IsEnabled = updates.IsInstalled && !updates.IsBusy;
        RestartToUpdateButton.Visibility = updates.HasPendingUpdate ? Visibility.Visible : Visibility.Collapsed;
        if (updates.PendingVersion is { } version) RestartToUpdateButton.Content = $"Restart to update to {version}";
    }

    private async void CheckUpdates_Click(object sender, RoutedEventArgs e) =>
        await UpdateService.Current.CheckAsync(userInitiated: true);

    private void RestartToUpdate_Click(object sender, RoutedEventArgs e) => UpdateService.Current.RestartToUpdate();

    private void OnMacrosChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (e.PropertyName == nameof(MacroService.HotkeyProblems)) UpdateHotkeyProblems();
    }

    private void UpdateHotkeyProblems()
    {
        HotkeyProblems.Text = _macros.HotkeyProblems;
        HotkeyProblems.Visibility = string.IsNullOrEmpty(_macros.HotkeyProblems) ? Visibility.Collapsed : Visibility.Visible;
    }

    private void OpenMacros_Click(object sender, RoutedEventArgs e)
    {
        Directory.CreateDirectory(MacroStore.Folder);
        Open(MacroStore.Folder);
    }

    private void OpenLog_Click(object sender, RoutedEventArgs e)
    {
        var path = Path.Combine(AppSettings.DataDirectory, "log.txt");
        if (!File.Exists(path)) Log.Write("Log opened from Settings.");
        Open(path);
    }

    private void GitHub_Click(object sender, RoutedEventArgs e) => Open(RepoUrl);

    private static void Open(string target) =>
        Process.Start(new ProcessStartInfo(target) { UseShellExecute = true });
}
