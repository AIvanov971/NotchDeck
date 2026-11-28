using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using NotchDeck.Interop;

namespace NotchDeck.Macros;

/// <summary>Replays macro steps with SendInput on a background thread.</summary>
public sealed class MacroPlayer
{
    private static readonly int InputSize = Marshal.SizeOf<Native.INPUT>();

    /// <summary>Raised on the worker thread at most every 100 ms: (stepsDone, totalSteps, loop).</summary>
    public Action<int, int, int>? Progress { get; set; }

    public Task PlayAsync(Macro macro, CancellationToken token)
    {
        // Snapshot so edits in Macro Studio during playback can't break the loop.
        var steps = macro.Steps.ToList();
        double speed = macro.Speed <= 0 ? 1 : macro.Speed;
        int loops = macro.LoopUntilStopped ? int.MaxValue : Math.Max(1, macro.RepeatCount);
        return Task.Factory.StartNew(() => Run(steps, speed, loops, token), token,
            TaskCreationOptions.LongRunning, TaskScheduler.Default);
    }

    private void Run(List<MacroStep> steps, double speed, int loops, CancellationToken token)
    {
        var heldKeys = new HashSet<ushort>();
        var heldButtons = new HashSet<PointerButton>();
        var lastReport = Stopwatch.StartNew();
        Native.timeBeginPeriod(1); // 1 ms timer resolution for accurate delays
        try
        {
            WaitForModifiersReleased(token);
            for (int loop = 0; loop < loops; loop++)
            {
                for (int i = 0; i < steps.Count; i++)
                {
                    token.ThrowIfCancellationRequested();
                    Wait(steps[i].DelayMs / speed, token);
                    Execute(steps[i], heldKeys, heldButtons);

                    if (lastReport.ElapsedMilliseconds >= 100 || i == steps.Count - 1)
                    {
                        Progress?.Invoke(i + 1, steps.Count, loop + 1);
                        lastReport.Restart();
                    }
                }
                if (steps.Count == 0) break;
            }
        }
        finally
        {
            // Never leave keys or buttons stuck if playback was stopped halfway.
            foreach (var vk in heldKeys) SendKey(vk, 0, false, down: false);
            foreach (var b in heldButtons) SendButton(b, down: false);
            Native.timeEndPeriod(1);
        }
    }

    /// <summary>
    /// A macro started by its shortcut would otherwise run with Ctrl/Alt still held,
    /// turning every typed key into a shortcut. Wait (up to 3 s) for them to be released.
    /// </summary>
    private static void WaitForModifiersReleased(CancellationToken token)
    {
        var sw = Stopwatch.StartNew();
        while (sw.ElapsedMilliseconds < 3000 &&
               (Native.IsKeyDown(Native.VK_CONTROL) || Native.IsKeyDown(Native.VK_MENU) ||
                Native.IsKeyDown(Native.VK_SHIFT) || Native.IsKeyDown(Native.VK_LWIN) || Native.IsKeyDown(Native.VK_RWIN)))
        {
            if (token.WaitHandle.WaitOne(15)) token.ThrowIfCancellationRequested();
        }
    }

    private static void Wait(double ms, CancellationToken token)
    {
        if (ms < 1) return;
        if (token.WaitHandle.WaitOne(TimeSpan.FromMilliseconds(ms)))
            token.ThrowIfCancellationRequested();
    }

    private static void Execute(MacroStep step, HashSet<ushort> heldKeys, HashSet<PointerButton> heldButtons)
    {
        switch (step)
        {
            case KeyStep k:
                SendKey(k.Vk, k.Scan, k.Extended, k.Down);
                if (k.Down) heldKeys.Add(k.Vk); else heldKeys.Remove(k.Vk);
                break;

            case MouseMoveStep m:
                Native.SetCursorPos(m.X, m.Y);
                break;

            case MouseButtonStep b:
                Native.SetCursorPos(b.X, b.Y);
                SendButton(b.Button, b.Down);
                if (b.Down) heldButtons.Add(b.Button); else heldButtons.Remove(b.Button);
                break;

            case MouseWheelStep w:
                Native.SetCursorPos(w.X, w.Y);
                SendMouse(w.Horizontal ? Native.MOUSEEVENTF_HWHEEL : Native.MOUSEEVENTF_WHEEL, unchecked((uint)w.Delta));
                break;

            case TextStep t:
                TypeText(t.Text);
                break;

            case HotkeyStep h:
                PressHotkey(h.Keys);
                break;

            case LaunchStep l:
                if (!string.IsNullOrWhiteSpace(l.Target))
                {
                    Process.Start(new ProcessStartInfo(l.Target, l.Arguments ?? "") { UseShellExecute = true });
                }
                break;

            case WaitStep:
                break;
        }
    }

