using System;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Threading;
using Microsoft.Win32;
using NotchDeck.Core;
using NotchDeck.Interop;

namespace NotchDeck.Island;

/// <summary>
/// The island: a borderless, always-on-top window centred at the top of the primary screen.
/// While closed it is fully click-through (so title bars and browser tabs under it keep
/// working); a 40 ms cursor poll opens it when the pointer rests at the top centre.
/// </summary>
public partial class IslandWindow : Window
{
    private const double ShadowMargin = 28;

    private readonly IslandViewModel _vm;
    private readonly DispatcherTimer _poll;
    private IntPtr _hwnd;
    private bool _expanded;
    private bool _hiddenForFullscreen;
    private DateTime? _hoverSince;
    private DateTime? _leaveSince;
    private int _pollCount;

    /// <summary>Island bounds in physical pixels, read by the recorder's hook thread.</summary>
    private volatile int[]? _ignoreRect;

    public IslandWindow(IslandViewModel vm)
    {
        _vm = vm;
        DataContext = vm;
        InitializeComponent();

        Width = vm.ExpandedSize.Width + ShadowMargin * 2;
        Height = vm.ExpandedSize.Height + ShadowMargin;
        ApplyCollapsedSize(animate: false);

        _poll = new DispatcherTimer(TimeSpan.FromMilliseconds(40), DispatcherPriority.Input, (_, _) => Poll(), Dispatcher);
        _poll.Stop();

        vm.AccessoryChanged += () => { if (!_expanded) ApplyCollapsedSize(animate: true); };
        vm.Macros.RecordingStarting += () => Collapse();
        vm.Macros.IgnorePoint = (x, y) => _ignoreRect is { } r && x >= r[0] && x < r[2] && y >= r[1] && y < r[3];

        SourceInitialized += OnSourceInitialized;
        DpiChanged += (_, _) => Reposition();
        SystemEvents.DisplaySettingsChanged += OnDisplaySettingsChanged;
        Closed += (_, _) =>
        {
            _poll.Stop();
            SystemEvents.DisplaySettingsChanged -= OnDisplaySettingsChanged;
        };
    }

    private void OnDisplaySettingsChanged(object? sender, EventArgs e) => Dispatcher.BeginInvoke(Reposition);

    private void OnSourceInitialized(object? sender, EventArgs e)
    {
        _hwnd = new WindowInteropHelper(this).Handle;
        long ex = Native.GetWindowLong(_hwnd, Native.GWL_EXSTYLE);
        // Tool window: not in Alt+Tab. No-activate: clicking it never steals focus from your app.
        ex |= Native.WS_EX_TOOLWINDOW | Native.WS_EX_NOACTIVATE | Native.WS_EX_TRANSPARENT;
        Native.SetWindowLong(_hwnd, Native.GWL_EXSTYLE, ex);
        Reposition();
        _poll.Start();
    }

    private void Reposition()
    {
        Left = (SystemParameters.PrimaryScreenWidth - Width) / 2;
        Top = 0;
    }

    private void SetClickThrough(bool on)
    {
        if (_hwnd == IntPtr.Zero) return;
        long ex = Native.GetWindowLong(_hwnd, Native.GWL_EXSTYLE);
        ex = on ? ex | Native.WS_EX_TRANSPARENT : ex & ~Native.WS_EX_TRANSPARENT;
        Native.SetWindowLong(_hwnd, Native.GWL_EXSTYLE, ex);
    }

    // MARK: Pointer polling

