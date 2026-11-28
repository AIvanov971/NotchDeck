using System;
using System.Runtime.InteropServices;
using System.Threading;

namespace NotchDeck.Interop;

public enum PointerButton { Left, Right, Middle, X1, X2 }

public enum MouseHookKind { Move, ButtonDown, ButtonUp, Wheel, HorizontalWheel }

public readonly record struct KeyHookEvent(uint Vk, uint Scan, bool Extended, bool Down, bool Injected);

public readonly record struct MouseHookEvent(MouseHookKind Kind, PointerButton Button, int X, int Y, int WheelDelta, bool Injected);

/// <summary>
/// Global keyboard/mouse hooks (WH_KEYBOARD_LL / WH_MOUSE_LL) running on their own
/// thread with its own message loop, so recording stays smooth even while the UI is busy.
/// Handlers are called on that hook thread.
/// </summary>
public sealed class LowLevelInputHook : IDisposable
{
    private readonly bool _keyboard;
    private readonly bool _mouse;
    private readonly Native.LowLevelProc _keyboardProc; // kept alive for the GC
    private readonly Native.LowLevelProc _mouseProc;
    private Thread? _thread;
    private uint _threadId;

    /// <summary>Return true to swallow the key so no other app sees it.</summary>
    public Func<KeyHookEvent, bool>? KeyboardHandler { get; set; }
    public Action<MouseHookEvent>? MouseHandler { get; set; }

    public LowLevelInputHook(bool keyboard = true, bool mouse = true)
    {
        _keyboard = keyboard;
        _mouse = mouse;
        _keyboardProc = KeyboardProc;
        _mouseProc = MouseProc;
    }

    public void Start()
    {
        if (_thread is not null) return;
        using var ready = new ManualResetEventSlim();
        _thread = new Thread(() => Run(ready)) { IsBackground = true, Name = "NotchDeck input hook" };
        _thread.Start();
        ready.Wait(TimeSpan.FromSeconds(2));
    }

    private void Run(ManualResetEventSlim ready)
    {
        _threadId = Native.GetCurrentThreadId();
        IntPtr module = Native.GetModuleHandle(null);
        IntPtr kb = _keyboard ? Native.SetWindowsHookEx(Native.WH_KEYBOARD_LL, _keyboardProc, module, 0) : IntPtr.Zero;
        IntPtr ms = _mouse ? Native.SetWindowsHookEx(Native.WH_MOUSE_LL, _mouseProc, module, 0) : IntPtr.Zero;
        if ((_keyboard && kb == IntPtr.Zero) || (_mouse && ms == IntPtr.Zero))
            Core.Log.Write($"SetWindowsHookEx failed: {Marshal.GetLastWin32Error()}");
        ready.Set();

        while (Native.GetMessage(out var msg, IntPtr.Zero, 0, 0) > 0)
        {
            Native.TranslateMessage(ref msg);
            Native.DispatchMessage(ref msg);
        }

        if (kb != IntPtr.Zero) Native.UnhookWindowsHookEx(kb);
        if (ms != IntPtr.Zero) Native.UnhookWindowsHookEx(ms);
    }

    private IntPtr KeyboardProc(int nCode, IntPtr wParam, IntPtr lParam)
    {
        if (nCode >= 0 && KeyboardHandler is { } handler)
        {
            var data = Marshal.PtrToStructure<Native.KBDLLHOOKSTRUCT>(lParam);
            int msg = wParam.ToInt32();
            bool down = msg is Native.WM_KEYDOWN or Native.WM_SYSKEYDOWN;
            var e = new KeyHookEvent(
                data.vkCode, data.scanCode,
                (data.flags & Native.LLKHF_EXTENDED) != 0,
                down,
                (data.flags & Native.LLKHF_INJECTED) != 0);
            try
            {
                if (handler(e)) return new IntPtr(1);
            }
            catch (Exception ex)
            {
                Core.Log.Error(ex);
            }
        }
        return Native.CallNextHookEx(IntPtr.Zero, nCode, wParam, lParam);
    }

    private IntPtr MouseProc(int nCode, IntPtr wParam, IntPtr lParam)
    {
        if (nCode >= 0 && MouseHandler is { } handler)
        {
            var data = Marshal.PtrToStructure<Native.MSLLHOOKSTRUCT>(lParam);
            bool injected = (data.flags & Native.LLMHF_INJECTED) != 0;
            int x = data.pt.X, y = data.pt.Y;
            short high = unchecked((short)(data.mouseData >> 16));
            var xButton = high == 2 ? PointerButton.X2 : PointerButton.X1;

            MouseHookEvent? e = wParam.ToInt32() switch
            {
                Native.WM_MOUSEMOVE => new(MouseHookKind.Move, PointerButton.Left, x, y, 0, injected),
                Native.WM_LBUTTONDOWN => new(MouseHookKind.ButtonDown, PointerButton.Left, x, y, 0, injected),
                Native.WM_LBUTTONUP => new(MouseHookKind.ButtonUp, PointerButton.Left, x, y, 0, injected),
                Native.WM_RBUTTONDOWN => new(MouseHookKind.ButtonDown, PointerButton.Right, x, y, 0, injected),
                Native.WM_RBUTTONUP => new(MouseHookKind.ButtonUp, PointerButton.Right, x, y, 0, injected),
                Native.WM_MBUTTONDOWN => new(MouseHookKind.ButtonDown, PointerButton.Middle, x, y, 0, injected),
                Native.WM_MBUTTONUP => new(MouseHookKind.ButtonUp, PointerButton.Middle, x, y, 0, injected),
                Native.WM_XBUTTONDOWN => new(MouseHookKind.ButtonDown, xButton, x, y, 0, injected),
                Native.WM_XBUTTONUP => new(MouseHookKind.ButtonUp, xButton, x, y, 0, injected),
                Native.WM_MOUSEWHEEL => new(MouseHookKind.Wheel, PointerButton.Left, x, y, high, injected),
                Native.WM_MOUSEHWHEEL => new(MouseHookKind.HorizontalWheel, PointerButton.Left, x, y, high, injected),
                _ => null,
            };
            if (e is { } ev)
            {
                try { handler(ev); }
                catch (Exception ex) { Core.Log.Error(ex); }
            }
        }
        return Native.CallNextHookEx(IntPtr.Zero, nCode, wParam, lParam);
    }

    public void Dispose()
    {
        if (_thread is null) return;
        Native.PostThreadMessage(_threadId, Native.WM_QUIT, IntPtr.Zero, IntPtr.Zero);
        _thread.Join(TimeSpan.FromSeconds(1));
        _thread = null;
    }
}
