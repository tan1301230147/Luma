# Resize only the existing Terra Debug client area, without activating the window.
param([switch]$Desktop)
$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath("$PSScriptRoot/../build/windows-debug/session-terra-live/")
$windows = @(Get-Process -Name Luma -ErrorAction SilentlyContinue | Where-Object {
    $_.Path -and $_.Path.StartsWith($root, [StringComparison]::OrdinalIgnoreCase) -and $_.MainWindowHandle
})
if ($windows.Count -ne 1) { throw 'Expected one running terra-live window.' }
if (-not ('LumaMobileViewport' -as [type])) {
    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class LumaMobileViewport {
    [StructLayout(LayoutKind.Sequential)]
    struct Rect { public int left, top, right, bottom; }
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr hwnd);
    [DllImport("user32.dll")] static extern bool IsZoomed(IntPtr hwnd);
    [DllImport("user32.dll")] static extern uint GetDpiForWindow(IntPtr hwnd);
    [DllImport("user32.dll")] static extern bool GetClientRect(IntPtr hwnd, out Rect rect);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr hwnd, out Rect rect);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr hwnd, IntPtr after, int x, int y, int width, int height, uint flags);
    public static void Resize(IntPtr hwnd, bool desktop) {
        if (IsIconic(hwnd) || IsZoomed(hwnd))
            throw new InvalidOperationException("Restore the Terra window before sizing its client area.");
        Rect frame, client;
        double scale = GetDpiForWindow(hwnd) / 96.0;
        if (scale <= 0 || !GetClientRect(hwnd, out client) || !GetWindowRect(hwnd, out frame))
            throw new InvalidOperationException("Cannot measure Luma window.");
        int width = (int)Math.Round((desktop ? 1280 : 402) * scale) + frame.right - frame.left - client.right;
        int height = (int)Math.Round((desktop ? 800 : 874) * scale) + frame.bottom - frame.top - client.bottom;
        // SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE
        if (!SetWindowPos(hwnd, IntPtr.Zero, 0, 0, width, height, 0x16))
            throw new InvalidOperationException("Cannot resize Luma window.");
    }
}
"@
}
[LumaMobileViewport]::Resize($windows[0].MainWindowHandle, $Desktop.IsPresent)
