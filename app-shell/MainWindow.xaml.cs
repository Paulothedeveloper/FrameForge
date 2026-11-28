using System.Diagnostics;
using System.IO;
using System.Net;
using System.Net.Http;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Text.Json;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Shapes;
using Microsoft.Web.WebView2.Core;
using IOPath = System.IO.Path;

namespace FrameForgeApp;

public partial class MainWindow : Window
{
    private Process? _server;
    private int _port;
    private string _appRoot = "";
    private string _appUrl = "";
    private bool _closing;
    private int _recoveryAttempts;
    private readonly FpsTracker _fps = new();
    private OverlayWindow? _hud;
    private OverlayConfig _hudCfg = new();
    private HwndSource? _hwndSource;
    private const int HotkeyHudId = 0x4646; // 'FF'
    private const int HotkeyBenchId = 0x4647; // 'FG'
    private const uint ModCtrlShift = 0x0002 | 0x0004;
    private const uint VkF = 0x46;
    private const uint VkR = 0x52;
    private const int WmHotkey = 0x0312;
    [DllImport("user32.dll")] private static extern bool RegisterHotKey(IntPtr hWnd, int id, uint fsModifiers, uint vk);
    [DllImport("user32.dll")] private static extern bool UnregisterHotKey(IntPtr hWnd, int id);

    // 60fps kinetic opening state
    private const int SegCount = 24;
    private const int SparkCount = 16;
    private const double MinIntroSec = 1.45;
    private readonly System.Windows.Shapes.Path[] _segs = new System.Windows.Shapes.Path[SegCount];
    private readonly Line[] _sparks = new Line[SparkCount];
    private readonly double[] _sparkAngles = new double[SparkCount];
    private readonly double[] _sparkPhases = new double[SparkCount];
    private readonly Stopwatch _sw = new();
    private bool _animActive;
    private bool _webReady;
    private bool _handoffStarted;
    private string _stageText = "Iniciando motor local...";

    private static readonly SolidColorBrush BrushOff = new(Color.FromRgb(0x26, 0x23, 0x1F));
    private static readonly SolidColorBrush BrushCold = new(Color.FromRgb(0x5F, 0xA8, 0xD3));
    private static readonly SolidColorBrush BrushBrass = new(Color.FromRgb(0xE8, 0xB9, 0x31));
    private static readonly SolidColorBrush BrushPaper = new(Color.FromRgb(0xEC, 0xE6, 0xDA));

    public MainWindow()
    {
        InitializeComponent();
        BuildSplashVisuals();
        Loaded += OnLoaded;
        SourceInitialized += (_, _) =>
        {
            _hwndSource = HwndSource.FromVisual(this) as HwndSource;
            if (_hwndSource != null)
            {
                _hwndSource.AddHook(WndProc);
                try { RegisterHotKey(_hwndSource.Handle, HotkeyHudId, ModCtrlShift, VkF); } catch { }
                try { RegisterHotKey(_hwndSource.Handle, HotkeyBenchId, ModCtrlShift, VkR); } catch { }
            }
        };
        Closed += OnClosed;
        AppDomain.CurrentDomain.ProcessExit += (_, _) => StopServer();
    }

    private void BuildSplashVisuals()
    {
        double cx = 85, cy = 85, r = 68;
        for (int i = 0; i < SegCount; i++)
        {
            double a0 = (-90 + i * (360.0 / SegCount) + 2.5) * Math.PI / 180.0;
            double a1 = (-90 + (i + 1) * (360.0 / SegCount) - 2.5) * Math.PI / 180.0;
            var p0 = new Point(cx + r * Math.Cos(a0), cy + r * Math.Sin(a0));
            var p1 = new Point(cx + r * Math.Cos(a1), cy + r * Math.Sin(a1));
            var fig = new PathFigure { StartPoint = p0 };
            fig.Segments.Add(new ArcSegment(p1, new Size(r, r), 0, false, SweepDirection.Clockwise, true));
            var seg = new System.Windows.Shapes.Path
            {
                Data = new PathGeometry(new[] { fig }),
                Stroke = BrushOff,
                StrokeThickness = 6,
                StrokeStartLineCap = PenLineCap.Flat,
                StrokeEndLineCap = PenLineCap.Flat,
            };
            _segs[i] = seg;
            RingCanvas.Children.Add(seg);
        }

        for (int i = 0; i < SparkCount; i++)
        {
            _sparkAngles[i] = (i * (360.0 / SparkCount) + (i % 3) * 7.0) * Math.PI / 180.0;
            _sparkPhases[i] = (i * 0.19) % 1.0;
            var line = new Line
            {
                Stroke = i % 3 == 0 ? BrushPaper : BrushBrass,
                StrokeThickness = i % 2 == 0 ? 1.8 : 1.2,
                Opacity = 0,
            };
            _sparks[i] = line;
            SplashCanvas.Children.Add(line);
        }

        PositionBrackets(42);
    }

