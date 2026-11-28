using System;
using System.IO;
using System.Threading.Tasks;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using NotchDeck.Core;
using Windows.Media.Control;
using Windows.Storage.Streams;

namespace NotchDeck.Widgets;

/// <summary>
/// What's playing, from Windows' system media controls (the same source as the volume
/// flyout), so it works with Spotify, browsers, the Media Player app and others.
/// </summary>
public sealed class NowPlayingModel : ObservableObject
{
    private readonly Dispatcher _ui = Dispatcher.CurrentDispatcher;
    private readonly DispatcherTimer _progressTimer;
    private GlobalSystemMediaTransportControlsSessionManager? _manager;
    private GlobalSystemMediaTransportControlsSession? _session;
    private TimeSpan _position, _duration;
    private DateTimeOffset _positionUpdatedAt;

    public NowPlayingModel()
    {
        _progressTimer = new DispatcherTimer(TimeSpan.FromSeconds(0.5), DispatcherPriority.Background, (_, _) => UpdateProgress(), _ui);
        _progressTimer.Stop();
        PlayPauseCommand = new RelayCommand(async () => await Try(s => s.TryTogglePlayPauseAsync().AsTask()));
        NextCommand = new RelayCommand(async () => await Try(s => s.TrySkipNextAsync().AsTask()));
        PreviousCommand = new RelayCommand(async () => await Try(s => s.TrySkipPreviousAsync().AsTask()));
    }

    private string _title = "";
    public string Title { get => _title; private set => SetProperty(ref _title, value); }

    private string _artist = "";
    public string Artist { get => _artist; private set => SetProperty(ref _artist, value); }

    private ImageSource? _artwork;
    public ImageSource? Artwork { get => _artwork; private set => SetProperty(ref _artwork, value); }

    private bool _isPlaying;
    public bool IsPlaying { get => _isPlaying; private set => SetProperty(ref _isPlaying, value); }

    private bool _hasSession;
    public bool HasSession { get => _hasSession; private set => SetProperty(ref _hasSession, value); }

    private double _progress;
    public double Progress { get => _progress; private set => SetProperty(ref _progress, value); }

    private string _positionText = "";
    public string PositionText { get => _positionText; private set => SetProperty(ref _positionText, value); }

    private string _durationText = "";
    public string DurationText { get => _durationText; private set => SetProperty(ref _durationText, value); }

    public ICommand PlayPauseCommand { get; }
    public ICommand NextCommand { get; }
    public ICommand PreviousCommand { get; }

    public async void Start()
    {
        if (_manager is not null) return;
        try
        {
            _manager = await GlobalSystemMediaTransportControlsSessionManager.RequestAsync();
            _manager.CurrentSessionChanged += (_, _) => _ui.BeginInvoke(AttachCurrentSession);
            AttachCurrentSession();
            _progressTimer.Start();
        }
        catch (Exception ex)
        {
            Log.Write("Media controls unavailable: " + ex.Message);
        }
    }

    public void Stop()
    {
        _progressTimer.Stop();
        Detach();
        _manager = null;
        HasSession = false;
        IsPlaying = false;
    }

    private void AttachCurrentSession()
    {
        Detach();
        _session = _manager?.GetCurrentSession();
        HasSession = _session is not null;
        if (_session is null)
        {
            Title = Artist = "";
            Artwork = null;
            IsPlaying = false;
            Progress = 0;
            return;
        }
        _session.MediaPropertiesChanged += OnMediaPropertiesChanged;
        _session.PlaybackInfoChanged += OnPlaybackInfoChanged;
        _session.TimelinePropertiesChanged += OnTimelineChanged;
        _ = RefreshMediaAsync();
        RefreshPlayback();
        RefreshTimeline();
    }

    private void Detach()
    {
        if (_session is null) return;
        _session.MediaPropertiesChanged -= OnMediaPropertiesChanged;
        _session.PlaybackInfoChanged -= OnPlaybackInfoChanged;
        _session.TimelinePropertiesChanged -= OnTimelineChanged;
        _session = null;
    }

    private void OnMediaPropertiesChanged(GlobalSystemMediaTransportControlsSession s, MediaPropertiesChangedEventArgs e) =>
        _ui.BeginInvoke(async () => await RefreshMediaAsync());

    private void OnPlaybackInfoChanged(GlobalSystemMediaTransportControlsSession s, PlaybackInfoChangedEventArgs e) =>
        _ui.BeginInvoke(RefreshPlayback);

    private void OnTimelineChanged(GlobalSystemMediaTransportControlsSession s, TimelinePropertiesChangedEventArgs e) =>
        _ui.BeginInvoke(RefreshTimeline);

    private async Task RefreshMediaAsync()
    {
        var session = _session;
        if (session is null) return;
        try
        {
            var props = await session.TryGetMediaPropertiesAsync();
            if (session != _session) return;
            Title = props.Title ?? "";
            Artist = string.IsNullOrEmpty(props.Artist) ? props.AlbumArtist ?? "" : props.Artist;
            Artwork = await LoadThumbnailAsync(props.Thumbnail);
        }
        catch (Exception ex)
        {
            Log.Write("Couldn't read media properties: " + ex.Message);
        }
    }

    private void RefreshPlayback()
    {
        var info = _session?.GetPlaybackInfo();
        IsPlaying = info?.PlaybackStatus == GlobalSystemMediaTransportControlsSessionPlaybackStatus.Playing;
    }

    private void RefreshTimeline()
    {
        var t = _session?.GetTimelineProperties();
        if (t is null) return;
        _position = t.Position;
        _duration = t.EndTime - t.StartTime;
        _positionUpdatedAt = t.LastUpdatedTime;
        UpdateProgress();
    }

    private void UpdateProgress()
    {
        if (_duration <= TimeSpan.Zero)
        {
            Progress = 0;
            PositionText = DurationText = "";
            return;
        }
        var position = _position;
        if (IsPlaying && _positionUpdatedAt > DateTimeOffset.MinValue)
            position += DateTimeOffset.Now - _positionUpdatedAt;
        if (position > _duration) position = _duration;
        if (position < TimeSpan.Zero) position = TimeSpan.Zero;

        Progress = position.TotalSeconds / _duration.TotalSeconds;
        PositionText = Format(position);
        DurationText = Format(_duration);
    }

    private static string Format(TimeSpan t) =>
        t.TotalHours >= 1 ? t.ToString(@"h\:mm\:ss") : t.ToString(@"m\:ss");

    private static async Task<ImageSource?> LoadThumbnailAsync(IRandomAccessStreamReference? reference)
    {
        if (reference is null) return null;
        try
        {
            using var stream = await reference.OpenReadAsync();
            using var source = stream.AsStreamForRead();
            var memory = new MemoryStream();
            await source.CopyToAsync(memory);
            memory.Position = 0;

            var image = new BitmapImage();
            image.BeginInit();
            image.CacheOption = BitmapCacheOption.OnLoad;
            image.DecodePixelWidth = 160;
            image.StreamSource = memory;
            image.EndInit();
            image.Freeze();
            return image;
        }
        catch
        {
            return null;
        }
    }

    private async Task Try(Func<GlobalSystemMediaTransportControlsSession, Task<bool>> action)
    {
        if (_session is null) return;
        try { await action(_session); }
        catch (Exception ex) { Log.Write("Media command failed: " + ex.Message); }
    }
}
