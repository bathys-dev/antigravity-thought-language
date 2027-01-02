param(
    [string]$OwnerPid = "0",
    [string]$Mode = "ui"
)

$ProgressPreference = 'SilentlyContinue'
$ErrorActionPreference = 'Stop'
[Console]::InputEncoding  = [System.Text.Encoding]::UTF8
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$script:ownerPidInt = 0
[void][int]::TryParse($OwnerPid, [ref]$script:ownerPidInt)
$script:isHeadless = ($Mode -eq 'headless')

# Must set WPF Per-Monitor DPI switch and Win32 Per-Monitor DPI v2 BEFORE loading PresentationFramework!
[System.AppContext]::SetSwitch('Switch.System.Windows.DoNotScaleForDpiChanges', $false)
Add-Type -AssemblyName System.Windows.Forms, System.Drawing

Add-Type -ReferencedAssemblies @('System.Drawing', 'System.Windows.Forms') -TypeDefinition @'
using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Forms;

namespace Win32 {
    [StructLayout(LayoutKind.Sequential)]
    public struct RECT {
        public int Left;
        public int Top;
        public int Right;
        public int Bottom;
    }

    [StructLayout(LayoutKind.Sequential)]
    public struct POINT {
        public int X;
        public int Y;
    }

    public class ThoughtBoxResult {
        public int Left;
        public int Top;
        public int Width;
        public int Height;
        public int BgR;
        public int BgG;
        public int BgB;
        public double DpiScaleX;
        public double DpiScaleY;
        public bool Found;
        public bool LooksLikeThoughtBlock;
        public IntPtr TargetHwnd;
        public bool TargetIsTopmost;
    }

    public class TrackStepResult {
        // Status: 0 = Stop (closed/resized), 1 = Minimized, 2 = OccludedByOtherApp, 3 = NotFound, 4 = Matched
        public int Status;
        public int BoxLeft;
        public int BoxTop;
        public int BoxWidth;
        public int BoxHeight;
        public int ViewportTop;
        public int ViewportBottom;
        public bool Moved;
    }

    internal sealed class AnchorPatch {
        public int PatchHeight;
        public int RelToBoxTop;
        public int RowCount;
        public int[] RowOffsets;
        public byte[][] RowPixels;
        public int[] RowSelfDiff;
        public int[] CoarseIndices;
        public int TotalSelfDiff;
    }

