using System;
using System.Collections.Generic;
using System.Collections.ObjectModel;
using System.Linq;
using System.Net.Http;
using System.Threading.Tasks;
using System.Windows.Threading;
using Ical.Net.CalendarComponents;
using Ical.Net.DataTypes;
using NotchDeck.Core;

namespace NotchDeck.Widgets;

public sealed record CalendarEventItem(string Title, string TimeText, string DayLabel, string? Location, bool IsNow);

/// <summary>
/// Today's and tomorrow's events from one or more iCal feeds (the "secret address in iCal
/// format" that Google Calendar, Outlook.com and iCloud all offer). Read-only.
/// </summary>
public sealed class CalendarModel : ObservableObject
{
    private static readonly HttpClient Http = new() { Timeout = TimeSpan.FromSeconds(20) };
    private readonly DispatcherTimer _refreshTimer;
    private DateTime _lastLoad = DateTime.MinValue;
    private bool _loading;

    public ObservableCollection<CalendarEventItem> Events { get; } = new();

    private string _status = "";
    public string Status { get => _status; private set => SetProperty(ref _status, value); }

    public string TodayText => DateTime.Now.ToString("dddd, d MMMM");

    public CalendarModel()
    {
        _refreshTimer = new DispatcherTimer(TimeSpan.FromMinutes(15), DispatcherPriority.Background, async (_, _) => await ReloadAsync(), Dispatcher.CurrentDispatcher);
        _refreshTimer.Stop();
        AppSettings.Current.PropertyChanged += async (_, e) =>
        {
            if (e.PropertyName == nameof(AppSettings.CalendarFeeds)) await ReloadAsync();
        };
    }

    public async void Start()
    {
        _refreshTimer.Start();
        await ReloadAsync();
    }

    public void Stop() => _refreshTimer.Stop();

    public async void RefreshIfStale()
    {
        OnPropertyChanged(nameof(TodayText));
        if (DateTime.Now - _lastLoad > TimeSpan.FromMinutes(10)) await ReloadAsync();
        else UpdateNowFlags();
    }

    public async Task ReloadAsync()
    {
        if (_loading) return;
        var feeds = ParseFeeds(AppSettings.Current.CalendarFeeds);
        if (feeds.Count == 0)
        {
            Events.Clear();
            Status = "Add an iCal link in Settings to see your events.";
            return;
        }

        _loading = true;
        try
        {
            var now = DateTime.Now;
            var from = now.Date;
            var to = now.Date.AddDays(2);
            var all = new List<(DateTime Start, DateTime End, bool AllDay, string Title, string? Location)>();
            int failures = 0;

            foreach (var url in feeds)
            {
                try
                {
                    var text = await Http.GetStringAsync(url);
                    all.AddRange(await Task.Run(() => Expand(text, from, to)));
                }
                catch (Exception ex)
                {
                    failures++;
                    Log.Write($"Calendar feed failed: {ex.Message}");
                }
            }

            Events.Clear();
            var upcoming = all.Where(e => e.End > now)
                              .OrderBy(e => e.Start.Date).ThenBy(e => e.AllDay ? 0 : 1).ThenBy(e => e.Start)
                              .Take(8);
            foreach (var e in upcoming)
            {
                string day = e.Start.Date <= now.Date ? "Today" : "Tomorrow";
                string time = e.AllDay ? "All day" : $"{e.Start:HH:mm} – {e.End:HH:mm}";
                Events.Add(new CalendarEventItem(e.Title, time, day, e.Location, !e.AllDay && e.Start <= now && now < e.End));
            }

            _lastLoad = DateTime.Now;
            Status = failures == feeds.Count ? "Couldn't load your calendar. Check the link in Settings."
                : Events.Count == 0 ? "Nothing else today or tomorrow."
                : "";
        }
        finally
        {
            _loading = false;
        }
    }

    private void UpdateNowFlags()
    {
        var now = DateTime.Now;
        for (int i = 0; i < Events.Count; i++)
        {
            var e = Events[i];
            // TimeText is "HH:mm – HH:mm" for timed events.
            var parts = e.TimeText.Split(" – ");
            if (parts.Length != 2 || e.DayLabel != "Today") continue;
            if (TimeSpan.TryParse(parts[0], out var s) && TimeSpan.TryParse(parts[1], out var en))
            {
                bool isNow = now.TimeOfDay >= s && now.TimeOfDay < en;
                if (isNow != e.IsNow) Events[i] = e with { IsNow = isNow };
            }
        }
    }

    private static List<string> ParseFeeds(string text) =>
        text.Split('\n', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)
            .Select(u => u.StartsWith("webcal://", StringComparison.OrdinalIgnoreCase) ? "https://" + u[9..] : u)
            .Where(u => Uri.TryCreate(u, UriKind.Absolute, out var uri) && (uri.Scheme == Uri.UriSchemeHttps || uri.Scheme == Uri.UriSchemeHttp))
            .Distinct()
            .ToList();

    private static IEnumerable<(DateTime, DateTime, bool, string, string?)> Expand(string ics, DateTime from, DateTime to)
    {
        var calendar = Ical.Net.Calendar.Load(ics);
        var result = new List<(DateTime, DateTime, bool, string, string?)>();
        foreach (var occurrence in calendar.GetOccurrences(new CalDateTime(from), new CalDateTime(to)))
        {
            if (occurrence.Source is not CalendarEvent ev) continue;
            var start = occurrence.Period.StartTime.AsSystemLocal;
            var end = occurrence.Period.EndTime?.AsSystemLocal ?? start + (ev.Duration > TimeSpan.Zero ? ev.Duration : TimeSpan.FromHours(1));
            result.Add((start, end, ev.IsAllDay, string.IsNullOrWhiteSpace(ev.Summary) ? "(No title)" : ev.Summary, ev.Location));
        }
        return result;
    }
}
