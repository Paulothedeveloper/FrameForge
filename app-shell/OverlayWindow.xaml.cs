using System.Net.NetworkInformation;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Threading;
using Color = System.Windows.Media.Color;
using Point = System.Windows.Point;

namespace FrameForgeApp;

public sealed record OverlayConfig(
    string Layout = "pro",
    bool ClickThrough = false,
    int OpacityPct = 92,
    bool ShowFps = true,
    bool ShowGraph = true,
    bool ShowCpu = true,
    bool ShowRam = true,
    bool ShowPing = true,
    string AccentHex = "E8B931",
    string Scale = "normal");

public partial class OverlayWindow : Window
{
    private const int GwlExStyle = -20;
    private const int WsExTransparent = 0x00000020;
    private const int WsExToolWindow = 0x00000080;

    private readonly FpsTracker _tracker;
    private readonly DispatcherTimer _timer = new() { Interval = TimeSpan.FromMilliseconds(500) };
    private readonly DispatcherTimer _pingTimer = new() { Interval = TimeSpan.FromMilliseconds(2500) };
    private bool _clickThrough;
    private bool _showPing = true;
    private int _pingBusy;

    public OverlayWindow(FpsTracker tracker)
    {
        InitializeComponent();
        _tracker = tracker;
        WindowStartupLocation = WindowStartupLocation.Manual;
        Left = SystemParameters.WorkArea.Left + 18;
        Top = SystemParameters.WorkArea.Top + 18;
        SourceInitialized += (_, _) => ApplyStyle();
        _timer.Tick += (_, _) => Tick();
        _pingTimer.Tick += (_, _) => PollPing();
        IsVisibleChanged += (_, _) =>
        {
            if (IsVisible) { _tracker.Start(); _timer.Start(); if (_showPing) { _pingTimer.Start(); PollPing(); } }
            else { _timer.Stop(); _pingTimer.Stop(); }
        };
        Closed += (_, _) => { _timer.Stop(); _pingTimer.Stop(); };
    }

    public void Configure(OverlayConfig c)
    {
        bool comp = c.Layout == "compact";
        ProBox.Visibility = comp ? Visibility.Collapsed : Visibility.Visible;
        CompactBox.Visibility = comp ? Visibility.Visible : Visibility.Collapsed;

        FpsRow.Visibility = c.ShowFps ? Visibility.Visible : Visibility.Collapsed;
        CompFps.Visibility = c.ShowFps ? Visibility.Visible : Visibility.Collapsed;
        GraphBox.Visibility = (c.ShowFps && c.ShowGraph) ? Visibility.Visible : Visibility.Collapsed;
        CpuRow.Visibility = c.ShowCpu ? Visibility.Visible : Visibility.Collapsed;
        CompCpu.Visibility = c.ShowCpu ? Visibility.Visible : Visibility.Collapsed;
        RamRow.Visibility = c.ShowRam ? Visibility.Visible : Visibility.Collapsed;
        CompRam.Visibility = c.ShowRam ? Visibility.Visible : Visibility.Collapsed;
        PingRow.Visibility = c.ShowPing ? Visibility.Visible : Visibility.Collapsed;
        CompPing.Visibility = c.ShowPing ? Visibility.Visible : Visibility.Collapsed;

        _showPing = c.ShowPing;
        if (IsVisible && _showPing) { if (!_pingTimer.IsEnabled) { _pingTimer.Start(); PollPing(); } }
        else _pingTimer.Stop();

        var accent = ParseHex(c.AccentHex);
        var b = new SolidColorBrush(accent);
        ProDot.Fill = b; CompDot.Fill = b; BadgeTxt.Foreground = b; MsTxt.Foreground = b; FtLine.Stroke = b;

        double sc = c.Scale == "small" ? 0.86 : c.Scale == "large" ? 1.18 : 1.0;
        ScaleTx.ScaleX = sc; ScaleTx.ScaleY = sc;

        _clickThrough = c.ClickThrough;
        Opacity = Math.Clamp(c.OpacityPct, 45, 100) / 100.0;
        ApplyStyle();
    }

