using System.Runtime.InteropServices;
using Avalonia.Controls;

namespace FAMEOneWire.App.Services;

/// <summary>
/// Enables native dark title bars on Windows 10/11 via Desktop Window Manager (DWM).
/// </summary>
public static class WindowsTitleBarHelper
{
    private const int DwmwaUseImmersiveDarkModeBefore20H1 = 19;
    private const int DwmwaUseImmersiveDarkMode = 20;

    [DllImport("dwmapi.dll", PreserveSig = true)]
    private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);

    public static void ApplyDarkTitleBar(Window window)
    {
        if (!OperatingSystem.IsWindows()) return;

        void Apply()
        {
            try
            {
                var platformHandle = window.TryGetPlatformHandle();
                if (platformHandle is null || platformHandle.Handle == IntPtr.Zero) return;

                int useDark = 1;
                if (DwmSetWindowAttribute(platformHandle.Handle, DwmwaUseImmersiveDarkMode, ref useDark, sizeof(int)) != 0)
                {
                    DwmSetWindowAttribute(platformHandle.Handle, DwmwaUseImmersiveDarkModeBefore20H1, ref useDark, sizeof(int));
                }
            }
            catch { }
        }

        if (window.IsVisible) Apply();
        else window.Opened += (_, _) => Apply();
    }
}
