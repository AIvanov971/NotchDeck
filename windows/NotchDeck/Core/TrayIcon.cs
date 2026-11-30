using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Windows.Forms;

namespace NotchDeck.Core;

/// <summary>The notification-area icon: the app's only entry point besides the island itself.</summary>
public sealed class TrayIcon : IDisposable
{
    private readonly NotifyIcon _icon;
    private readonly ToolStripMenuItem _recordItem;
    private readonly ToolStripMenuItem _pauseItem;
    private readonly ToolStripMenuItem _updateItem;

    public TrayIcon(Action openStudio, Action openSettings, Action toggleRecording, Action<bool> setPaused,
                    Action checkForUpdates, Action quit)
    {
        var menu = new ContextMenuStrip();
        menu.Items.Add("Macro Studio", null, (_, _) => openStudio());
        _recordItem = new ToolStripMenuItem("Start recording", null, (_, _) => toggleRecording());
        menu.Items.Add(_recordItem);
        menu.Items.Add(new ToolStripSeparator());
        _pauseItem = new ToolStripMenuItem("Pause island") { CheckOnClick = true };
        _pauseItem.CheckedChanged += (_, _) => setPaused(_pauseItem.Checked);
        menu.Items.Add(_pauseItem);
        menu.Items.Add("Settings…", null, (_, _) => openSettings());
        _updateItem = new ToolStripMenuItem("Check for updates…", null, (_, _) => checkForUpdates());
        menu.Items.Add(_updateItem);
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add("Quit NotchDeck", null, (_, _) => quit());

        _icon = new NotifyIcon
        {
            Text = "NotchDeck",
            Icon = CreateIcon(),
            ContextMenuStrip = menu,
            Visible = true,
        };
        _icon.DoubleClick += (_, _) => openStudio();
    }

    public void SetRecording(bool recording, string hotkey) =>
        _recordItem.Text = recording ? $"Stop recording ({hotkey})" : $"Start recording ({hotkey})";

    /// <summary>Shows "Restart to update (X)" while a downloaded update waits.</summary>
    public void SetUpdateReady(string? version)
    {
        _updateItem.Text = version is null ? "Check for updates…" : $"Restart to update ({version})";
        _updateItem.Font = version is null ? null : new Font(_updateItem.Font, FontStyle.Bold);
    }

    public void Notify(string title, string text) =>
        _icon.ShowBalloonTip(4000, title, text, ToolTipIcon.Info);

    /// <summary>Draws the icon in code so the repo needs no binary .ico: a rounded screen with an island at the top.</summary>
    private static Icon CreateIcon()
    {
        using var bitmap = new Bitmap(32, 32);
        using (var g = Graphics.FromImage(bitmap))
        {
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.Clear(Color.Transparent);
            using var screen = RoundedRect(new RectangleF(2, 5, 28, 22), 5);
            using var fill = new SolidBrush(Color.FromArgb(255, 32, 32, 36));
            using var outline = new Pen(Color.FromArgb(255, 235, 235, 240), 2f);
            g.FillPath(fill, screen);
            g.DrawPath(outline, screen);
            using var island = RoundedRect(new RectangleF(10, 5, 12, 6), 3);
            using var white = new SolidBrush(Color.FromArgb(255, 235, 235, 240));
            g.FillPath(white, island);
        }
        return Icon.FromHandle(bitmap.GetHicon());
    }

    private static GraphicsPath RoundedRect(RectangleF r, float radius)
    {
        var path = new GraphicsPath();
        float d = radius * 2;
        path.AddArc(r.X, r.Y, d, d, 180, 90);
        path.AddArc(r.Right - d, r.Y, d, d, 270, 90);
        path.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
        path.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
        path.CloseFigure();
        return path;
    }

    public void Dispose()
    {
        _icon.Visible = false;
        _icon.Dispose();
    }
}
