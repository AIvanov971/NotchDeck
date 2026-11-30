using System;
using System.ComponentModel;
using System.Media;
using System.Threading;
using System.Windows;
using NotchDeck.Core;
using NotchDeck.Interop;
using NotchDeck.Island;
using NotchDeck.Macros;
using NotchDeck.Settings;

namespace NotchDeck;

public partial class App : Application
{
    private Mutex? _singleInstance;
    private MessageWindow? _messages;
    private GlobalHotkeys? _hotkeys;
    private MacroService? _macros;
    private IslandViewModel? _viewModel;
    private IslandWindow? _island;
    private TrayIcon? _tray;
    private SettingsWindow? _settingsWindow;
    private MacroStudioWindow? _studioWindow;

    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);

        _singleInstance = new Mutex(true, @"Local\NotchDeck.Windows", out bool isFirst);
        if (!isFirst)
        {
            _singleInstance.Dispose();
            _singleInstance = null;
            Shutdown();
            return;
        }

        DispatcherUnhandledException += (_, args) =>
        {
            Log.Error(args.Exception);
            args.Handled = true;
        };
        AppDomain.CurrentDomain.UnhandledException += (_, args) =>
        {
            if (args.ExceptionObject is Exception ex) Log.Error(ex);
        };

        AppSettings.Load();
        Log.Write("NotchDeck starting");

        _messages = new MessageWindow();
        _hotkeys = new GlobalHotkeys(_messages);
        _macros = new MacroService(_hotkeys, Dispatcher);
        _viewModel = new IslandViewModel(_macros, _messages, ShowSettings, ShowStudio);

        var updates = UpdateService.Current;
        _tray = new TrayIcon(
            openStudio: () => ShowStudio(null),
            openSettings: ShowSettings,
            toggleRecording: _macros.ToggleRecording,
            setPaused: paused => _viewModel.IsPaused = paused,
            checkForUpdates: () =>
            {
                if (updates.HasPendingUpdate) updates.RestartToUpdate();
                else
                {
                    ShowSettings();
                    _ = updates.CheckAsync(userInitiated: true);
                }
            },
            quit: Shutdown);
        _tray.SetUpdateReady(updates.PendingVersion);
        updates.PropertyChanged += (_, args) =>
        {
            if (args.PropertyName == nameof(UpdateService.PendingVersion)) _tray.SetUpdateReady(updates.PendingVersion);
        };
        updates.UpdateReady += version =>
            _tray.Notify($"NotchDeck {version} is ready",
                "It installs the next time NotchDeck starts. To update now, choose Restart to update in the tray menu.");
        _tray.SetRecording(false, _macros.RecordHotkeyText);
        _macros.PropertyChanged += OnMacrosChanged;
        _macros.Notify += (title, text) => _tray.Notify(title, text);

        _viewModel.Timer.Finished += () =>
        {
            SystemSounds.Asterisk.Play();
            _tray.Notify("Timer finished", "Your countdown is done.");
        };

        _island = new IslandWindow(_viewModel);
        _island.Show();
        _viewModel.Start();

        if (!string.IsNullOrEmpty(_macros.HotkeyProblems))
            _tray.Notify("Some shortcuts aren't active", _macros.HotkeyProblems);

        if (updates.IsInstalled)
        {
            // Moving from the old portable exe to the installed copy keeps launch at sign-in working.
            AppSettings.Current.RefreshLaunchAtLoginPath();
            updates.StartAutomaticChecks();
        }
    }

    private void OnMacrosChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (_macros is null || _tray is null) return;
        if (e.PropertyName is nameof(MacroService.State) or nameof(MacroService.RecordHotkeyText))
            _tray.SetRecording(_macros.IsRecording, _macros.RecordHotkeyText);
    }

    public void ShowSettings()
    {
        if (_macros is null) return;
        if (_settingsWindow is null)
        {
            _settingsWindow = new SettingsWindow(_macros);
            _settingsWindow.Closed += (_, _) => _settingsWindow = null;
            _settingsWindow.Show();
        }
        Bring(_settingsWindow);
    }

    public void ShowStudio(Macro? select)
    {
        if (_macros is null) return;
        if (_studioWindow is null)
        {
            _studioWindow = new MacroStudioWindow(_macros);
            _studioWindow.Closed += (_, _) => _studioWindow = null;
            _studioWindow.Show();
        }
        _studioWindow.Select(select);
        Bring(_studioWindow);
    }

    private static void Bring(Window window)
    {
        if (window.WindowState == WindowState.Minimized) window.WindowState = WindowState.Normal;
        window.Activate();
    }

    protected override void OnExit(ExitEventArgs e)
    {
        _macros?.Dispose();
        _hotkeys?.Dispose();
        _tray?.Dispose();
        _messages?.Dispose();
        if (_singleInstance is not null)
        {
            _singleInstance.ReleaseMutex();
            _singleInstance.Dispose();
        }
        base.OnExit(e);
    }
}