    private static void TypeText(string text)
    {
        foreach (char c in text)
        {
            switch (c)
            {
                case '\r': continue;
                case '\n': Tap(Native.VK_RETURN); continue;
                case '\t': Tap(Native.VK_TAB); continue;
            }
            Send(KeyInput(0, c, Native.KEYEVENTF_UNICODE), KeyInput(0, c, Native.KEYEVENTF_UNICODE | Native.KEYEVENTF_KEYUP));
            Thread.Sleep(2); // some apps drop characters that arrive in the same tick
        }
    }

    private static void PressHotkey(string keys)
    {
        if (!Hotkey.TryParse(keys, out var hk))
            throw new InvalidOperationException($"\"{keys}\" isn't a valid shortcut.");
        var mods = hk.ModifierVks().ToList();
        foreach (var vk in mods) SendKey(vk, 0, false, down: true);
        SendKey((ushort)hk.Vk, 0, IsExtendedKey(hk.Vk), down: true);
        SendKey((ushort)hk.Vk, 0, IsExtendedKey(hk.Vk), down: false);
        for (int i = mods.Count - 1; i >= 0; i--) SendKey(mods[i], 0, false, down: false);
    }

    /// <summary>Navigation keys need the extended flag when sent by virtual key only.</summary>
    private static bool IsExtendedKey(uint vk) => vk is
        0x21 or 0x22 or 0x23 or 0x24 // PageUp, PageDown, End, Home
        or 0x25 or 0x26 or 0x27 or 0x28 // arrows
        or 0x2D or 0x2E // Insert, Delete
        or 0x5B or 0x5C or 0x5D // Win, Apps
        or 0x6F // numpad divide
        or 0xA3 or 0xA5; // right Ctrl, right Alt

    private static void Tap(int vk)
    {
        SendKey((ushort)vk, 0, false, down: true);
        SendKey((ushort)vk, 0, false, down: false);
    }

    private static void SendKey(ushort vk, ushort scan, bool extended, bool down)
    {
        uint flags = (extended ? Native.KEYEVENTF_EXTENDEDKEY : 0) | (down ? 0 : Native.KEYEVENTF_KEYUP);
        Send(KeyInput(vk, scan, flags));
    }

    private static void SendButton(PointerButton button, bool down)
    {
        switch (button)
        {
            case PointerButton.Left: SendMouse(down ? Native.MOUSEEVENTF_LEFTDOWN : Native.MOUSEEVENTF_LEFTUP, 0); break;
            case PointerButton.Right: SendMouse(down ? Native.MOUSEEVENTF_RIGHTDOWN : Native.MOUSEEVENTF_RIGHTUP, 0); break;
            case PointerButton.Middle: SendMouse(down ? Native.MOUSEEVENTF_MIDDLEDOWN : Native.MOUSEEVENTF_MIDDLEUP, 0); break;
            case PointerButton.X1: SendMouse(down ? Native.MOUSEEVENTF_XDOWN : Native.MOUSEEVENTF_XUP, Native.XBUTTON1); break;
            case PointerButton.X2: SendMouse(down ? Native.MOUSEEVENTF_XDOWN : Native.MOUSEEVENTF_XUP, Native.XBUTTON2); break;
        }
    }

    private static void SendMouse(uint flags, uint data)
    {
        var input = new Native.INPUT
        {
            type = Native.INPUT_MOUSE,
            U = new Native.InputUnion { mi = new Native.MOUSEINPUT { dwFlags = flags, mouseData = data } },
        };
        Send(input);
    }

    private static Native.INPUT KeyInput(ushort vk, ushort scan, uint flags) => new()
    {
        type = Native.INPUT_KEYBOARD,
        U = new Native.InputUnion { ki = new Native.KEYBDINPUT { wVk = vk, wScan = scan, dwFlags = flags } },
    };

    private static void Send(params Native.INPUT[] inputs)
    {
        if (Native.SendInput((uint)inputs.Length, inputs, InputSize) != inputs.Length)
        {
            // Usually UIPI: the target window runs as administrator and NotchDeck doesn't.
            Core.Log.Write($"SendInput blocked (error {Marshal.GetLastWin32Error()})");
        }
    }
}