    private void Poll()
    {
        if (_hwnd == IntPtr.Zero || !Native.GetCursorPos(out var p)) return;
        if (++_pollCount % 12 == 0) UpdateFullscreenState();

        var dpi = VisualTreeHelper.GetDpi(this);
        Point origin;
        try { origin = PointToScreen(new Point(0, 0)); }
        catch (InvalidOperationException) { return; } // not yet connected to a presentation source

        var size = _expanded ? _vm.ExpandedSize : _vm.CollapsedSize;
        double centreX = origin.X + ActualWidth * dpi.DpiScaleX / 2;
        var rect = new Rect(centreX - size.Width * dpi.DpiScaleX / 2, origin.Y,
                            size.Width * dpi.DpiScaleX, size.Height * dpi.DpiScaleY);

        // Clicks on the open island (e.g. its Stop button) never end up in a recording. While closed
        // it's click-through, so clicks there reach the app underneath and must be recorded.
        if (_expanded)
        {
            var ignore = rect;
            ignore.Inflate(16 * dpi.DpiScaleX, 12 * dpi.DpiScaleY);
            _ignoreRect = new[] { (int)ignore.Left, (int)ignore.Top, (int)ignore.Right, (int)ignore.Bottom };
        }
        else
        {
            _ignoreRect = null;
        }

        var now = DateTime.UtcNow;
        bool blocked = _vm.IsPaused || _hiddenForFullscreen;

        if (!_expanded)
        {
            var hot = rect;
            hot.Inflate(14 * dpi.DpiScaleX, 0);
            hot.Height = Math.Max(hot.Height, 8 * dpi.DpiScaleY);
            if (!blocked && hot.Contains(p.X, p.Y))
            {
                // Holding the left button usually means dragging a file (or a window) to the top.
                bool dragging = Native.IsKeyDown(Native.VK_LBUTTON);
                int needed = dragging ? 450 : AppSettings.Current.OpenDelayMs;
                _hoverSince ??= now;
                if ((now - _hoverSince.Value).TotalMilliseconds >= needed)
                {
                    _hoverSince = null;
                    Expand(dragging && AppSettings.Current.ShowShelf ? IslandTab.Shelf : null);
                }
            }
            else
            {
                _hoverSince = null;
            }
        }
        else
        {
            var keep = rect;
            keep.Inflate(10 * dpi.DpiScaleX, 10 * dpi.DpiScaleY);
            bool inside = keep.Contains(p.X, p.Y) || _vm.IsDropTargeted;
            if (inside && !blocked)
            {
                _leaveSince = null;
            }
            else
            {
                _leaveSince ??= now;
                if (blocked || (now - _leaveSince.Value).TotalMilliseconds >= AppSettings.Current.CloseDelayMs)
                {
                    _leaveSince = null;
                    Collapse();
                }
            }
        }
    }

    /// <summary>Hides the island over full-screen games and videos (not over maximised windows).</summary>
    private void UpdateFullscreenState()
    {
        bool hide = false;
        if (AppSettings.Current.HideInFullscreen && !_vm.Macros.IsRecording && !_vm.Macros.IsPlaying)
        {
            var fg = Native.GetForegroundWindow();
            if (fg != IntPtr.Zero && fg != _hwnd && fg != Native.GetShellWindow() && !IsDesktop(fg) &&
                !Native.IsZoomed(fg) && Native.GetWindowRect(fg, out var r))
            {
                var monitor = Native.MonitorFromWindow(fg, Native.MONITOR_DEFAULTTONEAREST);
                if (monitor == Native.MonitorFromWindow(_hwnd, Native.MONITOR_DEFAULTTONEAREST))
                {
                    var info = new Native.MONITORINFO { cbSize = Marshal.SizeOf<Native.MONITORINFO>() };
                    if (Native.GetMonitorInfo(monitor, ref info))
                    {
                        var m = info.rcMonitor;
                        hide = r.Left <= m.Left && r.Top <= m.Top && r.Right >= m.Right && r.Bottom >= m.Bottom;
                    }
                }
            }
        }

        if (hide == _hiddenForFullscreen) return;
        _hiddenForFullscreen = hide;
        if (hide && _expanded) Collapse();
        Island.Visibility = hide ? Visibility.Hidden : Visibility.Visible;
    }

    private static bool IsDesktop(IntPtr hwnd)
    {
        var name = new StringBuilder(64);
        Native.GetClassName(hwnd, name, name.Capacity);
        var cls = name.ToString();
        return cls is "Progman" or "WorkerW" or "Shell_TrayWnd" or "Shell_SecondaryTrayWnd";
    }

    // MARK: Open / close