    internal sealed class GlyphBand {
        public int Y0;
        public int Y1;
        public int MinX;
        public int MaxX;
        public int MaxContrast;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    internal struct MONITORINFOEXW {
        public int cbSize;
        public RECT rcMonitor;
        public RECT rcWork;
        public uint dwFlags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)]
        public string szDevice;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    internal struct DEVMODEW {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)]
        public string dmDeviceName;
        public ushort dmSpecVersion;
        public ushort dmDriverVersion;
        public ushort dmSize;
        public ushort dmDriverExtra;
        public uint dmFields;
        public int dmPositionX;
        public int dmPositionY;
        public uint dmDisplayOrientation;
        public uint dmDisplayFixedOutput;
        public short dmColor;
        public short dmDuplex;
        public short dmYResolution;
        public short dmTTOption;
        public short dmCollate;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)]
        public string dmFormName;
        public ushort dmLogPixels;
        public uint dmBitsPerPel;
        public uint dmPelsWidth;
        public uint dmPelsHeight;
        public uint dmDisplayFlags;
        public uint dmDisplayFrequency;
        public uint dmICMMethod;
        public uint dmICMIntent;
        public uint dmMediaType;
        public uint dmDitherType;
        public uint dmReserved1;
        public uint dmReserved2;
        public uint dmPanningWidth;
        public uint dmPanningHeight;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct BITMAPINFOHEADER {
        public uint biSize;
        public int biWidth;
        public int biHeight;
        public ushort biPlanes;
        public ushort biBitCount;
        public uint biCompression;
        public uint biSizeImage;
        public int biXPelsPerMeter;
        public int biYPelsPerMeter;
        public uint biClrUsed;
        public uint biClrImportant;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct BITMAPINFO {
        public BITMAPINFOHEADER bmiHeader;
        public uint bmiColors;
    }

    public sealed class PendingUiFrame {
        // ActionKind: 0 = None, 1 = Dismiss, 2 = ShowAt, 3 = UpdateClip, 4 = HideOffscreen
        public int ActionKind;
        public int BoxLeft;
        public int BoxTop;
        public int BoxWidth;
        public int BoxHeight;
        public int ClipTopPx;
        public int ClipBotPx;
    }

    public sealed class OverlayCoordsSnapshot {
        public bool Valid;
        public int Left;
        public int Top;
        public int Width;
        public int Height;
        public long LastMotionMs;
    }

    public static class NativeClipPopup {
        [DllImport("user32.dll")]
        public static extern uint GetClipboardSequenceNumber();

        [DllImport("user32.dll")]
        public static extern IntPtr GetForegroundWindow();

        [DllImport("user32.dll")]
        public static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);

        [DllImport("user32.dll")]
        public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        public static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);

        [DllImport("user32.dll")]
        public static extern bool IsWindow(IntPtr hWnd);

        [DllImport("user32.dll")]
        public static extern bool IsIconic(IntPtr hWnd);

        [DllImport("user32.dll")]
        public static extern IntPtr WindowFromPoint(POINT pt);

        [DllImport("user32.dll")]
        public static extern IntPtr GetAncestor(IntPtr hwnd, uint gaFlags);

        [DllImport("user32.dll")]
        public static extern int GetWindowLong(IntPtr hWnd, int nIndex);

        [DllImport("user32.dll")]
        public static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);

        [DllImport("user32.dll")]
        public static extern short GetAsyncKeyState(int vKey);

        [DllImport("user32.dll")]
        public static extern bool SetProcessDpiAwarenessContext(IntPtr value);

        [DllImport("user32.dll")]
        public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr value);

        [DllImport("user32.dll")]
        public static extern uint GetDpiForWindow(IntPtr hwnd);

        [DllImport("user32.dll")]
        public static extern IntPtr MonitorFromPoint(POINT pt, uint dwFlags);

        [DllImport("user32.dll")]
        public static extern IntPtr MonitorFromWindow(IntPtr hwnd, uint dwFlags);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern bool GetMonitorInfoW(IntPtr hMonitor, ref MONITORINFOEXW lpmi);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern bool EnumDisplaySettingsW(string lpszDeviceName, int iModeNum, ref DEVMODEW lpDevMode);

        [DllImport("shcore.dll")]
        public static extern int GetDpiForMonitor(IntPtr hmonitor, int dpiType, out uint dpiX, out uint dpiY);

        [DllImport("dwmapi.dll")]
        private static extern int DwmFlush();

        [DllImport("user32.dll")]
        private static extern IntPtr GetDC(IntPtr hWnd);

        [DllImport("user32.dll")]
        private static extern int ReleaseDC(IntPtr hWnd, IntPtr hDC);

        [DllImport("gdi32.dll")]
        private static extern IntPtr CreateCompatibleDC(IntPtr hdc);

        [DllImport("gdi32.dll")]
        private static extern bool DeleteDC(IntPtr hdc);

        [DllImport("gdi32.dll")]
        private static extern IntPtr CreateDIBSection(IntPtr hdc, ref BITMAPINFO pbmi, uint iUsage, out IntPtr ppvBits, IntPtr hSection, uint dwOffset);

        [DllImport("gdi32.dll")]
        private static extern IntPtr SelectObject(IntPtr hdc, IntPtr hgdiobj);

        [DllImport("gdi32.dll")]
        private static extern bool DeleteObject(IntPtr hObject);

        [DllImport("gdi32.dll")]
        private static extern bool BitBlt(IntPtr hdcDest, int nXDest, int nYDest, int nWidth, int nHeight, IntPtr hdcSrc, int nXSrc, int nYSrc, int dwRop);

        [DllImport("gdi32.dll")]
        private static extern bool GdiFlush();

        [DllImport("winmm.dll")]
        private static extern uint timeBeginPeriod(uint uPeriod);

        [DllImport("winmm.dll")]
        private static extern uint timeEndPeriod(uint uPeriod);

        private const int SRCCOPY = 0x00CC0020;

        private const int GWL_EXSTYLE = -20;
        private const int WS_EX_TOPMOST = 0x00000008;
        private const uint GA_ROOT = 2;
        private const uint MONITOR_DEFAULTTOPRIMARY = 1;
        private const uint MONITOR_DEFAULTTONEAREST = 2;
        private const int ENUM_CURRENT_SETTINGS = -1;
        private const uint SWP_NOSIZE = 0x0001;
        private const uint SWP_NOZORDER = 0x0004;
        private const uint SWP_NOACTIVATE = 0x0010;
        private const uint SWP_SHOWWINDOW = 0x0040;
        private const uint SWP_ASYNCWINDOWPOS = 0x4000;
        private const int VK_ESCAPE = 0x1B;

        private static readonly DateTime _unixEpoch = new DateTime(1970, 1, 1, 0, 0, 0, DateTimeKind.Utc);
        private static readonly ConcurrentQueue<string> _q = new ConcurrentQueue<string>();
        public static volatile bool IsEof = false;

        // Thread synchronization locks (zero WPF DependencyObject access from C# background thread)
        private static readonly object _trackLock = new object();
        private static readonly object _stateLock = new object();
        private static readonly object _threadLifeLock = new object();
        private static readonly object _escLock = new object();

        // Dedicated High-Refresh-Rate DWM VSync Tracking Thread state (0.00% CPU wait handle when idle/paused/pinned)
        private static readonly ManualResetEvent _bgWakeEvent = new ManualResetEvent(false);
        private static Thread _bgThread = null;
        private static volatile bool _bgThreadStop = false;
        private static volatile bool _bgLoopEnabled = false;
        private static volatile bool _bgLoopPaused = false;
        private static volatile bool _highResTimerActive = false;
        private static volatile int _monitorHz = 120;

        private static uint _stateEpoch = 0;
        private static IntPtr _popupHwnd = IntPtr.Zero;
        private static int _selfPid = 0;
        private static bool _physicallyVisible = false;
        private static bool _logicalVis = false;
        private static bool _showPendingInUi = false;
        private static int _curLeft = 0;
        private static int _curTop = 0;
        private static int _curW = 0;
        private static int _curH = 0;
        private static int _lastClipTopPx = -1;
        private static int _lastClipBotPx = -1;
        private static int _lostFrames = 0;
        private static bool _isOffscreen = false;
        private static long _offscreenSinceMs = 0;
        private static long _lastMotionBgMs = 0;
        private static PendingUiFrame _pendingFrame = null;

        // Scroll-following tracker state (guarded by _trackLock; reused across frames with zero per-frame allocations)
        private static bool _trackerActive = false;
        private static IntPtr _targetHwnd = IntPtr.Zero;
        private static uint _targetPid = 0;
        private static RECT _origFgRect;
        private static double _scale = 1.0;
        private static int _boxWidth = 0;
        private static int _boxHeight = 0;
        private static int _relBoxLeft = 0;
        private static int _relStripX = 0;
        private static int _stripW = 0;
        private static int _stripTopOffset = 0;
        private static int _stripBotMargin = 0;
        private static int _cols = 0;
        private static int _groupW = 2;
        private static int _bgLum = 44;
        private static int _vTopRel = 0;
        private static int _vBotRel = 0;
        private static int _lastLocalBoxTop = 0;
        private static int _lastDy = 0;
        private static bool _hasLastPos = false;
        private static bool _lastFrameMatched = false;
        private static int _prevCapH = 0;
        private static int _prevOccTop = -99999;
        private static int _prevOccBot = -99999;

        private static bool _hasSubTop = false;
        private static bool _hasSubBot = false;
        private static int _subTopLocal = 0;
        private static int _subBotLocal = 0;

        private static AnchorPatch _anchorAboveMicro = null;
        private static AnchorPatch _anchorBelowMicro = null;
        private static AnchorPatch _anchorAboveNear = null;
        private static AnchorPatch _anchorAboveFar = null;
        private static AnchorPatch _anchorBelowNear = null;
        private static AnchorPatch _anchorBelowFar = null;
        private static AnchorPatch _anchorSelf = null;

        private static IntPtr _memDc = IntPtr.Zero;
        private static IntPtr _dibBmp = IntPtr.Zero;
        private static IntPtr _oldBmp = IntPtr.Zero;
        private static IntPtr _dibBits = IntPtr.Zero;
        private static int _dibW = 0;
        private static int _dibH = 0;
        private static byte[] _rawBuf = null;
        private static byte[] _lumCurr = null;
        private static byte[] _lumPrev = null;

        private static bool _prevEscDown = false;

        public static void StartStdinReader() {
            var t = new Thread(() => {
                try {
                    using (var sr = new StreamReader(Console.OpenStandardInput(), new UTF8Encoding(false))) {
                        string line;
                        while ((line = sr.ReadLine()) != null) {
                            _q.Enqueue(line);
                        }
                    }
                } catch {}
                IsEof = true;
            });
            t.IsBackground = true;
            t.Start();
        }

        public static string TryDequeueLine() {
            string line;
            return _q.TryDequeue(out line) ? line : null;
        }

        private static long NowUtcMs() {
            return (long)(DateTime.UtcNow - _unixEpoch).TotalMilliseconds;
        }

        public static bool WasEscapePressed() {
            lock (_escLock) {
                bool down = (GetAsyncKeyState(VK_ESCAPE) & 0x8000) != 0;
                bool edge = down && !_prevEscDown;
                _prevEscDown = down;
                return edge;
            }
        }

        public static bool EnablePerMonitorDpiV2() {
            bool ok = false;
            try { ok = SetProcessDpiAwarenessContext((IntPtr)(-4)); } catch {}
            try { SetThreadDpiAwarenessContext((IntPtr)(-4)); } catch {}
            return ok;
        }

        public static double GetMonitorScaleAtPoint(int x, int y, IntPtr fallbackHwnd) {
            try {
                POINT mp = new POINT { X = x, Y = y };
                IntPtr hMon = MonitorFromPoint(mp, MONITOR_DEFAULTTONEAREST);
                if (hMon != IntPtr.Zero) {
                    uint dx = 0, dy = 0;
                    if (GetDpiForMonitor(hMon, 0, out dx, out dy) == 0 && dx >= 72) {
                        return (double)dx / 96.0;
                    }
                }
            } catch {}
            try {
                if (fallbackHwnd != IntPtr.Zero) {
                    uint wd = GetDpiForWindow(fallbackHwnd);
                    if (wd >= 72) return (double)wd / 96.0;
                }
            } catch {}
            return 1.0;
        }

        public static double GetWindowDpiScale(IntPtr hwnd) {
            try {
                if (hwnd != IntPtr.Zero) {
                    uint wd = GetDpiForWindow(hwnd);
                    if (wd >= 72) return (double)wd / 96.0;
                }
            } catch {}
            return 1.0;
        }

        public static void PrepareOverlayPhysical(IntPtr hwnd, int x, int y, int w, int h) {
            if (hwnd == IntPtr.Zero) return;
            SetWindowPos(hwnd, IntPtr.Zero, x, y, w, h, SWP_NOZORDER | SWP_NOACTIVATE);
            SetWindowPos(hwnd, IntPtr.Zero, x, y, w, h, SWP_NOZORDER | SWP_NOACTIVATE);
        }

        public static void ShowOverlayPhysical(IntPtr hwnd, int x, int y, int w, int h) {
            if (hwnd == IntPtr.Zero) return;
            SetWindowPos(hwnd, IntPtr.Zero, x, y, w, h, SWP_NOZORDER | SWP_NOACTIVATE);
            SetWindowPos(hwnd, IntPtr.Zero, x, y, w, h, SWP_NOACTIVATE | SWP_SHOWWINDOW);
        }

        public static void MoveOverlayPhysicalAsync(IntPtr hwnd, int x, int y) {
            if (hwnd == IntPtr.Zero) return;
            SetWindowPos(hwnd, IntPtr.Zero, x, y, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_ASYNCWINDOWPOS);
        }

        public static int GetMonitorRefreshHz(IntPtr hwnd) {
            try {
                IntPtr hMon = IntPtr.Zero;
                if (hwnd != IntPtr.Zero && IsWindow(hwnd)) {
                    hMon = MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
                } else {
                    try {
                        Point cp = Cursor.Position;
                        POINT mp = new POINT { X = cp.X, Y = cp.Y };
                        hMon = MonitorFromPoint(mp, MONITOR_DEFAULTTOPRIMARY);
                    } catch {
                        hMon = MonitorFromWindow(IntPtr.Zero, MONITOR_DEFAULTTOPRIMARY);
                    }
                }

                string devName = null;
                if (hMon != IntPtr.Zero) {
                    MONITORINFOEXW mi = new MONITORINFOEXW();
                    mi.cbSize = Marshal.SizeOf(typeof(MONITORINFOEXW));
                    if (GetMonitorInfoW(hMon, ref mi) && !string.IsNullOrEmpty(mi.szDevice)) {
                        devName = mi.szDevice;
                    }
                }

                DEVMODEW dm = new DEVMODEW();
                dm.dmSize = (ushort)Marshal.SizeOf(typeof(DEVMODEW));
                bool ok = false;
                if (devName != null) {
                    ok = EnumDisplaySettingsW(devName, ENUM_CURRENT_SETTINGS, ref dm);
                }
                if (!ok) {
                    dm = new DEVMODEW();
                    dm.dmSize = (ushort)Marshal.SizeOf(typeof(DEVMODEW));
                    ok = EnumDisplaySettingsW(null, ENUM_CURRENT_SETTINGS, ref dm);
                }
                if (ok) {
                    int hz = (int)dm.dmDisplayFrequency;
                    if (hz <= 1) return 120;
                    if (hz < 60) return 60;
                    if (hz > 360) return 360;
                    return hz;
                }
            } catch {}
            return 120;
        }

        public static bool HasActiveTracker() {
            lock (_trackLock) {
                return _trackerActive && _targetHwnd != IntPtr.Zero && IsWindow(_targetHwnd);
            }
        }

        private static void ResetTrackerCore() {
            _trackerActive = false;
            _targetHwnd = IntPtr.Zero;
            _targetPid = 0;
            _anchorAboveMicro = null;
            _anchorBelowMicro = null;
            _anchorAboveNear = null;
            _anchorAboveFar = null;
            _anchorBelowNear = null;
            _anchorBelowFar = null;
            _anchorSelf = null;
            _hasLastPos = false;
            _lastFrameMatched = false;
            _lastDy = 0;
            _prevCapH = 0;
            _hasSubTop = false;
            _hasSubBot = false;
            _subTopLocal = 0;
            _subBotLocal = 0;
            ReleaseCaptureGdiCore();
        }

        public static void ResetTracker() {
            lock (_trackLock) {
                ResetTrackerCore();
            }
        }

        private static void EnqueueDismissLocked() {
            _bgLoopEnabled = false;
            _logicalVis = false;
            _showPendingInUi = false;
            _isOffscreen = false;
            _pendingFrame = new PendingUiFrame { ActionKind = 1 };
            _bgWakeEvent.Reset();
        }

        public static void SetOverlayLoopState(
            IntPtr popupHwnd, int selfPid,
            bool loopEnabled, bool loopPaused, bool isVisible,
            int curLeft, int curTop, int curW, int curH,
            bool resetClipCache
        ) {
            bool shouldEnsureThread = false;
            lock (_stateLock) {
                _stateEpoch++;
                _popupHwnd = popupHwnd;
                _selfPid = selfPid;
                _bgLoopEnabled = loopEnabled;
                _bgLoopPaused = loopPaused;
                _physicallyVisible = isVisible;
                _logicalVis = isVisible;
                _showPendingInUi = false;
                _curLeft = curLeft;
                _curTop = curTop;
                _curW = curW;
                _curH = curH;
                if (resetClipCache) {
                    _pendingFrame = null;
                    _lostFrames = 0;
                    _isOffscreen = false;
                    _offscreenSinceMs = 0;
                    if (isVisible && curH > 0) {
                        _lastClipTopPx = 0;
                        _lastClipBotPx = curH;
                    } else {
                        _lastClipTopPx = -1;
                        _lastClipBotPx = -1;
                    }
                }
                if (loopEnabled && !loopPaused) {
                    _lastMotionBgMs = NowUtcMs();
                    _bgWakeEvent.Set();
                    shouldEnsureThread = true;
                } else {
                    _bgWakeEvent.Reset();
                }
            }
            if (shouldEnsureThread) {
                StartNativeTrackThread();
            }
        }

        public static void PauseOverlayLoop(bool paused) {
            bool shouldEnsureThread = false;
            lock (_stateLock) {
                _stateEpoch++;
                _bgLoopPaused = paused;
                if (_bgLoopEnabled && !_bgLoopPaused) {
                    _lastMotionBgMs = NowUtcMs();
                    _bgWakeEvent.Set();
                    shouldEnsureThread = true;
                } else {
                    _bgWakeEvent.Reset();
                }
            }
            if (shouldEnsureThread) {
                StartNativeTrackThread();
            }
        }

        public static PendingUiFrame ConsumePendingUiFrame() {
            lock (_stateLock) {
                PendingUiFrame f = _pendingFrame;
                _pendingFrame = null;
                return f;
            }
        }

        public static void ConfirmUiHidden() {
            lock (_stateLock) {
                if (!_logicalVis) {
                    _physicallyVisible = false;
                }
            }
        }

        public static void ConfirmUiShown(int shownLeft, int shownTop, int shownW, int shownH, int clipTopPx, int clipBotPx) {
            bool needSnapMove = false;
            IntPtr moveHwnd = IntPtr.Zero;
            int snapX = 0;
            int snapY = 0;
            lock (_stateLock) {
                _showPendingInUi = false;
                if (_logicalVis) {
                    _physicallyVisible = true;
                    _isOffscreen = false;
                    _curW = shownW;
                    _curH = shownH;
                    if (_lastClipTopPx < 0) _lastClipTopPx = clipTopPx;
                    if (_lastClipBotPx < 0) _lastClipBotPx = clipBotPx;
                    if ((_curLeft != shownLeft || _curTop != shownTop) && _popupHwnd != IntPtr.Zero && _bgLoopEnabled && !_bgLoopPaused) {
                        needSnapMove = true;
                        moveHwnd = _popupHwnd;
                        snapX = _curLeft;
                        snapY = _curTop;
                    }
                }
            }
            if (needSnapMove) {
                MoveOverlayPhysicalAsync(moveHwnd, snapX, snapY);
            }
        }

        public static OverlayCoordsSnapshot GetCurrentOverlayCoords() {
            lock (_stateLock) {
                var snap = new OverlayCoordsSnapshot();
                snap.Valid = (_curW > 0 && _curH > 0);
                snap.Left = _curLeft;
                snap.Top = _curTop;
                snap.Width = _curW;
                snap.Height = _curH;
                snap.LastMotionMs = _lastMotionBgMs;
                return snap;
            }
        }

        public static bool IsNativeTrackThreadAlive() {
            lock (_threadLifeLock) {
                return _bgThread != null && _bgThread.IsAlive;
            }
        }

        public static bool IsHighResTimerActive() {
            return _highResTimerActive;
        }

        public static void StartNativeTrackThread() {
            lock (_threadLifeLock) {
                if (_bgThread != null && _bgThread.IsAlive) return;
                _bgThreadStop = false;
                _bgThread = new Thread(NativeTrackThreadMain);
                _bgThread.IsBackground = true;
                _bgThread.Name = "ThoughtOverlayVSyncTracker";
                _bgThread.Start();
            }
        }

        public static bool StopNativeTrackThread() {
            Thread t = null;
            lock (_threadLifeLock) {
                t = _bgThread;
                if (t != null) {
                    _bgThreadStop = true;
                    lock (_stateLock) {
                        _stateEpoch++;
                        _bgLoopEnabled = false;
                        _bgLoopPaused = false;
                        _pendingFrame = null;
                        _bgWakeEvent.Set();
                    }
                }
            }
            bool joined = true;
            if (t != null) {
                try {
                    if (t.IsAlive && Thread.CurrentThread != t) {
                        joined = t.Join(600);
                    }
                } catch {}
                lock (_threadLifeLock) {
                    if (_bgThread == t && !t.IsAlive) {
                        _bgThread = null;
                    }
                }
            }
            lock (_trackLock) {
                ReleaseCaptureGdiCore();
            }
            return joined;
        }

        private static void NativeTrackThreadMain() {
            bool highResHeld = false;
            Stopwatch frameSw = Stopwatch.StartNew();
            long lastHzCheckMs = 0;

            try {
                while (!_bgThreadStop) {
                    uint snapEpoch = 0;
                    IntPtr snapPopupHwnd = IntPtr.Zero;
                    int snapSelfPid = 0;
                    bool snapPhysVis = false;
                    bool snapLogicalVis = false;
                    int snapTop = 0;
                    int snapH = 0;
                    bool shouldRun = false;

                    lock (_stateLock) {
                        if (_bgThreadStop) break;
                        if (_bgLoopEnabled && !_bgLoopPaused) {
                            shouldRun = true;
                            snapEpoch = _stateEpoch;
                            snapPopupHwnd = _popupHwnd;
                            snapSelfPid = _selfPid;
                            snapPhysVis = _physicallyVisible;
                            snapLogicalVis = _logicalVis;
                            snapTop = _curTop;
                            snapH = _curH;
                        } else {
                            _bgWakeEvent.Reset();
                        }
                    }

                    if (!shouldRun) {
                        if (highResHeld) {
                            try { timeEndPeriod(1); } catch {}
                            highResHeld = false;
                            _highResTimerActive = false;
                        }
                        if (_bgThreadStop) break;
                        _bgWakeEvent.WaitOne();
                        frameSw.Restart();
                        continue;
                    }

                    IntPtr activeTargetHwnd = IntPtr.Zero;
                    bool hasTracker = false;
                    lock (_trackLock) {
                        activeTargetHwnd = _targetHwnd;
                        hasTracker = (_trackerActive && _targetHwnd != IntPtr.Zero && IsWindow(_targetHwnd));
                    }

                    if (!hasTracker) {
                        lock (_stateLock) {
                            if (!_bgThreadStop && snapEpoch == _stateEpoch) {
                                _bgLoopEnabled = false;
                                _bgWakeEvent.Reset();
                            }
                        }
                        if (highResHeld) {
                            try { timeEndPeriod(1); } catch {}
                            highResHeld = false;
                            _highResTimerActive = false;
                        }
                        continue;
                    }

                    long nowMs = NowUtcMs();
                    if ((nowMs - lastHzCheckMs) >= 1000L) {
                        IntPtr hzHwnd = (activeTargetHwnd != IntPtr.Zero) ? activeTargetHwnd : snapPopupHwnd;
                        _monitorHz = GetMonitorRefreshHz(hzHwnd);
                        lastHzCheckMs = nowMs;
                    }

                    if (snapLogicalVis && IsAntigravityForeground(snapSelfPid)) {
                        if (WasEscapePressed()) {
                            lock (_stateLock) {
                                if (!_bgThreadStop && snapEpoch == _stateEpoch && _bgLoopEnabled) {
                                    EnqueueDismissLocked();
                                }
                            }
                            continue;
                        }
                    }

                    TrackStepResult tr;
                    double trackerScale;
                    lock (_trackLock) {
                        tr = TrackStepCore(snapPopupHwnd, snapPhysVis, snapTop, snapTop + snapH);
                        trackerScale = _scale;
                    }

                    nowMs = NowUtcMs();

                    if (tr.Status == 2) {
                        if (highResHeld) {
                            try { timeEndPeriod(1); } catch {}
                            highResHeld = false;
                            _highResTimerActive = false;
                        }
                        Thread.Sleep(30);
                        frameSw.Restart();
                        continue;
                    }

                    double ws = (snapPopupHwnd != IntPtr.Zero) ? GetWindowDpiScale(snapPopupHwnd) : 0.0;
                    double effScale = (ws >= 0.75) ? Math.Max(1.0, ws) : Math.Max(1.0, trackerScale);
                    int minVisPx = (int)(18.0 * effScale);

                    bool doAsyncMove = false;
                    IntPtr moveHwnd = IntPtr.Zero;
                    int moveX = 0;
                    int moveY = 0;
                    long motionMsSnap = 0;
                    bool stillActiveAfterStep = false;
                    bool targetMinimized = false;
                    int lostFramesSnap = 0;

                    lock (_stateLock) {
                        if (!_bgThreadStop && _bgLoopEnabled && !_bgLoopPaused && snapEpoch == _stateEpoch) {
                            stillActiveAfterStep = true;
                            if (tr.Status == 0) {
                                EnqueueDismissLocked();
                                stillActiveAfterStep = false;
                            } else if (tr.Status == 1) {
                                targetMinimized = true;
                                if (_logicalVis) {
                                    _logicalVis = false;
                                    _showPendingInUi = false;
                                    _isOffscreen = true;
                                    _offscreenSinceMs = nowMs;
                                    _lastClipTopPx = -1;
                                    _lastClipBotPx = -1;
                                    _pendingFrame = new PendingUiFrame { ActionKind = 4 };
                                }
                            } else if (tr.Status == 3) {
                                _lostFrames++;
                                if (_logicalVis && _lostFrames >= 2) {
                                    _logicalVis = false;
                                    _showPendingInUi = false;
                                    _isOffscreen = true;
                                    _offscreenSinceMs = nowMs;
                                    _lastClipTopPx = -1;
                                    _lastClipBotPx = -1;
                                    _pendingFrame = new PendingUiFrame { ActionKind = 4 };
                                } else if (_isOffscreen && (nowMs - _offscreenSinceMs) > 60000L) {
                                    EnqueueDismissLocked();
                                    stillActiveAfterStep = false;
                                }
                            } else if (tr.Status == 4) {
                                _lostFrames = 0;
                                int boxTop = tr.BoxTop;
                                int boxBot = tr.BoxTop + tr.BoxHeight;
                                int visTop = Math.Max(boxTop, tr.ViewportTop);
                                int visBot = Math.Min(boxBot, tr.ViewportBottom);

                                if ((visBot - visTop) < minVisPx) {
                                    _curLeft = tr.BoxLeft;
                                    _curTop = tr.BoxTop;
                                    if (tr.Moved) _lastMotionBgMs = nowMs;
                                    if (_logicalVis) {
                                        _logicalVis = false;
                                        _showPendingInUi = false;
                                        if (!_isOffscreen) {
                                            _isOffscreen = true;
                                            _offscreenSinceMs = nowMs;
                                        }
                                        _lastClipTopPx = -1;
                                        _lastClipBotPx = -1;
                                        _pendingFrame = new PendingUiFrame {
                                            ActionKind = 4,
                                            BoxLeft = tr.BoxLeft,
                                            BoxTop = tr.BoxTop,
                                            BoxWidth = tr.BoxWidth,
                                            BoxHeight = tr.BoxHeight
                                        };
                                    } else if (!_isOffscreen) {
                                        _isOffscreen = true;
                                        _offscreenSinceMs = nowMs;
                                    }
                                } else {
                                    int clipTopPx = Math.Max(0, tr.ViewportTop - boxTop);
                                    int clipBotPx = Math.Min(tr.BoxHeight, tr.ViewportBottom - boxTop);

                                    if (_logicalVis) {
                                        bool posChanged = (tr.BoxLeft != _curLeft) || (tr.BoxTop != _curTop);
                                        _curLeft = tr.BoxLeft;
                                        _curTop = tr.BoxTop;
                                        _curW = tr.BoxWidth;
                                        _curH = tr.BoxHeight;
                                        if (posChanged || tr.Moved) {
                                            _lastMotionBgMs = nowMs;
                                        }

                                        if (_showPendingInUi) {
                                            if (_pendingFrame != null && _pendingFrame.ActionKind == 2) {
                                                _pendingFrame.BoxLeft = tr.BoxLeft;
                                                _pendingFrame.BoxTop = tr.BoxTop;
                                                _pendingFrame.BoxWidth = tr.BoxWidth;
                                                _pendingFrame.BoxHeight = tr.BoxHeight;
                                                _pendingFrame.ClipTopPx = clipTopPx;
                                                _pendingFrame.ClipBotPx = clipBotPx;
                                                _lastClipTopPx = clipTopPx;
                                                _lastClipBotPx = clipBotPx;
                                            } else if (clipTopPx != _lastClipTopPx || clipBotPx != _lastClipBotPx) {
                                                _lastClipTopPx = clipTopPx;
                                                _lastClipBotPx = clipBotPx;
                                                _pendingFrame = new PendingUiFrame {
                                                    ActionKind = 3,
                                                    BoxLeft = tr.BoxLeft,
                                                    BoxTop = tr.BoxTop,
                                                    BoxWidth = tr.BoxWidth,
                                                    BoxHeight = tr.BoxHeight,
                                                    ClipTopPx = clipTopPx,
                                                    ClipBotPx = clipBotPx
                                                };
                                            }
                                        } else {
                                            if (posChanged && _physicallyVisible && _popupHwnd != IntPtr.Zero) {
                                                doAsyncMove = true;
                                                moveHwnd = _popupHwnd;
                                                moveX = tr.BoxLeft;
                                                moveY = tr.BoxTop;
                                            }
                                            if (clipTopPx != _lastClipTopPx || clipBotPx != _lastClipBotPx) {
                                                _lastClipTopPx = clipTopPx;
                                                _lastClipBotPx = clipBotPx;
                                                if (_pendingFrame == null || _pendingFrame.ActionKind == 0 || _pendingFrame.ActionKind == 3) {
                                                    _pendingFrame = new PendingUiFrame {
                                                        ActionKind = 3,
                                                        BoxLeft = tr.BoxLeft,
                                                        BoxTop = tr.BoxTop,
                                                        BoxWidth = tr.BoxWidth,
                                                        BoxHeight = tr.BoxHeight,
                                                        ClipTopPx = clipTopPx,
                                                        ClipBotPx = clipBotPx
                                                    };
                                                }
                                            }
                                        }
                                    } else {
                                        _logicalVis = true;
                                        _showPendingInUi = true;
                                        _isOffscreen = false;
                                        _curLeft = tr.BoxLeft;
                                        _curTop = tr.BoxTop;
                                        _curW = tr.BoxWidth;
                                        _curH = tr.BoxHeight;
                                        _lastClipTopPx = clipTopPx;
                                        _lastClipBotPx = clipBotPx;
                                        _lastMotionBgMs = nowMs;
                                        _pendingFrame = new PendingUiFrame {
                                            ActionKind = 2,
                                            BoxLeft = tr.BoxLeft,
                                            BoxTop = tr.BoxTop,
                                            BoxWidth = tr.BoxWidth,
                                            BoxHeight = tr.BoxHeight,
                                            ClipTopPx = clipTopPx,
                                            ClipBotPx = clipBotPx
                                        };
                                    }
                                }
                            }

                            motionMsSnap = _lastMotionBgMs;
                            lostFramesSnap = _lostFrames;
                        }
                    }

                    if (doAsyncMove) {
                        MoveOverlayPhysicalAsync(moveHwnd, moveX, moveY);
                    }

                    if (!stillActiveAfterStep || _bgThreadStop) {
                        continue;
                    }

                    if (targetMinimized) {
                        if (highResHeld) {
                            try { timeEndPeriod(1); } catch {}
                            highResHeld = false;
                            _highResTimerActive = false;
                        }
                        Thread.Sleep(35);
                        frameSw.Restart();
                        continue;
                    }

                    int hz = Math.Max(60, Math.Min(360, _monitorHz));
                    double vblankMs = 1000.0 / (double)hz;
                    double postStepMs = (frameSw.ElapsedTicks * 1000.0) / (double)Stopwatch.Frequency;
                    bool captureSyncedVBlank = (postStepMs >= (vblankMs * 0.55));
                    bool inActiveMotion = ((nowMs - motionMsSnap) < 850L);

                    if (inActiveMotion) {
                        if (!highResHeld) {
                            bool began = false;
                            try { began = (timeBeginPeriod(1) == 0); } catch {}
                            if (began) {
                                highResHeld = true;
                                _highResTimerActive = true;
                            }
                        }
                        if (!captureSyncedVBlank) {
                            try { DwmFlush(); } catch {}
                        }
                        double minFrameMs = Math.Max(2.0, 800.0 / (double)hz);
                        double elapsedMs = (frameSw.ElapsedTicks * 1000.0) / (double)Stopwatch.Frequency;
                        if (elapsedMs < minFrameMs) {
                            int sleepMs = (int)Math.Ceiling(minFrameMs - elapsedMs);
                            if (sleepMs > 0) Thread.Sleep(sleepMs);
                        }
                    } else {
                        if (highResHeld) {
                            try { timeEndPeriod(1); } catch {}
                            highResHeld = false;
                            _highResTimerActive = false;
                        }
                        int flushes = (hz >= 200) ? 3 : ((hz > 100) ? 2 : 1);
                        int remFlushes = Math.Max(0, flushes - (captureSyncedVBlank ? 1 : 0));
                        for (int f = 0; f < remFlushes && !_bgThreadStop && _bgLoopEnabled && !_bgLoopPaused; f++) {
                            try { DwmFlush(); } catch {}
                        }
                        double stationaryFloorMs = (lostFramesSnap >= 8) ? 16.0 : 11.0;
                        double elapsedMs = (frameSw.ElapsedTicks * 1000.0) / (double)Stopwatch.Frequency;
                        if (elapsedMs < stationaryFloorMs) {
                            int sleepMs = (int)Math.Ceiling(stationaryFloorMs - elapsedMs);
                            if (sleepMs > 0) Thread.Sleep(sleepMs);
                        }
                    }
                    frameSw.Restart();
                }
            } finally {
                if (highResHeld) {
                    try { timeEndPeriod(1); } catch {}
                    highResHeld = false;
                }
                _highResTimerActive = false;
            }
        }

        private static void EvictAnchorSlot(int slot) {
            if (slot == 0) _anchorAboveMicro = null;
            else if (slot == 1) _anchorBelowMicro = null;
            else if (slot == 2) _anchorAboveNear = null;
            else if (slot == 3) _anchorBelowNear = null;
            else if (slot == 4) _anchorAboveFar = null;
            else if (slot == 5) _anchorBelowFar = null;
        }

        /// <summary>
        /// Strictly verifies that the user's active foreground window IS Antigravity
        /// (Desktop App or IDE hosting Antigravity) or our own overlay window.
        /// Ctrl+C in browsers, messengers, password managers, terminals, or any other app
        /// is ignored without even opening the Windows clipboard.
        /// </summary>
        public static bool IsAntigravityForeground(int selfPid) {
            try {
                IntPtr fg = GetForegroundWindow();
                if (fg == IntPtr.Zero) return false;

                uint fgPid = 0;
                GetWindowThreadProcessId(fg, out fgPid);
                if (fgPid == 0) return false;
                if ((int)fgPid == selfPid) return true;
                IntPtr trackedTarget = IntPtr.Zero;
                lock (_trackLock) { trackedTarget = _targetHwnd; }
                if (trackedTarget != IntPtr.Zero && fg == trackedTarget) return true;

                return IsAntigravityWindow(fg, fgPid);
            } catch {}
            return false;
        }

        public static bool IsAntigravityClipboardSource(int selfPid) {
            try {
                IntPtr fg = GetForegroundWindow();
                if (fg == IntPtr.Zero) return false;

                uint fgPid = 0;
                GetWindowThreadProcessId(fg, out fgPid);
                if (fgPid == 0 || (int)fgPid == selfPid) return false;

                return IsAntigravityWindow(fg, fgPid);
            } catch {}
            return false;
        }

        private static bool IsAntigravityWindow(IntPtr hWnd, uint pid) {
            string procName = "";
            try {
                using (Process p = Process.GetProcessById((int)pid)) {
                    procName = p.ProcessName ?? "";
                }
            } catch {}

            if (procName.Length > 0) {
                // Never match standalone web browsers even if viewing an "Antigravity" web page title
                if (procName.Equals("chrome", StringComparison.OrdinalIgnoreCase) ||
                    procName.Equals("msedge", StringComparison.OrdinalIgnoreCase) ||
                    procName.Equals("firefox", StringComparison.OrdinalIgnoreCase) ||
                    procName.Equals("brave", StringComparison.OrdinalIgnoreCase) ||
                    procName.Equals("opera", StringComparison.OrdinalIgnoreCase) ||
                    procName.Equals("vivaldi", StringComparison.OrdinalIgnoreCase) ||
                    procName.Equals("iexplore", StringComparison.OrdinalIgnoreCase)) {
                    return false;
                }
                if (procName.IndexOf("antigravity", StringComparison.OrdinalIgnoreCase) >= 0) {
                    return true;
                }
                if (procName.Equals("Code", StringComparison.OrdinalIgnoreCase) ||
                    procName.Equals("Code - Insiders", StringComparison.OrdinalIgnoreCase)) {
                    return true;
                }
            }

            var sb = new StringBuilder(260);
            GetWindowText(hWnd, sb, sb.Capacity);
            string title = sb.ToString();
            if (title.IndexOf("Antigravity", StringComparison.OrdinalIgnoreCase) >= 0) {
                return true;
            }
            return false;
        }

        public static ThoughtBoxResult LocateAndInitTracker(bool hasAnchor, int anchorX, int anchorY) {
            lock (_trackLock) {
                ResetTrackerCore();
                var res = new ThoughtBoxResult {
                    BgR = 40, BgG = 44, BgB = 53,
                    DpiScaleX = 1.0, DpiScaleY = 1.0,
                    Found = false,
                    TargetHwnd = IntPtr.Zero, TargetIsTopmost = false
                };

                try {
                    // Multi-monitor negative coordinates (e.g. X = -3440..-1 on left monitor) are valid! Never check anchorX >= 0.
                    Point pt = hasAnchor ? new Point(anchorX, anchorY) : Cursor.Position;
                    Screen scr = Screen.FromPoint(pt);
                    Rectangle bounds = scr.WorkingArea;

                    IntPtr fg = GetForegroundWindow();
                    RECT wr = new RECT();
                    bool hasFgWindow = false;
                    if (fg != IntPtr.Zero && GetWindowRect(fg, out wr)) {
                        Rectangle fgRect = Rectangle.FromLTRB(wr.Left, wr.Top, wr.Right, wr.Bottom);
                        Rectangle clipped = fgRect;
                        clipped.Intersect(bounds);
                        if (clipped.Width > 300 && clipped.Height > 200 && fgRect.Contains(pt)) {
                            bounds = clipped;
                            hasFgWindow = true;
                            res.TargetHwnd = fg;
                            res.TargetIsTopmost = ((GetWindowLong(fg, GWL_EXSTYLE) & WS_EX_TOPMOST) != 0);
                        }
                    }

                    // Query true Per-Monitor DPI at the target cursor/window monitor (not WPF's previous monitor!)
                    double s = Math.Max(1.0, GetMonitorScaleAtPoint(pt.X, pt.Y, fg));
                    res.DpiScaleX = s;
                    res.DpiScaleY = s;

                    int padTop = (int)(40 * s);
                    int halfScanH = (int)(420 * s);

                    int capLeft = bounds.Left + (int)(4 * s);
                    int capRight = bounds.Right - (int)(4 * s);
                    int capTop = Math.Max(bounds.Top + padTop, pt.Y - halfScanH);
                    int capBot = Math.Min(bounds.Bottom - (int)(24 * s), pt.Y + halfScanH);

                    int capW = capRight - capLeft;
                    int capH = capBot - capTop;
                    if (capW < 240 || capH < 100) return res;

                    int composerLimitY = hasFgWindow
                        ? (wr.Bottom - (int)(115 * s))
                        : (bounds.Bottom - (int)(90 * s));
                    bool inComposerZone = (pt.Y >= composerLimitY);

                    using (Bitmap bmp = new Bitmap(capW, capH, PixelFormat.Format24bppRgb)) {
                        using (Graphics g = Graphics.FromImage(bmp)) {
                            g.CopyFromScreen(capLeft, capTop, 0, 0, new Size(capW, capH), CopyPixelOperation.SourceCopy);
                        }

                        AnalyzeCapturedBitmap(bmp, capLeft, capTop, pt.X, pt.Y, s, inComposerZone, res);
                    }

                    // 5. Initialize Native VSync scroll-following reference anchors before our overlay is displayed
                    if (res.Found && hasFgWindow) {
                        InitTrackerFromScreen(fg, wr, res.Left, res.Top, res.Width, res.Height, res.BgR, res.BgG, res.BgB, s);
                    }
                } catch {}
                return res;
            }
        }

        public static ThoughtBoxResult TestAnalyzeBitmapFile(string imagePath, int clickX, int clickY, double scale) {
            var res = new ThoughtBoxResult {
                BgR = 40, BgG = 44, BgB = 53,
                DpiScaleX = scale, DpiScaleY = scale,
                Found = false,
                LooksLikeThoughtBlock = false
            };
            using (Bitmap src = new Bitmap(imagePath)) {
                using (Bitmap bmp24 = new Bitmap(src.Width, src.Height, PixelFormat.Format24bppRgb)) {
                    using (Graphics g = Graphics.FromImage(bmp24)) {
                        g.DrawImage(src, 0, 0, src.Width, src.Height);
                    }
                    bool inComposerZone = (src.Height >= (int)(360 * scale)) && (clickY >= src.Height - (int)(95 * scale));
                    AnalyzeCapturedBitmap(bmp24, 0, 0, clickX, clickY, scale, inComposerZone, res);
                }
            }
            return res;
        }

        private static void AnalyzeCapturedBitmap(
            Bitmap bmp, int capLeft, int capTop, int ptX, int ptY, double s, bool inComposerZone, ThoughtBoxResult res
        ) {
            int capW = bmp.Width;
            int capH = bmp.Height;
            int pxStep = Math.Max(1, (int)Math.Round(s));

            BitmapData bd = bmp.LockBits(new Rectangle(0, 0, capW, capH), ImageLockMode.ReadOnly, PixelFormat.Format24bppRgb);
            try {
                int stride = bd.Stride;
                byte[] buf = new byte[stride * capH];
                Marshal.Copy(bd.Scan0, buf, 0, buf.Length);

                int localCx = Math.Max(0, Math.Min(capW - 1, ptX - capLeft));
                int localCy = Math.Max(0, Math.Min(capH - 1, ptY - capTop));

                // 1. Sample dominant chat background color locally around cursor (within +-460 DIP)
                int bgX0 = Math.Max(0, localCx - (int)(460 * s));
                int bgX1 = Math.Min(capW - 1, localCx + (int)(460 * s));
                int stepX = Math.Max(3, (bgX1 - bgX0) / 32);
                int stepY = Math.Max(3, capH / 28);
                var counts = new Dictionary<int, int>();
                var sumsR = new Dictionary<int, long>();
                var sumsG = new Dictionary<int, long>();
                var sumsB = new Dictionary<int, long>();
                int bestKey = 0, bestCount = -1;

                for (int y = 0; y < capH; y += stepY) {
                    int rowOff = y * stride;
                    for (int x = bgX0; x <= bgX1; x += stepX) {
                        int idx = rowOff + x * 3;
                        int b = buf[idx], gg = buf[idx + 1], r = buf[idx + 2];
                        int key = ((r >> 2) << 12) | ((gg >> 2) << 6) | (b >> 2);
                        int c; counts.TryGetValue(key, out c); c++; counts[key] = c;
                        long sr, sg, sb;
                        sumsR.TryGetValue(key, out sr); sumsR[key] = sr + r;
                        sumsG.TryGetValue(key, out sg); sumsG[key] = sg + gg;
                        sumsB.TryGetValue(key, out sb); sumsB[key] = sb + b;
                        if (c > bestCount) { bestCount = c; bestKey = key; }
                    }
                }

                if (bestCount > 0) {
                    int candR = (int)(sumsR[bestKey] / bestCount);
                    int candG = (int)(sumsG[bestKey] / bestCount);
                    int candB = (int)(sumsB[bestKey] / bestCount);
                    if (candR >= 6 || candG >= 6 || candB >= 6) {
                        res.BgR = candR;
                        res.BgG = candG;
                        res.BgB = candB;
                    }
                }

                int bgR = res.BgR, bgG = res.BgG, bgB = res.BgB;
                bool isDarkBg = (0.2126 * bgR + 0.7152 * bgG + 0.0722 * bgB) < 128;

                // 1b. Detect full-height vertical panel dividers & differently-shaded sidebars/split-panes as hard walls
                bool[] isPaneWall = new bool[capW];
                int wallSampleStepY = Math.Max(2, capH / 120);
                int wallTotalSamples = 0;
                for (int y = 0; y < capH; y += wallSampleStepY) wallTotalSamples++;
                int wallThreshold = Math.Max(10, (wallTotalSamples * 78) / 100);
                int safeCursorMargin = (int)(16 * s);

                for (int x = 0; x < capW; x++) {
                    if (Math.Abs(x - localCx) <= safeCursorMargin) continue;
                    int nonBgRows = 0;
                    for (int y = 0; y < capH; y += wallSampleStepY) {
                        int idx = y * stride + x * 3;
                        int diff = Math.Abs(buf[idx + 2] - bgR) + Math.Abs(buf[idx + 1] - bgG) + Math.Abs(buf[idx] - bgB);
                        if (diff >= 12) nonBgRows++;
                    }
                    if (nonBgRows >= wallThreshold) {
                        isPaneWall[x] = true;
                    }
                }

                int wallLeftLimit = 0;
                for (int x = localCx; x >= 0; x--) {
                    if (isPaneWall[x]) { wallLeftLimit = Math.Min(capW - 1, x + (int)(4 * s)); break; }
                }
                int wallRightLimit = capW - 1;
                for (int x = localCx; x < capW; x++) {
                    if (isPaneWall[x]) { wallRightLimit = Math.Max(0, x - (int)(4 * s)); break; }
                }

                // 2. Pass 1 horizontal scan near cursor to isolate the chat column
                int bandY0 = Math.Max(0, localCy - (int)(95 * s));
                int bandY1 = Math.Min(capH - 1, localCy + (int)(95 * s));
                bool[] colActive1 = new bool[capW];
                for (int x = wallLeftLimit; x <= wallRightLimit; x++) {
                    int hits = 0;
                    for (int y = bandY0; y <= bandY1; y += pxStep) {
                        int idx = y * stride + x * 3;
                        int diff = Math.Abs(buf[idx + 2] - bgR) + Math.Abs(buf[idx + 1] - bgG) + Math.Abs(buf[idx] - bgB);
                        if (diff > 20) {
                            hits++;
                            if (hits >= 2) { colActive1[x] = true; break; }
                        }
                    }
                }

                int maxHGap = (int)Math.Round(34.0 * s);
                int left = localCx, gap = 0;
                for (int x = localCx; x >= wallLeftLimit; x--) {
                    if (colActive1[x]) { left = x; gap = 0; }
                    else { gap++; if (gap > maxHGap) break; }
                }
                int right = localCx; gap = 0;
                for (int x = localCx; x <= wallRightLimit; x++) {
                    if (colActive1[x]) { right = x; gap = 0; }
                    else { gap++; if (gap > maxHGap) break; }
                }

                if (right - left < (int)(220 * s)) return;

                // 3. Selection-transparent pure glyph line-band segmentation!
                // Blue ::selection highlight has (r - bgR) ~ 15 in dark theme and (bgB - b) ~ 0 in light theme,
                // whereas real text glyphs have >= 40 contrast, letting us measure exact per-line indentation (MinX)
                // right through blue selection highlights and strip out the right-hand scrollbar!
                int glyphScanLeft = Math.Max(wallLeftLimit, left - (int)(72 * s));
                int glyphScanRight = Math.Max(left + (int)(140 * s), right - (int)(26 * s));
                int glyphMinContrast = 40;
                int mergeRowGap = Math.Max(1, (int)Math.Round(2.0 * s));

                var bands = new List<GlyphBand>();
                GlyphBand curBand = null;
                int emptyStreak = 0;

                for (int y = 0; y < capH; y++) {
                    int rowOff = y * stride;
                    int rMinX = int.MaxValue;
                    int rMaxX = -1;
                    int rMaxC = 0;
                    int gCount = 0;

                    for (int x = glyphScanLeft; x <= glyphScanRight; x += pxStep) {
                        int idx = rowOff + x * 3;
                        int b = buf[idx], r = buf[idx + 2];
                        int cVal = isDarkBg ? (r - bgR) : (bgB - b);
                        if (cVal >= glyphMinContrast) {
                            if (x < rMinX) rMinX = x;
                            if (x > rMaxX) rMaxX = x;
                            if (cVal > rMaxC) rMaxC = cVal;
                            gCount++;
                        }
                    }

                    if (gCount >= 3) {
                        if (curBand == null) {
                            curBand = new GlyphBand { Y0 = y, Y1 = y, MinX = rMinX, MaxX = rMaxX, MaxContrast = rMaxC };
                        } else {
                            curBand.Y1 = y;
                            if (rMinX < curBand.MinX) curBand.MinX = rMinX;
                            if (rMaxX > curBand.MaxX) curBand.MaxX = rMaxX;
                            if (rMaxC > curBand.MaxContrast) curBand.MaxContrast = rMaxC;
                        }
                        emptyStreak = 0;
                    } else if (curBand != null) {
                        emptyStreak++;
                        if (emptyStreak > mergeRowGap) {
                            bands.Add(curBand);
                            curBand = null;
                            emptyStreak = 0;
                        }
                    }
                }
                if (curBand != null) bands.Add(curBand);
                if (bands.Count == 0) return;

                // Find the glyph band nearest to cursor Y
                int anchorIdx = -1;
                int bestDist = int.MaxValue;
                for (int i = 0; i < bands.Count; i++) {
                    GlyphBand gb = bands[i];
                    int d = (localCy < gb.Y0) ? (gb.Y0 - localCy) : ((localCy > gb.Y1) ? (localCy - gb.Y1) : 0);
                    if (d < bestDist) {
                        bestDist = d;
                        anchorIdx = i;
                    }
                }
                if (anchorIdx < 0 || bestDist > (int)(48 * s)) return;

                int brightReplyContrast = isDarkBg ? 158 : 192;
                int mutedHeaderContrast = isDarkBg ? 128 : 155;

                // If cursor landed directly on the short "已思考 X 秒 ▾" header, step into the indented body line below it
                int bodyIdx = anchorIdx;
                GlyphBand ab = bands[anchorIdx];
                if ((ab.MaxX - ab.MinX) <= (int)(240 * s) && ab.MaxContrast <= mutedHeaderContrast && (anchorIdx + 1) < bands.Count) {
                    GlyphBand nb = bands[anchorIdx + 1];
                    if ((nb.Y0 - ab.Y1) <= (int)(44 * s) && nb.MinX >= ab.MinX + (int)Math.Round(7.0 * s)) {
                        bodyIdx = anchorIdx + 1;
                    }
                }

                // Determine the thought body's consistent left indentation X (bodyMinX)
                int bodyMinX = bands[bodyIdx].MinX;
                var nearMinXs = new List<int>();
                nearMinXs.Add(bands[bodyIdx].MinX);
                if (bodyIdx > 0) {
                    GlyphBand pb = bands[bodyIdx - 1];
                    if ((bands[bodyIdx].Y0 - pb.Y1) <= (int)(26 * s) && Math.Abs(pb.MinX - bodyMinX) <= (int)Math.Round(6.0 * s)) {
                        nearMinXs.Add(pb.MinX);
                    }
                }
                if ((bodyIdx + 1) < bands.Count) {
                    GlyphBand nb = bands[bodyIdx + 1];
                    if ((nb.Y0 - bands[bodyIdx].Y1) <= (int)(26 * s) && Math.Abs(nb.MinX - bodyMinX) <= (int)Math.Round(6.0 * s)) {
                        nearMinXs.Add(nb.MinX);
                    }
                }
                nearMinXs.Sort();
                bodyMinX = nearMinXs[0];

                int outdentTol = (int)Math.Round(7.0 * s);
                int maxBodyVGap = (int)Math.Round(28.0 * s);
                int maxHeaderVGap = (int)Math.Round(44.0 * s);
                int maxTotalH = (int)(395 * s);

                int top = bands[bodyIdx].Y0;
                int bot = bands[bodyIdx].Y1;
                int prevRejectedY1 = -1;
                int nextRejectedY0 = capH;
                bool foundThoughtHeader = false;
                bool prevOutdented = false;
                bool nextOutdented = false;

                // Walk UPWARD through indented thought lines, then capture at most ONE "已思考 X 秒 ▾" header and stop!
                for (int i = bodyIdx - 1; i >= 0; i--) {
                    GlyphBand gb = bands[i];
                    int vGap = top - gb.Y1;
                    if (vGap > maxHeaderVGap) {
                        prevRejectedY1 = gb.Y1;
                        if (vGap <= (int)(84 * s) && gb.MinX < (bodyMinX - outdentTol)) {
                            prevOutdented = true;
                        }
                        break;
                    }

                    // Indented thought body line?
                    if (vGap <= maxBodyVGap && gb.MinX >= (bodyMinX - outdentTol) && gb.MinX <= (bodyMinX + (int)(52 * s)) && gb.MaxContrast < brightReplyContrast) {
                        top = gb.Y0;
                        continue;
                    }

                    // Single short muted "已思考 X 秒 ▾" / "思考中 (X 秒) ▾" header line shifted 7..25 DIP left of bodyMinX!
                    int leftShift = bodyMinX - gb.MinX;
                    int bandW = gb.MaxX - gb.MinX;
                    int bandH = gb.Y1 - gb.Y0;
                    if (leftShift >= outdentTol && leftShift <= (int)Math.Round(26.0 * s) &&
                        bandW <= (int)(250 * s) && bandH <= (int)(25 * s) && gb.MaxContrast <= mutedHeaderContrast) {
                        top = gb.Y0;
                        foundThoughtHeader = true;
                        if (i > 0) {
                            prevRejectedY1 = bands[i - 1].Y1;
                            if ((top - bands[i - 1].Y1) <= (int)(84 * s) && bands[i - 1].MinX < (bodyMinX - outdentTol)) {
                                prevOutdented = true;
                            }
                        }
                        break;
                    }

                    if (gb.MinX < (bodyMinX - outdentTol)) {
                        prevOutdented = true;
                    }
                    prevRejectedY1 = gb.Y1;
                    break;
                }

                // Walk DOWNWARD through indented thought lines; stop immediately when reply prose outdents left!
                for (int i = bodyIdx + 1; i < bands.Count; i++) {
                    GlyphBand gb = bands[i];
                    int vGap = gb.Y0 - bot;
                    if (vGap > maxBodyVGap || (gb.Y1 - top) > maxTotalH) {
                        nextRejectedY0 = gb.Y0;
                        if (vGap <= (int)(84 * s) && gb.MinX < (bodyMinX - outdentTol)) {
                            nextOutdented = true;
                        }
                        break;
                    }

                    // Normal reply prose / tool step / next header always outdents left by 12..48 DIP (or has bright prose contrast)
                    if (gb.MinX < (bodyMinX - outdentTol) || gb.MinX > (bodyMinX + (int)(56 * s)) || gb.MaxContrast >= brightReplyContrast) {
                        if (gb.MinX < (bodyMinX - outdentTol)) {
                            nextOutdented = true;
                        }
                        nextRejectedY0 = gb.Y0;
                        break;
                    }

                    bot = gb.Y1;
                }

                // Check for a half-clipped/faded bottom line inside a scrollable thought box (staying strictly above nextRejectedY0)
                int safeCheckBot = Math.Min(capH - 1, Math.Min(bot + (int)(18 * s), nextRejectedY0 - (int)Math.Round(9.0 * s)));
                for (int y = bot + 1; y <= safeCheckBot; y++) {
                    int rowOff = y * stride;
                    bool hasLeftOutdent = false;
                    int indentedFaintPx = 0;
                    for (int x = glyphScanLeft; x <= glyphScanRight; x += pxStep) {
                        int idx = rowOff + x * 3;
                        int diff = Math.Abs(buf[idx + 2] - bgR) + Math.Abs(buf[idx + 1] - bgG) + Math.Abs(buf[idx] - bgB);
                        if (diff > 22) {
                            if (x < bodyMinX - outdentTol) { hasLeftOutdent = true; break; }
                            indentedFaintPx++;
                        }
                    }
                    if (hasLeftOutdent) break;
                    if (indentedFaintPx >= 3) bot = y;
                }

                // 4. Pass 2 full-width horizontal scan across ONLY [top .. bot], bounded by panel walls
                bool[] colActive2 = new bool[capW];
                for (int x = wallLeftLimit; x <= wallRightLimit; x++) {
                    int hits = 0;
                    for (int y = top; y <= bot; y += pxStep) {
                        int idx = y * stride + x * 3;
                        int diff = Math.Abs(buf[idx + 2] - bgR) + Math.Abs(buf[idx + 1] - bgG) + Math.Abs(buf[idx] - bgB);
                        if (diff > 20) {
                            hits++;
                            if (hits >= 2) { colActive2[x] = true; break; }
                        }
                    }
                }

                int fullLeft = left; gap = 0;
                for (int x = left; x >= wallLeftLimit; x--) {
                    if (colActive2[x]) { fullLeft = x; gap = 0; }
                    else { gap++; if (gap > maxHGap) break; }
                }
                int fullRight = right; gap = 0;
                for (int x = right; x <= wallRightLimit; x++) {
                    if (colActive2[x]) { fullRight = x; gap = 0; }
                    else { gap++; if (gap > maxHGap) break; }
                }

                fullLeft = Math.Max(wallLeftLimit, fullLeft - (int)(8 * s));
                fullRight = Math.Min(wallRightLimit, fullRight + (int)(22 * s));
                int maxBoxW = (int)(1080 * s);
                if (fullRight - fullLeft > maxBoxW) {
                    fullRight = fullLeft + maxBoxW;
                }

                int padTopBox = Math.Max(0, top - (int)Math.Round(4.0 * s));
                if (prevRejectedY1 >= 0) {
                    padTopBox = Math.Max(padTopBox, prevRejectedY1 + (int)Math.Round(4.0 * s));
                }

                int padBotBox = Math.Min(capH - 1, bot + (int)Math.Round(4.0 * s));
                if (nextRejectedY0 < capH) {
                    padBotBox = Math.Min(padBotBox, nextRejectedY0 - (int)Math.Round(4.0 * s));
                }

                if (padBotBox <= padTopBox + (int)(40 * s)) return;

                // Check for subtle ~2px left vertical guide bar between [bodyMinX - 26*s .. bodyMinX - 5*s]
                bool foundLeftGuideBar = false;
                int guideX0 = Math.Max(wallLeftLimit, bodyMinX - (int)Math.Round(26.0 * s));
                int guideX1 = bodyMinX - (int)Math.Round(5.0 * s);
                int guideY0 = bands[bodyIdx].Y0;
                int guideY1 = bot;
                if (guideX1 >= guideX0 && guideY1 > guideY0 + (int)(6 * s)) {
                    int totalGuideRows = 0;
                    for (int y = guideY0; y <= guideY1; y += pxStep) {
                        totalGuideRows++;
                    }
                    int minGuideHits = Math.Max(3, (totalGuideRows * 65) / 100);
                    int gapCheckX = bodyMinX - Math.Max(2, (int)Math.Round(3.0 * s));
                    int gapBgRows = 0;
                    if (gapCheckX >= wallLeftLimit && gapCheckX < capW) {
                        for (int y = guideY0; y <= guideY1; y += pxStep) {
                            int gIdx = y * stride + gapCheckX * 3;
                            int gDiff = Math.Abs(buf[gIdx + 2] - bgR) + Math.Abs(buf[gIdx + 1] - bgG) + Math.Abs(buf[gIdx] - bgB);
                            if (gDiff < 12) gapBgRows++;
                        }
                    }
                    bool gapIsCleanBg = (totalGuideRows > 0) && ((gapBgRows * 100) >= (totalGuideRows * 55));
                    if (gapIsCleanBg) {
                        int maxGuideDiff = isDarkBg ? 68 : 76;
                        for (int gx = guideX0; gx <= guideX1; gx++) {
                            int gHits = 0;
                            for (int y = guideY0; y <= guideY1; y += pxStep) {
                                int idx = y * stride + gx * 3;
                                int diff = Math.Abs(buf[idx + 2] - bgR) + Math.Abs(buf[idx + 1] - bgG) + Math.Abs(buf[idx] - bgB);
                                if (diff >= 8 && diff <= maxGuideDiff) {
                                    gHits++;
                                }
                            }
                            if (gHits >= minGuideHits) {
                                foundLeftGuideBar = true;
                                break;
                            }
                        }
                    }
                }

                res.Left = capLeft + fullLeft;
                res.Top = capTop + padTopBox;
                res.Width = fullRight - fullLeft;
                res.Height = padBotBox - padTopBox;
                res.Found = true;

                bool mutedThoughtInk = (bands[bodyIdx].MaxContrast <= (mutedHeaderContrast + 14)) &&
                                       (bands[bodyIdx].MaxContrast < brightReplyContrast);
                bool hasStructuralCue = foundThoughtHeader || foundLeftGuideBar || prevOutdented || nextOutdented;
                res.LooksLikeThoughtBlock = (!inComposerZone) && mutedThoughtInk && hasStructuralCue;
            } finally {
                bmp.UnlockBits(bd);
            }
        }

        private static void InitTrackerFromScreen(
            IntPtr fg, RECT fgWr, int boxLeft, int boxTop, int boxWidth, int boxHeight,
            int bgR, int bgG, int bgB, double s
        ) {
            try {
                uint pid = 0;
                GetWindowThreadProcessId(fg, out pid);
                int fgW = fgWr.Right - fgWr.Left;
                int fgH = fgWr.Bottom - fgWr.Top;
                if (fgW < 300 || fgH < 240) return;

                _targetHwnd = fg;
                _targetPid = pid;
                _origFgRect = fgWr;
                _scale = s;
                _boxWidth = boxWidth;
                _boxHeight = boxHeight;
                _relBoxLeft = boxLeft - fgWr.Left;

                // Exclude rightmost 30*s so the stationary outer chat scrollbar never enters the template strip,
                // and cap physical stripW to max(288, 180*s) (360px at 200% DPI) for single-VBlank 165Hz/240Hz+ capture
                int insetLeft = (int)(6 * s);
                int rawStripW = Math.Max(120, boxWidth - (int)(32 * s));
                int stripW = Math.Min(rawStripW, Math.Max(288, (int)(180 * s)));
                int stripX = boxLeft + insetLeft;
                if (stripX + stripW > fgWr.Right - 4) {
                    stripW = Math.Max(96, (fgWr.Right - 4) - stripX);
                }
                _relStripX = stripX - fgWr.Left;
                _stripW = stripW;

                _cols = Math.Max(48, Math.Min(80, stripW / 4));
                _groupW = Math.Max(2, stripW / _cols);

                _stripTopOffset = (int)(34 * s);
                _stripBotMargin = (int)(12 * s);

                int capTop = fgWr.Top + _stripTopOffset;
                int capBot = fgWr.Bottom - _stripBotMargin;
                int capH = capBot - capTop;
                if (capH < 140) return;

                _bgLum = (bgR + (bgG << 1) + bgB) >> 2;

                if (!CaptureLumStrip(stripX, capTop, stripW, capH, _cols, _groupW, ref _lumPrev)) {
                    return;
                }
                _prevCapH = capH;

                int localBoxTop = boxTop - capTop;
                int localBoxBot = localBoxTop + boxHeight;

                // Initial viewport bounds relative to fgWr.Top (refined to exact pixel on first scroll frame)
                _vTopRel = _stripTopOffset + (int)(4 * s);
                int maxHeaderScan = Math.Min(Math.Max(0, localBoxTop - 2), (int)(92 * s));
                for (int y = 0; y < maxHeaderScan; y++) {
                    int diffBg = ComputeRowMedianBgShift(_lumPrev, y, _cols, _bgLum);
                    if (diffBg >= 5) {
                        _vTopRel = _stripTopOffset + y + 1;
                    }
                }
                if (_vTopRel > boxTop - fgWr.Top) {
                    _vTopRel = Math.Max(_stripTopOffset, boxTop - fgWr.Top);
                }

                _vBotRel = fgH - _stripBotMargin;
                int minFooterScan = Math.Max(Math.Min(capH - 1, localBoxBot + 2), capH - (int)(210 * s));
                int consecDiffRows = 0;
                int firstFooterRow = -1;
                for (int y = minFooterScan; y < capH; y++) {
                    int diffBg = ComputeRowMedianBgShift(_lumPrev, y, _cols, _bgLum);
                    if (diffBg >= 5) {
                        if (consecDiffRows == 0) firstFooterRow = y;
                        consecDiffRows++;
                        if (consecDiffRows >= (int)(18 * s)) {
                            _vBotRel = _stripTopOffset + firstFooterRow;
                            break;
                        }
                    } else {
                        consecDiffRows = 0;
                    }
                }
                if (_vBotRel < (boxTop + boxHeight) - fgWr.Top) {
                    _vBotRel = Math.Min(fgH - 8, (boxTop + boxHeight) - fgWr.Top);
                }

                int microPatchH = Math.Max(16, (int)(26 * s));
                int midPatchH = Math.Max(24, (int)(44 * s));
                int patchH = Math.Max(28, (int)(56 * s));
                int minVLocal = Math.Max(0, _vTopRel - _stripTopOffset);
                int maxVLocal = Math.Min(capH, _vBotRel - _stripTopOffset);

                _anchorAboveMicro = ExtractBestAnchor(
                    _lumPrev, _cols, capH, _bgLum,
                    Math.Max(minVLocal, localBoxTop - (int)(52 * s)),
                    localBoxTop - (int)(3 * s),
                    microPatchH, true, localBoxTop
                );

                _anchorBelowMicro = ExtractBestAnchor(
                    _lumPrev, _cols, capH, _bgLum,
                    localBoxBot + (int)(3 * s),
                    Math.Min(maxVLocal, localBoxBot + (int)(52 * s)),
                    microPatchH, false, localBoxTop
                );

                _anchorAboveNear = ExtractBestAnchor(
                    _lumPrev, _cols, capH, _bgLum,
                    Math.Max(minVLocal, localBoxTop - (int)(190 * s)),
                    localBoxTop - (int)(42 * s),
                    midPatchH, true, localBoxTop
                );

                _anchorAboveFar = ExtractBestAnchor(
                    _lumPrev, _cols, capH, _bgLum,
                    Math.Max(minVLocal, localBoxTop - (int)(440 * s)),
                    localBoxTop - (int)(180 * s),
                    patchH, true, localBoxTop
                );

                _anchorBelowNear = ExtractBestAnchor(
                    _lumPrev, _cols, capH, _bgLum,
                    localBoxBot + (int)(42 * s),
                    Math.Min(maxVLocal, localBoxBot + (int)(190 * s)),
                    midPatchH, false, localBoxTop
                );

                _anchorBelowFar = ExtractBestAnchor(
                    _lumPrev, _cols, capH, _bgLum,
                    localBoxBot + (int)(180 * s),
                    Math.Min(maxVLocal, localBoxBot + (int)(440 * s)),
                    patchH, false, localBoxTop
                );

                int selfPad = (int)(4 * s);
                int selfPatchH = Math.Min(patchH, Math.Max(24, (localBoxBot - localBoxTop) - 2 * selfPad));
                if (selfPatchH >= 24) {
                    _anchorSelf = ExtractBestAnchor(
                        _lumPrev, _cols, capH, _bgLum,
                        Math.Max(minVLocal, localBoxTop + selfPad),
                        Math.Min(maxVLocal, localBoxBot - selfPad),
                        selfPatchH, false, localBoxTop
                    );
                }

                if (_anchorAboveMicro != null || _anchorBelowMicro != null ||
                    _anchorAboveNear != null || _anchorAboveFar != null ||
                    _anchorBelowNear != null || _anchorBelowFar != null || _anchorSelf != null) {
                    _lastLocalBoxTop = localBoxTop;
                    _lastDy = 0;
                    _hasLastPos = true;
                    _lastFrameMatched = true;
                    _hasSubTop = false;
                    _hasSubBot = false;
                    _subTopLocal = 0;
                    _subBotLocal = capH;
                    _prevOccTop = -99999;
                    _prevOccBot = -99999;
                    _trackerActive = true;
                }
            } catch {
                ResetTrackerCore();
            }
        }

        private static int ComputeRowMedianBgShift(byte[] lum, int row, int cols, int bgLum) {
            int rowOff = row * cols;
            int shiftedCols = 0;
            for (int c = 0; c < cols; c++) {
                int d = Math.Abs(lum[rowOff + c] - bgLum);
                if (d >= 5 && d <= 42) shiftedCols++;
            }
            return (shiftedCols * 100 >= cols * 72) ? 6 : 0;
        }

        private static void ReleaseCaptureGdiCore() {
            if (_memDc != IntPtr.Zero && _oldBmp != IntPtr.Zero) {
                try { SelectObject(_memDc, _oldBmp); } catch {}
                _oldBmp = IntPtr.Zero;
            }
            if (_dibBmp != IntPtr.Zero) {
                try { DeleteObject(_dibBmp); } catch {}
                _dibBmp = IntPtr.Zero;
            }
            if (_memDc != IntPtr.Zero) {
                try { DeleteDC(_memDc); } catch {}
                _memDc = IntPtr.Zero;
            }
            _dibBits = IntPtr.Zero;
            _dibW = 0;
            _dibH = 0;
        }

        private static bool CaptureLumStrip(int screenX, int screenY, int w, int h, int cols, int groupW, ref byte[] dstLum) {
            if (w < 32 || h < 32 || cols < 16) return false;
            if (_memDc == IntPtr.Zero || _dibBmp == IntPtr.Zero || _dibBits == IntPtr.Zero || _dibW != w || _dibH != h) {
                ReleaseCaptureGdiCore();
                IntPtr memDc = CreateCompatibleDC(IntPtr.Zero);
                if (memDc == IntPtr.Zero) return false;

                BITMAPINFO bmi = new BITMAPINFO();
                bmi.bmiHeader.biSize = (uint)Marshal.SizeOf(typeof(BITMAPINFOHEADER));
                bmi.bmiHeader.biWidth = w;
                bmi.bmiHeader.biHeight = -h; // Top-down 32bpp BGRA DIB (zero 32->24bpp software conversion)
                bmi.bmiHeader.biPlanes = 1;
                bmi.bmiHeader.biBitCount = 32;
                bmi.bmiHeader.biCompression = 0;

                IntPtr bits = IntPtr.Zero;
                IntPtr hDib = CreateDIBSection(memDc, ref bmi, 0, out bits, IntPtr.Zero, 0);
                if (hDib == IntPtr.Zero || bits == IntPtr.Zero) {
                    if (hDib != IntPtr.Zero) DeleteObject(hDib);
                    DeleteDC(memDc);
                    return false;
                }

                IntPtr oldObj = SelectObject(memDc, hDib);
                _memDc = memDc;
                _dibBmp = hDib;
                _oldBmp = oldObj;
                _dibBits = bits;
                _dibW = w;
                _dibH = h;
            }

            IntPtr screenDc = GetDC(IntPtr.Zero);
            if (screenDc == IntPtr.Zero) return false;
            bool bltOk = false;
            try {
                bltOk = BitBlt(_memDc, 0, 0, w, h, screenDc, screenX, screenY, SRCCOPY);
            } finally {
                ReleaseDC(IntPtr.Zero, screenDc);
            }
            if (!bltOk) return false;

            GdiFlush();

            int stride = w * 4;
            int neededRaw = stride * h;
            if (_rawBuf == null || _rawBuf.Length < neededRaw) {
                _rawBuf = new byte[neededRaw];
            }
            Marshal.Copy(_dibBits, _rawBuf, 0, neededRaw);

            int neededLum = cols * h;
            if (dstLum == null || dstLum.Length < neededLum) {
                dstLum = new byte[neededLum];
            }

            int halfG = groupW >> 1;
            for (int y = 0; y < h; y++) {
                int srcRow = y * stride;
                int dstRow = y * cols;
                for (int c = 0; c < cols; c++) {
                    int x0 = Math.Min(w - 1, c * groupW);
                    int x1 = Math.Min(w - 1, x0 + halfG);
                    int i0 = srcRow + (x0 << 2);
                    int i1 = srcRow + (x1 << 2);
                    int lum2 = (_rawBuf[i0 + 2] + (_rawBuf[i0 + 1] << 1) + _rawBuf[i0]) +
                               (_rawBuf[i1 + 2] + (_rawBuf[i1 + 1] << 1) + _rawBuf[i1]);
                    dstLum[dstRow + c] = (byte)(lum2 >> 3);
                }
            }
            return true;
        }

        internal static AnchorPatch ExtractBestAnchor(
            byte[] lum, int cols, int capH, int bgLum,
            int searchY0, int searchY1, int patchH, bool preferNearEnd, int localBoxTop
        ) {
            searchY0 = Math.Max(0, searchY0);
            searchY1 = Math.Min(capH, searchY1);
            if (searchY1 - searchY0 < patchH || cols < 24 || patchH < 16) return null;

            int span = searchY1 - searchY0;
            int[] rowDiff = new int[span];
            int[] rowEdge = new int[span];
            int[] rowScore = new int[span];

            for (int i = 0; i < span; i++) {
                int y = searchY0 + i;
                int off = y * cols;
                int dSum = 0;
                int eSum = 0;
                int prev = lum[off];
                dSum += Math.Abs(prev - bgLum);
                for (int c = 1; c < cols; c++) {
                    int v = lum[off + c];
                    dSum += Math.Abs(v - bgLum);
                    eSum += Math.Abs(v - prev);
                    prev = v;
                }
                rowDiff[i] = dSum;
                rowEdge[i] = eSum;
                rowScore[i] = eSum + (dSum >> 1);
            }

            int minActiveRows = (patchH >= 40) ? 6 : Math.Max(4, Math.Min(6, patchH / 6));
            long minSumD = (patchH >= 40) ? ((long)cols * 55) : ((long)cols * Math.Max(24, patchH));
            long minSumE = (patchH >= 40) ? ((long)cols * 36) : ((long)cols * Math.Max(16, (patchH * 2) / 3));

            int bestWinOffset = -1;
            double bestWeightedScore = -1.0;
            int maxSlide = span - patchH;
            int slideStep = (patchH < 36) ? 1 : 2;

            for (int wOff = 0; wOff <= maxSlide; wOff += slideStep) {
                long sumD = 0;
                long sumE = 0;
                int activeRows = 0;
                for (int r = 0; r < patchH; r++) {
                    int rd = rowDiff[wOff + r];
                    int re = rowEdge[wOff + r];
                    sumD += rd;
                    sumE += re;
                    if (rd >= cols * 3 && re >= cols * 2) {
                        activeRows++;
                    }
                }

                if (activeRows < minActiveRows || sumD < minSumD || sumE < minSumE) {
                    continue;
                }

                double distRatio = (maxSlide > 0)
                    ? (preferNearEnd ? ((double)(maxSlide - wOff) / maxSlide) : ((double)wOff / maxSlide))
                    : 0.0;
                double proximityWeight = 1.0 - 0.28 * distRatio;
                double score = (sumE + 0.5 * sumD) * proximityWeight;

                if (score > bestWeightedScore) {
                    bestWeightedScore = score;
                    bestWinOffset = wOff;
                }
            }

            if (bestWinOffset < 0) return null;

            // Select up to 26 high-energy rows spaced across the winning patch
            var candRows = new List<int>();
            for (int r = 0; r < patchH; r++) {
                int idx = bestWinOffset + r;
                if (rowDiff[idx] >= cols * 3 && rowEdge[idx] >= (int)(cols * 1.5)) {
                    candRows.Add(r);
                }
            }
            if (candRows.Count < minActiveRows) return null;

            candRows.Sort((a, b) => rowScore[bestWinOffset + b].CompareTo(rowScore[bestWinOffset + a]));

            var picked = new List<int>();
            for (int pass = 0; pass < 2 && picked.Count < 26; pass++) {
                int minSpacing = (pass == 0 && patchH >= 36) ? 2 : 1;
                for (int i = 0; i < candRows.Count && picked.Count < 26; i++) {
                    int r = candRows[i];
                    bool tooClose = false;
                    for (int j = 0; j < picked.Count; j++) {
                        if (Math.Abs(picked[j] - r) < minSpacing) {
                            tooClose = true;
                            break;
                        }
                    }
                    if (!tooClose) picked.Add(r);
                }
            }

            if (picked.Count < minActiveRows) return null;
            picked.Sort();

            int rowCount = picked.Count;
            var patch = new AnchorPatch();
            patch.PatchHeight = patchH;
            patch.RelToBoxTop = (searchY0 + bestWinOffset) - localBoxTop;
            patch.RowCount = rowCount;
            patch.RowOffsets = new int[rowCount];
            patch.RowPixels = new byte[rowCount][];
            patch.RowSelfDiff = new int[rowCount];

            int totalSelf = 0;
            var energyOrder = new List<int>();
            for (int i = 0; i < rowCount; i++) {
                int r = picked[i];
                patch.RowOffsets[i] = r;
                byte[] px = new byte[cols];
                int srcOff = (searchY0 + bestWinOffset + r) * cols;
                Buffer.BlockCopy(lum, srcOff, px, 0, cols);
                patch.RowPixels[i] = px;

                int sd = rowDiff[bestWinOffset + r];
                patch.RowSelfDiff[i] = Math.Max(1, sd);
                totalSelf += patch.RowSelfDiff[i];
                energyOrder.Add(i);
            }
            patch.TotalSelfDiff = Math.Max(1, totalSelf);

            energyOrder.Sort((a, b) => patch.RowSelfDiff[b].CompareTo(patch.RowSelfDiff[a]));
            int coarseCount = Math.Min(8, rowCount);
            patch.CoarseIndices = new int[coarseCount];
            for (int i = 0; i < coarseCount; i++) {
                patch.CoarseIndices[i] = energyOrder[i];
            }
            Array.Sort(patch.CoarseIndices);

            return patch;
        }

        internal static bool MatchAnchor(
            AnchorPatch p, byte[] lum, int cols, int capH,
            int occTop, int occBot, int hintBoxTop, bool hasHint,
            out int matchedLocalBoxTop, out double bestRatio
        ) {
            matchedLocalBoxTop = 0;
            bestRatio = 999.0;
            if (p == null || p.RowCount < 4 || capH <= p.PatchHeight) return false;

            int maxY = capH - p.PatchHeight;
            int minCoarseSelf = Math.Max(10, p.TotalSelfDiff / 8);
            int minFineSelf = Math.Max(18, (int)(p.TotalSelfDiff * 0.40));

            // Fast velocity-predicted local window scan (+-64*scale around expectedY) for 5x faster continuous wheel tracking
            if (hasHint) {
                int expectedY = hintBoxTop + p.RelToBoxTop;
                int radius = Math.Max(48, (int)(64 * _scale));
                int locY0 = Math.Max(0, expectedY - radius);
                int locY1 = Math.Min(maxY, expectedY + radius);
                if (locY0 <= locY1) {
                    int bestLocCoarseY = -1;
                    double bestLocCoarseRatio = 999.0;
                    for (int y = locY0; y <= locY1; y++) {
                        int sad = 0;
                        int selfD = 0;
                        for (int ci = 0; ci < p.CoarseIndices.Length; ci++) {
                            int ri = p.CoarseIndices[ci];
                            int sy = y + p.RowOffsets[ri];
                            if (sy >= occTop && sy <= occBot) continue;

                            int rowBase = sy * cols;
                            byte[] refRow = p.RowPixels[ri];
                            for (int c = 0; c < cols; c += 2) {
                                sad += Math.Abs(lum[rowBase + c] - refRow[c]);
                            }
                            selfD += (p.RowSelfDiff[ri] >> 1);
                        }
                        if (selfD < minCoarseSelf) continue;
                        double cRatio = (double)sad / (double)selfD;
                        if (cRatio < bestLocCoarseRatio) {
                            bestLocCoarseRatio = cRatio;
                            bestLocCoarseY = y;
                        }
                    }

                    if (bestLocCoarseY >= 0 && bestLocCoarseRatio < 0.24) {
                        int fy0 = Math.Max(locY0, bestLocCoarseY - 4);
                        int fy1 = Math.Min(locY1, bestLocCoarseY + 4);
                        int bestLocY = -1;
                        double bestLocRaw = 999.0;
                        double bestLocAdj = 999.0;
                        for (int y = fy0; y <= fy1; y++) {
                            int sad = 0;
                            int selfD = 0;
                            for (int ri = 0; ri < p.RowCount; ri++) {
                                int sy = y + p.RowOffsets[ri];
                                if (sy >= occTop && sy <= occBot) continue;

                                int rowBase = sy * cols;
                                byte[] refRow = p.RowPixels[ri];
                                for (int c = 0; c < cols; c++) {
                                    sad += Math.Abs(lum[rowBase + c] - refRow[c]);
                                }
                                selfD += p.RowSelfDiff[ri];
                            }
                            if (selfD < minFineSelf) continue;
                            double rawR = (double)sad / (double)selfD;
                            int predTop = y - p.RelToBoxTop;
                            double adj = rawR + (0.00012 * Math.Abs(predTop - hintBoxTop));
                            if (adj < bestLocAdj) {
                                bestLocAdj = adj;
                                bestLocRaw = rawR;
                                bestLocY = y;
                            }
                        }
                        if (bestLocY >= 0 && bestLocRaw < 0.17) {
                            matchedLocalBoxTop = bestLocY - p.RelToBoxTop;
                            bestRatio = bestLocRaw;
                            return true;
                        }
                    }
                }
            }

            int[] topY = new int[4] { -1, -1, -1, -1 };
            double[] topScore = new double[4] { 999.0, 999.0, 999.0, 999.0 };

            // Pass 1: Fast 1-pixel-step coarse scan across entire chat column height (zero odd-pixel aliasing)
            for (int y = 0; y <= maxY; y++) {
                int sad = 0;
                int selfD = 0;
                for (int ci = 0; ci < p.CoarseIndices.Length; ci++) {
                    int ri = p.CoarseIndices[ci];
                    int sy = y + p.RowOffsets[ri];
                    if (sy >= occTop && sy <= occBot) continue;

                    int rowBase = sy * cols;
                    byte[] refRow = p.RowPixels[ri];
                    for (int c = 0; c < cols; c += 2) {
                        sad += Math.Abs(lum[rowBase + c] - refRow[c]);
                    }
                    selfD += (p.RowSelfDiff[ri] >> 1);
                }

                if (selfD < minCoarseSelf) continue;
                double ratio = (double)sad / (double)selfD;
                if (ratio >= topScore[3]) continue;

                // Merge into top-4 distinct vertical peaks (separated by >= 6px)
                int replaceSlot = -1;
                for (int k = 0; k < 4; k++) {
                    if (topY[k] >= 0 && Math.Abs(topY[k] - y) < 6) {
                        if (ratio < topScore[k]) {
                            topY[k] = y;
                            topScore[k] = ratio;
                        }
                        replaceSlot = -2;
                        break;
                    }
                }
                if (replaceSlot == -2) {
                    // Bubble sort small 4-element array
                    for (int a = 0; a < 3; a++) {
                        for (int b = a + 1; b < 4; b++) {
                            if (topScore[b] < topScore[a]) {
                                double ts = topScore[a]; topScore[a] = topScore[b]; topScore[b] = ts;
                                int ty = topY[a]; topY[a] = topY[b]; topY[b] = ty;
                            }
                        }
                    }
                    continue;
                }

                topY[3] = y;
                topScore[3] = ratio;
                for (int a = 0; a < 3; a++) {
                    for (int b = a + 1; b < 4; b++) {
                        if (topScore[b] < topScore[a]) {
                            double ts = topScore[a]; topScore[a] = topScore[b]; topScore[b] = ts;
                            int ty = topY[a]; topY[a] = topY[b]; topY[b] = ty;
                        }
                    }
                }
            }

            // Pass 2: Exact 1-physical-pixel refinement around top-4 coarse peaks
            int bestY = -1;
            double bestAdjScore = 999.0;

            for (int k = 0; k < 4; k++) {
                if (topY[k] < 0) continue;
                int y0 = Math.Max(0, topY[k] - 5);
                int y1 = Math.Min(maxY, topY[k] + 5);

                for (int y = y0; y <= y1; y++) {
                    int sad = 0;
                    int selfD = 0;
                    for (int ri = 0; ri < p.RowCount; ri++) {
                        int sy = y + p.RowOffsets[ri];
                        if (sy >= occTop && sy <= occBot) continue;

                        int rowBase = sy * cols;
                        byte[] refRow = p.RowPixels[ri];
                        for (int c = 0; c < cols; c++) {
                            sad += Math.Abs(lum[rowBase + c] - refRow[c]);
                        }
                        selfD += p.RowSelfDiff[ri];
                    }

                    if (selfD < minFineSelf) continue;
                    double rawRatio = (double)sad / (double)selfD;
                    int predBoxTop = y - p.RelToBoxTop;
                    double tieBreak = hasHint ? (0.00012 * Math.Abs(predBoxTop - hintBoxTop)) : 0.0;
                    double adj = rawRatio + tieBreak;

                    if (adj < bestAdjScore) {
                        bestAdjScore = adj;
                        bestRatio = rawRatio;
                        bestY = y;
                    }
                }
            }

            if (bestY >= 0 && bestRatio < 0.44) {
                matchedLocalBoxTop = bestY - p.RelToBoxTop;
                return true;
            }
            return false;
        }

        private static TrackStepResult TrackStepCore(IntPtr popupHwnd, bool isOverlayVisible, int curOverlayTop, int curOverlayBot) {
            var res = new TrackStepResult { Status = 0 };
            if (!_trackerActive || _targetHwnd == IntPtr.Zero) return res;

            try {
                if (!IsWindow(_targetHwnd)) {
                    ResetTrackerCore();
                    res.Status = 0;
                    return res;
                }
                if (IsIconic(_targetHwnd)) {
                    res.Status = 1;
                    return res;
                }

                RECT fgWr;
                if (!GetWindowRect(_targetHwnd, out fgWr)) {
                    res.Status = 0;
                    return res;
                }

                int curFgW = fgWr.Right - fgWr.Left;
                int origFgW = _origFgRect.Right - _origFgRect.Left;
                if (Math.Abs(curFgW - origFgW) > (int)(18 * _scale)) {
                    ResetTrackerCore();
                    res.Status = 0;
                    return res;
                }

                int fgH = fgWr.Bottom - fgWr.Top;
                int stripX = fgWr.Left + _relStripX;
                int capTop = fgWr.Top + _stripTopOffset;
                int capBot = fgWr.Bottom - _stripBotMargin;
                int capH = capBot - capTop;
                if (capH < 120) {
                    res.Status = 1;
                    return res;
                }

                // Check whether another application's window is currently covering our chat strip
                int testX = stripX + (_stripW >> 1);
                int[] testYs = new int[3] {
                    capTop + Math.Min(40, capH / 4),
                    capTop + (capH >> 1),
                    capBot - Math.Min(40, capH / 4)
                };
                int visibleHits = 0;
                for (int i = 0; i < 3; i++) {
                    POINT tp = new POINT { X = testX, Y = testYs[i] };
                    IntPtr hAt = WindowFromPoint(tp);
                    if (hAt != IntPtr.Zero) {
                        IntPtr rootAt = GetAncestor(hAt, GA_ROOT);
                        if (rootAt == _targetHwnd || (popupHwnd != IntPtr.Zero && rootAt == popupHwnd)) {
                            visibleHits++;
                        } else if (rootAt != IntPtr.Zero) {
                            uint pidAt = 0;
                            GetWindowThreadProcessId(rootAt, out pidAt);
                            if (pidAt != 0 && pidAt == _targetPid) {
                                visibleHits++;
                            }
                        }
                    }
                }
                if (visibleHits < 2) {
                    res.Status = 2; // Occluded by another application
                    return res;
                }

                if (!CaptureLumStrip(stripX, capTop, _stripW, capH, _cols, _groupW, ref _lumCurr)) {
                    res.Status = 3;
                    return res;
                }

                int occTop = isOverlayVisible ? ((curOverlayTop - capTop) - 2) : -99999;
                int occBot = isOverlayVisible ? ((curOverlayBot - capTop) + 2) : -99999;

                return ProcessCapturedFrame(fgWr, fgH, capTop, capH, isOverlayVisible, occTop, occBot);
            } catch {
                res.Status = 3;
                return res;
            }
        }

        internal static TrackStepResult ProcessCapturedFrame(
            RECT fgWr, int fgH, int capTop, int capH,
            bool isOverlayVisible, int occTop, int occBot
        ) {
            var res = new TrackStepResult { Status = 3 };

            int boxSpanTop = _lastLocalBoxTop;
            int boxSpanBot = _lastLocalBoxTop + _boxHeight;
            int bandTop = (occTop > -9000) ? Math.Min(boxSpanTop, occTop) : boxSpanTop;
            int bandBot = (occTop > -9000) ? Math.Max(boxSpanBot, occBot) : boxSpanBot;
            if (_prevOccTop > -9000) {
                bandTop = Math.Min(bandTop, _prevOccTop);
                bandBot = Math.Max(bandBot, _prevOccBot);
            }

            // Fast <0.05ms zero-motion short-circuit when stationary (20 full-height rows + dense 4px local neighborhood bands)
            if (_lastFrameMatched && _hasLastPos && capH == _prevCapH && _lumPrev != null &&
                fgWr.Left == _origFgRect.Left && fgWr.Top == _origFgRect.Top) {
                int sampleRows = 0;
                int diffPixels = 0;
                int yStart = Math.Max(4, (int)(44 * _scale));
                int yEnd = Math.Min(capH - 4, capH - (int)(44 * _scale));
                int yStep = Math.Max(8, (yEnd - yStart) / 20);
                if (yEnd > yStart) {
                    for (int y = yStart; y <= yEnd; y += yStep) {
                        if (occTop > -9000 && y >= occTop - 6 && y <= occBot + 6) continue;
                        if (_prevOccTop > -9000 && y >= _prevOccTop - 6 && y <= _prevOccBot + 6) continue;
                        sampleRows++;
                        int rowOff = y * _cols;
                        for (int c = 0; c < _cols; c += 2) {
                            if (_lumCurr[rowOff + c] != _lumPrev[rowOff + c]) {
                                diffPixels++;
                                break;
                            }
                        }
                        if (diffPixels > 0) break;
                    }
                }
                if (diffPixels == 0) {
                    int nearStep = Math.Max(2, (int)(4 * _scale));
                    int na0 = Math.Max(4, bandTop - (int)(90 * _scale));
                    int na1 = bandTop - 6;
                    for (int y = na0; y <= na1 && diffPixels == 0; y += nearStep) {
                        sampleRows++;
                        int rowOff = y * _cols;
                        for (int c = 0; c < _cols; c += 2) {
                            if (_lumCurr[rowOff + c] != _lumPrev[rowOff + c]) { diffPixels++; break; }
                        }
                    }
                    int nb0 = bandBot + 6;
                    int nb1 = Math.Min(capH - 4, bandBot + (int)(90 * _scale));
                    for (int y = nb0; y <= nb1 && diffPixels == 0; y += nearStep) {
                        sampleRows++;
                        int rowOff = y * _cols;
                        for (int c = 0; c < _cols; c += 2) {
                            if (_lumCurr[rowOff + c] != _lumPrev[rowOff + c]) { diffPixels++; break; }
                        }
                    }
                }
                if (sampleRows >= 6 && diffPixels == 0) {
                    _lastDy = 0;
                    _prevOccTop = occTop;
                    _prevOccBot = occBot;
                    int baseTop0 = _vTopRel - _stripTopOffset;
                    int baseBot0 = Math.Min(_vBotRel, fgH - _stripBotMargin) - _stripTopOffset;
                    int effTop0 = _hasSubTop ? Math.Max(baseTop0, _subTopLocal) : baseTop0;
                    int effBot0 = _hasSubBot ? Math.Min(baseBot0, _subBotLocal) : baseBot0;
                    res.Status = 4;
                    res.BoxLeft = fgWr.Left + _relBoxLeft;
                    res.BoxTop = capTop + _lastLocalBoxTop;
                    res.BoxWidth = _boxWidth;
                    res.BoxHeight = _boxHeight;
                    res.ViewportTop = capTop + effTop0;
                    res.ViewportBottom = capTop + Math.Max(effTop0, effBot0);
                    res.Moved = false;
                    return res;
                }
            }

            // Detect whether the immediate +-160*scale local neighborhood around the box actually changed
            bool localNeighborhoodChanged = false;
            if (_hasLastPos && capH == _prevCapH && _lumPrev != null) {
                int stepLocal = Math.Max(2, (int)(4 * _scale));
                int changedRows = 0;
                int la0 = Math.Max(2, bandTop - (int)(160 * _scale));
                int la1 = bandTop - 5;
                for (int y = la0; y <= la1 && changedRows < 2; y += stepLocal) {
                    int off = y * _cols;
                    int rowAbsDiff = 0;
                    for (int c = 0; c < _cols; c++) {
                        rowAbsDiff += Math.Abs(_lumCurr[off + c] - _lumPrev[off + c]);
                    }
                    if (rowAbsDiff >= _cols * 2) changedRows++;
                }
                int lb0 = bandBot + 5;
                int lb1 = Math.Min(capH - 3, bandBot + (int)(160 * _scale));
                for (int y = lb0; y <= lb1 && changedRows < 2; y += stepLocal) {
                    int off = y * _cols;
                    int rowAbsDiff = 0;
                    for (int c = 0; c < _cols; c++) {
                        rowAbsDiff += Math.Abs(_lumCurr[off + c] - _lumPrev[off + c]);
                    }
                    if (rowAbsDiff >= _cols * 2) changedRows++;
                }
                if (!isOverlayVisible && _prevOccTop <= -9000 && changedRows < 2) {
                    int ls0 = Math.Max(2, boxSpanTop + 4);
                    int ls1 = Math.Min(capH - 3, boxSpanBot - 4);
                    for (int y = ls0; y <= ls1 && changedRows < 2; y += stepLocal) {
                        int off = y * _cols;
                        int rowAbsDiff = 0;
                        for (int c = 0; c < _cols; c++) {
                            rowAbsDiff += Math.Abs(_lumCurr[off + c] - _lumPrev[off + c]);
                        }
                        if (rowAbsDiff >= _cols * 2) changedRows++;
                    }
                }
                localNeighborhoodChanged = (changedRows >= 2);
            }

            int hintTop = _hasLastPos ? (_lastLocalBoxTop + (_lastFrameMatched ? _lastDy : 0)) : 0;

            // Slots 0..3 = Micro & Near, Slots 4..5 = Far
            AnchorPatch[] patches = new AnchorPatch[6] {
                _anchorAboveMicro, _anchorBelowMicro,
                _anchorAboveNear,  _anchorBelowNear,
                _anchorAboveFar,   _anchorBelowFar
            };
            int[] validSlots = new int[6];
            int[] preds = new int[6];
            double[] ratios = new double[6];
            int validCount = 0;

            for (int i = 0; i < 6; i++) {
                if (patches[i] == null) continue;
                int pTop = 0;
                double pRatio = 999.0;
                if (MatchAnchor(patches[i], _lumCurr, _cols, capH, occTop, occBot, hintTop, _hasLastPos, out pTop, out pRatio)) {
                    validSlots[validCount] = i;
                    preds[validCount] = pTop;
                    ratios[validCount] = pRatio;
                    validCount++;
                }
            }

            int predS = 0;
            double ratioS = 999.0;
            bool okS = false;
            if (validCount == 0 && !isOverlayVisible && _anchorSelf != null) {
                okS = MatchAnchor(_anchorSelf, _lumCurr, _cols, capH, -99999, -99999, hintTop, _hasLastPos, out predS, out ratioS);
                if (okS && ratioS >= 0.38) okS = false;
            }

            if (validCount == 0 && !okS) {
                _lastFrameMatched = false;
                _lastDy = 0;
                res.Status = 3;
                return res;
            }

            int predLocalTop = 0;
            double winRatio = 999.0;
            if (validCount > 0) {
                bool choseNestedMoving = false;

                // Nested Level-2 sub-scroller disambiguation: if inner neighborhood moved while outer stationary anchors predict dy=0
                if (_hasLastPos && localNeighborhoodChanged) {
                    int movingCount = 0;
                    int statCount = 0;
                    for (int i = 0; i < validCount; i++) {
                        int dPred = Math.Abs(preds[i] - _lastLocalBoxTop);
                        if (dPred >= 2) movingCount++;
                        else if (dPred <= 1) statCount++;
                    }

                    if (movingCount > 0 && statCount > 0) {
                        int bestMovClusterIdx = -1;
                        int bestMovClusterSize = -1;
                        double bestMovClusterRatio = 999.0;
                        int bestSingleNearMovIdx = -1;
                        double bestSingleNearMovRatio = 999.0;

                        for (int i = 0; i < validCount; i++) {
                            if (Math.Abs(preds[i] - _lastLocalBoxTop) < 2) continue;

                            if (validSlots[i] <= 3 && ratios[i] < 0.28 && ratios[i] < bestSingleNearMovRatio) {
                                bestSingleNearMovRatio = ratios[i];
                                bestSingleNearMovIdx = i;
                            }

                            int cSize = 0;
                            for (int j = 0; j < validCount; j++) {
                                if (Math.Abs(preds[j] - _lastLocalBoxTop) < 2) continue;
                                if (Math.Abs(preds[i] - preds[j]) <= 3) cSize++;
                            }
                            if (cSize > bestMovClusterSize ||
                                (cSize == bestMovClusterSize && ratios[i] < bestMovClusterRatio)) {
                                bestMovClusterSize = cSize;
                                bestMovClusterRatio = ratios[i];
                                bestMovClusterIdx = i;
                            }
                        }

                        int chosenMovIdx = -1;
                        if (bestMovClusterSize >= 2 && bestMovClusterRatio < 0.36) {
                            chosenMovIdx = bestMovClusterIdx;
                        } else if (bestSingleNearMovIdx >= 0) {
                            chosenMovIdx = bestSingleNearMovIdx;
                        }

                        if (chosenMovIdx >= 0) {
                            choseNestedMoving = true;
                            predLocalTop = preds[chosenMovIdx];
                            winRatio = ratios[chosenMovIdx];
                            int winDy = predLocalTop - _lastLocalBoxTop;
                            if (Math.Abs(winDy) >= 3) {
                                for (int k = 0; k < validCount; k++) {
                                    if (Math.Abs(preds[k] - _lastLocalBoxTop) <= 1) {
                                        EvictAnchorSlot(validSlots[k]);
                                    }
                                }
                            }
                        }
                    }
                }

                if (!choseNestedMoving) {
                    int bestIdx = 0;
                    int bestClusterSize = -1;
                    double bestClusterRatio = 999.0;
                    for (int i = 0; i < validCount; i++) {
                        int clusterSize = 0;
                        for (int j = 0; j < validCount; j++) {
                            if (Math.Abs(preds[i] - preds[j]) <= 3) {
                                clusterSize++;
                            }
                        }
                        if (clusterSize > bestClusterSize ||
                            (clusterSize == bestClusterSize && ratios[i] < bestClusterRatio)) {
                            bestClusterSize = clusterSize;
                            bestClusterRatio = ratios[i];
                            bestIdx = i;
                        }
                    }
                    predLocalTop = preds[bestIdx];
                    winRatio = ratios[bestIdx];
                }
            } else {
                predLocalTop = predS;
                winRatio = ratioS;
            }

            int dy = _hasLastPos ? (predLocalTop - _lastLocalBoxTop) : 0;

            // Refine stationary top header, bottom composer, AND nested Level-2 sub-scroller viewport boundaries
            if (_hasLastPos && capH == _prevCapH && _lumPrev != null &&
                Math.Abs(dy) >= Math.Max(3, (int)(3 * _scale)) && Math.Abs(dy) <= (int)(360 * _scale)) {

                int topChromeLimit = Math.Min(capH - 1, (int)(92 * _scale));
                for (int y = 0; y <= topChromeLimit; y++) {
                    if (CheckStationaryRow(_lumPrev, _lumCurr, _cols, capH, _bgLum, y, dy, occTop, occBot, _prevOccTop, _prevOccBot)) {
                        int candVTop = _stripTopOffset + y + (int)(4 * _scale);
                        if (candVTop > _vTopRel && candVTop <= _stripTopOffset + (int)(102 * _scale)) {
                            _vTopRel = candVTop;
                        }
                    }
                }

                int botChromeStart = Math.Max(0, capH - (int)(235 * _scale));
                for (int y = capH - 1; y >= botChromeStart; y--) {
                    if (CheckStationaryRow(_lumPrev, _lumCurr, _cols, capH, _bgLum, y, dy, occTop, occBot, _prevOccTop, _prevOccBot)) {
                        int candVBot = _stripTopOffset + y - (int)(4 * _scale);
                        if (candVBot < _vBotRel && candVBot >= fgH - (int)(250 * _scale)) {
                            _vBotRel = candVBot;
                        }
                    }
                }

                int baseTopLoc = Math.Max(0, _vTopRel - _stripTopOffset);
                int baseBotLoc = Math.Min(capH - 1, Math.Min(_vBotRel, fgH - _stripBotMargin) - _stripTopOffset);

                // A) If a sub-scroller viewport was learned, check if the OUTER page itself just scrolled by dy
                bool outerScrolledWithDy = false;
                if (_hasSubTop || _hasSubBot) {
                    int outerMovedRows = 0;
                    if (_hasSubTop) {
                        int ot0 = Math.Max(baseTopLoc, _subTopLocal - (int)(56 * _scale));
                        int ot1 = _subTopLocal - (int)(5 * _scale);
                        for (int yPrev = ot0; yPrev <= ot1 && outerMovedRows < 4; yPrev += 2) {
                            if (_prevOccTop > -9000 && yPrev >= _prevOccTop - 4 && yPrev <= _prevOccBot + 4) continue;
                            int yCurr = yPrev + dy;
                            if (yCurr < baseTopLoc || yCurr > baseBotLoc) continue;
                            if (occTop > -9000 && yCurr >= occTop - 4 && yCurr <= occBot + 4) continue;
                            int offP = yPrev * _cols;
                            int offC = yCurr * _cols;
                            int cSum = 0, mDiff = 0, sDiff = 0;
                            for (int c = 0; c < _cols; c++) {
                                int pv = _lumPrev[offP + c];
                                cSum += Math.Abs(pv - _bgLum);
                                mDiff += Math.Abs(_lumCurr[offC + c] - pv);
                                sDiff += Math.Abs(_lumCurr[offP + c] - pv);
                            }
                            if (cSum >= _cols * 4 && (mDiff * 10 <= _cols * 22) && (sDiff >= _cols * 5)) {
                                outerMovedRows++;
                            }
                        }
                    }
                    if (_hasSubBot && outerMovedRows < 3) {
                        int ob0 = _subBotLocal + (int)(5 * _scale);
                        int ob1 = Math.Min(baseBotLoc, _subBotLocal + (int)(56 * _scale));
                        for (int yPrev = ob0; yPrev <= ob1 && outerMovedRows < 4; yPrev += 2) {
                            if (_prevOccTop > -9000 && yPrev >= _prevOccTop - 4 && yPrev <= _prevOccBot + 4) continue;
                            int yCurr = yPrev + dy;
                            if (yCurr < baseTopLoc || yCurr > baseBotLoc) continue;
                            if (occTop > -9000 && yCurr >= occTop - 4 && yCurr <= occBot + 4) continue;
                            int offP = yPrev * _cols;
                            int offC = yCurr * _cols;
                            int cSum = 0, mDiff = 0, sDiff = 0;
                            for (int c = 0; c < _cols; c++) {
                                int pv = _lumPrev[offP + c];
                                cSum += Math.Abs(pv - _bgLum);
                                mDiff += Math.Abs(_lumCurr[offC + c] - pv);
                                sDiff += Math.Abs(_lumCurr[offP + c] - pv);
                            }
                            if (cSum >= _cols * 4 && (mDiff * 10 <= _cols * 22) && (sDiff >= _cols * 5)) {
                                outerMovedRows++;
                            }
                        }
                    }
                    if (outerMovedRows >= 3) {
                        outerScrolledWithDy = true;
                        if (_hasSubTop) {
                            _subTopLocal = Math.Max(0, Math.Min(capH, _subTopLocal + dy));
                        }
                        if (_hasSubBot) {
                            _subBotLocal = Math.Max(0, Math.Min(capH, _subBotLocal + dy));
                        }
                    }
                }

                // B) Detect stationary Level-2 sub-scroller top/bottom clip walls anywhere above/below the moving box
                if (!outerScrolledWithDy) {
                    int maxTopScanY = Math.Min(capH - 3, Math.Max(predLocalTop, _lastLocalBoxTop) - (int)(4 * _scale));
                    maxTopScanY = Math.Min(maxTopScanY, predLocalTop + _boxHeight - (int)(24 * _scale));
                    int minTopScanY = Math.Max(2, baseTopLoc + 2);
                    if (maxTopScanY >= minTopScanY + 4) {
                        int lowestStatAbove = -1;
                        for (int y = minTopScanY; y <= maxTopScanY; y++) {
                            int nearHits = 0;
                            for (int ny = y - 2; ny <= y + 2; ny++) {
                                if (ny < 0 || ny >= capH) continue;
                                if (CheckStationaryRow(_lumPrev, _lumCurr, _cols, capH, _bgLum, ny, dy, occTop, occBot, _prevOccTop, _prevOccBot)) {
                                    nearHits++;
                                }
                            }
                            if (nearHits >= 2) {
                                lowestStatAbove = y;
                            }
                        }
                        if (lowestStatAbove > baseTopLoc + (int)(16 * _scale)) {
                            int candSubTop = lowestStatAbove + (int)(4 * _scale);
                            if (!_hasSubTop || candSubTop > _subTopLocal) {
                                _hasSubTop = true;
                                _subTopLocal = candSubTop;
                            }
                        }
                    }

                    int minBotScanY = Math.Max(2, Math.Min(predLocalTop, _lastLocalBoxTop) + _boxHeight + (int)(4 * _scale));
                    minBotScanY = Math.Max(minBotScanY, predLocalTop + (int)(24 * _scale));
                    int maxBotScanY = Math.Min(capH - 3, baseBotLoc - 2);
                    if (maxBotScanY >= minBotScanY + 4) {
                        int highestStatBelow = -1;
                        for (int y = maxBotScanY; y >= minBotScanY; y--) {
                            int nearHits = 0;
                            for (int ny = y - 2; ny <= y + 2; ny++) {
                                if (ny < 0 || ny >= capH) continue;
                                if (CheckStationaryRow(_lumPrev, _lumCurr, _cols, capH, _bgLum, ny, dy, occTop, occBot, _prevOccTop, _prevOccBot)) {
                                    nearHits++;
                                }
                            }
                            if (nearHits >= 2) {
                                highestStatBelow = y;
                            }
                        }
                        if (highestStatBelow >= 0 && highestStatBelow < baseBotLoc - (int)(16 * _scale)) {
                            int candSubBot = highestStatBelow - (int)(4 * _scale);
                            if (!_hasSubBot || candSubBot < _subBotLocal) {
                                _hasSubBot = true;
                                _subBotLocal = candSubBot;
                            }
                        }
                    }
                }
            }

            // Lazily acquire any missing Micro, Near, or Far anchor (strictly bounded inside Level-2 sub-viewport when active!)
            if (winRatio < 0.28) {
                int microPatchH = Math.Max(16, (int)(26 * _scale));
                int midPatchH = Math.Max(24, (int)(44 * _scale));
                int patchH = Math.Max(28, (int)(56 * _scale));
                int minVLocal = Math.Max(0, _vTopRel - _stripTopOffset);
                int maxVLocal = Math.Min(capH, _vBotRel - _stripTopOffset);
                if (_hasSubTop) minVLocal = Math.Max(minVLocal, _subTopLocal);
                if (_hasSubBot) maxVLocal = Math.Min(maxVLocal, _subBotLocal);
                int curLocalBot = predLocalTop + _boxHeight;

                if (_anchorBelowMicro == null) {
                    int s0 = Math.Max(curLocalBot + (int)(3 * _scale), (occTop > -9000 ? occBot + 3 : curLocalBot + (int)(3 * _scale)));
                    int s1 = Math.Min(maxVLocal, curLocalBot + (int)(52 * _scale));
                    if (s1 - s0 >= microPatchH + 4) {
                        _anchorBelowMicro = ExtractBestAnchor(_lumCurr, _cols, capH, _bgLum, s0, s1, microPatchH, false, predLocalTop);
                    }
                }
                if (_anchorBelowNear == null) {
                    int s0 = Math.Max(curLocalBot + (int)(42 * _scale), (occTop > -9000 ? occBot + 4 : curLocalBot + (int)(42 * _scale)));
                    int s1 = Math.Min(maxVLocal, curLocalBot + (int)(190 * _scale));
                    if (s1 - s0 >= midPatchH + 8) {
                        _anchorBelowNear = ExtractBestAnchor(_lumCurr, _cols, capH, _bgLum, s0, s1, midPatchH, false, predLocalTop);
                    }
                }
                if (_anchorBelowFar == null) {
                    int s0 = Math.Max(curLocalBot + (int)(180 * _scale), (occTop > -9000 ? occBot + 4 : curLocalBot + (int)(180 * _scale)));
                    int s1 = Math.Min(maxVLocal, curLocalBot + (int)(440 * _scale));
                    if (s1 - s0 >= patchH + 12) {
                        _anchorBelowFar = ExtractBestAnchor(_lumCurr, _cols, capH, _bgLum, s0, s1, patchH, false, predLocalTop);
                    }
                }
                if (_anchorAboveMicro == null) {
                    int s0 = Math.Max(minVLocal, predLocalTop - (int)(52 * _scale));
                    int s1 = Math.Min(predLocalTop - (int)(3 * _scale), (occTop > -9000 ? occTop - 3 : predLocalTop - (int)(3 * _scale)));
                    if (s1 - s0 >= microPatchH + 4) {
                        _anchorAboveMicro = ExtractBestAnchor(_lumCurr, _cols, capH, _bgLum, s0, s1, microPatchH, true, predLocalTop);
                    }
                }
                if (_anchorAboveNear == null) {
                    int s0 = Math.Max(minVLocal, predLocalTop - (int)(190 * _scale));
                    int s1 = Math.Min(predLocalTop - (int)(42 * _scale), (occTop > -9000 ? occTop - 4 : predLocalTop - (int)(42 * _scale)));
                    if (s1 - s0 >= midPatchH + 8) {
                        _anchorAboveNear = ExtractBestAnchor(_lumCurr, _cols, capH, _bgLum, s0, s1, midPatchH, true, predLocalTop);
                    }
                }
                if (_anchorAboveFar == null) {
                    int s0 = Math.Max(minVLocal, predLocalTop - (int)(440 * _scale));
                    int s1 = Math.Min(predLocalTop - (int)(180 * _scale), (occTop > -9000 ? occTop - 4 : predLocalTop - (int)(180 * _scale)));
                    if (s1 - s0 >= patchH + 12) {
                        _anchorAboveFar = ExtractBestAnchor(_lumCurr, _cols, capH, _bgLum, s0, s1, patchH, true, predLocalTop);
                    }
                }
            }

            // Swap _lumCurr and _lumPrev with zero allocation
            byte[] tmp = _lumPrev;
            _lumPrev = _lumCurr;
            _lumCurr = tmp;
            _prevCapH = capH;
            _prevOccTop = occTop;
            _prevOccBot = occBot;

            bool moved = (!_hasLastPos) || (dy != 0) || (fgWr.Left != _origFgRect.Left) || (fgWr.Top != _origFgRect.Top);
            _origFgRect.Left = fgWr.Left;
            _origFgRect.Right = fgWr.Right;
            _origFgRect.Top = fgWr.Top;
            _origFgRect.Bottom = fgWr.Bottom;
            _lastLocalBoxTop = predLocalTop;
            _lastDy = dy;
            _hasLastPos = true;
            _lastFrameMatched = true;

            int baseTopFinal = _vTopRel - _stripTopOffset;
            int baseBotFinal = Math.Min(_vBotRel, fgH - _stripBotMargin) - _stripTopOffset;
            int effTopLocal = _hasSubTop ? Math.Max(baseTopFinal, _subTopLocal) : baseTopFinal;
            int effBotLocal = _hasSubBot ? Math.Min(baseBotFinal, _subBotLocal) : baseBotFinal;

            res.Status = 4;
            res.BoxLeft = fgWr.Left + _relBoxLeft;
            res.BoxTop = capTop + predLocalTop;
            res.BoxWidth = _boxWidth;
            res.BoxHeight = _boxHeight;
            res.ViewportTop = capTop + effTopLocal;
            res.ViewportBottom = capTop + Math.Max(effTopLocal, effBotLocal);
            res.Moved = moved;
            return res;
        }

        private static bool CheckStationaryRow(
            byte[] prev, byte[] curr, int cols, int capH, int bgLum,
            int y, int dy, int occTop, int occBot, int prevOccTop, int prevOccBot
        ) {
            bool currOcc = (occTop > -9000);
            bool prevOcc = (prevOccTop > -9000);
            if (currOcc && y >= occTop - 4 && y <= occBot + 4) return false;
            if (prevOcc && y >= prevOccTop - 4 && y <= prevOccBot + 4) return false;

            int ySrc = y - dy;
            bool usePrevSrc = (ySrc >= 0 && ySrc < capH && !(prevOcc && ySrc >= prevOccTop - 4 && ySrc <= prevOccBot + 4));
            int yDst = y + dy;
            bool useCurrDst = (yDst >= 0 && yDst < capH && !(currOcc && yDst >= occTop - 4 && yDst <= occBot + 4));
            if (!usePrevSrc && !useCurrDst) return false;

            int offPrev = y * cols;
            int offCurr = y * cols;
            int offAlt = usePrevSrc ? (ySrc * cols) : (yDst * cols);
            byte[] altArr = usePrevSrc ? prev : curr;
            byte[] refArr = usePrevSrc ? curr : prev;
            int offRef = y * cols;

            int contrastSum = 0;
            int statDiff = 0;
            int shiftDiff = 0;
            for (int c = 0; c < cols; c++) {
                int p = prev[offPrev + c];
                int q = curr[offCurr + c];
                contrastSum += Math.Abs(p - bgLum);
                statDiff += Math.Abs(q - p);
                shiftDiff += Math.Abs(refArr[offRef + c] - altArr[offAlt + c]);
            }

            // Must have visible UI content, stay dead-still (< 1.6 lum/px), and NOT match the scrolled offset
            return (contrastSum >= cols * 5) &&
                   (statDiff * 10 <= cols * 16) &&
                   (shiftDiff >= Math.Max(cols * 4, statDiff * 3));
        }

        /// <summary>
        /// Deterministic synthetic self-test verifying 0-pixel-drift scroll tracking,
        /// self-occlusion immunity, stationary header/composer boundary detection,
        /// and off-screen scroll-away + scroll-back recovery.
        /// </summary>
        public static string SelfTestTracker() {
            lock (_trackLock) {
                return SelfTestTrackerCore();
            }
        }

        private static string SelfTestTrackerCore() {
            ResetTrackerCore();
            int cols = 120;
            int capH = 900;
            int bg = 44;
            _scale = 1.0;
            _cols = cols;
            _bgLum = bg;
            _boxWidth = 600;
            _boxHeight = 180;
            _relBoxLeft = 50;
            _stripTopOffset = 34;
            _stripBotMargin = 12;
            _vTopRel = 38;
            _vBotRel = 900 + 34 - 12;
            RECT fakeWr = new RECT { Left = 0, Top = 0, Right = 800, Bottom = 946 };
            _origFgRect = fakeWr;

            // Build deterministic 2400px tall virtual chat document
            int docH = 2400;
            byte[] doc = new byte[docH * cols];
            for (int i = 0; i < doc.Length; i++) doc[i] = (byte)bg;

            var rng = new Random(20261230);
            for (int line = 0; line < 95; line++) {
                int y0 = 60 + line * 24;
                int lineLen = 35 + rng.Next(75);
                for (int chX = 6; chX + 5 < lineLen; chX += 6) {
                    int glyphMask = rng.Next(1, 64);
                    byte ink = (byte)(135 + rng.Next(75));
                    for (int dy = 0; dy < 12; dy++) {
                        bool hBar = ((glyphMask & 1) != 0 && dy == 0) || ((glyphMask & 2) != 0 && dy == 6) || ((glyphMask & 4) != 0 && dy == 11);
                        for (int dx = 0; dx < 4; dx++) {
                            bool vStem = ((glyphMask & 8) != 0 && dx == 0) || ((glyphMask & 16) != 0 && dx == 3) || ((glyphMask & 32) != 0 && dx == (dy >> 2));
                            if (hBar || vStem) {
                                doc[(y0 + dy) * cols + (chX + dx)] = ink;
                            }
                        }
                    }
                }
            }

            int docBoxTop = 820; // Thought box in document space: [820 .. 1000]
            Action<int, bool, int, int, byte[]> renderFrame = (scrollY, drawOverlay, ovTop, ovBot, dst) => {
                for (int y = 0; y < capH; y++) {
                    int docY = Math.Max(0, Math.Min(docH - 1, scrollY + y));
                    Buffer.BlockCopy(doc, docY * cols, dst, y * cols, cols);
                }
                // Paint fixed top header bar [0 .. 42]
                for (int y = 0; y <= 42; y++) {
                    for (int c = 0; c < cols; c++) {
                        dst[y * cols + c] = (byte)((y == 42) ? 72 : (((c + y) % 7 == 0 && y > 12 && y < 30) ? 165 : 35));
                    }
                }
                // Paint fixed bottom composer box [capH - 95 .. capH - 1]
                for (int y = capH - 95; y < capH; y++) {
                    for (int c = 0; c < cols; c++) {
                        dst[y * cols + c] = (byte)((y == capH - 95) ? 78 : (((c * 3 + y) % 9 == 0 && y > capH - 70 && y < capH - 45) ? 150 : 34));
                    }
                }
                // Paint synthetic Chinese overlay at [ovTop .. ovBot] if visible
                if (drawOverlay) {
                    int yA = Math.Max(0, ovTop);
                    int yB = Math.Min(capH - 1, ovBot);
                    for (int y = yA; y <= yB; y++) {
                        for (int c = 0; c < cols; c++) {
                            dst[y * cols + c] = (byte)(((y * 3 + c * 5) % 6 == 0) ? 142 : bg);
                        }
                    }
                }
            };

            _lumPrev = new byte[capH * cols];
            _lumCurr = new byte[capH * cols];

            int initScroll = 500; // Initial localBoxTop = 820 - 500 = 320
            renderFrame(initScroll, false, -1, -1, _lumPrev);
            _prevCapH = capH;

            int initLocalTop = docBoxTop - initScroll;
            _anchorAboveMicro = ExtractBestAnchor(_lumPrev, cols, capH, bg, initLocalTop - 52, initLocalTop - 3, 26, true, initLocalTop);
            _anchorBelowMicro = ExtractBestAnchor(_lumPrev, cols, capH, bg, initLocalTop + _boxHeight + 3, initLocalTop + _boxHeight + 52, 26, false, initLocalTop);
            _anchorAboveNear  = ExtractBestAnchor(_lumPrev, cols, capH, bg, initLocalTop - 190, initLocalTop - 42, 44, true, initLocalTop);
            _anchorAboveFar   = ExtractBestAnchor(_lumPrev, cols, capH, bg, Math.Max(44, initLocalTop - 440), initLocalTop - 180, 56, true, initLocalTop);
            _anchorBelowNear  = ExtractBestAnchor(_lumPrev, cols, capH, bg, initLocalTop + _boxHeight + 42, initLocalTop + _boxHeight + 190, 44, false, initLocalTop);
            _anchorBelowFar   = ExtractBestAnchor(_lumPrev, cols, capH, bg, initLocalTop + _boxHeight + 180, Math.Min(capH - 96, initLocalTop + _boxHeight + 440), 56, false, initLocalTop);
            _anchorSelf       = ExtractBestAnchor(_lumPrev, cols, capH, bg, initLocalTop + 6, initLocalTop + _boxHeight - 6, 56, false, initLocalTop);

            if (_anchorAboveMicro == null || _anchorBelowMicro == null ||
                _anchorAboveNear == null || _anchorAboveFar == null ||
                _anchorBelowNear == null || _anchorBelowFar == null || _anchorSelf == null) {
                ResetTrackerCore();
                return "FAIL:anchors_null";
            }

            _lastLocalBoxTop = initLocalTop;
            _lastDy = 0;
            _hasLastPos = true;
            _lastFrameMatched = true;
            _trackerActive = true;

            // Step 0: Zero-motion identical frame short-circuit -> Status = 4, Moved = false
            renderFrame(initScroll, true, initLocalTop, initLocalTop + _boxHeight, _lumCurr);
            var r0 = ProcessCapturedFrame(fakeWr, 946, 34, capH, true, initLocalTop - 2, initLocalTop + _boxHeight + 2);
            if (r0.Status != 4 || r0.Moved || r0.BoxTop != (34 + initLocalTop)) {
                ResetTrackerCore();
                return string.Format("FAIL:step0_shortcircuit_st_{0}_moved_{1}_top_{2}", r0.Status, r0.Moved, r0.BoxTop);
            }

            // Step 1: Scroll down +73px while overlay at old [320 .. 500] occludes the screen
            int scroll1 = initScroll + 73; // expected localTop = 320 - 73 = 247
            renderFrame(scroll1, true, initLocalTop, initLocalTop + _boxHeight, _lumCurr);
            var r1 = ProcessCapturedFrame(fakeWr, 946, 34, capH, true, initLocalTop - 2, initLocalTop + _boxHeight + 2);
            int exp1 = 34 + (docBoxTop - scroll1);
            if (r1.Status != 4 || Math.Abs(r1.BoxTop - exp1) > 1) {
                ResetTrackerCore();
                return string.Format("FAIL:step1_got_{0}_exp_{1}_st_{2}", r1.BoxTop, exp1, r1.Status);
            }

            // Step 2: Fast jump upward -215px while overlay at [247 .. 427] occludes the screen
            int curLocal1 = docBoxTop - scroll1;
            int scroll2 = scroll1 - 215; // expected localTop = 247 + 215 = 462
            renderFrame(scroll2, true, curLocal1, curLocal1 + _boxHeight, _lumCurr);
            var r2 = ProcessCapturedFrame(fakeWr, 946, 34, capH, true, curLocal1 - 2, curLocal1 + _boxHeight + 2);
            int exp2 = 34 + (docBoxTop - scroll2);
            if (r2.Status != 4 || Math.Abs(r2.BoxTop - exp2) > 1) {
                ResetTrackerCore();
                return string.Format("FAIL:step2_got_{0}_exp_{1}_st_{2}", r2.BoxTop, exp2, r2.Status);
            }

            // Verify stationary chrome detector tightened ViewportTop (>= 34+42) and ViewportBottom (<= 34+capH-95)
            if (r2.ViewportTop < 70 || r2.ViewportBottom > 850) {
                ResetTrackerCore();
                return string.Format("FAIL:chrome_bounds_vTop_{0}_vBot_{1}", r2.ViewportTop, r2.ViewportBottom);
            }

            // Step 2b: Fast wheel flick where BOTH Near anchors are simultaneously occluded:
            // First move to scroll2a = 650 (localTop = 170, overlay at [170 .. 350]),
            // then jump +115px to scroll2b = 765 (new localTop = 55, new localBot = 235):
            // _anchorAboveFar (<0) is offscreen, _anchorAboveNear (-5..51) is under top header chrome [0..42],
            // AND _anchorBelowNear (239..295) lands straight inside old overlay [168..352] -> _anchorBelowFar locks exact pixel!
            int curLocal2 = docBoxTop - scroll2;
            int scroll2a = 650;
            renderFrame(scroll2a, true, curLocal2, curLocal2 + _boxHeight, _lumCurr);
            var r2a = ProcessCapturedFrame(fakeWr, 946, 34, capH, true, curLocal2 - 2, curLocal2 + _boxHeight + 2);
            if (r2a.Status != 4 || Math.Abs(r2a.BoxTop - (34 + (docBoxTop - scroll2a))) > 1) {
                ResetTrackerCore();
                return string.Format("FAIL:step2a_got_{0}_st_{1}", r2a.BoxTop, r2a.Status);
            }
            int curLocal2a = docBoxTop - scroll2a; // 170
            int scroll2b = scroll2a + 115;         // 765 -> expected localTop = 55
            renderFrame(scroll2b, true, curLocal2a, curLocal2a + _boxHeight, _lumCurr);
            var r2b = ProcessCapturedFrame(fakeWr, 946, 34, capH, true, curLocal2a - 2, curLocal2a + _boxHeight + 2);
            int exp2b = 34 + (docBoxTop - scroll2b);
            if (r2b.Status != 4 || Math.Abs(r2b.BoxTop - exp2b) > 1) {
                ResetTrackerCore();
                return string.Format("FAIL:step2b_far_anchor_got_{0}_exp_{1}_st_{2}", r2b.BoxTop, exp2b, r2b.Status);
            }

            // Step 3: Scroll way past top edge (+950px, completely offscreen) -> NotFound
            int scroll3 = 1650;
            renderFrame(scroll3, false, -1, -1, _lumCurr);
            var r3 = ProcessCapturedFrame(fakeWr, 946, 34, capH, false, -99999, -99999);
            if (r3.Status == 4) {
                ResetTrackerCore();
                return "FAIL:step3_expected_offscreen";
            }

            // Step 4: Scroll back into view (scroll = 540 -> localTop = 280) -> Exact recovery!
            int scroll4 = 540;
            renderFrame(scroll4, false, -1, -1, _lumCurr);
            var r4 = ProcessCapturedFrame(fakeWr, 946, 34, capH, false, -99999, -99999);
            int exp4 = 34 + (docBoxTop - scroll4);
            if (r4.Status != 4 || Math.Abs(r4.BoxTop - exp4) > 1) {
                ResetTrackerCore();
                return string.Format("FAIL:step4_got_{0}_exp_{1}_st_{2}", r4.BoxTop, exp4, r4.Status);
            }

            // Step 5: Move window to secondary negative-coordinate monitor (Left = -3440, Top = -120) -> Exact negative coordinate tracking!
            RECT negWr = new RECT { Left = -3440, Top = -120, Right = -2640, Bottom = 826 };
            renderFrame(scroll4, false, -1, -1, _lumCurr);
            var r5 = ProcessCapturedFrame(negWr, 946, -120 + 34, capH, false, -99999, -99999);
            int exp5Left = -3440 + _relBoxLeft;
            int exp5Top = (-120 + 34) + (docBoxTop - scroll4);
            ResetTrackerCore();
            if (r5.Status != 4 || r5.BoxLeft != exp5Left || Math.Abs(r5.BoxTop - exp5Top) > 1) {
                return string.Format("FAIL:step5_neg_got_{0},{1}_exp_{2},{3}", r5.BoxLeft, r5.BoxTop, exp5Left, exp5Top);
            }

            // Step 6: Nested Level-2 Sub-Scroller + Outer Scroller Co-Scroll Test
            ResetTrackerCore();
            _scale = 1.0;
            _cols = cols;
            _bgLum = bg;
            _boxWidth = 600;
            _boxHeight = 160;
            _relBoxLeft = 50;
            _stripTopOffset = 34;
            _stripBotMargin = 12;
            _vTopRel = 78;
            _vBotRel = 838;
            _origFgRect = fakeWr;

            int outerDocH = 2000;
            byte[] outerDoc = new byte[outerDocH * cols];
            for (int i = 0; i < outerDoc.Length; i++) outerDoc[i] = (byte)bg;
            var rngOuter = new Random(20270102);
            for (int line = 0; line < 82; line++) {
                int y0 = 40 + line * 22;
                int lineLen = 45 + rngOuter.Next(68);
                for (int chX = 4; chX + 5 < lineLen; chX += 6) {
                    int gm = rngOuter.Next(1, 64);
                    byte ink = (byte)(165 + rngOuter.Next(60));
                    for (int dy2 = 0; dy2 < 12; dy2++) {
                        bool hb = ((gm & 1) != 0 && dy2 == 0) || ((gm & 2) != 0 && dy2 == 6) || ((gm & 4) != 0 && dy2 == 11);
                        for (int dx = 0; dx < 4; dx++) {
                            bool vs = ((gm & 8) != 0 && dx == 0) || ((gm & 16) != 0 && dx == 3) || ((gm & 32) != 0 && dx == (dy2 >> 2));
                            if (hb || vs) outerDoc[(y0 + dy2) * cols + (chX + dx)] = ink;
                        }
                    }
                }
            }

            int innerDocH = 1600;
            byte[] innerDoc = new byte[innerDocH * cols];
            for (int i = 0; i < innerDoc.Length; i++) innerDoc[i] = (byte)bg;
            var rngInner = new Random(20270103);
            for (int line = 0; line < 62; line++) {
                int y0 = 32 + line * 24;
                int lineLen = 38 + rngInner.Next(68);
                for (int chX = 10; chX + 5 < lineLen; chX += 6) {
                    int gm = rngInner.Next(1, 64);
                    byte ink = (byte)(132 + rngInner.Next(60));
                    for (int dy2 = 0; dy2 < 12; dy2++) {
                        bool hb = ((gm & 1) != 0 && dy2 == 0) || ((gm & 2) != 0 && dy2 == 6) || ((gm & 4) != 0 && dy2 == 11);
                        for (int dx = 0; dx < 4; dx++) {
                            bool vs = ((gm & 8) != 0 && dx == 0) || ((gm & 16) != 0 && dx == 3) || ((gm & 32) != 0 && dx == (dy2 >> 2));
                            if (hb || vs) innerDoc[(y0 + dy2) * cols + (chX + dx)] = ink;
                        }
                    }
                }
            }

            // Level-2 sub-scroller sits at outerDoc [420 .. 850] (so at outerScroll=200 it occupies screen local [220 .. 650],
            // surrounded by stationary outer prose at [60..210] above and [660..800] below!)
            int subOuterTop = 420;
            int subOuterBot = 850;
            int innerBoxTop = 435; // At innerScroll=400 -> screen localTop = 220 + (435 - 400) = 255 (only ONE 26px inner line above it!)

            Action<int, int, bool, int, int, byte[]> renderNested = (oScroll, iScroll, drawOv, ovT, ovB, dst) => {
                for (int y = 0; y < capH; y++) {
                    int oDocY = Math.Max(0, Math.Min(outerDocH - 1, oScroll + y));
                    if (oDocY >= subOuterTop && oDocY <= subOuterBot) {
                        if (oDocY < subOuterTop + 4 || oDocY > subOuterBot - 4) {
                            // Clean padding margin around Level-2 sub-scroller boundary
                            for (int c = 0; c < cols; c++) dst[y * cols + c] = (byte)bg;
                        } else {
                            int iDocY = Math.Max(0, Math.Min(innerDocH - 1, iScroll + (oDocY - subOuterTop)));
                            Buffer.BlockCopy(innerDoc, iDocY * cols, dst, y * cols, cols);
                        }
                    } else {
                        Buffer.BlockCopy(outerDoc, oDocY * cols, dst, y * cols, cols);
                    }
                }
                for (int y = 0; y <= 42; y++) {
                    for (int c = 0; c < cols; c++) {
                        dst[y * cols + c] = (byte)((y == 42) ? 72 : (((c + y) % 7 == 0 && y > 12 && y < 30) ? 165 : 35));
                    }
                }
                for (int y = capH - 95; y < capH; y++) {
                    for (int c = 0; c < cols; c++) {
                        dst[y * cols + c] = (byte)((y == capH - 95) ? 78 : (((c * 3 + y) % 9 == 0 && y > capH - 70 && y < capH - 45) ? 150 : 34));
                    }
                }
                if (drawOv) {
                    int yA = Math.Max(0, ovT);
                    int yB = Math.Min(capH - 1, ovB);
                    for (int y = yA; y <= yB; y++) {
                        for (int c = 0; c < cols; c++) {
                            dst[y * cols + c] = (byte)(((y * 3 + c * 5) % 6 == 0) ? 142 : bg);
                        }
                    }
                }
            };

            _lumPrev = new byte[capH * cols];
            _lumCurr = new byte[capH * cols];

            int oScroll0 = 200;
            int iScroll0 = 400; // initial localTop = 220 + (435 - 400) = 255
            int nLocal0 = (subOuterTop - oScroll0) + (innerBoxTop - iScroll0);
            renderNested(oScroll0, iScroll0, false, -1, -1, _lumPrev);
            _prevCapH = capH;

            _anchorAboveMicro = ExtractBestAnchor(_lumPrev, cols, capH, bg, Math.Max(44, nLocal0 - 52), nLocal0 - 3, 26, true, nLocal0);
            _anchorBelowMicro = ExtractBestAnchor(_lumPrev, cols, capH, bg, nLocal0 + _boxHeight + 3, nLocal0 + _boxHeight + 52, 26, false, nLocal0);
            _anchorAboveNear  = ExtractBestAnchor(_lumPrev, cols, capH, bg, Math.Max(44, nLocal0 - 190), nLocal0 - 42, 44, true, nLocal0);
            _anchorAboveFar   = ExtractBestAnchor(_lumPrev, cols, capH, bg, Math.Max(44, nLocal0 - 440), nLocal0 - 180, 56, true, nLocal0);
            _anchorBelowNear  = ExtractBestAnchor(_lumPrev, cols, capH, bg, nLocal0 + _boxHeight + 42, nLocal0 + _boxHeight + 190, 44, false, nLocal0);
            _anchorBelowFar   = ExtractBestAnchor(_lumPrev, cols, capH, bg, nLocal0 + _boxHeight + 180, Math.Min(capH - 96, nLocal0 + _boxHeight + 440), 56, false, nLocal0);
            _anchorSelf       = ExtractBestAnchor(_lumPrev, cols, capH, bg, nLocal0 + 6, nLocal0 + _boxHeight - 6, 56, false, nLocal0);

            _lastLocalBoxTop = nLocal0;
            _lastDy = 0;
            _hasLastPos = true;
            _lastFrameMatched = true;
            _hasSubTop = false;
            _hasSubBot = false;
            _subTopLocal = 0;
            _subBotLocal = capH;
            _trackerActive = true;

            // Step 6a: Scroll ONLY Level-2 sub-scroller by +45px while outer text [60..210] & [660..800] stays dead-still
            int iScroll1 = iScroll0 + 45; // expected localTop = 210
            int nLocal1 = (subOuterTop - oScroll0) + (innerBoxTop - iScroll1);
            renderNested(oScroll0, iScroll1, true, nLocal0, nLocal0 + _boxHeight, _lumCurr);
            var r6a = ProcessCapturedFrame(fakeWr, 946, 34, capH, true, nLocal0 - 2, nLocal0 + _boxHeight + 2);
            int exp6a = 34 + nLocal1;
            if (r6a.Status != 4 || Math.Abs(r6a.BoxTop - exp6a) > 1) {
                ResetTrackerCore();
                return string.Format("FAIL:step6a_nested_up_got_{0}_exp_{1}_st_{2}", r6a.BoxTop, exp6a, r6a.Status);
            }
            if (r6a.ViewportTop < (34 + 206) || r6a.ViewportBottom > (34 + 664)) {
                ResetTrackerCore();
                return string.Format("FAIL:step6a_sub_viewport_vTop_{0}_vBot_{1}", r6a.ViewportTop, r6a.ViewportBottom);
            }

            // Step 6b: Scroll ONLY Level-2 sub-scroller by -95px downward while outer text remains stationary
            int iScroll2 = iScroll1 - 95; // expected localTop = 305
            int nLocal2 = (subOuterTop - oScroll0) + (innerBoxTop - iScroll2);
            renderNested(oScroll0, iScroll2, true, nLocal1, nLocal1 + _boxHeight, _lumCurr);
            var r6b = ProcessCapturedFrame(fakeWr, 946, 34, capH, true, nLocal1 - 2, nLocal1 + _boxHeight + 2);
            int exp6b = 34 + nLocal2;
            if (r6b.Status != 4 || Math.Abs(r6b.BoxTop - exp6b) > 1) {
                ResetTrackerCore();
                return string.Format("FAIL:step6b_nested_down_got_{0}_exp_{1}_st_{2}", r6b.BoxTop, exp6b, r6b.Status);
            }

            // Step 6c: Scroll ENTIRE outer page by +60px (co-translating Level-2 sub-scroller [220..650] -> [160..590])
            int oScroll3 = oScroll0 + 60;
            int nLocal3 = (subOuterTop - oScroll3) + (innerBoxTop - iScroll2); // 160 + 85 = 245
            renderNested(oScroll3, iScroll2, true, nLocal2, nLocal2 + _boxHeight, _lumCurr);
            var r6c = ProcessCapturedFrame(fakeWr, 946, 34, capH, true, nLocal2 - 2, nLocal2 + _boxHeight + 2);
            int exp6c = 34 + nLocal3;
            ResetTrackerCore();
            if (r6c.Status != 4 || Math.Abs(r6c.BoxTop - exp6c) > 1) {
                return string.Format("FAIL:step6c_outer_coscroll_got_{0}_exp_{1}_st_{2}", r6c.BoxTop, exp6c, r6c.Status);
            }
            if (r6c.ViewportTop > (34 + 172) || r6c.ViewportBottom > (34 + 605)) {
                return string.Format("FAIL:step6c_coscroll_viewport_vTop_{0}_vBot_{1}", r6c.ViewportTop, r6c.ViewportBottom);
            }

            return "OK";
        }

        public static string SelfTestVsync(bool keepThreadRunning) {
            int hz = GetMonitorRefreshHz(IntPtr.Zero);
            if (hz < 60 || hz > 360) {
                return string.Format("FAIL:invalid_hz_{0}", hz);
            }

            StartNativeTrackThread();
            if (!IsNativeTrackThreadAlive()) {
                return "FAIL:thread_did_not_start";
            }

            // Exercise wake -> no-tracker park -> pause -> unpause -> stop lifecycle without deadlock or high-res timer leak
            int selfPid = Process.GetCurrentProcess().Id;
            SetOverlayLoopState(IntPtr.Zero, selfPid, true, false, false, 0, 0, 600, 180, true);
            Thread.Sleep(25);
            PauseOverlayLoop(true);
            Thread.Sleep(15);
            if (IsHighResTimerActive()) {
                StopNativeTrackThread();
                return "FAIL:highres_leaked_while_paused";
            }
            PauseOverlayLoop(false);
            SetOverlayLoopState(IntPtr.Zero, selfPid, false, false, false, 0, 0, 0, 0, true);
            Thread.Sleep(15);
            if (IsHighResTimerActive()) {
                StopNativeTrackThread();
                return "FAIL:highres_leaked_while_disabled";
            }

            bool stopped = StopNativeTrackThread();
            if (!stopped || IsNativeTrackThreadAlive()) {
                return "FAIL:thread_did_not_stop_cleanly";
            }
            if (IsHighResTimerActive()) {
                return "FAIL:highres_leaked_after_stop";
            }

            string trackerCheck = SelfTestTracker();
            if (trackerCheck != "OK") {
                if (keepThreadRunning) StartNativeTrackThread();
                return "FAIL:tracker_" + trackerCheck;
            }

            if (keepThreadRunning) {
                StartNativeTrackThread();
                if (!IsNativeTrackThreadAlive()) {
                    return "FAIL:thread_restart_failed";
                }
            }
            return "OK";
        }

        private static void PaintSyntheticGlyphLine(Bitmap bmp, int x0, int x1, int y0, int h, Color ink) {
            using (SolidBrush br = new SolidBrush(ink)) {
                using (Graphics g = Graphics.FromImage(bmp)) {
                    for (int x = x0; x + 4 <= x1; x += 7) {
                        g.FillRectangle(br, x, y0, 4, h);
                    }
                }
            }
        }

        public static string SelfTestClassifier() {
            Color bg = Color.FromArgb(40, 44, 53);
            Color mutedHdr = Color.FromArgb(128, 134, 146);    // r - bgR = 88 (<= 128)
            Color mutedBody = Color.FromArgb(142, 148, 162);   // r - bgR = 102 (<= 142)
            Color semiBright = Color.FromArgb(190, 194, 202);  // r - bgR = 150 (> 142, < 158)
            Color brightProse = Color.FromArgb(232, 236, 244); // r - bgR = 192 (>= 158)
            Color guideCol = Color.FromArgb(56, 61, 74);       // diff = 16 + 17 + 21 = 54

            using (Bitmap bmp = new Bitmap(820, 760, PixelFormat.Format24bppRgb)) {
                using (Graphics g = Graphics.FromImage(bmp)) {
                    g.Clear(bg);
                    // 1. Short muted thought header at y=70..83, x=60..175
                    PaintSyntheticGlyphLine(bmp, 60, 175, 70, 13, mutedHdr);
                    // 2. Left 2px vertical guide bar at x=62..63, y=94..190
                    using (SolidBrush gb = new SolidBrush(guideCol)) {
                        g.FillRectangle(gb, 62, 94, 2, 98);
                    }
                    // 3. Indented muted thought body lines at x=78..560, y=96..162
                    for (int row = 0; row < 4; row++) {
                        PaintSyntheticGlyphLine(bmp, 78, 560 - row * 25, 96 + row * 22, 13, mutedBody);
                    }
                    // 4. Outdented bright reply prose below at x=60..610, y=220..300
                    for (int row = 0; row < 4; row++) {
                        PaintSyntheticGlyphLine(bmp, 60, 610 - row * 20, 220 + row * 24, 14, brightProse);
                    }
                    // 5. Flush-left semi-bright block (Found=true, LooksLikeThoughtBlock=false) at x=60..580, y=370..440
                    for (int row = 0; row < 4; row++) {
                        PaintSyntheticGlyphLine(bmp, 60, 580 - row * 15, 370 + row * 22, 13, semiBright);
                    }
                    // 6. Flush-left muted block with NO header, NO guide bar, NO outdent at x=60..560, y=500..570
                    for (int row = 0; row < 4; row++) {
                        PaintSyntheticGlyphLine(bmp, 60, 560 - row * 15, 500 + row * 22, 13, mutedBody);
                    }
                    // 7. Bottom composer text line near bottom y=690..735
                    for (int row = 0; row < 3; row++) {
                        PaintSyntheticGlyphLine(bmp, 78, 460, 690 + row * 20, 13, mutedBody);
                    }
                }

                // Case A: Click inside thought block -> Found == true && LooksLikeThoughtBlock == true
                var resThought = new ThoughtBoxResult { BgR = 40, BgG = 44, BgB = 53, DpiScaleX = 1.0, DpiScaleY = 1.0 };
                AnalyzeCapturedBitmap(bmp, 0, 0, 220, 125, 1.0, false, resThought);
                if (!resThought.Found || !resThought.LooksLikeThoughtBlock) {
                    return string.Format("FAIL:thought_block_found_{0}_looks_{1}", resThought.Found, resThought.LooksLikeThoughtBlock);
                }

                // Case B1: Click on normal bright reply prose -> LooksLikeThoughtBlock == false
                var resReply = new ThoughtBoxResult { BgR = 40, BgG = 44, BgB = 53, DpiScaleX = 1.0, DpiScaleY = 1.0 };
                AnalyzeCapturedBitmap(bmp, 0, 0, 220, 248, 1.0, false, resReply);
                if (resReply.LooksLikeThoughtBlock) {
                    return "FAIL:bright_reply_should_be_false";
                }

                // Case B2: Click on flush-left semi-bright block -> Found == true && LooksLikeThoughtBlock == false
                var resSemi = new ThoughtBoxResult { BgR = 40, BgG = 44, BgB = 53, DpiScaleX = 1.0, DpiScaleY = 1.0 };
                AnalyzeCapturedBitmap(bmp, 0, 0, 220, 396, 1.0, false, resSemi);
                if (!resSemi.Found || resSemi.LooksLikeThoughtBlock) {
                    return string.Format("FAIL:semi_bright_found_{0}_looks_{1}", resSemi.Found, resSemi.LooksLikeThoughtBlock);
                }

                // Case B3: Click on flush-left muted block with zero structural cues -> Found == true && LooksLikeThoughtBlock == false
                var resFlushMuted = new ThoughtBoxResult { BgR = 40, BgG = 44, BgB = 53, DpiScaleX = 1.0, DpiScaleY = 1.0 };
                AnalyzeCapturedBitmap(bmp, 0, 0, 220, 526, 1.0, false, resFlushMuted);
                if (!resFlushMuted.Found || resFlushMuted.LooksLikeThoughtBlock) {
                    return string.Format("FAIL:flush_muted_found_{0}_looks_{1}", resFlushMuted.Found, resFlushMuted.LooksLikeThoughtBlock);
                }

                // Case C: Click inside bottom composer zone -> LooksLikeThoughtBlock == false
                var resComp = new ThoughtBoxResult { BgR = 40, BgG = 44, BgB = 53, DpiScaleX = 1.0, DpiScaleY = 1.0 };
                AnalyzeCapturedBitmap(bmp, 0, 0, 220, 712, 1.0, true, resComp);
                if (resComp.LooksLikeThoughtBlock) {
                    return "FAIL:composer_zone_should_be_false";
                }
            }
            return "OK";
        }
    }
}
'@

