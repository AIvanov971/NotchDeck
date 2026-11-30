using System;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Threading;
using Velopack;
using Velopack.Sources;

namespace NotchDeck.Core;

/// <summary>
/// Automatic updates through Velopack and GitHub Releases.
///
/// Only the installed app (Setup.exe, or the portable zip from v0.3.0 on) can update
/// itself. A downloaded update is applied the next time NotchDeck starts (Velopack
/// does that in <see cref="Program"/>), or right away with "Restart to update".
/// x64 and ARM builds are packed in separate Velopack channels (win-x64, win-arm64),
/// and each installed copy stays on its own. Beta = also consider pre-releases.
/// </summary>
public sealed class UpdateService : ObservableObject
{
    private const string RepoUrl = "https://github.com/AIvanov971/NotchDeck";
    private static readonly TimeSpan FirstCheckDelay = TimeSpan.FromSeconds(30);
    private static readonly TimeSpan CheckInterval = TimeSpan.FromHours(24);

    public static UpdateService Current { get; } = new();

    private DispatcherTimer? _timer;

    private UpdateService()
    {
        try
        {
            IsInstalled = CreateManager().IsInstalled;
        }
        catch (Exception ex)
        {
            Log.Error(ex);
        }
        _status = IsInstalled ? "" : "Updates work in the installed version (NotchDeck-Windows-…-Setup.exe).";
    }

    /// <summary>False when running from a build folder or an old portable exe.</summary>
    public bool IsInstalled { get; }

    private bool _isBusy;
    public bool IsBusy { get => _isBusy; private set => SetProperty(ref _isBusy, value); }

    private string _status;
    public string Status { get => _status; private set => SetProperty(ref _status, value); }

    private string? _pendingVersion;
    /// <summary>Version that's downloaded and waiting for a restart, if any.</summary>
    public string? PendingVersion
    {
        get => _pendingVersion;
        private set
        {
            if (SetProperty(ref _pendingVersion, value)) OnPropertyChanged(nameof(HasPendingUpdate));
        }
    }

    public bool HasPendingUpdate => PendingVersion is not null;

    /// <summary>Raised (on the UI thread) when a background check has downloaded an update.</summary>
    public event Action<string>? UpdateReady;

    /// <summary>Checks 30 s after launch, then once a day, while the setting is on.</summary>
    public void StartAutomaticChecks()
    {
        if (!IsInstalled || _timer is not null) return;
        _timer = new DispatcherTimer { Interval = FirstCheckDelay };
        _timer.Tick += async (_, _) =>
        {
            _timer.Interval = CheckInterval;
            if (AppSettings.Current.AutoCheckUpdates) await CheckAsync(userInitiated: false);
        };
        _timer.Start();
    }

    /// <summary>Looks for a newer version and downloads it. Safe to call from the UI thread.</summary>
    public async Task CheckAsync(bool userInitiated)
    {
        if (IsBusy) return;
        if (!IsInstalled)
        {
            Status = "Updates work in the installed version (NotchDeck-Windows-…-Setup.exe).";
            return;
        }
        IsBusy = true;
        try
        {
            var manager = CreateManager();
            if (manager.UpdatePendingRestart is { } waiting)
            {
                ReadyToInstall(waiting.Version.ToString(), notify: false);
                return;
            }

            Status = "Checking for updates…";
            var update = await manager.CheckForUpdatesAsync();
            if (update is null)
            {
                Status = $"NotchDeck {manager.CurrentVersion} is up to date.";
                return;
            }

            var version = update.TargetFullRelease.Version.ToString();
            Status = $"Downloading NotchDeck {version}…";
            var dispatcher = Application.Current.Dispatcher;
            await manager.DownloadUpdatesAsync(update, percent =>
                dispatcher.BeginInvoke(() => Status = $"Downloading NotchDeck {version}… {percent}%"));
            ReadyToInstall(version, notify: !userInitiated);
        }
        catch (Exception ex)
        {
            Log.Error(ex);
            Status = "Couldn't check for updates: " + ex.Message;
        }
        finally
        {
            IsBusy = false;
        }
    }

    /// <summary>Installs the downloaded update and starts the new version.</summary>
    public void RestartToUpdate()
    {
        try
        {
            var manager = CreateManager();
            if (manager.UpdatePendingRestart is { } pending) manager.ApplyUpdatesAndRestart(pending);
        }
        catch (Exception ex)
        {
            Log.Error(ex);
            Status = "Couldn't install the update: " + ex.Message;
        }
    }

    private void ReadyToInstall(string version, bool notify)
    {
        PendingVersion = version;
        Status = $"NotchDeck {version} is ready. It installs the next time NotchDeck starts, or restart now.";
        if (notify) UpdateReady?.Invoke(version);
    }

    private static UpdateManager CreateManager() =>
        new(new GithubSource(RepoUrl, accessToken: null,
            prerelease: AppSettings.Current.UpdateChannel == AppSettings.BetaChannel));
}