    private void PositionBrackets(double inset)
    {
        Canvas.SetLeft(BrTL, inset); Canvas.SetTop(BrTL, inset);
        Canvas.SetLeft(BrTR, 560 - inset - 16); Canvas.SetTop(BrTR, inset);
        Canvas.SetLeft(BrBL, inset); Canvas.SetTop(BrBL, 360 - inset - 16);
        Canvas.SetLeft(BrBR, 560 - inset - 16); Canvas.SetTop(BrBR, 360 - inset - 16);
    }

    private void StartSplashAnimation()
    {
        if (!SystemParameters.ClientAreaAnimation)
        {
            MarkScale.ScaleX = 1.08;
            MarkScale.ScaleY = 1.08;
            TitleGroup.Opacity = 1;
            PositionBrackets(18);
            for (int i = 0; i < SegCount; i++) _segs[i].Stroke = BrushBrass;
            LoadingText.Text = "100%  ·  Pronto";
            return;
        }
        _sw.Restart();
        _animActive = true;
        CompositionTarget.Rendering += OnSplashTick;
    }

    private void StopSplashAnimation()
    {
        if (!_animActive) return;
        _animActive = false;
        CompositionTarget.Rendering -= OnSplashTick;
    }

    private void OnSplashTick(object? sender, EventArgs e)
    {
        double t = _sw.Elapsed.TotalSeconds;
        double p = Math.Clamp(t / MinIntroSec, 0.0, 1.0);
        // Smooth ease-out-cubic for scale & brackets, accelerating sweep for calibration ring
        double ease = 1.0 - Math.Pow(1.0 - p, 3.0);
        double scale = 0.84 + 0.28 * ease;
        MarkScale.ScaleX = scale;
        MarkScale.ScaleY = scale;
        PositionBrackets(42.0 - 24.0 * ease);

        int lit = (int)Math.Round(p * SegCount);
        for (int i = 0; i < SegCount; i++)
        {
            if (i < lit)
                _segs[i].Stroke = i < 6 ? BrushCold : (i >= SegCount - 3 ? BrushPaper : BrushBrass);
            else
                _segs[i].Stroke = BrushOff;
        }

        // Radial calibration streaks shooting outward during mid-sweep (0.2s -> 1.3s)
        double streakPower = p > 0.15 && p < 0.95 ? Math.Sin((p - 0.15) / 0.80 * Math.PI) : 0.0;
        double scx = 280, scy = 112;
        for (int i = 0; i < SparkCount; i++)
        {
            var ln = _sparks[i];
            if (streakPower <= 0.02) { ln.Opacity = 0; continue; }
            double phase = (_sparkPhases[i] + t * (1.4 + p * 2.2)) % 1.0;
            double r0 = 76 + phase * 115;
            double len = 10 + streakPower * 22;
            double a = _sparkAngles[i];
            ln.X1 = scx + r0 * Math.Cos(a);
            ln.Y1 = scy + r0 * Math.Sin(a);
            ln.X2 = scx + (r0 + len) * Math.Cos(a);
            ln.Y2 = scy + (r0 + len) * Math.Sin(a);
            ln.Opacity = streakPower * (1.0 - phase) * 0.85;
        }

        if (p >= 0.45)
        {
            double tp = Math.Clamp((p - 0.45) / 0.35, 0.0, 1.0);
            TitleGroup.Opacity = 1.0 - Math.Pow(1.0 - tp, 2.0);
        }

        int pct = (int)Math.Round(p * 100);
        LoadingText.Text = $"{pct}%  ·  {_stageText}";

        if (_webReady && p >= 1.0 && !_handoffStarted)
        {
            TriggerHandoff();
        }
    }