# Enable Per-Monitor DPI v2 BEFORE loading WPF PresentationFramework so mixed-DPI monitors (e.g. 200% + 100%) render natively!
[void][Win32.NativeClipPopup]::EnablePerMonitorDpiV2()
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="780" Height="250"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        ShowActivated="False" Topmost="False" ShowInTaskbar="False" ResizeMode="NoResize">
  <Window.Resources>
    <Style TargetType="{x:Type ScrollBar}">
      <Setter Property="Width" Value="5"/>
      <Setter Property="MinWidth" Value="5"/>
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="{x:Type ScrollBar}">
            <Grid Background="Transparent" Width="5">
              <Track Name="PART_Track" IsDirectionReversed="true">
                <Track.Thumb>
                  <Thumb>
                    <Thumb.Template>
                      <ControlTemplate TargetType="{x:Type Thumb}">
                        <Border CornerRadius="2.5" Background="#545B69" Margin="0,2,0,2"/>
                      </ControlTemplate>
                    </Thumb.Template>
                  </Thumb>
                </Track.Thumb>
              </Track>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>

  <Grid Name="OuterOverlayGrid">
    <!-- 1. Pinned-only fallback original underlay (Collapsed during live in-place X-ray tracking so real native English thought shows through) -->
    <Border Name="PinnedOrigUnderlay" Visibility="Collapsed" CornerRadius="4" Background="#232730" BorderBrush="#3B414E" BorderThickness="1" Padding="4,2,6,2">
      <Grid>
        <Grid.RowDefinitions>
          <RowDefinition Height="Auto"/>
          <RowDefinition Height="*"/>
        </Grid.RowDefinitions>
        <Border Grid.Row="0" Background="Transparent" Padding="2,1,2,5">
          <TextBlock Name="PinnedOrigHeader" Text="Original" Foreground="#666D7A" FontSize="13.5" FontFamily="Microsoft JhengHei UI, Yu Gothic UI, Malgun Gothic, Microsoft YaHei UI, Leelawadee UI, Segoe UI"/>
        </Border>
        <Border Name="PinnedOrigGuide" Grid.Row="1" Margin="10,0,0,2" BorderBrush="#3B414E" BorderThickness="2,0,0,0">
          <ScrollViewer Name="PinnedOrigScroller" VerticalScrollBarVisibility="Hidden" HorizontalScrollBarVisibility="Disabled" Padding="15,1,10,2">
            <TextBlock Name="PinnedOrigText"
                       Foreground="#7D8492"
                       FontSize="14.5"
                       LineHeight="25.5"
                       LineStackingStrategy="BlockLineHeight"
                       FontFamily="Segoe UI, Consolas, Microsoft JhengHei UI, Yu Gothic UI, Malgun Gothic"
                       TextWrapping="Wrap"/>
          </ScrollViewer>
        </Border>
      </Grid>
    </Border>

    <!-- 2. Main Translated Chameleon Card -->
    <Border Name="RootBorder" CornerRadius="4" Background="#282C35" BorderBrush="Transparent" BorderThickness="1" Padding="4,2,6,2">
      <Grid>
        <Grid.RowDefinitions>
          <RowDefinition Height="Auto"/>
          <RowDefinition Height="*"/>
        </Grid.RowDefinitions>

        <!-- Native-style "已思考（語言）" Header Row (right margin reserves space for unclipped FloatingToolbarBorder) -->
        <Border Name="HeaderBar" Grid.Row="0" Background="Transparent" Margin="0,0,224,0" Padding="2,1,2,5">
          <DockPanel LastChildFill="False">
            <StackPanel Name="TitleGroup" Orientation="Horizontal" DockPanel.Dock="Left" VerticalAlignment="Center">
              <TextBlock Name="HeaderTitle" Text="已思考（繁體中文）" Foreground="#7E8492" FontSize="14.5" VerticalAlignment="Center" FontFamily="Microsoft JhengHei UI, Yu Gothic UI, Malgun Gothic, Microsoft YaHei UI, Leelawadee UI, Segoe UI"/>
              <Border Name="StatusPillBorder" Visibility="Collapsed" CornerRadius="9" Padding="7,1,8,1" Margin="8,0,0,0" VerticalAlignment="Center" Background="#172A46" BorderBrush="#2A4D80" BorderThickness="1">
                <TextBlock Name="StatusPillText" Text="" MaxWidth="250" TextTrimming="CharacterEllipsis" Foreground="#7AB4FF" FontSize="11" VerticalAlignment="Center" FontFamily="Microsoft JhengHei UI, Yu Gothic UI, Malgun Gothic, Microsoft YaHei UI, Leelawadee UI, Segoe UI"/>
              </Border>
            </StackPanel>
          </DockPanel>
        </Border>

        <Popup Name="LangPopup" PlacementTarget="{Binding ElementName=BtnLang}" Placement="Bottom" HorizontalOffset="-184" VerticalOffset="4" StaysOpen="False" AllowsTransparency="True" PopupAnimation="Fade">
          <Border Name="LangPopupBorder" Width="218" MaxHeight="268" Background="#1F232B" BorderBrush="#3B414E" BorderThickness="1" CornerRadius="7" Padding="4">
            <ScrollViewer Name="LangScroller" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
              <StackPanel Name="LangItemsPanel"/>
            </ScrollViewer>
          </Border>
        </Popup>

        <!-- Clearly indented Thought Body with left vertical guide bar & softer muted grey tone -->
        <Border Name="IndentGuide" Grid.Row="1" Margin="10,0,0,2" BorderBrush="#3B414E" BorderThickness="2,0,0,0">
          <ScrollViewer Name="BodyScroller" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled" Padding="15,1,10,2">
            <TextBlock Name="TranslatedBlock"
                       Foreground="#8E94A2"
                       FontSize="15.5"
                       LineHeight="26.5"
                       LineStackingStrategy="BlockLineHeight"
                       FontFamily="Microsoft JhengHei UI, Yu Gothic UI, Malgun Gothic, Microsoft YaHei UI, Leelawadee UI, Segoe UI"
                       TextWrapping="Wrap"/>
          </ScrollViewer>
        </Border>
      </Grid>
    </Border>

    <!-- 3. Before/After X-Ray Split-Wipe Aurora Slider Overlay (full 0%..100% horizontal wipe range) -->
    <Canvas Name="SplitSliderCanvas" Visibility="Collapsed" IsHitTestVisible="True">
      <Border Name="SplitLine" Width="2" Height="250" IsHitTestVisible="False">
        <Border.Background>
          <LinearGradientBrush StartPoint="0.5,0" EndPoint="0.5,1">
            <GradientStop Color="#4CC2FF" Offset="0.0"/>
            <GradientStop Color="#8B7CFF" Offset="0.52"/>
            <GradientStop Color="#E879C0" Offset="1.0"/>
          </LinearGradientBrush>
        </Border.Background>
      </Border>
      <Grid Name="SplitGrip" Width="26" Height="250" Background="#01000000" Cursor="SizeWE" ToolTip="左右拖曳分隔線，直接透視對照底下原生英文原文">
        <Border Name="SplitHandlePill" Width="26" Height="26" CornerRadius="13" HorizontalAlignment="Center" VerticalAlignment="Top" Margin="0,95,0,0" BorderBrush="#FFFFFF" BorderThickness="1.5" IsHitTestVisible="False">
          <Border.Background>
            <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
              <GradientStop Color="#5E9BFF" Offset="0.0"/>
              <GradientStop Color="#8B7CFF" Offset="0.55"/>
              <GradientStop Color="#C978D6" Offset="1.0"/>
            </LinearGradientBrush>
          </Border.Background>
          <TextBlock Text="↔" Foreground="#FFFFFF" FontSize="12.5" FontWeight="Bold" HorizontalAlignment="Center" VerticalAlignment="Center" Margin="0,-1,0,0"/>
        </Border>
      </Grid>
    </Canvas>

    <!-- 4. Floating Top-Right Toolbar (never horizontally clipped by splitXDip so A-..✕ stay 100% visible & clickable across 0%..100% wipe) -->
    <Border Name="FloatingToolbarBorder" HorizontalAlignment="Right" VerticalAlignment="Top" CornerRadius="4" Background="#282C35" Margin="1,1,1,0" Padding="5,2,7,4">
      <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
        <Button Name="BtnFontDown" Content="A-" FocusVisualStyle="{x:Null}" ToolTip="縮小字體 (Ctrl+滾輪)" Padding="5,1" Margin="0,0,1,0" FontSize="11.5" Foreground="#666D7A" Background="Transparent" BorderThickness="0" Cursor="Hand" FontFamily="Microsoft JhengHei UI, Yu Gothic UI, Malgun Gothic, Microsoft YaHei UI, Leelawadee UI, Segoe UI"/>
        <Button Name="BtnFontUp" Content="A+" FocusVisualStyle="{x:Null}" ToolTip="放大字體 (Ctrl+滾輪)" Padding="5,1" Margin="0,0,4,0" FontSize="11.5" Foreground="#666D7A" Background="Transparent" BorderThickness="0" Cursor="Hand" FontFamily="Microsoft JhengHei UI, Yu Gothic UI, Malgun Gothic, Microsoft YaHei UI, Leelawadee UI, Segoe UI"/>
        <Button Name="BtnOrig" Content="原文" FocusVisualStyle="{x:Null}" ToolTip="顯示／隱藏原文對照" Padding="6,1" Margin="0,0,2,0" FontSize="12" Foreground="#7AB4FF" Background="Transparent" BorderThickness="0" Cursor="Hand" FontFamily="Microsoft JhengHei UI, Yu Gothic UI, Malgun Gothic, Microsoft YaHei UI, Leelawadee UI, Segoe UI"/>
        <Button Name="BtnCopy" Content="複製" FocusVisualStyle="{x:Null}" ToolTip="複製譯文" Padding="6,1" Margin="0,0,2,0" FontSize="12" Foreground="#666D7A" Background="Transparent" BorderThickness="0" Cursor="Hand" FontFamily="Microsoft JhengHei UI, Yu Gothic UI, Malgun Gothic, Microsoft YaHei UI, Leelawadee UI, Segoe UI"/>
        <Button Name="BtnPin" Content="釘選" FocusVisualStyle="{x:Null}" ToolTip="釘選固定於畫面（不隨外層對話捲動）" Padding="6,1" Margin="0,0,2,0" FontSize="12" Foreground="#666D7A" Background="Transparent" BorderThickness="0" Cursor="Hand" FontFamily="Microsoft JhengHei UI, Yu Gothic UI, Malgun Gothic, Microsoft YaHei UI, Leelawadee UI, Segoe UI"/>
        <Button Name="BtnLang" FocusVisualStyle="{x:Null}" ToolTip="選擇翻譯語言" Padding="5,2" Margin="0,0,2,0" Foreground="#666D7A" Background="Transparent" BorderThickness="0" Cursor="Hand">
          <Canvas Width="14" Height="14" VerticalAlignment="Center" HorizontalAlignment="Center">
            <Ellipse Canvas.Left="1" Canvas.Top="1" Width="12" Height="12" Stroke="{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}" StrokeThickness="1.3"/>
            <Ellipse Canvas.Left="4.1" Canvas.Top="1" Width="5.8" Height="12" Stroke="{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}" StrokeThickness="1.15"/>
            <Line X1="1.3" Y1="7" X2="12.7" Y2="7" Stroke="{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}" StrokeThickness="1.15"/>
          </Canvas>
        </Button>
        <Button Name="BtnClose" Content="✕" FocusVisualStyle="{x:Null}" ToolTip="關閉 (Esc)" Padding="5,1" FontSize="12" Foreground="#666D7A" Background="Transparent" BorderThickness="0" Cursor="Hand"/>
      </StackPanel>
    </Border>
  </Grid>