    public void Expand(IslandTab? tab = null)
    {
        if (_expanded) return;
        _expanded = true;
        _leaveSince = null;
        if (tab is { } t && _vm.IsTabVisible(t)) _vm.CurrentTab = t;
        _vm.IsExpanded = true;
        _vm.OnExpanded();
        SetClickThrough(false);

        Island.CornerRadius = new CornerRadius(0, 0, 26, 26);
        ExpandedLayer.Visibility = Visibility.Visible;
        var spring = new BackEase { Amplitude = 0.22, EasingMode = EasingMode.EaseOut };
        AnimateSize(_vm.ExpandedSize, TimeSpan.FromMilliseconds(380), spring);
        Fade(ExpandedLayer, 1, TimeSpan.FromMilliseconds(220), TimeSpan.FromMilliseconds(90));
        Fade(CollapsedLayer, 0, TimeSpan.FromMilliseconds(90));
    }

    public void Collapse()
    {
        if (!_expanded) return;
        _expanded = false;
        _hoverSince = null;
        _vm.IsExpanded = false;
        _vm.OnCollapsed();
        SetClickThrough(true);

        Fade(ExpandedLayer, 0, TimeSpan.FromMilliseconds(110), completed: () =>
        {
            if (!_expanded) ExpandedLayer.Visibility = Visibility.Collapsed;
        });
        Fade(CollapsedLayer, 1, TimeSpan.FromMilliseconds(180), TimeSpan.FromMilliseconds(140));
        ApplyCollapsedSize(animate: true);
    }

    private void ApplyCollapsedSize(bool animate)
    {
        var size = _vm.CollapsedSize;
        Island.CornerRadius = size.Height < 12
            ? new CornerRadius(0, 0, size.Height / 2 + 1, size.Height / 2 + 1)
            : new CornerRadius(0, 0, 15, 15);
        if (animate)
        {
            AnimateSize(size, TimeSpan.FromMilliseconds(300), new CubicEase { EasingMode = EasingMode.EaseOut });
        }
        else
        {
            Island.Width = size.Width;
            Island.Height = size.Height;
        }
    }

    private void AnimateSize(Size to, TimeSpan duration, IEasingFunction easing)
    {
        Island.BeginAnimation(WidthProperty, new DoubleAnimation(to.Width, duration) { EasingFunction = easing });
        Island.BeginAnimation(HeightProperty, new DoubleAnimation(to.Height, duration) { EasingFunction = easing });
    }

    private static void Fade(UIElement element, double to, TimeSpan duration, TimeSpan? delay = null, Action? completed = null)
    {
        var animation = new DoubleAnimation(to, duration) { BeginTime = delay ?? TimeSpan.Zero };
        if (completed is not null) animation.Completed += (_, _) => completed();
        element.BeginAnimation(OpacityProperty, animation);
    }

    // MARK: File drops

    private void Window_DragEnter(object sender, DragEventArgs e)
    {
        bool files = e.Data.GetDataPresent(DataFormats.FileDrop) && AppSettings.Current.ShowShelf;
        e.Effects = files ? DragDropEffects.Copy : DragDropEffects.None;
        if (files)
        {
            _vm.IsDropTargeted = true;
            _vm.CurrentTab = IslandTab.Shelf;
        }
        e.Handled = true;
    }

    private void Window_DragOver(object sender, DragEventArgs e)
    {
        e.Effects = e.Data.GetDataPresent(DataFormats.FileDrop) && AppSettings.Current.ShowShelf
            ? DragDropEffects.Copy
            : DragDropEffects.None;
        e.Handled = true;
    }

    private void Window_DragLeave(object sender, DragEventArgs e) => _vm.IsDropTargeted = false;

    private void Window_Drop(object sender, DragEventArgs e)
    {
        _vm.IsDropTargeted = false;
        if (e.Data.GetData(DataFormats.FileDrop) is string[] paths && AppSettings.Current.ShowShelf)
            _vm.Shelf.Add(paths.Where(p => !string.IsNullOrWhiteSpace(p)));
        e.Handled = true;
    }
}
