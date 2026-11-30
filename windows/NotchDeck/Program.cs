using System;
using NotchDeck.Core;
using Velopack;

namespace NotchDeck;

/// <summary>
/// Entry point. Velopack must run before anything else: the installer and the
/// updater start the app with special arguments, handle them here and exit.
/// It also applies an update downloaded during the last session.
/// </summary>
public static class Program
{
    [STAThread]
    public static void Main(string[] args)
    {
        VelopackApp.Build()
            // Uninstalling shouldn't leave a "launch at sign-in" entry behind.
            .OnBeforeUninstallFastCallback(_ => AppSettings.RemoveLaunchAtLogin())
            .Run();

        var app = new App();
        app.InitializeComponent();
        app.Run();
    }
}