</Window>
'@

$script:app = [System.Windows.Application]::new()
$script:app.ShutdownMode = [System.Windows.ShutdownMode]::OnExplicitShutdown

$reader = [System.Xml.XmlReader]::Create([System.IO.StringReader]::new($xaml))
$script:window = [System.Windows.Markup.XamlReader]::Load($reader)
$script:winHelper = [System.Windows.Interop.WindowInteropHelper]::new($script:window)
$script:popupHwnd = [IntPtr]::Zero

if (-not $script:isHeadless) {
    try {
        $script:popupHwnd = $script:winHelper.EnsureHandle()
    } catch {}
}

$script:outerOverlayGrid   = $script:window.FindName('OuterOverlayGrid')
$script:pinnedOrigUnderlay = $script:window.FindName('PinnedOrigUnderlay')
$script:pinnedOrigHeader   = $script:window.FindName('PinnedOrigHeader')
$script:pinnedOrigGuide    = $script:window.FindName('PinnedOrigGuide')
$script:pinnedOrigScroller = $script:window.FindName('PinnedOrigScroller')
$script:pinnedOrigText     = $script:window.FindName('PinnedOrigText')
$script:rootBorder         = $script:window.FindName('RootBorder')
$script:headerBar          = $script:window.FindName('HeaderBar')
$script:titleGroup         = $script:window.FindName('TitleGroup')
$script:headerTitle        = $script:window.FindName('HeaderTitle')
$script:statusPillBorder   = $script:window.FindName('StatusPillBorder')
$script:statusPillText     = $script:window.FindName('StatusPillText')
$script:indentGuide        = $script:window.FindName('IndentGuide')
$script:bodyScroller       = $script:window.FindName('BodyScroller')
$script:translatedBlock    = $script:window.FindName('TranslatedBlock')
$script:btnFontDown        = $script:window.FindName('BtnFontDown')
$script:btnFontUp          = $script:window.FindName('BtnFontUp')
$script:btnOrig            = $script:window.FindName('BtnOrig')
$script:btnCopy            = $script:window.FindName('BtnCopy')
$script:btnPin             = $script:window.FindName('BtnPin')
$script:btnLang            = $script:window.FindName('BtnLang')
$script:btnClose           = $script:window.FindName('BtnClose')
$script:langPopup          = $script:window.FindName('LangPopup')
$script:langPopupBorder    = $script:window.FindName('LangPopupBorder')
$script:langScroller       = $script:window.FindName('LangScroller')
$script:langItemsPanel     = $script:window.FindName('LangItemsPanel')
$script:splitSliderCanvas     = $script:window.FindName('SplitSliderCanvas')
$script:splitGrip             = $script:window.FindName('SplitGrip')
$script:splitLine             = $script:window.FindName('SplitLine')
$script:splitHandlePill       = $script:window.FindName('SplitHandlePill')
$script:floatingToolbarBorder = $script:window.FindName('FloatingToolbarBorder')

