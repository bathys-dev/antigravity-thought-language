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

        [DllImport("shcore.dll")]
        public static extern int GetDpiForMonitor(IntPtr hmonitor, int dpiType, out uint dpiX, out uint dpiY);

        private const int GWL_EXSTYLE = -20;
        private const int WS_EX_TOPMOST = 0x00000008;
        private const uint GA_ROOT = 2;
        private const uint MONITOR_DEFAULTTONEAREST = 2;
        private const uint SWP_NOSIZE = 0x0001;
        private const uint SWP_NOZORDER = 0x0004;
        private const uint SWP_NOACTIVATE = 0x0010;
        private const uint SWP_SHOWWINDOW = 0x0040;
        private const int VK_ESCAPE = 0x1B;

        private static readonly ConcurrentQueue<string> _q = new ConcurrentQueue<string>();
        public static volatile bool IsEof = false;

        // Scroll-following tracker state (reused across frames with zero per-frame allocations)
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
        private static bool _hasLastPos = false;
        private static int _prevCapH = 0;
        private static int _prevOccTop = -99999;
        private static int _prevOccBot = -99999;

        private static AnchorPatch _anchorAbove = null;
        private static AnchorPatch _anchorBelow = null;
        private static AnchorPatch _anchorSelf = null;

        private static Bitmap _trackBmp = null;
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

        public static bool WasEscapePressed() {
            bool down = (GetAsyncKeyState(VK_ESCAPE) & 0x8000) != 0;
            bool edge = down && !_prevEscDown;
            _prevEscDown = down;
            return edge;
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

        public static void MoveOverlayPhysical(IntPtr hwnd, int x, int y) {
            if (hwnd == IntPtr.Zero) return;
            SetWindowPos(hwnd, IntPtr.Zero, x, y, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
        }

        public static bool HasActiveTracker() {
            return _trackerActive && _targetHwnd != IntPtr.Zero && IsWindow(_targetHwnd);
        }

        public static void ResetTracker() {
            _trackerActive = false;
            _targetHwnd = IntPtr.Zero;
            _targetPid = 0;
            _anchorAbove = null;
            _anchorBelow = null;
            _anchorSelf = null;
            _hasLastPos = false;
            _prevCapH = 0;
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
                if (_targetHwnd != IntPtr.Zero && fg == _targetHwnd) return true;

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
            ResetTracker();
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
                int pxStep = Math.Max(1, (int)Math.Round(s));

                int padTop = (int)(40 * s);
                int halfScanH = (int)(420 * s);

                int capLeft = bounds.Left + (int)(4 * s);
                int capRight = bounds.Right - (int)(4 * s);
                int capTop = Math.Max(bounds.Top + padTop, pt.Y - halfScanH);
                int capBot = Math.Min(bounds.Bottom - (int)(24 * s), pt.Y + halfScanH);

                int capW = capRight - capLeft;
                int capH = capBot - capTop;
                if (capW < 240 || capH < 100) return res;

                using (Bitmap bmp = new Bitmap(capW, capH, PixelFormat.Format24bppRgb)) {
                    using (Graphics g = Graphics.FromImage(bmp)) {
                        g.CopyFromScreen(capLeft, capTop, 0, 0, new Size(capW, capH), CopyPixelOperation.SourceCopy);
                    }

                    AnalyzeCapturedBitmap(bmp, capLeft, capTop, pt.X, pt.Y, s, res);
                }

                // 5. Initialize 60fps scroll-following reference anchors before our overlay is displayed
                if (res.Found && hasFgWindow) {
                    InitTrackerFromScreen(fg, wr, res.Left, res.Top, res.Width, res.Height, res.BgR, res.BgG, res.BgB, s);
                }
            } catch {}
            return res;
        }

        public static ThoughtBoxResult TestAnalyzeBitmapFile(string imagePath, int clickX, int clickY, double scale) {
            var res = new ThoughtBoxResult {
                BgR = 40, BgG = 44, BgB = 53,
                DpiScaleX = scale, DpiScaleY = scale,
                Found = false
            };
            using (Bitmap src = new Bitmap(imagePath)) {
                using (Bitmap bmp24 = new Bitmap(src.Width, src.Height, PixelFormat.Format24bppRgb)) {
                    using (Graphics g = Graphics.FromImage(bmp24)) {
                        g.DrawImage(src, 0, 0, src.Width, src.Height);
                    }
                    AnalyzeCapturedBitmap(bmp24, 0, 0, clickX, clickY, scale, res);
                }
            }
            return res;
        }

        private static void AnalyzeCapturedBitmap(
            Bitmap bmp, int capLeft, int capTop, int ptX, int ptY, double s, ThoughtBoxResult res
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

                // Walk UPWARD through indented thought lines, then capture at most ONE "已思考 X 秒 ▾" header and stop!
                for (int i = bodyIdx - 1; i >= 0; i--) {
                    GlyphBand gb = bands[i];
                    int vGap = top - gb.Y1;
                    if (vGap > maxHeaderVGap) {
                        prevRejectedY1 = gb.Y1;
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
                        if (i > 0) prevRejectedY1 = bands[i - 1].Y1;
                        break;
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
                        break;
                    }

                    // Normal reply prose / tool step / next header always outdents left by 12..48 DIP (or has bright prose contrast)
                    if (gb.MinX < (bodyMinX - outdentTol) || gb.MinX > (bodyMinX + (int)(56 * s)) || gb.MaxContrast >= brightReplyContrast) {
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

                res.Left = capLeft + fullLeft;
                res.Top = capTop + padTopBox;
                res.Width = fullRight - fullLeft;
                res.Height = padBotBox - padTopBox;
                res.Found = true;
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

                // Exclude rightmost 30*s so the stationary outer chat scrollbar never enters the template strip
                int insetLeft = (int)(6 * s);
                int stripW = Math.Max(120, boxWidth - (int)(32 * s));
                int stripX = boxLeft + insetLeft;
                if (stripX + stripW > fgWr.Right - 4) {
                    stripW = Math.Max(96, (fgWr.Right - 4) - stripX);
                }
                _relStripX = stripX - fgWr.Left;
                _stripW = stripW;

                _groupW = Math.Max(2, stripW / 160);
                _cols = Math.Max(40, stripW / _groupW);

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

                int patchH = Math.Max(28, (int)(56 * s));
                int maxReach = (int)(360 * s);
                int minVLocal = Math.Max(0, _vTopRel - _stripTopOffset);
                int maxVLocal = Math.Min(capH, _vBotRel - _stripTopOffset);

                _anchorAbove = ExtractBestAnchor(
                    _lumPrev, _cols, capH, _bgLum,
                    Math.Max(minVLocal, localBoxTop - maxReach),
                    localBoxTop - (int)(4 * s),
                    patchH, true, localBoxTop
                );

                _anchorBelow = ExtractBestAnchor(
                    _lumPrev, _cols, capH, _bgLum,
                    localBoxBot + (int)(4 * s),
                    Math.Min(maxVLocal, localBoxBot + maxReach),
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

                if (_anchorAbove != null || _anchorBelow != null || _anchorSelf != null) {
                    _lastLocalBoxTop = localBoxTop;
                    _hasLastPos = true;
                    _prevOccTop = -99999;
                    _prevOccBot = -99999;
                    _trackerActive = true;
                }
            } catch {
                ResetTracker();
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

        private static bool CaptureLumStrip(int screenX, int screenY, int w, int h, int cols, int groupW, ref byte[] dstLum) {
            if (w < 32 || h < 32 || cols < 16) return false;
            if (_trackBmp == null || _trackBmp.Width != w || _trackBmp.Height != h) {
                if (_trackBmp != null) {
                    _trackBmp.Dispose();
                    _trackBmp = null;
                }
                _trackBmp = new Bitmap(w, h, PixelFormat.Format24bppRgb);
            }

            using (Graphics g = Graphics.FromImage(_trackBmp)) {
                g.CopyFromScreen(screenX, screenY, 0, 0, new Size(w, h), CopyPixelOperation.SourceCopy);
            }

            BitmapData bd = _trackBmp.LockBits(new Rectangle(0, 0, w, h), ImageLockMode.ReadOnly, PixelFormat.Format24bppRgb);
            try {
                int stride = bd.Stride;
                int neededRaw = stride * h;
                if (_rawBuf == null || _rawBuf.Length < neededRaw) {
                    _rawBuf = new byte[neededRaw];
                }
                Marshal.Copy(bd.Scan0, _rawBuf, 0, neededRaw);

                int neededLum = cols * h;
                if (dstLum == null || dstLum.Length < neededLum) {
                    dstLum = new byte[neededLum];
                }

                int halfG = groupW >> 1;
                for (int y = 0; y < h; y++) {
                    int srcRow = y * stride;
                    int dstRow = y * cols;
                    for (int c = 0; c < cols; c++) {
                        int x0 = c * groupW;
                        int x1 = Math.Min(w - 1, x0 + halfG);
                        int i0 = srcRow + x0 * 3;
                        int i1 = srcRow + x1 * 3;
                        int lum2 = (_rawBuf[i0 + 2] + (_rawBuf[i0 + 1] << 1) + _rawBuf[i0]) +
                                   (_rawBuf[i1 + 2] + (_rawBuf[i1 + 1] << 1) + _rawBuf[i1]);
                        dstLum[dstRow + c] = (byte)(lum2 >> 3);
                    }
                }
            } finally {
                _trackBmp.UnlockBits(bd);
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

            int bestWinOffset = -1;
            double bestWeightedScore = -1.0;
            int maxSlide = span - patchH;

            for (int wOff = 0; wOff <= maxSlide; wOff += 2) {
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

                if (activeRows < 6 || sumD < cols * 55 || sumE < cols * 36) {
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
            if (candRows.Count < 6) return null;

            candRows.Sort((a, b) => rowScore[bestWinOffset + b].CompareTo(rowScore[bestWinOffset + a]));

            var picked = new List<int>();
            for (int pass = 0; pass < 2 && picked.Count < 26; pass++) {
                int minSpacing = (pass == 0) ? 2 : 1;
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

            if (picked.Count < 6) return null;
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
            if (p == null || p.RowCount < 6 || capH <= p.PatchHeight) return false;

            int maxY = capH - p.PatchHeight;
            int[] topY = new int[4] { -1, -1, -1, -1 };
            double[] topScore = new double[4] { 999.0, 999.0, 999.0, 999.0 };
            int minCoarseSelf = Math.Max(12, p.TotalSelfDiff / 8);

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
            int minFineSelf = Math.Max(24, (int)(p.TotalSelfDiff * 0.40));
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

        public static TrackStepResult TrackStep(IntPtr popupHwnd, bool isOverlayVisible, int curOverlayTop, int curOverlayBot) {
            var res = new TrackStepResult { Status = 0 };
            if (!_trackerActive || _targetHwnd == IntPtr.Zero) return res;

            try {
                if (!IsWindow(_targetHwnd)) {
                    ResetTracker();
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
                    ResetTracker();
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

            int predA = 0, predB = 0, predS = 0;
            double ratioA = 999.0, ratioB = 999.0, ratioS = 999.0;

            bool okA = MatchAnchor(_anchorAbove, _lumCurr, _cols, capH, occTop, occBot, _lastLocalBoxTop, _hasLastPos, out predA, out ratioA);
            bool okB = MatchAnchor(_anchorBelow, _lumCurr, _cols, capH, occTop, occBot, _lastLocalBoxTop, _hasLastPos, out predB, out ratioB);
            bool okS = false;
            if (!okA && !okB && !isOverlayVisible && _anchorSelf != null) {
                okS = MatchAnchor(_anchorSelf, _lumCurr, _cols, capH, -99999, -99999, _lastLocalBoxTop, _hasLastPos, out predS, out ratioS);
                if (okS && ratioS >= 0.38) okS = false;
            }

            if (!okA && !okB && !okS) {
                res.Status = 3;
                return res;
            }

            int predLocalTop = 0;
            double winRatio = 999.0;
            if (okA && okB) {
                if (Math.Abs(predA - predB) <= 3) {
                    predLocalTop = (ratioA <= ratioB) ? predA : predB;
                    winRatio = Math.Min(ratioA, ratioB);
                } else {
                    predLocalTop = (ratioA <= ratioB) ? predA : predB;
                    winRatio = Math.Min(ratioA, ratioB);
                }
            } else if (okA) {
                predLocalTop = predA;
                winRatio = ratioA;
            } else if (okB) {
                predLocalTop = predB;
                winRatio = ratioB;
            } else {
                predLocalTop = predS;
                winRatio = ratioS;
            }

            int dy = _hasLastPos ? (predLocalTop - _lastLocalBoxTop) : 0;

            // Refine stationary top header & bottom composer viewport boundaries during actual scrolling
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
            }

            // Lazily acquire missing opposite-side anchor once scrolling reveals uncovered content
            if (winRatio < 0.28) {
                int patchH = Math.Max(28, (int)(56 * _scale));
                int minVLocal = Math.Max(0, _vTopRel - _stripTopOffset);
                int maxVLocal = Math.Min(capH, _vBotRel - _stripTopOffset);
                int curLocalBot = predLocalTop + _boxHeight;

                if (_anchorBelow == null) {
                    int s0 = Math.Max(curLocalBot + (int)(6 * _scale), occBot + 4);
                    int s1 = Math.Min(maxVLocal, curLocalBot + (int)(320 * _scale));
                    if (s1 - s0 >= patchH + 12) {
                        _anchorBelow = ExtractBestAnchor(_lumCurr, _cols, capH, _bgLum, s0, s1, patchH, false, predLocalTop);
                    }
                }
                if (_anchorAbove == null) {
                    int s0 = Math.Max(minVLocal, predLocalTop - (int)(320 * _scale));
                    int s1 = Math.Min(predLocalTop - (int)(6 * _scale), (occTop > -9000 ? occTop - 4 : predLocalTop - 4));
                    if (s1 - s0 >= patchH + 12) {
                        _anchorAbove = ExtractBestAnchor(_lumCurr, _cols, capH, _bgLum, s0, s1, patchH, true, predLocalTop);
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
            _hasLastPos = true;

            res.Status = 4;
            res.BoxLeft = fgWr.Left + _relBoxLeft;
            res.BoxTop = capTop + predLocalTop;
            res.BoxWidth = _boxWidth;
            res.BoxHeight = _boxHeight;
            res.ViewportTop = fgWr.Top + _vTopRel;
            res.ViewportBottom = fgWr.Top + Math.Min(_vBotRel, fgH - _stripBotMargin);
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
            ResetTracker();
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
            _anchorAbove = ExtractBestAnchor(_lumPrev, cols, capH, bg, initLocalTop - 260, initLocalTop - 4, 56, true, initLocalTop);
            _anchorBelow = ExtractBestAnchor(_lumPrev, cols, capH, bg, initLocalTop + _boxHeight + 4, initLocalTop + _boxHeight + 260, 56, false, initLocalTop);
            _anchorSelf  = ExtractBestAnchor(_lumPrev, cols, capH, bg, initLocalTop + 6, initLocalTop + _boxHeight - 6, 56, false, initLocalTop);

            if (_anchorAbove == null || _anchorBelow == null || _anchorSelf == null) {
                ResetTracker();
                return "FAIL:anchors_null";
            }

            _lastLocalBoxTop = initLocalTop;
            _hasLastPos = true;
            _trackerActive = true;

            // Step 1: Scroll down +73px while overlay at old [320 .. 500] occludes the screen
            int scroll1 = initScroll + 73; // expected localTop = 320 - 73 = 247
            renderFrame(scroll1, true, initLocalTop, initLocalTop + _boxHeight, _lumCurr);
            var r1 = ProcessCapturedFrame(fakeWr, 946, 34, capH, true, initLocalTop - 2, initLocalTop + _boxHeight + 2);
            int exp1 = 34 + (docBoxTop - scroll1);
            if (r1.Status != 4 || Math.Abs(r1.BoxTop - exp1) > 1) {
                ResetTracker();
                return string.Format("FAIL:step1_got_{0}_exp_{1}_st_{2}", r1.BoxTop, exp1, r1.Status);
            }

            // Step 2: Fast jump upward -215px while overlay at [247 .. 427] occludes the screen
            int curLocal1 = docBoxTop - scroll1;
            int scroll2 = scroll1 - 215; // expected localTop = 247 + 215 = 462
            renderFrame(scroll2, true, curLocal1, curLocal1 + _boxHeight, _lumCurr);
            var r2 = ProcessCapturedFrame(fakeWr, 946, 34, capH, true, curLocal1 - 2, curLocal1 + _boxHeight + 2);
            int exp2 = 34 + (docBoxTop - scroll2);
            if (r2.Status != 4 || Math.Abs(r2.BoxTop - exp2) > 1) {
                ResetTracker();
                return string.Format("FAIL:step2_got_{0}_exp_{1}_st_{2}", r2.BoxTop, exp2, r2.Status);
            }

            // Verify stationary chrome detector tightened ViewportTop (>= 34+42) and ViewportBottom (<= 34+capH-95)
            if (r2.ViewportTop < 70 || r2.ViewportBottom > 850) {
                ResetTracker();
                return string.Format("FAIL:chrome_bounds_vTop_{0}_vBot_{1}", r2.ViewportTop, r2.ViewportBottom);
            }

            // Step 3: Scroll way past top edge (+950px, completely offscreen) -> NotFound
            int scroll3 = 1650;
            renderFrame(scroll3, false, -1, -1, _lumCurr);
            var r3 = ProcessCapturedFrame(fakeWr, 946, 34, capH, false, -99999, -99999);
            if (r3.Status == 4) {
                ResetTracker();
                return "FAIL:step3_expected_offscreen";
            }

            // Step 4: Scroll back into view (scroll = 540 -> localTop = 280) -> Exact recovery!
            int scroll4 = 540;
            renderFrame(scroll4, false, -1, -1, _lumCurr);
            var r4 = ProcessCapturedFrame(fakeWr, 946, 34, capH, false, -99999, -99999);
            int exp4 = 34 + (docBoxTop - scroll4);
            if (r4.Status != 4 || Math.Abs(r4.BoxTop - exp4) > 1) {
                ResetTracker();
                return string.Format("FAIL:step4_got_{0}_exp_{1}_st_{2}", r4.BoxTop, exp4, r4.Status);
            }

            // Step 5: Move window to secondary negative-coordinate monitor (Left = -3440, Top = -120) -> Exact negative coordinate tracking!
            RECT negWr = new RECT { Left = -3440, Top = -120, Right = -2640, Bottom = 826 };
            renderFrame(scroll4, false, -1, -1, _lumCurr);
            var r5 = ProcessCapturedFrame(negWr, 946, -120 + 34, capH, false, -99999, -99999);
            int exp5Left = -3440 + _relBoxLeft;
            int exp5Top = (-120 + 34) + (docBoxTop - scroll4);
            ResetTracker();
            if (r5.Status != 4 || r5.BoxLeft != exp5Left || Math.Abs(r5.BoxTop - exp5Top) > 1) {
                return string.Format("FAIL:step5_neg_got_{0},{1}_exp_{2},{3}", r5.BoxLeft, r5.BoxTop, exp5Left, exp5Top);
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

  <Border Name="RootBorder" CornerRadius="4" Background="#282C35" BorderBrush="Transparent" BorderThickness="1" Padding="4,2,6,2">
    <Grid>
      <Grid.RowDefinitions>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="*"/>
      </Grid.RowDefinitions>

      <!-- Native-style "已思考（語言）" Header Row (no misleading dropdown arrow on left; clickable Globe language picker on right) -->
      <Border Name="HeaderBar" Grid.Row="0" Background="Transparent" Padding="2,1,2,5">
        <DockPanel LastChildFill="False">
          <StackPanel Name="TitleGroup" Orientation="Horizontal" DockPanel.Dock="Left" VerticalAlignment="Center">
            <TextBlock Name="HeaderTitle" Text="已思考（繁體中文）" Foreground="#7E8492" FontSize="14.5" FontFamily="Microsoft JhengHei UI, Yu Gothic UI, Malgun Gothic, Microsoft YaHei UI, Leelawadee UI, Segoe UI"/>
            <TextBlock Name="StatusSubText" Text="" Foreground="#666D7A" FontSize="12" Margin="8,1,0,0" VerticalAlignment="Center" FontFamily="Microsoft JhengHei UI, Yu Gothic UI, Malgun Gothic, Microsoft YaHei UI, Leelawadee UI, Segoe UI"/>
          </StackPanel>

          <StackPanel Orientation="Horizontal" DockPanel.Dock="Right" VerticalAlignment="Center">
            <Button Name="BtnFontDown" Content="A-" ToolTip="縮小字體 (Ctrl+滾輪)" Padding="5,1" Margin="0,0,1,0" FontSize="11.5" Foreground="#666D7A" Background="Transparent" BorderThickness="0" Cursor="Hand" FontFamily="Microsoft JhengHei UI, Yu Gothic UI, Malgun Gothic, Microsoft YaHei UI, Leelawadee UI, Segoe UI"/>
            <Button Name="BtnFontUp" Content="A+" ToolTip="放大字體 (Ctrl+滾輪)" Padding="5,1" Margin="0,0,4,0" FontSize="11.5" Foreground="#666D7A" Background="Transparent" BorderThickness="0" Cursor="Hand" FontFamily="Microsoft JhengHei UI, Yu Gothic UI, Malgun Gothic, Microsoft YaHei UI, Leelawadee UI, Segoe UI"/>
            <Button Name="BtnOrig" Content="原文" ToolTip="顯示／隱藏原文對照" Padding="6,1" Margin="0,0,2,0" FontSize="12" Foreground="#666D7A" Background="Transparent" BorderThickness="0" Cursor="Hand" FontFamily="Microsoft JhengHei UI, Yu Gothic UI, Malgun Gothic, Microsoft YaHei UI, Leelawadee UI, Segoe UI"/>
            <Button Name="BtnCopy" Content="複製" ToolTip="複製譯文" Padding="6,1" Margin="0,0,2,0" FontSize="12" Foreground="#666D7A" Background="Transparent" BorderThickness="0" Cursor="Hand" FontFamily="Microsoft JhengHei UI, Yu Gothic UI, Malgun Gothic, Microsoft YaHei UI, Leelawadee UI, Segoe UI"/>
            <Button Name="BtnPin" Content="釘選" ToolTip="釘選固定於畫面（不隨外層對話捲動）" Padding="6,1" Margin="0,0,2,0" FontSize="12" Foreground="#666D7A" Background="Transparent" BorderThickness="0" Cursor="Hand" FontFamily="Microsoft JhengHei UI, Yu Gothic UI, Malgun Gothic, Microsoft YaHei UI, Leelawadee UI, Segoe UI"/>
            <Button Name="BtnLang" ToolTip="選擇翻譯語言" Padding="5,2" Margin="0,0,2,0" Foreground="#666D7A" Background="Transparent" BorderThickness="0" Cursor="Hand">
              <Canvas Width="14" Height="14" VerticalAlignment="Center" HorizontalAlignment="Center">
                <Ellipse Canvas.Left="1" Canvas.Top="1" Width="12" Height="12" Stroke="{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}" StrokeThickness="1.3"/>
                <Ellipse Canvas.Left="4.1" Canvas.Top="1" Width="5.8" Height="12" Stroke="{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}" StrokeThickness="1.15"/>
                <Line X1="1.3" Y1="7" X2="12.7" Y2="7" Stroke="{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}" StrokeThickness="1.15"/>
              </Canvas>
            </Button>
            <Button Name="BtnClose" Content="✕" ToolTip="關閉 (Esc)" Padding="5,1" FontSize="12" Foreground="#666D7A" Background="Transparent" BorderThickness="0" Cursor="Hand"/>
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
          <StackPanel>
            <TextBlock Name="TranslatedBlock"
                       Foreground="#8E94A2"
                       FontSize="15.5"
                       LineHeight="26.5"
                       LineStackingStrategy="BlockLineHeight"
                       FontFamily="Microsoft JhengHei UI, Yu Gothic UI, Malgun Gothic, Microsoft YaHei UI, Leelawadee UI, Segoe UI"
                       TextWrapping="Wrap"/>
            <Border Name="OrigBorder" Visibility="Collapsed" Margin="0,10,0,2" Padding="9,7" Background="#20242C" CornerRadius="5" BorderBrush="#333946" BorderThickness="1">
              <TextBox Name="OriginalBox"
                       IsReadOnly="True"
                       BorderThickness="0"
                       Background="Transparent"
                       Foreground="#7D8492"
                       FontSize="13"
                       FontFamily="Consolas, Microsoft JhengHei UI, Yu Gothic UI, Malgun Gothic, Microsoft YaHei UI, Segoe UI"
                       TextWrapping="Wrap"
                       AcceptsReturn="True"/>
            </Border>
          </StackPanel>
        </ScrollViewer>
      </Border>
    </Grid>
  </Border>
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

$script:rootBorder      = $script:window.FindName('RootBorder')
$script:headerBar       = $script:window.FindName('HeaderBar')
$script:titleGroup      = $script:window.FindName('TitleGroup')
$script:headerTitle     = $script:window.FindName('HeaderTitle')
$script:statusSubText   = $script:window.FindName('StatusSubText')
$script:indentGuide     = $script:window.FindName('IndentGuide')
$script:bodyScroller    = $script:window.FindName('BodyScroller')
$script:translatedBlock = $script:window.FindName('TranslatedBlock')
$script:origBorder      = $script:window.FindName('OrigBorder')
$script:originalBox     = $script:window.FindName('OriginalBox')
$script:btnFontDown     = $script:window.FindName('BtnFontDown')
$script:btnFontUp       = $script:window.FindName('BtnFontUp')
$script:btnOrig         = $script:window.FindName('BtnOrig')
$script:btnCopy         = $script:window.FindName('BtnCopy')
$script:btnPin          = $script:window.FindName('BtnPin')
$script:btnLang         = $script:window.FindName('BtnLang')
$script:btnClose        = $script:window.FindName('BtnClose')
$script:langPopup       = $script:window.FindName('LangPopup')
$script:langPopupBorder = $script:window.FindName('LangPopupBorder')
$script:langScroller    = $script:window.FindName('LangScroller')
$script:langItemsPanel  = $script:window.FindName('LangItemsPanel')

$script:brushConv = [System.Windows.Media.BrushConverter]::new()
$script:uiFontFamily = [System.Windows.Media.FontFamily]::new('Microsoft JhengHei UI, Yu Gothic UI, Malgun Gothic, Microsoft YaHei UI, Leelawadee UI, Segoe UI')
$script:isPinned = $false
$script:showOrig = $false
$script:isDarkTheme = $true
$script:fontSize = 15.5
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

# 60fps Scroll-Following Tracking State
$script:isTracking = $false
$script:isOffscreen = $false
$script:offscreenSinceMs = 0
$script:lostFrames = 0
$script:lastMotionMs = 0
$script:lastHousekeepMs = 0
$script:curPhysLeft = 0
$script:curPhysTop = 0
$script:curPhysW = 0
$script:curPhysH = 0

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
        $script:rootBorder.BorderBrush = if ($script:isPinned) { script:Brush-Of $guideHex } else { [System.Windows.Media.Brushes]::Transparent }
        $script:indentGuide.BorderBrush = script:Brush-Of $guideHex
        $script:translatedBlock.Foreground = script:Brush-Of '#8E94A2'
        $script:headerTitle.Foreground = script:Brush-Of '#7E8492'
        $script:statusSubText.Foreground = script:Brush-Of '#666D7A'
        $script:origBorder.Background = script:Brush-Of ('#{0:X2}{1:X2}{2:X2}' -f [Math]::Max(0, $r - 7), [Math]::Max(0, $g - 7), [Math]::Max(0, $b - 7))
        $script:origBorder.BorderBrush = script:Brush-Of $guideHex
        $script:originalBox.Foreground = script:Brush-Of '#7D8492'
        $script:langPopupBorder.Background = script:Brush-Of ('#{0:X2}{1:X2}{2:X2}' -f [Math]::Max(0, $r - 9), [Math]::Max(0, $g - 9), [Math]::Max(0, $b - 9))
        $script:langPopupBorder.BorderBrush = script:Brush-Of $guideHex
    } else {
        $br = [Math]::Max(0, $r - 24)
        $bg2 = [Math]::Max(0, $g - 24)
        $bb = [Math]::Max(0, $b - 24)
        $guideHex = ('#{0:X2}{1:X2}{2:X2}' -f $br, $bg2, $bb)
        $script:rootBorder.Background = script:Brush-Of $bgHex
        $script:rootBorder.BorderBrush = if ($script:isPinned) { script:Brush-Of $guideHex } else { [System.Windows.Media.Brushes]::Transparent }
        $script:indentGuide.BorderBrush = script:Brush-Of $guideHex
        $script:translatedBlock.Foreground = script:Brush-Of '#6B7380'
        $script:headerTitle.Foreground = script:Brush-Of '#767E8B'
        $script:statusSubText.Foreground = script:Brush-Of '#858D99'
        $script:origBorder.Background = script:Brush-Of ('#{0:X2}{1:X2}{2:X2}' -f [Math]::Max(0, $r - 8), [Math]::Max(0, $g - 8), [Math]::Max(0, $b - 8))
        $script:origBorder.BorderBrush = script:Brush-Of $guideHex
        $script:originalBox.Foreground = script:Brush-Of '#6E7682'
        $script:langPopupBorder.Background = script:Brush-Of '#FFFFFF'
        $script:langPopupBorder.BorderBrush = script:Brush-Of $guideHex
    }
}

function script:Emit-Json($obj) {
    $line = $obj | ConvertTo-Json -Compress
    [Console]::Out.WriteLine($line)
    [Console]::Out.Flush()
}

function script:Dismiss-Overlay {
    if ($null -ne $script:langPopup -and $script:langPopup.IsOpen) {
        $script:langPopup.IsOpen = $false
    }
    $script:isTracking = $false
    $script:isOffscreen = $false
    $script:lostFrames = 0
    $script:rootBorder.Clip = $null
    [Win32.NativeClipPopup]::ResetTracker()
    if ($script:window.Visibility -eq [System.Windows.Visibility]::Visible) {
        $script:window.Hide()
    }
    if ($null -ne $script:timer -and $script:timer.Interval.TotalMilliseconds -lt 42) {
        $script:timer.Interval = [TimeSpan]::FromMilliseconds(45)
    }
}

function script:Set-Pinned([bool]$pin) {
    $script:isPinned = $pin
    if ($script:isPinned) {
        $script:btnPin.Content = $script:lblPinned
        $script:btnPin.Foreground = script:Brush-Of '#7AB4FF'
        $script:rootBorder.BorderBrush = $script:indentGuide.BorderBrush
        $script:rootBorder.Clip = $null
    } else {
        $script:btnPin.Content = $script:lblPin
        $script:btnPin.Foreground = script:Brush-Of '#666D7A'
        $script:rootBorder.BorderBrush = [System.Windows.Media.Brushes]::Transparent
        if ([Win32.NativeClipPopup]::HasActiveTracker()) {
            $script:isTracking = $true
            $script:lastMotionMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
            if ($null -ne $script:timer) {
                $script:timer.Interval = [TimeSpan]::FromMilliseconds(15)
            }
        }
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
    if ($ui.translatingShort) { $script:lblTranslating      = [string]$ui.translatingShort }
    if ($ui.btnOrig)          { $script:btnOrig.Content     = [string]$ui.btnOrig }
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

function script:Cover-ThoughtBox {
    $script:isOffscreen = $false
    $script:lostFrames = 0
    $script:rootBorder.Clip = $null
    if ($script:isPinned) {
        script:Set-Pinned $false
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
        if ($null -ne $script:timer -and $script:isTracking) {
            $script:timer.Interval = [TimeSpan]::FromMilliseconds(15)
        }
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
}

function script:Step-ScrollTracking([long]$nowMs) {
    if ($script:isHeadless -or (-not $script:isTracking) -or $script:isPinned) {
        return
    }
    if ($null -ne $script:langPopup -and $script:langPopup.IsOpen) {
        if ([Win32.NativeClipPopup]::WasEscapePressed()) {
            $script:langPopup.IsOpen = $false
        }
        return
    }

    $isVis = ($script:window.Visibility -eq [System.Windows.Visibility]::Visible)

    if ($isVis -and [Win32.NativeClipPopup]::IsAntigravityForeground($PID)) {
        if ([Win32.NativeClipPopup]::WasEscapePressed()) {
            script:Dismiss-Overlay
            return
        }
    }

    $tr = [Win32.NativeClipPopup]::TrackStep(
        $script:popupHwnd,
        $isVis,
        $script:curPhysTop,
        ($script:curPhysTop + $script:curPhysH)
    )

    if ($tr.Status -eq 0) {
        script:Dismiss-Overlay
        return
    }

    if ($tr.Status -eq 1) {
        if ($isVis) {
            $script:window.Hide()
            $script:isOffscreen = $true
            $script:offscreenSinceMs = $nowMs
        }
        return
    }

    if ($tr.Status -eq 2) {
        # Another app window is in front of Antigravity's chat strip; stay quiescent
        if ($script:timer.Interval.TotalMilliseconds -lt 42) {
            $script:timer.Interval = [TimeSpan]::FromMilliseconds(45)
        }
        return
    }

    if ($tr.Status -eq 3) {
        $script:lostFrames += 1
        if ($isVis -and $script:lostFrames -ge 2) {
            $script:window.Hide()
            $script:isOffscreen = $true
            $script:offscreenSinceMs = $nowMs
        } elseif ($script:isOffscreen -and (($nowMs - $script:offscreenSinceMs) -gt 60000)) {
            script:Dismiss-Overlay
            return
        }
        if ($script:isOffscreen -and $script:timer.Interval.TotalMilliseconds -lt 55) {
            $script:timer.Interval = [TimeSpan]::FromMilliseconds(60)
        }
        return
    }

    # Status == 4: Matched exact position in chat column!
    $script:lostFrames = 0
    $boxTop = $tr.BoxTop
    $boxBot = $tr.BoxTop + $tr.BoxHeight
    $visTop = [Math]::Max($boxTop, $tr.ViewportTop)
    $visBot = [Math]::Min($boxBot, $tr.ViewportBottom)

    $curScale = script:Get-TargetWindowScale
    $scaleX = [Math]::Max(1.0, $curScale)
    $scaleY = [Math]::Max(1.0, $curScale)
    $minVisPx = [int](18 * $scaleY)

    if (($visBot - $visTop) -lt $minVisPx) {
        if ($isVis) {
            $script:window.Hide()
        }
        if (-not $script:isOffscreen) {
            $script:isOffscreen = $true
            $script:offscreenSinceMs = $nowMs
        }
        $script:curPhysLeft = $tr.BoxLeft
        $script:curPhysTop  = $tr.BoxTop
    } else {
        $posChanged = ($tr.BoxLeft -ne $script:curPhysLeft) -or ($tr.BoxTop -ne $script:curPhysTop)
        $script:curPhysLeft = $tr.BoxLeft
        $script:curPhysTop  = $tr.BoxTop
        $script:curPhysW    = $tr.BoxWidth
        $script:curPhysH    = $tr.BoxHeight

        # Smoothly clip overhang when scrolling under Antigravity's top bar or bottom chat input box
        $clipTopPx = [Math]::Max(0, $tr.ViewportTop - $boxTop)
        $clipBotPx = [Math]::Min($tr.BoxHeight, $tr.ViewportBottom - $boxTop)
        if ($clipTopPx -le 0 -and $clipBotPx -ge $tr.BoxHeight) {
            if ($null -ne $script:rootBorder.Clip) {
                $script:rootBorder.Clip = $null
            }
        } else {
            $cTopDip = $clipTopPx / $scaleY
            $cHeightDip = [Math]::Max(0.0, ($clipBotPx - $clipTopPx) / $scaleY)
            $winWDip = ($tr.BoxWidth / $scaleX) + 4.0
            $script:rootBorder.Clip = [System.Windows.Media.RectangleGeometry]::new(
                [System.Windows.Rect]::new(0.0, $cTopDip, $winWDip, $cHeightDip)
            )
        }

        if (-not $isVis) {
            $script:isOffscreen = $false
            [Win32.NativeClipPopup]::PrepareOverlayPhysical($script:popupHwnd, $tr.BoxLeft, $tr.BoxTop, $tr.BoxWidth, $tr.BoxHeight)
            $script:window.Show()
            [Win32.NativeClipPopup]::ShowOverlayPhysical($script:popupHwnd, $tr.BoxLeft, $tr.BoxTop, $tr.BoxWidth, $tr.BoxHeight)
            $script:lastMotionMs = $nowMs
        } elseif ($posChanged) {
            [Win32.NativeClipPopup]::MoveOverlayPhysical($script:popupHwnd, $tr.BoxLeft, $tr.BoxTop)
            $script:lastMotionMs = $nowMs
        }
    }

    if ($tr.Moved) {
        $script:lastMotionMs = $nowMs
    }

    if (($nowMs - $script:lastMotionMs) -lt 750) {
        if ($script:timer.Interval.TotalMilliseconds -ne 15) {
            $script:timer.Interval = [TimeSpan]::FromMilliseconds(15)
        }
    } else {
        $targetIdle = if ($script:isOffscreen) { 60 } else { 42 }
        if ($script:timer.Interval.TotalMilliseconds -ne $targetIdle) {
            $script:timer.Interval = [TimeSpan]::FromMilliseconds($targetIdle)
        }
    }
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
        $startL = $script:window.Left
        $startT = $script:window.Top
        try { $script:window.DragMove() } catch {}
        if (([Math]::Abs($script:window.Left - $startL) + [Math]::Abs($script:window.Top - $startT)) -gt 6) {
            script:Set-Pinned $true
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
    if ($script:origBorder.Visibility -eq [System.Windows.Visibility]::Visible -and $script:originalBox.IsMouseOver) {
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
    $script:langPopup.IsOpen = $true
})

$script:langPopup.Add_Closed({
    $script:langPopupClosedAtMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
    $script:btnLang.Foreground = script:Brush-Of '#666D7A'
})

$script:btnOrig.Add_Click({
    $script:showOrig = -not $script:showOrig
    if ($script:showOrig -and $script:originalBox.Text.Length -gt 0) {
        $script:origBorder.Visibility = [System.Windows.Visibility]::Visible
        $script:btnOrig.Foreground = script:Brush-Of '#7AB4FF'
    } else {
        $script:origBorder.Visibility = [System.Windows.Visibility]::Collapsed
        $script:btnOrig.Foreground = script:Brush-Of '#666D7A'
    }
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
            menuItems = $itemCount
        }
        return
    }
    if ($cmd -eq 'quit') {
        script:Dismiss-Overlay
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
    if ($cmd -eq 'show' -or $cmd -eq 'update') {
        if ($null -ne $msg.ui -or $null -ne $msg.targetLang -or $null -ne $msg.languages) {
            script:Apply-UiStrings $msg.ui $msg.targetLang $msg.languages
        }
        $script:btnCopy.Content = $script:lblCopy
        if ($cmd -eq 'show') {
            $script:statusSubText.Text = $script:lblTranslating
        } else {
            $script:statusSubText.Text = ''
        }
        if ($null -ne $msg.text) {
            $script:translatedBlock.Text = [string]$msg.text
        }
        if ($null -ne $msg.original) {
            $script:originalBox.Text = [string]$msg.original
            if ($script:showOrig -and $script:originalBox.Text.Length -gt 0) {
                $script:origBorder.Visibility = [System.Windows.Visibility]::Visible
            }
        }
        if ($script:isHeadless) {
            script:Emit-Json @{ type = 'rendered'; cmd = $cmd; text = $script:translatedBlock.Text }
            return
        }
        $alreadyShowing = ($script:window.Visibility -eq [System.Windows.Visibility]::Visible)
        if ($cmd -eq 'show' -and [bool]$msg.reusePosition -and $alreadyShowing) {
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
        }
    }
}

[Win32.NativeClipPopup]::StartStdinReader()

$script:timer = [System.Windows.Threading.DispatcherTimer]::new()
$script:timer.Interval = [TimeSpan]::FromMilliseconds(45)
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
        $script:app.Shutdown()
        return
    }

    script:Step-ScrollTracking $nowMs

    if (($nowMs - $script:lastHousekeepMs) -ge 220) {
        $script:lastHousekeepMs = $nowMs

        if ($script:ownerPidInt -gt 0) {
            if (-not (Get-Process -Id $script:ownerPidInt -ErrorAction SilentlyContinue)) {
                script:Dismiss-Overlay
                $script:app.Shutdown()
                return
            }
        }

        if (-not $script:isHeadless) {
            $seq = [Win32.NativeClipPopup]::GetClipboardSequenceNumber()
            if ($seq -ne $script:lastSeq) {
                $script:lastSeq = $seq
                # ONLY read clipboard when the user's active foreground window IS Antigravity!
                if ($nowMs -gt $script:ignoreUntilMs -and [Win32.NativeClipPopup]::IsAntigravityClipboardSource($PID)) {
                    $script:anchorPt = [System.Windows.Forms.Cursor]::Position
                    $script:hasAnchorPt = $true
                    Start-Sleep -Milliseconds 65
                    try {
                        if ([System.Windows.Forms.Clipboard]::ContainsText()) {
                            $txt = [System.Windows.Forms.Clipboard]::GetText()
                            if ($txt -and $txt.Length -ge 16 -and $txt.Length -le 50000) {
                                script:Emit-Json @{ type = 'clipboard'; seq = $seq; text = $txt }
                            }
                        }
                    } catch {}
                }
            }
        }
    }
})

$script:timer.Start()
script:Emit-Json @{ type = 'ready' }
$script:app.Run() | Out-Null