    private void Tick()
    {
        var m = _tracker.Read();
        RecBadge.Visibility = m.Recording ? Visibility.Visible : Visibility.Collapsed;
        if (m.Recording)
        {
            var ts = TimeSpan.FromSeconds(m.RecordingSec);
            RecTxt.Text = $"REC {(int)ts.TotalMinutes:00}:{ts.Seconds:00}";
        }
        CpuTxt.Text = $"{m.CpuPct}%";
        CompCpu.Text = $"CPU {m.CpuPct}%";
        RamTxt.Text = m.RamTotalGb > 0 ? $"{m.RamUsedGb:0.0} / {m.RamTotalGb:0.0} GB ({m.RamPct}%)" : "--";
        CompRam.Text = $"RAM {m.RamPct}%";

        if (m.FpsActive && m.Fps > 0)
        {
            var col = m.Fps >= 60 ? Color.FromRgb(0x6B, 0xD1, 0x8F) : m.Fps >= 30 ? Color.FromRgb(0xE8, 0xB9, 0x31) : Color.FromRgb(0xF2, 0x54, 0x2D);
            var br = new SolidColorBrush(col);
            FpsTxt.Text = m.Fps.ToString();
            FpsTxt.Foreground = br;
            LowTxt.Text = m.OnePctLow > 0 ? $"1% LOW {m.OnePctLow}" : "1% LOW --";
            MsTxt.Text = $"{m.FrametimeMs:0.0} ms";
            ProcTxt.Text = string.IsNullOrWhiteSpace(m.ProcessName) ? "DIRECTX / DXGI" : m.ProcessName.ToUpperInvariant();
            CompFps.Text = $"{m.Fps} FPS";
            CompFps.Foreground = br;
            DrawGraph(m.HistoryMs);
        }
        else
        {
            FpsTxt.Text = "--";
            FpsTxt.Foreground = new SolidColorBrush(Color.FromRgb(0x9C, 0x95, 0x88));
            LowTxt.Text = "1% LOW --";
            MsTxt.Text = "-- ms";
            ProcTxt.Text = string.IsNullOrWhiteSpace(m.ProcessName) ? "AGUARDANDO JOGO" : m.ProcessName.ToUpperInvariant();
            CompFps.Text = "-- FPS";
            FtLine.Points = new PointCollection();
        }
    }

    private void DrawGraph(double[] hist)
    {
        if (hist == null || hist.Length < 2) { FtLine.Points = new PointCollection(); return; }
        double w = 226, h = 28, maxMs = Math.Max(33.3, hist.Max() * 1.15);
        var pts = new PointCollection(hist.Length);
        for (int i = 0; i < hist.Length; i++)
            pts.Add(new Point(i * w / (hist.Length - 1), h - Math.Clamp(hist[i] / maxMs, 0, 1) * (h - 2) + 1));
        FtLine.Points = pts;
    }

    private void PollPing()
    {
        if (!_showPing || Interlocked.CompareExchange(ref _pingBusy, 1, 0) != 0) return;
        _ = Task.Run(() =>
        {
            try { using var p = new Ping(); var r = p.Send("1.1.1.1", 900); return r.Status == IPStatus.Success ? (long?)r.RoundtripTime : null; }
            catch { return null; }
        }).ContinueWith(t => Dispatcher.BeginInvoke(new Action(() =>
        {
            try
            {
                if (t.Result is long ms) { PingTxt.Text = $"{ms} ms"; CompPing.Text = $"PING {ms}ms"; }
                else { PingTxt.Text = "offline"; CompPing.Text = "PING --"; }
            }
            finally { Interlocked.Exchange(ref _pingBusy, 0); }
        })));
    }

    private static Color ParseHex(string hex)
    {
        try
        {
            if (hex.Length == 6)
                return Color.FromRgb(Convert.ToByte(hex[..2], 16), Convert.ToByte(hex.Substring(2, 2), 16), Convert.ToByte(hex.Substring(4, 2), 16));
        }
        catch { }
        return Color.FromRgb(0xE8, 0xB9, 0x31);
    }

    private void ApplyStyle()
    {
        var hwnd = new WindowInteropHelper(this).Handle;
        if (hwnd == IntPtr.Zero) return;
        int ex = GetWindowLong(hwnd, GwlExStyle) | WsExToolWindow;
        ex = _clickThrough ? (ex | WsExTransparent) : (ex & ~WsExTransparent);
        SetWindowLong(hwnd, GwlExStyle, ex);
    }

    public void SetCorner(string corner)
    {
        UpdateLayout();
        var wa = SystemParameters.WorkArea;
        double w = ActualWidth > 20 ? ActualWidth : 260;
        double h = ActualHeight > 20 ? ActualHeight : 140;
        const double pad = 18;
        switch (corner)
        {
            case "tr": Left = wa.Right - w - pad; Top = wa.Top + pad; break;
            case "bl": Left = wa.Left + pad; Top = wa.Bottom - h - pad; break;
            case "br": Left = wa.Right - w - pad; Top = wa.Bottom - h - pad; break;
            default:   Left = wa.Left + pad; Top = wa.Top + pad; break;
        }
    }

    private void Overlay_MouseDown(object sender, MouseButtonEventArgs e)
    {
        if (_clickThrough || e.ChangedButton != MouseButton.Left) return;
        try { DragMove(); } catch { }
    }

    [DllImport("user32.dll")] private static extern int GetWindowLong(IntPtr hWnd, int nIndex);
    [DllImport("user32.dll")] private static extern int SetWindowLong(IntPtr hWnd, int nIndex, int dwNewLong);
}