$script:brushConv = [System.Windows.Media.BrushConverter]::new()
$script:uiFontFamily = [System.Windows.Media.FontFamily]::new('Microsoft JhengHei UI, Yu Gothic UI, Malgun Gothic, Microsoft YaHei UI, Leelawadee UI, Segoe UI')
$script:isPinned = $false
$script:rawOriginalText = ''
$script:splitMode = $true
$script:splitRatio = 0.0
$script:isDraggingSplit = $false
$script:lastSplitClickMs = 0
$script:hasVerticalClip = $false
$script:curClipTopDip = 0.0
$script:curClipHeightDip = 0.0
$script:pillKind = 'none'
$script:pillLabel = ''
$script:pillTip = ''
$script:isDarkTheme = $true
$script:fontSize = 15.5
$script:lblSearching = '比對中…'
$script:lblSearchingBody = '正在本機比對思維鏈紀錄…'
$script:lblUnmatched = '此段思考尚在生成中或尚未寫入本機紀錄，請待思考完成後再複製。'
$script:lblPillUnmatched = '⏳ 思維鏈尚在寫入中'
$script:lblPillApiError = '⚠ 翻譯伺服器連線失敗'
$script:lblPillFallback = '⚠ API 異常 · 已改用備援'
$script:lblTranslating = '翻譯中…'
$script:lblCopy = '複製'
$script:lblCopied = '已複製'
$script:lblPin = '釘選'
$script:lblPinned = '已釘選'
$script:lblFollowAg = '🌐 跟隨 Antigravity'
$script:currentTargetLang = 'auto'
$script:languageCatalog = @(
    [pscustomobject]@{ code = 'zh-TW'; nativeName = '繁體中文'; enName = 'Traditional Chinese' },
    [pscustomobject]@{ code = 'zh-CN'; nativeName = '简体中文'; enName = 'Simplified Chinese' },
    [pscustomobject]@{ code = 'en';    nativeName = 'English';  enName = 'English' },
    [pscustomobject]@{ code = 'ja';    nativeName = '日本語';   enName = 'Japanese' },
    [pscustomobject]@{ code = 'ko';    nativeName = '한국어';   enName = 'Korean' }
)
$script:langPopupClosedAtMs = 0
$script:uiPrefPath = Join-Path (Join-Path $env:LOCALAPPDATA 'antigravity-thought-language') 'popup_ui.json'