    private void TriggerHandoff()
    {
        if (_handoffStarted) return;
        _handoffStarted = true;
        StopSplashAnimation();
        StatusHint.Text = "";
        if (!SystemParameters.ClientAreaAnimation)
        {
            LoadingOverlay.Visibility = Visibility.Collapsed;
            return;
        }
        var fade = new DoubleAnimation(1.0, 0.0, TimeSpan.FromMilliseconds(160))
        {
            EasingFunction = new QuadraticEase { EasingMode = EasingMode.EaseIn }
        };
        fade.Completed += (_, _) => LoadingOverlay.Visibility = Visibility.Collapsed;
        LoadingOverlay.BeginAnimation(OpacityProperty, fade);
    }

    private static string ResolveAppRoot()
    {
        string baseDir = AppContext.BaseDirectory;
        if (File.Exists(IOPath.Combine(baseDir, "server.js"))) return baseDir;
        string? parent = Directory.GetParent(baseDir.TrimEnd(IOPath.DirectorySeparatorChar))?.FullName;
        if (parent != null && File.Exists(IOPath.Combine(parent, "server.js"))) return parent;
        return IOPath.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "FrameForge");
    }

    private static int FindFreePort(int start = 47300, int end = 47399)
    {
        for (int p = start; p <= end; p++)
        {
            try
            {
                using var l = new TcpListener(IPAddress.Loopback, p);
                l.Start();
                l.Stop();
                return p;
            }
            catch { }
        }
        throw new InvalidOperationException("Nenhuma porta local livre entre 47300 e 47399.");
    }

    private async void OnLoaded(object sender, RoutedEventArgs e)
    {
        StartSplashAnimation();
        try
        {
            string root = ResolveAppRoot();
            string serverJs = IOPath.Combine(root, "server.js");
            if (!File.Exists(serverJs))
            {
                StopSplashAnimation();
                LoadingText.Text = "server.js não encontrado.";
                LoadingSub.Text = root;
                return;
            }

            _appRoot = root;
            _stageText = "Abrindo porta local...";
            _port = FindFreePort();
            StartNodeServer();

            _stageText = "Aguardando motor local...";
            _appUrl = $"http://127.0.0.1:{_port}/";
            using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(1) };
            bool ready = false;
            for (int i = 0; i < 60 && !ready; i++)
            {
                try
                {
                    using var r = await http.GetAsync(_appUrl);
                    if (r.IsSuccessStatusCode) ready = true;
                }
                catch { }
                if (!ready) await Task.Delay(200);
            }

            if (!ready)
            {
                StopSplashAnimation();
                LoadingText.Text = "O motor local não respondeu.";
                LoadingSub.Text = "Verifique se o Node.js está instalado.";
                return;
            }

            _stageText = "Carregando interface...";
            string userData = IOPath.Combine(root, "app-profile-wv2");
            // Prevent Windows 11 WebView2 occlusion / hybrid-GPU black screen stalls
            var envOpts = new CoreWebView2EnvironmentOptions("--disable-features=CalculateNativeWinOcclusion --disable-gpu-vsync");
            var env = await CoreWebView2Environment.CreateAsync(null, userData, envOpts);
            await Web.EnsureCoreWebView2Async(env);
            Web.CoreWebView2.Settings.AreDefaultContextMenusEnabled = false;
            Web.CoreWebView2.Settings.AreDevToolsEnabled = false;
            Web.CoreWebView2.Settings.IsStatusBarEnabled = false;
            Web.CoreWebView2.WebMessageReceived += OnWebMessage;
            Web.CoreWebView2.ProcessFailed += OnWebProcessFailed;
            StateChanged += (_, _) =>
            {
                if (WindowState != WindowState.Minimized)
                {
                    Web.Visibility = Visibility.Visible;
                    Web.InvalidateVisual();
                }
            };
            Web.CoreWebView2.NavigationCompleted += (_, _) =>
            {
                _recoveryAttempts = 0;
                _stageText = "Pronto";
                _webReady = true;
                if (!SystemParameters.ClientAreaAnimation || _sw.Elapsed.TotalSeconds >= MinIntroSec)
                {
                    TriggerHandoff();
                }
            };
            Web.CoreWebView2.Navigate(_appUrl);
        }
        catch (Exception ex)
        {
            StopSplashAnimation();
            App.LogError("MainWindow.OnLoaded", ex);
            LoadingText.Text = "Falha ao iniciar o FrameForge.";
            LoadingSub.Text = ex.Message;
        }
    }

    private IntPtr WndProc(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        if (msg == WmHotkey)
        {
            int id = wParam.ToInt32();
            if (id == HotkeyHudId) { SetHudVisible(_hud == null || !_hud.IsVisible); handled = true; }
            else if (id == HotkeyBenchId) { ToggleBench(); handled = true; }
        }
        return IntPtr.Zero;
    }

    private void ToggleBench()
    {
        if (!_fps.IsRecording)
        {
            if (_hud == null || !_hud.IsVisible) SetHudVisible(true);
            _fps.StartRecording();
            Web.CoreWebView2?.PostWebMessageAsJson(JsonSerializer.Serialize(new { type = "ff-bench", recording = true }));
        }
        else
        {
            var r = _fps.StopRecording();
            if (r is { } res)
                Web.CoreWebView2?.PostWebMessageAsJson(JsonSerializer.Serialize(new { type = "ff-bench", recording = false, avgFps = res.AvgFps, low1 = res.OnePctLow, low01 = res.PointOnePctLow, p99 = res.P99Ms, frames = res.FrameCount, dur = res.DurationSec, file = IOPath.GetFileName(res.CsvPath) }));
        }
    }

    private void ToggleHud_Click(object sender, RoutedEventArgs e) => SetHudVisible(_hud == null || !_hud.IsVisible);

    private void SetHudVisible(bool show)
    {
        if (show)
        {
            _hud ??= new OverlayWindow(_fps);
            _hud.Configure(_hudCfg);
            _hud.Show();
        }
        else
        {
            _hud?.Hide();
        }
        if (HudTopBtn != null)
            HudTopBtn.Content = (_hud != null && _hud.IsVisible) ? "Overlay FPS: ON" : "Overlay FPS";
    }

    private void OnWebMessage(object? sender, CoreWebView2WebMessageReceivedEventArgs e)
    {
        try
        {
            using var doc = JsonDocument.Parse(e.WebMessageAsJson);
            var root = doc.RootElement;
            if (!root.TryGetProperty("type", out var tProp)) return;
            string kind = tProp.GetString() ?? "";
            if (kind == "ff-bench-toggle") { ToggleBench(); return; }
            if (kind == "ff-bench-open")
            {
                try { Directory.CreateDirectory(FpsTracker.BenchmarksDir); Process.Start(new ProcessStartInfo("explorer.exe", FpsTracker.BenchmarksDir) { UseShellExecute = true }); } catch { }
                return;
            }
            if (kind == "ff-hud-pos" && root.TryGetProperty("corner", out var cp))
            {
                if (_hud == null || !_hud.IsVisible) SetHudVisible(true);
                _hud?.SetCorner(cp.GetString() ?? "tl");
                return;
            }
            if (kind != "ff-hud") return;
            if (root.TryGetProperty("config", out var c))
            {
                _hudCfg = new OverlayConfig(
                    Layout: c.TryGetProperty("layout", out var v1) ? (v1.GetString() ?? "pro") : _hudCfg.Layout,
                    ClickThrough: c.TryGetProperty("clickThrough", out var v2) ? v2.GetBoolean() : _hudCfg.ClickThrough,
                    OpacityPct: c.TryGetProperty("opacity", out var v3) ? v3.GetInt32() : _hudCfg.OpacityPct,
                    ShowFps: c.TryGetProperty("showFps", out var v4) ? v4.GetBoolean() : _hudCfg.ShowFps,
                    ShowGraph: c.TryGetProperty("showGraph", out var v5) ? v5.GetBoolean() : _hudCfg.ShowGraph,
                    ShowCpu: c.TryGetProperty("showCpu", out var v6) ? v6.GetBoolean() : _hudCfg.ShowCpu,
                    ShowRam: c.TryGetProperty("showRam", out var v7) ? v7.GetBoolean() : _hudCfg.ShowRam,
                    ShowPing: c.TryGetProperty("showPing", out var v8) ? v8.GetBoolean() : _hudCfg.ShowPing,
                    AccentHex: c.TryGetProperty("accent", out var v9) ? (v9.GetString() ?? "E8B931") : _hudCfg.AccentHex,
                    Scale: c.TryGetProperty("scale", out var v10) ? (v10.GetString() ?? "normal") : _hudCfg.Scale);
                _hud?.Configure(_hudCfg);
            }
            if (root.TryGetProperty("visible", out var vis)) SetHudVisible(vis.GetBoolean());
        }
        catch { }
    }

    private void StartNodeServer()
    {
        StopServer();
        string serverJs = IOPath.Combine(_appRoot, "server.js");
        var psi = new ProcessStartInfo
        {
            FileName = "node",
            Arguments = $"\"{serverJs}\" --port {_port}",
            WorkingDirectory = _appRoot,
            UseShellExecute = false,
            CreateNoWindow = true,
            WindowStyle = ProcessWindowStyle.Hidden,
        };
        _server = Process.Start(psi);
        if (_server != null)
        {
            _server.EnableRaisingEvents = true;
            _server.Exited += (_, _) =>
            {
                if (_closing || _recoveryAttempts >= 3) return;
                _recoveryAttempts++;
                Dispatcher.BeginInvoke(async () =>
                {
                    if (_closing) return;
                    StartNodeServer();
                    await Task.Delay(700);
                    try { Web.CoreWebView2?.Navigate(_appUrl); } catch { }
                });
            };
        }
    }

    private void OnWebProcessFailed(object? sender, CoreWebView2ProcessFailedEventArgs e)
    {
        App.LogError($"WebView2.ProcessFailed ({e.ProcessFailedKind})", new Exception(e.Reason.ToString()));
        if (_closing || _recoveryAttempts >= 4) return;
        _recoveryAttempts++;
        Dispatcher.BeginInvoke(async () =>
        {
            if (_closing) return;
            await Task.Delay(250);
            try
            {
                if (e.ProcessFailedKind == CoreWebView2ProcessFailedKind.GpuProcessExited ||
                    e.ProcessFailedKind == CoreWebView2ProcessFailedKind.RenderProcessExited ||
                    e.ProcessFailedKind == CoreWebView2ProcessFailedKind.RenderProcessUnresponsive)
                {
                    Web.CoreWebView2?.Reload();
                }
                else
                {
                    Web.CoreWebView2?.Navigate(_appUrl);
                }
            }
            catch { }
        });
    }

    private void OnClosed(object? sender, EventArgs e)
    {
        _closing = true;
        if (_hwndSource != null)
        {
            try { UnregisterHotKey(_hwndSource.Handle, HotkeyHudId); } catch { }
            try { UnregisterHotKey(_hwndSource.Handle, HotkeyBenchId); } catch { }
            _hwndSource.RemoveHook(WndProc);
        }
        try { _hud?.Close(); _hud = null; } catch { }
        try { _fps.Dispose(); } catch { }
        StopSplashAnimation();
        StopServer();
    }

    private void StopServer()
    {
        try
        {
            if (_server is { HasExited: false })
                _server.Kill(entireProcessTree: true);
        }
        catch { }
        try { _server?.Dispose(); } catch { }
        _server = null;
    }

    private void Min_Click(object sender, RoutedEventArgs e) => WindowState = WindowState.Minimized;
    private void Max_Click(object sender, RoutedEventArgs e) =>
        WindowState = WindowState == WindowState.Maximized ? WindowState.Normal : WindowState.Maximized;
    private void Close_Click(object sender, RoutedEventArgs e) => Close();
}