function script:Brush-Of([string]$hex) {
    return $script:brushConv.ConvertFromString($hex)
}

function script:Set-BodyFontSize([double]$newSize, [bool]$persist = $true) {
    $clamped = [Math]::Max(12.0, [Math]::Min(24.0, $newSize))
    $script:fontSize = $clamped
    $script:translatedBlock.FontSize = $clamped
    $script:translatedBlock.LineHeight = [Math]::Round($clamped * 1.7, 1)
    $script:pinnedOrigText.FontSize = [Math]::Max(11.5, $clamped - 0.5)
    $script:pinnedOrigText.LineHeight = [Math]::Round([Math]::Max(11.5, $clamped - 0.5) * 1.7, 1)
    $script:headerTitle.FontSize = [Math]::Max(12.0, $clamped - 1.0)
    if ($persist -and (-not $script:isHeadless)) {
        try {
            $dir = Split-Path -Parent $script:uiPrefPath
            if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
            @{ fontSize = $clamped } | ConvertTo-Json -Compress | Set-Content -Path $script:uiPrefPath -Encoding UTF8
        } catch {}
    }
}

if (-not $script:isHeadless -and (Test-Path $script:uiPrefPath)) {
    try {
        $savedUi = Get-Content -Path $script:uiPrefPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($null -ne $savedUi.fontSize) {
            script:Set-BodyFontSize ([double]$savedUi.fontSize) $false
        }
    } catch {}
}
$script:lastSeq = [Win32.NativeClipPopup]::GetClipboardSequenceNumber()
$script:ignoreUntilMs = 0
$script:anchorPt = [System.Drawing.Point]::new(0, 0)
$script:hasAnchorPt = $false

# Native VSync Scroll-Following Tracking State
$script:isTracking = $false
$script:isOffscreen = $false
$script:lastMotionMs = 0
$script:lastHousekeepMs = 0
$script:lastClipCheckMs = 0
$script:autoHideAtMs = 0
$script:curPhysLeft = 0
$script:curPhysTop = 0
$script:curPhysW = 0
$script:curPhysH = 0

function script:Refresh-StatusPillStyle {
    if (($script:pillKind -eq 'none') -or (-not $script:pillLabel)) {
        $script:statusPillBorder.Visibility = [System.Windows.Visibility]::Collapsed
        $script:statusPillText.Text = ''
        $script:statusPillBorder.ToolTip = $null
        return
    }

    $script:statusPillText.Text = $script:pillLabel
    $script:statusPillBorder.ToolTip = if ($script:pillTip) { $script:pillTip } else { $null }

    if ($script:pillKind -eq 'error') {
        if ($script:isDarkTheme) {
            $script:statusPillBorder.Background  = script:Brush-Of '#3A1B20'
            $script:statusPillBorder.BorderBrush = script:Brush-Of '#74303A'
            $script:statusPillText.Foreground    = script:Brush-Of '#F8818D'
        } else {
            $script:statusPillBorder.Background  = script:Brush-Of '#FEE2E2'
            $script:statusPillBorder.BorderBrush = script:Brush-Of '#F87171'
            $script:statusPillText.Foreground    = script:Brush-Of '#B91C1C'
        }
    } elseif ($script:pillKind -eq 'warn') {
        if ($script:isDarkTheme) {
            $script:statusPillBorder.Background  = script:Brush-Of '#352814'
            $script:statusPillBorder.BorderBrush = script:Brush-Of '#6B4F1D'
            $script:statusPillText.Foreground    = script:Brush-Of '#F4BF64'
        } else {
            $script:statusPillBorder.Background  = script:Brush-Of '#FEF3C7'
            $script:statusPillBorder.BorderBrush = script:Brush-Of '#F59E0B'
            $script:statusPillText.Foreground    = script:Brush-Of '#B45309'
        }
    } else {
        if ($script:isDarkTheme) {
            $script:statusPillBorder.Background  = script:Brush-Of '#172A46'
            $script:statusPillBorder.BorderBrush = script:Brush-Of '#2A4D80'
            $script:statusPillText.Foreground    = script:Brush-Of '#7AB4FF'
        } else {
            $script:statusPillBorder.Background  = script:Brush-Of '#E6F0FD'
            $script:statusPillBorder.BorderBrush = script:Brush-Of '#B4D2F8'
            $script:statusPillText.Foreground    = script:Brush-Of '#0B6BCB'
        }
    }
    $script:statusPillBorder.Visibility = [System.Windows.Visibility]::Visible
}

function script:Set-StatusPill([string]$kind, [string]$label = '', [string]$tip = '') {
    $script:pillKind = if ($kind) { $kind } else { 'none' }
    $script:pillLabel = $label
    $script:pillTip = $tip
    script:Refresh-StatusPillStyle
}

function script:Apply-ChameleonColors([int]$r, [int]$g, [int]$b) {
    $bgHex = ('#{0:X2}{1:X2}{2:X2}' -f $r, $g, $b)
    $lum = 0.2126 * $r + 0.7152 * $g + 0.0722 * $b
    $script:isDarkTheme = ($lum -lt 128)

    if ($script:isDarkTheme) {
        $br = [Math]::Min(255, $r + 16)
        $bg2 = [Math]::Min(255, $g + 17)
        $bb = [Math]::Min(255, $b + 21)
        $guideHex = ('#{0:X2}{1:X2}{2:X2}' -f $br, $bg2, $bb)
        $script:rootBorder.Background = script:Brush-Of $bgHex
        $script:floatingToolbarBorder.Background = script:Brush-Of $bgHex
        $script:rootBorder.BorderBrush = if ($script:isPinned) { script:Brush-Of $guideHex } else { [System.Windows.Media.Brushes]::Transparent }
        $script:indentGuide.BorderBrush = script:Brush-Of $guideHex
        $script:translatedBlock.Foreground = script:Brush-Of '#8E94A2'
        $script:headerTitle.Foreground = script:Brush-Of '#7E8492'
        $underlayBgHex = ('#{0:X2}{1:X2}{2:X2}' -f [Math]::Max(0, $r - 6), [Math]::Max(0, $g - 6), [Math]::Max(0, $b - 6))
        $script:pinnedOrigUnderlay.Background = script:Brush-Of $underlayBgHex
        $script:pinnedOrigUnderlay.BorderBrush = script:Brush-Of $guideHex
        $script:pinnedOrigGuide.BorderBrush = script:Brush-Of $guideHex
        $script:pinnedOrigHeader.Foreground = script:Brush-Of '#666D7A'
        $script:pinnedOrigText.Foreground = script:Brush-Of '#7D8492'
        $script:langPopupBorder.Background = script:Brush-Of ('#{0:X2}{1:X2}{2:X2}' -f [Math]::Max(0, $r - 9), [Math]::Max(0, $g - 9), [Math]::Max(0, $b - 9))
        $script:langPopupBorder.BorderBrush = script:Brush-Of $guideHex
    } else {
        $br = [Math]::Max(0, $r - 24)
        $bg2 = [Math]::Max(0, $g - 24)
        $bb = [Math]::Max(0, $b - 24)
        $guideHex = ('#{0:X2}{1:X2}{2:X2}' -f $br, $bg2, $bb)
        $script:rootBorder.Background = script:Brush-Of $bgHex
        $script:floatingToolbarBorder.Background = script:Brush-Of $bgHex
        $script:rootBorder.BorderBrush = if ($script:isPinned) { script:Brush-Of $guideHex } else { [System.Windows.Media.Brushes]::Transparent }
        $script:indentGuide.BorderBrush = script:Brush-Of $guideHex
        $script:translatedBlock.Foreground = script:Brush-Of '#6B7380'
        $script:headerTitle.Foreground = script:Brush-Of '#767E8B'
        $underlayBgHex = ('#{0:X2}{1:X2}{2:X2}' -f [Math]::Max(0, $r - 7), [Math]::Max(0, $g - 7), [Math]::Max(0, $b - 7))
        $script:pinnedOrigUnderlay.Background = script:Brush-Of $underlayBgHex
        $script:pinnedOrigUnderlay.BorderBrush = script:Brush-Of $guideHex
        $script:pinnedOrigGuide.BorderBrush = script:Brush-Of $guideHex
        $script:pinnedOrigHeader.Foreground = script:Brush-Of '#858D99'
        $script:pinnedOrigText.Foreground = script:Brush-Of '#6E7682'
        $script:langPopupBorder.Background = script:Brush-Of '#FFFFFF'
        $script:langPopupBorder.BorderBrush = script:Brush-Of $guideHex
    }
    script:Refresh-StatusPillStyle
}

function script:Emit-Json($obj) {
    $line = $obj | ConvertTo-Json -Compress
    [Console]::Out.WriteLine($line)
    [Console]::Out.Flush()
}

function script:Clamp-SplitRatio([double]$ratio, [double]$winWDip = 780.0) {
    return [Math]::Max(0.0, [Math]::Min(1.0, $ratio))
}

function script:Update-OverlayClip {
    $winWDip = if ($script:window.Width -gt 40) { [double]$script:window.Width } else { 780.0 }
    $winHDip = if ($script:window.Height -gt 30) { [double]$script:window.Height } else { 250.0 }

    $useVClip = ($script:hasVerticalClip -and (-not $script:isPinned))
    $cTopDip = if ($useVClip) { [Math]::Max(0.0, $script:curClipTopDip) } else { 0.0 }
    $cHeightDip = if ($useVClip) { [Math]::Max(0.0, $script:curClipHeightDip) } else { $winHDip }

    # Floating top-right toolbar is ONLY clipped vertically by chat viewport, NEVER horizontally by splitXDip
    if ($useVClip) {
        $tbClipTop = [Math]::Max(0.0, $cTopDip - 1.0)
        $script:floatingToolbarBorder.Clip = [System.Windows.Media.RectangleGeometry]::new(
            [System.Windows.Rect]::new(0.0, $tbClipTop, ($winWDip + 4.0), $cHeightDip)
        )
    } else {
        if ($null -ne $script:floatingToolbarBorder.Clip) {
            $script:floatingToolbarBorder.Clip = $null
        }
    }

    if (-not $script:splitMode) {
        $script:splitSliderCanvas.Visibility = [System.Windows.Visibility]::Collapsed
        $script:splitSliderCanvas.Clip = $null
        $script:pinnedOrigUnderlay.Visibility = [System.Windows.Visibility]::Collapsed
        $script:pinnedOrigUnderlay.Clip = $null

        if (-not $useVClip) {
            if ($null -ne $script:rootBorder.Clip) {
                $script:rootBorder.Clip = $null
            }
        } else {
            $script:rootBorder.Clip = [System.Windows.Media.RectangleGeometry]::new(
                [System.Windows.Rect]::new(0.0, $cTopDip, ($winWDip + 4.0), $cHeightDip)
            )
        }
        return
    }

    $clampedRatio = script:Clamp-SplitRatio $script:splitRatio $winWDip
    $script:splitRatio = $clampedRatio
    $splitXDip = [Math]::Round($winWDip * $clampedRatio, 2)
    $rightWidthDip = [Math]::Max(0.0, $winWDip - $splitXDip)

    $script:rootBorder.Clip = [System.Windows.Media.RectangleGeometry]::new(
        [System.Windows.Rect]::new($splitXDip, $cTopDip, $rightWidthDip, $cHeightDip)
    )

    $showPinnedUnderlay = ($script:isPinned -or (-not $script:isTracking))
    if ($showPinnedUnderlay) {
        $script:pinnedOrigUnderlay.Visibility = [System.Windows.Visibility]::Visible
        $script:pinnedOrigUnderlay.Clip = [System.Windows.Media.RectangleGeometry]::new(
            [System.Windows.Rect]::new(0.0, $cTopDip, [Math]::Max(0.0, $splitXDip), $cHeightDip)
        )
    } else {
        $script:pinnedOrigUnderlay.Visibility = [System.Windows.Visibility]::Collapsed
        $script:pinnedOrigUnderlay.Clip = $null
    }

    $script:splitSliderCanvas.Visibility = [System.Windows.Visibility]::Visible
    if ($useVClip) {
        $script:splitSliderCanvas.Clip = [System.Windows.Media.RectangleGeometry]::new(
            [System.Windows.Rect]::new(0.0, $cTopDip, ($winWDip + 4.0), $cHeightDip)
        )
    } else {
        $script:splitSliderCanvas.Clip = $null
    }

    $lineLeft = [Math]::Max(0.0, [Math]::Min(($winWDip - 2.0), ($splitXDip - 1.0)))
    $thumbLeft = [Math]::Max(0.0, [Math]::Min(($winWDip - 26.0), ($splitXDip - 13.0)))

    [System.Windows.Controls.Canvas]::SetLeft($script:splitLine, $lineLeft)
    [System.Windows.Controls.Canvas]::SetTop($script:splitLine, 0.0)
    $script:splitLine.Height = $winHDip

    [System.Windows.Controls.Canvas]::SetLeft($script:splitGrip, $thumbLeft)
    [System.Windows.Controls.Canvas]::SetTop($script:splitGrip, 0.0)
    $script:splitGrip.Height = $winHDip

    $visCenterY = $cTopDip + ($cHeightDip * 0.52)
    $pillTop = $visCenterY - 13.0
    $minPillTop = [Math]::Min(15.0, [Math]::Max(2.0, ($winHDip - 26.0) * 0.5))
    $maxPillTop = [Math]::Max($minPillTop, $winHDip - 26.0 - 15.0)
    $pillTop = [Math]::Max($minPillTop, [Math]::Min($maxPillTop, $pillTop))
    $script:splitHandlePill.Margin = [System.Windows.Thickness]::new(0.0, $pillTop, 0.0, 0.0)
}

function script:Set-SplitMode([bool]$enable) {
    $script:splitMode = $enable
    if (-not $enable) {
        $script:isDraggingSplit = $false
        try { $script:splitGrip.ReleaseMouseCapture() } catch {}
    }
    $script:btnOrig.Foreground = if ($script:splitMode) { script:Brush-Of '#7AB4FF' } else { script:Brush-Of '#666D7A' }
    script:Update-OverlayClip
}

function script:Sync-NativeTrackState([bool]$resetClipCache = $false) {
    if ($script:isHeadless) {
        return
    }
    $isVis = ($script:window.Visibility -eq [System.Windows.Visibility]::Visible)
    $loopEnabled = ($script:isTracking -and (-not $script:isPinned) -and ($script:popupHwnd -ne [IntPtr]::Zero))
    $loopPaused = (($null -ne $script:langPopup) -and $script:langPopup.IsOpen)
    [Win32.NativeClipPopup]::SetOverlayLoopState(
        $script:popupHwnd,
        $PID,
        $loopEnabled,
        $loopPaused,
        $isVis,
        $script:curPhysLeft,
        $script:curPhysTop,
        $script:curPhysW,
        $script:curPhysH,
        $resetClipCache
    )
}

function script:Sync-TimerInterval([long]$nowMs) {
    if ($null -eq $script:timer) { return }
    if ($script:isHeadless) {
        if ($script:timer.Interval.TotalMilliseconds -ne 35) {
            $script:timer.Interval = [TimeSpan]::FromMilliseconds(35)
        }
        return
    }
    $needFastUi = (($script:isTracking -and (-not $script:isPinned)) -or $script:isDraggingSplit)
    $targetMs = if ($needFastUi) { 12 } else { 35 }
    if ($script:timer.Interval.TotalMilliseconds -ne $targetMs) {
        $script:timer.Interval = [TimeSpan]::FromMilliseconds($targetMs)
    }
}

function script:Dismiss-Overlay {
    $script:autoHideAtMs = 0
    if ($null -ne $script:langPopup -and $script:langPopup.IsOpen) {
        $script:langPopup.IsOpen = $false
    }
    $script:isTracking = $false
    $script:isOffscreen = $false
    $script:hasVerticalClip = $false
    if (-not $script:isHeadless) {
        [Win32.NativeClipPopup]::SetOverlayLoopState($script:popupHwnd, $PID, $false, $false, $false, 0, 0, 0, 0, $true)
        [void][Win32.NativeClipPopup]::ConsumePendingUiFrame()
    }
    script:Set-StatusPill 'none' '' ''
    script:Set-SplitMode $false
    [Win32.NativeClipPopup]::ResetTracker()
    if ($script:window.Visibility -eq [System.Windows.Visibility]::Visible) {
        $script:window.Hide()
    }
    if ($null -ne $script:timer -and $script:timer.Interval.TotalMilliseconds -ne 35) {
        $script:timer.Interval = [TimeSpan]::FromMilliseconds(35)
    }
}

function script:Set-Pinned([bool]$pin) {
    $script:isPinned = $pin
    if ($script:isPinned) {
        if (-not $script:isHeadless) {
            $snap = [Win32.NativeClipPopup]::GetCurrentOverlayCoords()
            if ($null -ne $snap -and $snap.Valid) {
                $script:curPhysLeft = $snap.Left
                $script:curPhysTop  = $snap.Top
            }
        }
        script:Sync-NativeTrackState $true
        $script:autoHideAtMs = 0
        $script:hasVerticalClip = $false
        $script:pinnedOrigText.Text = $script:rawOriginalText
        $script:btnPin.Content = $script:lblPinned
        $script:btnPin.Foreground = script:Brush-Of '#7AB4FF'
        $script:rootBorder.BorderBrush = $script:indentGuide.BorderBrush
        script:Update-OverlayClip
        script:Sync-TimerInterval ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds())
    } else {
        $script:btnPin.Content = $script:lblPin
        $script:btnPin.Foreground = script:Brush-Of '#666D7A'
        $script:rootBorder.BorderBrush = [System.Windows.Media.Brushes]::Transparent
        if ([Win32.NativeClipPopup]::HasActiveTracker()) {
            $script:isTracking = $true
            $script:lastMotionMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
            if ((-not $script:isHeadless) -and ($script:popupHwnd -ne [IntPtr]::Zero)) {
                $wrNow = New-Object Win32.RECT
                if ([Win32.NativeClipPopup]::GetWindowRect($script:popupHwnd, [ref]$wrNow)) {
                    $script:curPhysLeft = $wrNow.Left
                    $script:curPhysTop  = $wrNow.Top
                    $script:curPhysW    = [Math]::Max(1, ($wrNow.Right - $wrNow.Left))
                    $script:curPhysH    = [Math]::Max(1, ($wrNow.Bottom - $wrNow.Top))
                }
            }
        }
        script:Update-OverlayClip
        script:Sync-NativeTrackState $true
        script:Sync-TimerInterval ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds())
    }
}

function script:Apply-UiStrings($ui, $targetLang = $null, $languages = $null) {
    if ($null -ne $targetLang -and ([string]$targetLang).Length -gt 0) {
        $script:currentTargetLang = [string]$targetLang
    }
    if ($null -ne $languages -and @($languages).Count -gt 0) {
        $script:languageCatalog = @($languages)
    }
    if ($null -eq $ui) { return }
    if ($ui.headerTitle)      { $script:headerTitle.Text    = [string]$ui.headerTitle }
    if ($ui.followAgLabel)    { $script:lblFollowAg         = [string]$ui.followAgLabel }
    if ($ui.searchingShort)   { $script:lblSearching        = [string]$ui.searchingShort }
    if ($ui.searchingBody)    { $script:lblSearchingBody    = [string]$ui.searchingBody }
    if ($ui.unmatchedBody)    { $script:lblUnmatched        = [string]$ui.unmatchedBody }
    if ($ui.pillUnmatched)    { $script:lblPillUnmatched    = [string]$ui.pillUnmatched }
    if ($ui.pillApiError)     { $script:lblPillApiError     = [string]$ui.pillApiError }
    if ($ui.pillFallback)     { $script:lblPillFallback     = [string]$ui.pillFallback }
    if ($ui.tipSplitSlider)   { $script:splitGrip.ToolTip   = [string]$ui.tipSplitSlider }
    if ($ui.translatingShort) { $script:lblTranslating      = [string]$ui.translatingShort }
    if ($ui.btnOrig)          {
        $script:btnOrig.Content  = [string]$ui.btnOrig
        $script:pinnedOrigHeader.Text = [string]$ui.btnOrig
    }
    if ($ui.btnCopy)          { $script:lblCopy             = [string]$ui.btnCopy }
    if ($ui.btnCopied)        { $script:lblCopied           = [string]$ui.btnCopied }
    if ($ui.btnPin)           { $script:lblPin              = [string]$ui.btnPin }
    if ($ui.btnPinned)        { $script:lblPinned           = [string]$ui.btnPinned }
    if ($ui.tipFontDown)      { $script:btnFontDown.ToolTip = [string]$ui.tipFontDown }
    if ($ui.tipFontUp)        { $script:btnFontUp.ToolTip   = [string]$ui.tipFontUp }
    if ($ui.tipOrig)          { $script:btnOrig.ToolTip     = [string]$ui.tipOrig }
    if ($ui.tipCopy)          { $script:btnCopy.ToolTip     = [string]$ui.tipCopy }
    if ($ui.tipPin)           { $script:btnPin.ToolTip      = [string]$ui.tipPin }
    if ($ui.tipLang)          { $script:btnLang.ToolTip     = [string]$ui.tipLang }
    if ($ui.tipClose)         { $script:btnClose.ToolTip    = [string]$ui.tipClose }
    $script:btnPin.Content = if ($script:isPinned) { $script:lblPinned } else { $script:lblPin }
    $script:translatedBlock.FlowDirection = if ([bool]$ui.rtl) {
        [System.Windows.FlowDirection]::RightToLeft
    } else {
        [System.Windows.FlowDirection]::LeftToRight
    }
}

function script:Select-TargetLanguage([string]$langCode) {
    if (-not $langCode) { return }
    $script:currentTargetLang = $langCode
    if ($null -ne $script:langPopup -and $script:langPopup.IsOpen) {
        $script:langPopup.IsOpen = $false
    }
    script:Emit-Json @{ type = 'set_target_lang'; targetLang = $langCode }
}

function script:New-LangMenuRow([string]$code, [string]$label, [bool]$isSelected) {
    $fgNormal   = if ($script:isDarkTheme) { '#C3C9D4' } else { '#2B313B' }
    $fgSelected = if ($script:isDarkTheme) { '#7AB4FF' } else { '#0B6BCB' }
    $bgSelected = if ($script:isDarkTheme) { '#2B3342' } else { '#EBF3FE' }
    $bgHover    = if ($script:isDarkTheme) { '#29303C' } else { '#F2F4F8' }

    $btn = [System.Windows.Controls.Button]::new()
    $btn.Tag = $code
    $btn.FocusVisualStyle = $null
    $btn.Cursor = [System.Windows.Input.Cursors]::Hand
    $btn.BorderThickness = [System.Windows.Thickness]::new(0)
    $btn.HorizontalContentAlignment = [System.Windows.HorizontalAlignment]::Stretch
    $btn.Padding = [System.Windows.Thickness]::new(8, 5, 8, 5)
    $btn.Margin  = [System.Windows.Thickness]::new(0, 1, 0, 1)
    $btn.FontFamily = $script:uiFontFamily
    $btn.FontSize = 12.5
    $btn.Background = if ($isSelected) { script:Brush-Of $bgSelected } else { [System.Windows.Media.Brushes]::Transparent }
    $btn.Foreground = script:Brush-Of $(if ($isSelected) { $fgSelected } else { $fgNormal })

    $row = [System.Windows.Controls.DockPanel]::new()
    $row.LastChildFill = $true

    $chk = [System.Windows.Controls.TextBlock]::new()
    $chk.Text = if ($isSelected) { '✓' } else { '' }
    $chk.Width = 16
    $chk.FontWeight = [System.Windows.FontWeights]::Bold
    $chk.Foreground = script:Brush-Of $fgSelected
    [System.Windows.Controls.DockPanel]::SetDock($chk, [System.Windows.Controls.Dock]::Left)
    [void]$row.Children.Add($chk)

    $txt = [System.Windows.Controls.TextBlock]::new()
    $txt.Text = $label
    $txt.TextTrimming = [System.Windows.TextTrimming]::CharacterEllipsis
    [void]$row.Children.Add($txt)

    $btn.Content = $row

    $hoverBrush = script:Brush-Of $bgHover
    $restBrush  = if ($isSelected) { script:Brush-Of $bgSelected } else { [System.Windows.Media.Brushes]::Transparent }

    $btn.Add_MouseEnter({
        param($sender, $ev)
        $sender.Background = $hoverBrush
    }.GetNewClosure())

    $btn.Add_MouseLeave({
        param($sender, $ev)
        $sender.Background = $restBrush
    }.GetNewClosure())

    $btn.Add_Click({
        param($sender, $ev)
        script:Select-TargetLanguage ([string]$sender.Tag)
    })

    return $btn
}

function script:Rebuild-LanguageMenu {
    $script:langItemsPanel.Children.Clear()
    $activeCode = if ($script:currentTargetLang) { [string]$script:currentTargetLang } else { 'auto' }
    $isAuto = ($activeCode -ieq 'auto')

    $autoBtn = script:New-LangMenuRow 'auto' $script:lblFollowAg $isAuto
    [void]$script:langItemsPanel.Children.Add($autoBtn)

    $sep = [System.Windows.Controls.Border]::new()
    $sep.Height = 1
    $sep.Margin = [System.Windows.Thickness]::new(6, 4, 6, 4)
    $sep.Background = $script:indentGuide.BorderBrush
    [void]$script:langItemsPanel.Children.Add($sep)

    $selectedRow = if ($isAuto) { $autoBtn } else { $null }
    foreach ($item in $script:languageCatalog) {
        $c = [string]$item.code
        if (-not $c) { continue }
        $native = [string]$item.nativeName
        $en = [string]$item.enName
        $disp = if ($native -and $en -and ($native -ne $en)) { "$native ($en)" } elseif ($native) { $native } else { $c }
        $sel = ($c -ieq $activeCode)
        $b = script:New-LangMenuRow $c $disp $sel
        if ($sel) { $selectedRow = $b }
        [void]$script:langItemsPanel.Children.Add($b)
    }

    if ($null -ne $selectedRow -and (-not $script:isHeadless)) {
        try { $selectedRow.BringIntoView() } catch {}
    }
}

function script:Get-TargetWindowScale {
    if ($script:popupHwnd -ne [IntPtr]::Zero) {
        $ws = [Win32.NativeClipPopup]::GetWindowDpiScale($script:popupHwnd)
        if ($ws -ge 0.75) {
            return $ws
        }
    }
    $source = [System.Windows.PresentationSource]::FromVisual($script:window)
    if ($null -ne $source -and $null -ne $source.CompositionTarget) {
        return [Math]::Max(1.0, [double]$source.CompositionTarget.TransformToDevice.M11)
    }
    return 1.0
}

function script:Try-PreShowThoughtOverlay {
    $wasPinnedVisible = ($script:isPinned -and ($script:window.Visibility -eq [System.Windows.Visibility]::Visible))
    if (-not $script:isHeadless) {
        [Win32.NativeClipPopup]::PauseOverlayLoop($true)
    }
    if ((-not $wasPinnedVisible) -and ($script:window.Visibility -eq [System.Windows.Visibility]::Visible)) {
        script:Dismiss-Overlay
        Start-Sleep -Milliseconds 16
    }

    $box = [Win32.NativeClipPopup]::LocateAndInitTracker($script:hasAnchorPt, $script:anchorPt.X, $script:anchorPt.Y)
    if ((-not $box.Found) -or (-not $box.LooksLikeThoughtBlock)) {
        if (-not $wasPinnedVisible) {
            $script:isTracking = $false
            [Win32.NativeClipPopup]::ResetTracker()
            script:Sync-NativeTrackState $true
        }
        return $false
    }

    if ($wasPinnedVisible) {
        script:Set-Pinned $false
        if (-not $script:isHeadless) {
            [Win32.NativeClipPopup]::PauseOverlayLoop($true)
        }
        if ($script:window.Visibility -eq [System.Windows.Visibility]::Visible) {
            $script:window.Hide()
            Start-Sleep -Milliseconds 16
            $box = [Win32.NativeClipPopup]::LocateAndInitTracker($script:hasAnchorPt, $script:anchorPt.X, $script:anchorPt.Y)
            if (-not $box.Found) {
                script:Sync-NativeTrackState $true
                return $false
            }
        }
    }

    $script:isOffscreen = $false
    $script:hasVerticalClip = $false

    $scaleX = [Math]::Max(1.0, [double]$box.DpiScaleX)
    $scaleY = [Math]::Max(1.0, [double]$box.DpiScaleY)
    script:Apply-ChameleonColors $box.BgR $box.BgG $box.BgB

    if ($script:popupHwnd -ne [IntPtr]::Zero) {
        if ($box.TargetHwnd -ne [IntPtr]::Zero) {
            $script:window.Topmost = [bool]$box.TargetIsTopmost
            try { $script:winHelper.Owner = $box.TargetHwnd } catch {}
        } else {
            try { $script:winHelper.Owner = [IntPtr]::Zero } catch {}
            $script:window.Topmost = $true
        }
    }

    $script:curPhysLeft = $box.Left
    $script:curPhysTop  = $box.Top
    $script:curPhysW    = $box.Width
    $script:curPhysH    = $box.Height
    $script:window.Width  = ($box.Width / $scaleX)
    $script:window.Height = ($box.Height / $scaleY)

    $script:btnCopy.Content = $script:lblCopy
    script:Set-StatusPill 'info' $script:lblSearching ''
    $script:translatedBlock.Text = $script:lblSearchingBody
    $script:rawOriginalText = ''
    $script:pinnedOrigText.Text = ''
    $script:bodyScroller.ScrollToTop()

    $script:isTracking = [Win32.NativeClipPopup]::HasActiveTracker()
    $script:lastMotionMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
    $script:splitRatio = 0.0
    script:Set-SplitMode $true

    [void][Win32.NativeClipPopup]::WasEscapePressed()
    if ($script:popupHwnd -ne [IntPtr]::Zero -and $script:curPhysW -gt 0) {
        [Win32.NativeClipPopup]::PrepareOverlayPhysical($script:popupHwnd, $script:curPhysLeft, $script:curPhysTop, $script:curPhysW, $script:curPhysH)
    }
    $script:window.Show()
    if ($script:popupHwnd -ne [IntPtr]::Zero -and $script:curPhysW -gt 0) {
        [Win32.NativeClipPopup]::ShowOverlayPhysical($script:popupHwnd, $script:curPhysLeft, $script:curPhysTop, $script:curPhysW, $script:curPhysH)
    }
    script:Sync-NativeTrackState $true
    script:Sync-TimerInterval $script:lastMotionMs
    return $true
}

function script:Cover-ThoughtBox {
    if (-not $script:isHeadless) {
        [Win32.NativeClipPopup]::PauseOverlayLoop($true)
    }
    $script:isOffscreen = $false
    $script:hasVerticalClip = $false
    if ($script:isPinned) {
        script:Set-Pinned $false
        if (-not $script:isHeadless) {
            [Win32.NativeClipPopup]::PauseOverlayLoop($true)
        }
    }

    if ($script:window.Visibility -eq [System.Windows.Visibility]::Visible) {
        $script:window.Hide()
        Start-Sleep -Milliseconds 18
    }

    $box = [Win32.NativeClipPopup]::LocateAndInitTracker($script:hasAnchorPt, $script:anchorPt.X, $script:anchorPt.Y)
    $scaleX = [Math]::Max(1.0, [double]$box.DpiScaleX)
    $scaleY = [Math]::Max(1.0, [double]$box.DpiScaleY)
    script:Apply-ChameleonColors $box.BgR $box.BgG $box.BgB

    if ($script:popupHwnd -ne [IntPtr]::Zero) {
        if ($box.TargetHwnd -ne [IntPtr]::Zero) {
            $script:window.Topmost = [bool]$box.TargetIsTopmost
            try { $script:winHelper.Owner = $box.TargetHwnd } catch {}
        } else {
            try { $script:winHelper.Owner = [IntPtr]::Zero } catch {}
            $script:window.Topmost = $true
        }
    }

    if ($box.Found) {
        $script:curPhysLeft = $box.Left
        $script:curPhysTop  = $box.Top
        $script:curPhysW    = $box.Width
        $script:curPhysH    = $box.Height
        $script:window.Width  = ($box.Width / $scaleX)
        $script:window.Height = ($box.Height / $scaleY)

        $script:isTracking = [Win32.NativeClipPopup]::HasActiveTracker()
        $script:lastMotionMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
        script:Update-OverlayClip
        script:Sync-TimerInterval $script:lastMotionMs
        return
    }

    $script:isTracking = $false
    $pt = if ($script:hasAnchorPt) { $script:anchorPt } else { [System.Windows.Forms.Cursor]::Position }
    $screen = [System.Windows.Forms.Screen]::FromPoint($pt)
    $wa = $screen.WorkingArea
    $physW = [int](760 * $scaleX)
    $physH = [int](240 * $scaleY)
    $physX = $pt.X - [int](140 * $scaleX)
    $physY = $pt.Y - [int](50 * $scaleY)
    if ($physX + $physW -gt $wa.Right)  { $physX = [Math]::Max($wa.Left + 8, $wa.Right - $physW - 12) }
    if ($physY + $physH -gt $wa.Bottom) { $physY = [Math]::Max($wa.Top + 8, $wa.Bottom - $physH - 16) }
    if ($physX -lt $wa.Left) { $physX = $wa.Left + 8 }
    if ($physY -lt $wa.Top)  { $physY = $wa.Top + 8 }

    $script:curPhysW = $physW
    $script:curPhysH = $physH
    $script:curPhysLeft = $physX
    $script:curPhysTop  = $physY
    $script:window.Width  = 760
    $script:window.Height = 240
    script:Update-OverlayClip
    script:Sync-TimerInterval ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds())
}

function script:Drain-NativeTrackUi([long]$nowMs) {
    if ($script:isHeadless) {
        return
    }
    if ($null -ne $script:langPopup -and $script:langPopup.IsOpen) {
        if ([Win32.NativeClipPopup]::WasEscapePressed()) {
            $script:langPopup.IsOpen = $false
        }
        return
    }

    if ((-not $script:isTracking) -or $script:isPinned) {
        if ((-not $script:isPinned) -and ($script:window.Visibility -eq [System.Windows.Visibility]::Visible)) {
            if ([Win32.NativeClipPopup]::IsAntigravityForeground($PID) -and [Win32.NativeClipPopup]::WasEscapePressed()) {
                script:Dismiss-Overlay
                return
            }
        }
        script:Sync-TimerInterval $nowMs
        return
    }

    $coords = [Win32.NativeClipPopup]::GetCurrentOverlayCoords()
    if ($null -ne $coords -and $coords.Valid) {
        $script:curPhysLeft = $coords.Left
        $script:curPhysTop  = $coords.Top
        if ($coords.Width -gt 0)  { $script:curPhysW = $coords.Width }
        if ($coords.Height -gt 0) { $script:curPhysH = $coords.Height }
        if ($coords.LastMotionMs -gt $script:lastMotionMs) {
            $script:lastMotionMs = $coords.LastMotionMs
        }
    }

    $pf = [Win32.NativeClipPopup]::ConsumePendingUiFrame()
    if ($null -ne $pf -and $pf.ActionKind -ne 0) {
        if ($pf.ActionKind -eq 1) {
            script:Dismiss-Overlay
            return
        } elseif ($pf.ActionKind -eq 4) {
            if ($script:window.Visibility -eq [System.Windows.Visibility]::Visible) {
                $script:window.Hide()
            }
            $script:isOffscreen = $true
            [Win32.NativeClipPopup]::ConfirmUiHidden()
        } elseif ($pf.ActionKind -eq 2) {
            $script:curPhysLeft = $pf.BoxLeft
            $script:curPhysTop  = $pf.BoxTop
            $script:curPhysW    = $pf.BoxWidth
            $script:curPhysH    = $pf.BoxHeight
            $curScale = [Math]::Max(1.0, (script:Get-TargetWindowScale))
            $needVClip = (-not ($pf.ClipTopPx -le 0 -and $pf.ClipBotPx -ge $pf.BoxHeight))
            $script:hasVerticalClip = $needVClip
            $script:curClipTopDip = if ($needVClip) { $pf.ClipTopPx / $curScale } else { 0.0 }
            $script:curClipHeightDip = if ($needVClip) { [Math]::Max(0.0, ($pf.ClipBotPx - $pf.ClipTopPx) / $curScale) } else { 0.0 }
            $script:isOffscreen = $false
            script:Update-OverlayClip
            if ($script:popupHwnd -ne [IntPtr]::Zero -and $pf.BoxWidth -gt 0) {
                [Win32.NativeClipPopup]::PrepareOverlayPhysical($script:popupHwnd, $pf.BoxLeft, $pf.BoxTop, $pf.BoxWidth, $pf.BoxHeight)
            }
            if ($script:window.Visibility -ne [System.Windows.Visibility]::Visible) {
                $script:window.Show()
            }
            if ($script:popupHwnd -ne [IntPtr]::Zero -and $pf.BoxWidth -gt 0) {
                [Win32.NativeClipPopup]::ShowOverlayPhysical($script:popupHwnd, $pf.BoxLeft, $pf.BoxTop, $pf.BoxWidth, $pf.BoxHeight)
            }
            [Win32.NativeClipPopup]::ConfirmUiShown($pf.BoxLeft, $pf.BoxTop, $pf.BoxWidth, $pf.BoxHeight, $pf.ClipTopPx, $pf.ClipBotPx)
            $script:lastMotionMs = $nowMs
        } elseif ($pf.ActionKind -eq 3) {
            $curScale = [Math]::Max(1.0, (script:Get-TargetWindowScale))
            $needVClip = (-not ($pf.ClipTopPx -le 0 -and $pf.ClipBotPx -ge $pf.BoxHeight))
            $newCTopDip = if ($needVClip) { $pf.ClipTopPx / $curScale } else { 0.0 }
            $newCHeightDip = if ($needVClip) { [Math]::Max(0.0, ($pf.ClipBotPx - $pf.ClipTopPx) / $curScale) } else { 0.0 }
            if (($needVClip -ne $script:hasVerticalClip) -or
                ([Math]::Abs($newCTopDip - $script:curClipTopDip) -gt 0.2) -or
                ([Math]::Abs($newCHeightDip - $script:curClipHeightDip) -gt 0.2)) {
                $script:hasVerticalClip = $needVClip
                $script:curClipTopDip = $newCTopDip
                $script:curClipHeightDip = $newCHeightDip
                script:Update-OverlayClip
            }
        }
    }

    script:Sync-TimerInterval $nowMs
}

$script:headerBar.Add_MouseLeftButtonDown({
    param($s, $e)
    $src = $e.OriginalSource
    $inButton = $false
    $walk = $src -as [System.Windows.DependencyObject]
    while ($null -ne $walk) {
        if ($walk -is [System.Windows.Controls.Button]) { $inButton = $true; break }
        $walk = [System.Windows.Media.VisualTreeHelper]::GetParent($walk)
    }
    if ((-not $inButton) -and $e.ButtonState -eq [System.Windows.Input.MouseButtonState]::Pressed) {
        if ($script:langPopup.IsOpen) { $script:langPopup.IsOpen = $false }
        if (-not $script:isHeadless) {
            [Win32.NativeClipPopup]::PauseOverlayLoop($true)
        }
        $startL = $script:window.Left
        $startT = $script:window.Top
        try { $script:window.DragMove() } catch {}
        if (([Math]::Abs($script:window.Left - $startL) + [Math]::Abs($script:window.Top - $startT)) -gt 6) {
            script:Set-Pinned $true
        } elseif (-not $script:isHeadless) {
            [Win32.NativeClipPopup]::PauseOverlayLoop($false)
        }
    }
})

$script:btnFontDown.Add_Click({ script:Set-BodyFontSize ($script:fontSize - 1.0) })
$script:btnFontUp.Add_Click({ script:Set-BodyFontSize ($script:fontSize + 1.0) })

$script:langScroller.Add_PreviewMouseWheel({
    param($s, $e)
    if ($script:langScroller.ScrollableHeight -gt 0.5) {
        $nextOff = [Math]::Max(0.0, [Math]::Min($script:langScroller.ScrollableHeight, $script:langScroller.VerticalOffset - ($e.Delta * 0.45)))
        $script:langScroller.ScrollToVerticalOffset($nextOff)
    }
    $e.Handled = $true
})

$script:window.Add_PreviewMouseWheel({
    param($s, $e)
    if ($script:langPopup.IsOpen) {
        return
    }
    if (([System.Windows.Input.Keyboard]::Modifiers -band [System.Windows.Input.ModifierKeys]::Control) -ne 0) {
        if ($e.Delta -gt 0) { script:Set-BodyFontSize ($script:fontSize + 1.0) }
        elseif ($e.Delta -lt 0) { script:Set-BodyFontSize ($script:fontSize - 1.0) }
        $e.Handled = $true
        return
    }
    if ($script:pinnedOrigUnderlay.Visibility -eq [System.Windows.Visibility]::Visible -and $script:pinnedOrigUnderlay.IsMouseOver) {
        if ($script:pinnedOrigScroller.ScrollableHeight -gt 0.5) {
            $nextOrigOff = [Math]::Max(0.0, [Math]::Min($script:pinnedOrigScroller.ScrollableHeight, $script:pinnedOrigScroller.VerticalOffset - ($e.Delta * 0.45)))
            $script:pinnedOrigScroller.ScrollToVerticalOffset($nextOrigOff)
        }
        $e.Handled = $true
        return
    }
    if ($script:bodyScroller.ScrollableHeight -gt 0.5) {
        $nextOff = [Math]::Max(0.0, [Math]::Min($script:bodyScroller.ScrollableHeight, $script:bodyScroller.VerticalOffset - ($e.Delta * 0.45)))
        $script:bodyScroller.ScrollToVerticalOffset($nextOff)
    }
    $e.Handled = $true
})

$script:btnClose.Add_Click({ script:Dismiss-Overlay })

$script:btnPin.Add_Click({
    script:Set-Pinned (-not $script:isPinned)
})

$script:btnLang.Add_Click({
    $nowClickMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
    if ($script:langPopup.IsOpen) {
        $script:langPopup.IsOpen = $false
        return
    }
    if (($nowClickMs - $script:langPopupClosedAtMs) -lt 200) {
        return
    }
    script:Rebuild-LanguageMenu
    try { [void]$script:window.Activate() } catch {}
    $script:btnLang.Foreground = script:Brush-Of '#7AB4FF'
    [void][Win32.NativeClipPopup]::WasEscapePressed()
    if (-not $script:isHeadless) {
        [Win32.NativeClipPopup]::PauseOverlayLoop($true)
    }
    $script:langPopup.IsOpen = $true
})

$script:langPopup.Add_Closed({
    $script:langPopupClosedAtMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
    $script:btnLang.Foreground = script:Brush-Of '#666D7A'
    if (-not $script:isHeadless) {
        [Win32.NativeClipPopup]::PauseOverlayLoop($false)
    }
})

$script:btnOrig.Add_Click({
    $nextSplit = (-not $script:splitMode)
    if ($nextSplit) {
        $script:splitRatio = 0.0
    }
    script:Set-SplitMode $nextSplit
})

$script:splitGrip.Add_MouseLeftButtonDown({
    param($s, $e)
    $nowClick = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
    if (($nowClick - $script:lastSplitClickMs) -lt 320) {
        $script:lastSplitClickMs = 0
        $script:isDraggingSplit = $false
        try { $script:splitGrip.ReleaseMouseCapture() } catch {}
        $script:splitRatio = if ($script:splitRatio -gt 0.02) { 0.0 } else { 0.38 }
        script:Update-OverlayClip
        $e.Handled = $true
        return
    }
    $script:lastSplitClickMs = $nowClick
    $script:isDraggingSplit = $true
    try { [void]$script:splitGrip.CaptureMouse() } catch {}
    script:Sync-TimerInterval $nowClick
    $e.Handled = $true
})

$script:splitGrip.Add_MouseMove({
    param($s, $e)
    if (-not $script:isDraggingSplit) { return }
    if ($e.LeftButton -ne [System.Windows.Input.MouseButtonState]::Pressed) {
        $script:isDraggingSplit = $false
        try { $script:splitGrip.ReleaseMouseCapture() } catch {}
        return
    }
    $pt = $e.GetPosition($script:outerOverlayGrid)
    $winWDip = if ($script:window.Width -gt 40) { [double]$script:window.Width } else { 780.0 }
    $rawRatio = $pt.X / [Math]::Max(100.0, $winWDip)
    $script:splitRatio = script:Clamp-SplitRatio $rawRatio $winWDip
    script:Update-OverlayClip
    $e.Handled = $true
})

$script:splitGrip.Add_MouseLeftButtonUp({
    param($s, $e)
    if ($script:isDraggingSplit) {
        $script:isDraggingSplit = $false
        try { $script:splitGrip.ReleaseMouseCapture() } catch {}
        $e.Handled = $true
    }
})

$script:splitGrip.Add_LostMouseCapture({
    $script:isDraggingSplit = $false
})

$script:btnCopy.Add_Click({
    if ($script:translatedBlock.Text) {
        $script:ignoreUntilMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() + 900
        try {
            [System.Windows.Forms.Clipboard]::SetText($script:translatedBlock.Text)
            $script:lastSeq = [Win32.NativeClipPopup]::GetClipboardSequenceNumber()
            $script:btnCopy.Content = $script:lblCopied
        } catch {}
    }
})

$script:window.Add_Deactivated({
    if ($script:langPopup.IsOpen) {
        return
    }
    if ((-not $script:isPinned) -and (-not $script:isTracking)) {
        script:Dismiss-Overlay
    }
})

$script:window.Add_PreviewKeyDown({
    param($s, $e)
    if ($e.Key -eq [System.Windows.Input.Key]::Escape) {
        if ($script:langPopup.IsOpen) {
            $script:langPopup.IsOpen = $false
            $e.Handled = $true
            return
        }
        script:Dismiss-Overlay
        $e.Handled = $true
    }
})

function script:Handle-Command($msg) {
    $cmd = [string]$msg.cmd
    if ($cmd -eq 'ping') {
        script:Emit-Json @{ type = 'pong' }
        return
    }
    if ($cmd -eq 'selftest_tracker') {
        $resStr = [Win32.NativeClipPopup]::SelfTestTracker()
        script:Emit-Json @{ type = 'selftest_result'; ok = ($resStr -eq 'OK'); detail = $resStr }
        return
    }
    if ($cmd -eq 'selftest_classifier') {
        $resStr = [Win32.NativeClipPopup]::SelfTestClassifier()
        script:Emit-Json @{ type = 'selftest_classifier_result'; ok = ($resStr -eq 'OK'); detail = $resStr }
        return
    }
    if ($cmd -eq 'selftest_vsync') {
        $hz = [Win32.NativeClipPopup]::GetMonitorRefreshHz([IntPtr]::Zero)
        $resStr = [Win32.NativeClipPopup]::SelfTestVsync((-not $script:isHeadless))
        $aliveAfter = [Win32.NativeClipPopup]::IsNativeTrackThreadAlive()
        $stoppedClean = if ($script:isHeadless) { (-not $aliveAfter) } else { $aliveAfter }
        script:Emit-Json @{
            type = 'selftest_vsync_result'
            ok = ($resStr -eq 'OK')
            detail = $resStr
            monitorHz = $hz
            trackerOk = ($resStr -eq 'OK')
            threadStoppedClean = [bool]$stoppedClean
            highResReleased = (-not [Win32.NativeClipPopup]::IsHighResTimerActive())
        }
        return
    }
    if ($cmd -eq 'selftest_ui') {
        script:Rebuild-LanguageMenu
        $hasArrow = $script:headerTitle.Text.Contains('▾')
        $itemCount = $script:langItemsPanel.Children.Count
        if ($null -ne $msg.selectLang) {
            script:Select-TargetLanguage ([string]$msg.selectLang)
        }
        script:Emit-Json @{
            type = 'selftest_ui_result'
            ok = ((-not $hasArrow) -and ($null -ne $script:btnLang) -and ($itemCount -ge 6))
            headerTitle = $script:headerTitle.Text
            tipLang = [string]$script:btnLang.ToolTip
            tipClose = [string]$script:btnClose.ToolTip
            lblSearching = $script:lblSearching
            lblSearchingBody = $script:lblSearchingBody
            lblUnmatched = $script:lblUnmatched
            lblPillUnmatched = $script:lblPillUnmatched
            lblPillApiError = $script:lblPillApiError
            lblPillFallback = $script:lblPillFallback
            tipSplitSlider = [string]$script:splitGrip.ToolTip
            menuItems = $itemCount
        }
        return
    }
    if ($cmd -eq 'selftest_split') {
        $script:window.Width = 780.0
        $script:window.Height = 250.0
        $script:rawOriginalText = 'Evaluating mutex lease and concurrent session state.'
        $script:pinnedOrigText.Text = $script:rawOriginalText
        $script:isPinned = $false
        $script:isTracking = $true
        $script:hasVerticalClip = $false
        $script:splitRatio = 0.36
        script:Set-SplitMode $true

        $liveSliderVis = ($script:splitSliderCanvas.Visibility -eq [System.Windows.Visibility]::Visible)
        $liveUnderlayCol = ($script:pinnedOrigUnderlay.Visibility -eq [System.Windows.Visibility]::Collapsed)
        $liveClipX = if ($null -ne $script:rootBorder.Clip) { [double]$script:rootBorder.Clip.Rect.X } else { -1.0 }

        # Full left edge 0.0 (0% wipe -> 100% translated cover, zero English peeking out on left, handle clamped >= 0)
        $script:splitRatio = script:Clamp-SplitRatio -0.05 780.0
        script:Update-OverlayClip
        $leftZeroClipX = if ($null -ne $script:rootBorder.Clip) { [double]$script:rootBorder.Clip.Rect.X } else { -1.0 }
        $leftZeroClipW = if ($null -ne $script:rootBorder.Clip) { [double]$script:rootBorder.Clip.Rect.Width } else { -1.0 }
        $leftZeroLineX = [double][System.Windows.Controls.Canvas]::GetLeft($script:splitLine)
        $leftZeroThumbX = [double][System.Windows.Controls.Canvas]::GetLeft($script:splitGrip)

        # Drag to 0.60
        $script:splitRatio = script:Clamp-SplitRatio 0.60 780.0
        script:Update-OverlayClip
        $dragClipX = if ($null -ne $script:rootBorder.Clip) { [double]$script:rootBorder.Clip.Rect.X } else { -1.0 }

        # Full right edge 1.0 (100% wipe -> 0px translated width, 100% underlying English visible, toolbar unclipped!)
        $script:splitRatio = script:Clamp-SplitRatio 1.05 780.0
        script:Update-OverlayClip
        $rightFullClipX = if ($null -ne $script:rootBorder.Clip) { [double]$script:rootBorder.Clip.Rect.X } else { -1.0 }
        $rightFullClipW = if ($null -ne $script:rootBorder.Clip) { [double]$script:rootBorder.Clip.Rect.Width } else { -1.0 }
        $rightFullLineX = [double][System.Windows.Controls.Canvas]::GetLeft($script:splitLine)
        $rightFullThumbX = [double][System.Windows.Controls.Canvas]::GetLeft($script:splitGrip)
        $toolbarUnclippedAtFullRight = (
            ($script:floatingToolbarBorder.Visibility -eq [System.Windows.Visibility]::Visible) -and
            ($null -eq $script:floatingToolbarBorder.Clip)
        )

        # Pinned fallback underlay check
        $script:splitRatio = 0.40
        $script:isPinned = $true
        script:Update-OverlayClip
        $pinUnderlayVis = ($script:pinnedOrigUnderlay.Visibility -eq [System.Windows.Visibility]::Visible)
        $pinUnderlayW = if ($null -ne $script:pinnedOrigUnderlay.Clip) { [double]$script:pinnedOrigUnderlay.Clip.Rect.Width } else { -1.0 }
        $pinUnderlayTextOk = ($script:pinnedOrigText.Text -eq $script:rawOriginalText)

        # Vertical scroll-clip composition check (FloatingToolbarBorder clipped vertically ONLY, X stays 0.0)
        $script:isPinned = $false
        $script:hasVerticalClip = $true
        $script:curClipTopDip = 42.0
        $script:curClipHeightDip = 160.0
        script:Update-OverlayClip
        $vClipRootY = if ($null -ne $script:rootBorder.Clip) { [double]$script:rootBorder.Clip.Rect.Y } else { -1.0 }
        $vClipSliderY = if ($null -ne $script:splitSliderCanvas.Clip) { [double]$script:splitSliderCanvas.Clip.Rect.Y } else { -1.0 }
        $vClipToolbarX = if ($null -ne $script:floatingToolbarBorder.Clip) { [double]$script:floatingToolbarBorder.Clip.Rect.X } else { -1.0 }
        $vClipToolbarY = if ($null -ne $script:floatingToolbarBorder.Clip) { [double]$script:floatingToolbarBorder.Clip.Rect.Y } else { -1.0 }

        # Verify toolbar buttons have FocusVisualStyle = null (no dotted Win32 focus rectangle)
        $focusVisualClean = (($null -eq $script:btnOrig.FocusVisualStyle) -and ($null -eq $script:btnClose.FocusVisualStyle))

        # Toggle OFF check
        $script:hasVerticalClip = $false
        $script:isTracking = $false
        script:Set-SplitMode $false
        $offClean = (
            ($script:splitSliderCanvas.Visibility -eq [System.Windows.Visibility]::Collapsed) -and
            ($null -eq $script:rootBorder.Clip) -and
            ($null -eq $script:floatingToolbarBorder.Clip)
        )

        # Restore default-on far-left (0.0) state
        $script:splitRatio = 0.0
        script:Set-SplitMode $true
        $defaultRestored = ($script:splitMode -and ($script:splitRatio -eq 0.0) -and ($script:splitSliderCanvas.Visibility -eq [System.Windows.Visibility]::Visible))

        $allOk = (
            $focusVisualClean -and
            $liveSliderVis -and
            $liveUnderlayCol -and
            ([Math]::Abs($liveClipX - 280.8) -lt 0.5) -and
            ($leftZeroClipX -eq 0.0) -and
            ([Math]::Abs($leftZeroClipW - 780.0) -lt 0.5) -and
            ($leftZeroLineX -eq 0.0) -and
            ($leftZeroThumbX -eq 0.0) -and
            ([Math]::Abs($dragClipX - 468.0) -lt 0.5) -and
            ([Math]::Abs($rightFullClipX - 780.0) -lt 0.5) -and
            ($rightFullClipW -eq 0.0) -and
            ([Math]::Abs($rightFullLineX - 778.0) -lt 0.5) -and
            ([Math]::Abs($rightFullThumbX - 754.0) -lt 0.5) -and
            $toolbarUnclippedAtFullRight -and
            $pinUnderlayVis -and
            $pinUnderlayTextOk -and
            ([Math]::Abs($pinUnderlayW - 312.0) -lt 0.5) -and
            ([Math]::Abs($vClipRootY - 42.0) -lt 0.2) -and
            ([Math]::Abs($vClipSliderY - 42.0) -lt 0.2) -and
            ($vClipToolbarX -eq 0.0) -and
            ([Math]::Abs($vClipToolbarY - 41.0) -lt 0.2) -and
            $offClean -and
            $defaultRestored
        )
        script:Emit-Json @{
            type = 'selftest_split_result'
            ok = $allOk
            focusVisualClean = $focusVisualClean
            defaultRestored = $defaultRestored
            liveClipX = $liveClipX
            leftZeroClipX = $leftZeroClipX
            leftZeroClipW = $leftZeroClipW
            leftZeroThumbX = $leftZeroThumbX
            dragClipX = $dragClipX
            rightFullClipX = $rightFullClipX
            rightFullClipW = $rightFullClipW
            rightFullThumbX = $rightFullThumbX
            toolbarUnclippedAtFullRight = $toolbarUnclippedAtFullRight
            pinUnderlayW = $pinUnderlayW
            vClipSliderY = $vClipSliderY
            vClipToolbarX = $vClipToolbarX
        }
        return
    }
    if ($cmd -eq 'quit') {
        script:Dismiss-Overlay
        [void][Win32.NativeClipPopup]::StopNativeTrackThread()
        $script:app.Shutdown()
        return
    }
    if ($cmd -eq 'hide') {
        script:Dismiss-Overlay
        return
    }
    if ($cmd -eq 'set_ui') {
        script:Apply-UiStrings $msg.ui $msg.targetLang $msg.languages
        $script:btnCopy.Content = $script:lblCopy
        return
    }
    if ($cmd -eq 'not_matched') {
        if ($null -ne $msg.ui -or $null -ne $msg.targetLang -or $null -ne $msg.languages) {
            script:Apply-UiStrings $msg.ui $msg.targetLang $msg.languages
        }
        $script:splitRatio = 0.0
        script:Set-SplitMode $true
        $script:btnCopy.Content = $script:lblCopy
        $script:translatedBlock.Text = if ($msg.text) { [string]$msg.text } else { $script:lblUnmatched }
        script:Set-StatusPill 'warn' $script:lblPillUnmatched $script:translatedBlock.Text
        $script:rawOriginalText = ''
        $script:pinnedOrigText.Text = ''
        if ($script:isHeadless) {
            script:Emit-Json @{
                type = 'rendered'
                cmd = 'not_matched'
                text = $script:translatedBlock.Text
                pillVisible = ($script:statusPillBorder.Visibility -eq [System.Windows.Visibility]::Visible)
                pillKind = $script:pillKind
                pillText = [string]$script:statusPillText.Text
                pillTip = [string]$script:statusPillBorder.ToolTip
                splitMode = [bool]$script:splitMode
                splitRatio = [double]$script:splitRatio
            }
            return
        }
        if (($script:window.Visibility -eq [System.Windows.Visibility]::Visible) -and (-not $script:isPinned)) {
            $script:autoHideAtMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() + 2200
        }
        return
    }
    if ($cmd -eq 'show' -or $cmd -eq 'update') {
        $script:autoHideAtMs = 0
        if ($null -ne $msg.ui -or $null -ne $msg.targetLang -or $null -ne $msg.languages) {
            script:Apply-UiStrings $msg.ui $msg.targetLang $msg.languages
        }
        if ($cmd -eq 'show' -and (-not [bool]$msg.reusePosition)) {
            $script:splitRatio = 0.0
            script:Set-SplitMode $true
        }
        $script:btnCopy.Content = $script:lblCopy
        if ($cmd -eq 'show') {
            script:Set-StatusPill 'info' $script:lblTranslating ''
        } else {
            if ([bool]$msg.isError) {
                $errTip = if ($msg.error) { [string]$msg.error } elseif ($msg.warning) { [string]$msg.warning } elseif ($msg.text) { [string]$msg.text } else { '' }
                script:Set-StatusPill 'error' $script:lblPillApiError $errTip
            } elseif ([bool]$msg.isFallback) {
                $fbTip = if ($msg.warning) { [string]$msg.warning } else { '' }
                script:Set-StatusPill 'warn' $script:lblPillFallback $fbTip
            } else {
                script:Set-StatusPill 'none' '' ''
            }
        }
        if ($null -ne $msg.text) {
            $script:translatedBlock.Text = [string]$msg.text
        }
        if ($null -ne $msg.original) {
            $script:rawOriginalText = [string]$msg.original
            $script:pinnedOrigText.Text = $script:rawOriginalText
            if ($script:splitMode) {
                script:Update-OverlayClip
            }
        }
        if ($script:isHeadless) {
            script:Emit-Json @{
                type = 'rendered'
                cmd = $cmd
                text = $script:translatedBlock.Text
                pillVisible = ($script:statusPillBorder.Visibility -eq [System.Windows.Visibility]::Visible)
                pillKind = $script:pillKind
                pillText = [string]$script:statusPillText.Text
                pillTip = [string]$script:statusPillBorder.ToolTip
                splitMode = [bool]$script:splitMode
                splitRatio = [double]$script:splitRatio
            }
            return
        }
        $alreadyShowing = ($script:window.Visibility -eq [System.Windows.Visibility]::Visible)
        if ($cmd -eq 'show' -and [bool]$msg.reusePosition -and ($alreadyShowing -or $script:isOffscreen)) {
            $script:bodyScroller.ScrollToTop()
            return
        }
        if ($cmd -eq 'show') {
            $script:bodyScroller.ScrollToTop()
            script:Cover-ThoughtBox
            [void][Win32.NativeClipPopup]::WasEscapePressed()
            if ($script:popupHwnd -ne [IntPtr]::Zero -and $script:curPhysW -gt 0) {
                [Win32.NativeClipPopup]::PrepareOverlayPhysical($script:popupHwnd, $script:curPhysLeft, $script:curPhysTop, $script:curPhysW, $script:curPhysH)
            }
            $script:window.Show()
            if ($script:popupHwnd -ne [IntPtr]::Zero -and $script:curPhysW -gt 0) {
                [Win32.NativeClipPopup]::ShowOverlayPhysical($script:popupHwnd, $script:curPhysLeft, $script:curPhysTop, $script:curPhysW, $script:curPhysH)
            }
            script:Sync-NativeTrackState $true
            script:Sync-TimerInterval ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds())
        } elseif (($script:window.Visibility -ne [System.Windows.Visibility]::Visible) -and (-not $script:isOffscreen)) {
            script:Cover-ThoughtBox
            [void][Win32.NativeClipPopup]::WasEscapePressed()
            if ($script:popupHwnd -ne [IntPtr]::Zero -and $script:curPhysW -gt 0) {
                [Win32.NativeClipPopup]::PrepareOverlayPhysical($script:popupHwnd, $script:curPhysLeft, $script:curPhysTop, $script:curPhysW, $script:curPhysH)
            }
            $script:window.Show()
            if ($script:popupHwnd -ne [IntPtr]::Zero -and $script:curPhysW -gt 0) {
                [Win32.NativeClipPopup]::ShowOverlayPhysical($script:popupHwnd, $script:curPhysLeft, $script:curPhysTop, $script:curPhysW, $script:curPhysH)
            }
            script:Sync-NativeTrackState $true
            script:Sync-TimerInterval ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds())
        }
    }
}

$script:app.Add_Exit({
    [void][Win32.NativeClipPopup]::StopNativeTrackThread()
})

if (-not $script:isHeadless) {
    [Win32.NativeClipPopup]::StartNativeTrackThread()
}
[Win32.NativeClipPopup]::StartStdinReader()

$script:timer = [System.Windows.Threading.DispatcherTimer]::new([System.Windows.Threading.DispatcherPriority]::Render)
$script:timer.Interval = [TimeSpan]::FromMilliseconds(35)
$script:timer.Add_Tick({
    $nowMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()

    while ($true) {
        $line = [Win32.NativeClipPopup]::TryDequeueLine()
        if ($null -eq $line) { break }
        $trimmed = $line.Trim()
        if ($trimmed.Length -gt 0) {
            try {
                $parsed = $trimmed | ConvertFrom-Json
                script:Handle-Command $parsed
            } catch {
                [Console]::Error.WriteLine($_.Exception.Message)
            }
        }
    }

    if ([Win32.NativeClipPopup]::IsEof) {
        script:Dismiss-Overlay
        [void][Win32.NativeClipPopup]::StopNativeTrackThread()
        $script:app.Shutdown()
        return
    }

    if ($script:autoHideAtMs -gt 0 -and $nowMs -ge $script:autoHideAtMs) {
        if ($script:isPinned) {
            $script:autoHideAtMs = 0
        } elseif ($script:window.IsMouseOver -or ($null -ne $script:langPopup -and $script:langPopup.IsOpen)) {
            $script:autoHideAtMs = $nowMs + 1000
        } else {
            $script:autoHideAtMs = 0
            script:Dismiss-Overlay
        }
    }

    script:Drain-NativeTrackUi $nowMs

    if ((-not $script:isHeadless) -and (($nowMs - $script:lastClipCheckMs) -ge 35)) {
        $script:lastClipCheckMs = $nowMs
        $seq = [Win32.NativeClipPopup]::GetClipboardSequenceNumber()
        if ($seq -ne $script:lastSeq) {
            $script:lastSeq = $seq
            # ONLY read clipboard when the user's active foreground window IS Antigravity!
            if ($nowMs -gt $script:ignoreUntilMs -and [Win32.NativeClipPopup]::IsAntigravityClipboardSource($PID)) {
                $script:anchorPt = [System.Windows.Forms.Cursor]::Position
                $script:hasAnchorPt = $true
                $txt = $null
                for ($attempt = 0; $attempt -lt 4; $attempt++) {
                    try {
                        if ([System.Windows.Forms.Clipboard]::ContainsText()) {
                            $candidate = [System.Windows.Forms.Clipboard]::GetText()
                            if ($candidate -and $candidate.Length -gt 0) {
                                $txt = $candidate
                                break
                            }
                        }
                    } catch {}
                    if ($attempt -lt 3) {
                        Start-Sleep -Milliseconds 12
                    }
                }
                if ($null -ne $txt) {
                    $script:lastSeq = [Win32.NativeClipPopup]::GetClipboardSequenceNumber()
                }
                if ($txt -and $txt.Length -ge 8 -and $txt.Length -le 50000) {
                    $script:autoHideAtMs = 0
                    $preShown = script:Try-PreShowThoughtOverlay
                    script:Emit-Json @{ type = 'clipboard'; seq = $seq; text = $txt; preShown = [bool]$preShown }
                }
            }
        }
    }

    if (($nowMs - $script:lastHousekeepMs) -ge 250) {
        $script:lastHousekeepMs = $nowMs

        if ($script:ownerPidInt -gt 0) {
            if (-not (Get-Process -Id $script:ownerPidInt -ErrorAction SilentlyContinue)) {
                script:Dismiss-Overlay
                [void][Win32.NativeClipPopup]::StopNativeTrackThread()
                $script:app.Shutdown()
                return
            }
        }
    }
})

$script:timer.Start()
script:Emit-Json @{ type = 'ready' }
$script:app.Run() | Out-Null
