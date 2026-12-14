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
using System.Windows.Threading;
using Microsoft.Web.WebView2.Core;
using IOPath = System.IO.Path;
using Color = System.Windows.Media.Color;
using Point = System.Windows.Point;
using Size = System.Windows.Size;
using WinForms = System.Windows.Forms;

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
    private WinForms.NotifyIcon? _tray;
    private readonly DispatcherTimer _nativePerfTimer = new() { Interval = TimeSpan.FromMilliseconds(1500) };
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
    private DispatcherTimer? _navWatchdog;
    private const int NavTimeoutSec = 20;
    private const string WebView2RepairUrl = "https://go.microsoft.com/fwlink/p/?LinkId=2124703";
    private string _stageText = "Iniciando motor local...";

    private static readonly SolidColorBrush BrushOff = new(Color.FromRgb(0x26, 0x23, 0x1F));
    private static readonly SolidColorBrush BrushCold = new(Color.FromRgb(0x5F, 0xA8, 0xD3));
    private static readonly SolidColorBrush BrushBrass = new(Color.FromRgb(0xE8, 0xB9, 0x31));
    private static readonly SolidColorBrush BrushPaper = new(Color.FromRgb(0xEC, 0xE6, 0xDA));

    public MainWindow()
    {
        InitializeComponent();
        BuildSplashVisuals();
        SetupAdminButton();
        SetupTray();
        _nativePerfTimer.Tick += (_, _) => PushNativeTelemetry();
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

    internal static string ResolveAppRoot()
    {
        string baseDir = AppContext.BaseDirectory;
        if (File.Exists(IOPath.Combine(baseDir, "server.js"))) return baseDir;
        string? parent = Directory.GetParent(baseDir.TrimEnd(IOPath.DirectorySeparatorChar))?.FullName;
        if (parent != null && File.Exists(IOPath.Combine(parent, "server.js"))) return parent;
        if (File.Exists(IOPath.Combine(AppInstaller.InstallDir, "server.js"))) return AppInstaller.InstallDir;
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
            if (!CheckWebView2Runtime()) return;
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
            Web.CoreWebView2.NavigationCompleted += (_, args) =>
            {
                if (!args.IsSuccess)
                {
                    App.Log($"WebView2: navegacao falhou ({args.WebErrorStatus}) url={_appUrl}");
                    // So a primeira carga vira tela de erro; depois disso o watchdog do servidor tenta de novo.
                    if (!_webReady)
                        ShowStartupError("A interface não carregou.", $"Erro de navegação: {args.WebErrorStatus}. Feche e abra o FrameForge de novo; se repetir, reinstale o WebView2 Runtime: {WebView2RepairUrl}");
                    return;
                }
                _navWatchdog?.Stop();
                _recoveryAttempts = 0;
                _stageText = "Pronto";
                _webReady = true;
                if (!_nativePerfTimer.IsEnabled) _nativePerfTimer.Start();
                PushNativeTelemetry();
                if (!SystemParameters.ClientAreaAnimation || _sw.Elapsed.TotalSeconds >= MinIntroSec)
                {
                    TriggerHandoff();
                }
            };
            // Sem NavigationCompleted em alguns segundos: tela de erro em vez de tela preta.
            _navWatchdog = new DispatcherTimer { Interval = TimeSpan.FromSeconds(NavTimeoutSec) };
            _navWatchdog.Tick += (_, _) =>
            {
                _navWatchdog?.Stop();
                if (_webReady || _closing) return;
                App.Log($"WebView2: navegacao nao completou em {NavTimeoutSec}s url={_appUrl}");
                ShowStartupError("A interface não respondeu a tempo.", $"Feche e abra o FrameForge de novo; se repetir, reinstale o WebView2 Runtime: {WebView2RepairUrl}");
            };
            _navWatchdog.Start();
            Web.CoreWebView2.Navigate(_appUrl);
        }
        catch (WebView2RuntimeNotFoundException ex)
        {
            App.LogError("WebView2: runtime ausente", ex);
            ShowStartupError("WebView2 Runtime não encontrado.", $"Instale o WebView2 Runtime da Microsoft e abra o FrameForge de novo: {WebView2RepairUrl}");
        }
        catch (Exception ex)
        {
            App.LogError("MainWindow.OnLoaded", ex);
            ShowStartupError("Falha ao iniciar o FrameForge.", ex.Message);
        }
    }

    // Confere o WebView2Loader.dll e a versao do runtime antes de criar o ambiente.
    private bool CheckWebView2Runtime()
    {
        string baseDir = AppContext.BaseDirectory;
        string arch = RuntimeInformation.ProcessArchitecture switch
        {
            Architecture.Arm64 => "win-arm64",
            Architecture.X86 => "win-x86",
            _ => "win-x64",
        };
        string[] loaderPaths =
        {
            IOPath.Combine(baseDir, "WebView2Loader.dll"),
            IOPath.Combine(baseDir, "runtimes", arch, "native", "WebView2Loader.dll"),
        };
        string? loader = loaderPaths.FirstOrDefault(File.Exists);
        if (loader == null)
        {
            App.Log($"WebView2: WebView2Loader.dll ausente em {string.Join(" | ", loaderPaths)}");
            ShowStartupError("Arquivo WebView2Loader.dll ausente.", "A instalação do FrameForge está incompleta. Reinstale o FrameForge (FrameForge.exe --install) para copiar o WebView2Loader.dll junto do FrameForge.exe.");
            return false;
        }

        string? version;
        try { version = CoreWebView2Environment.GetAvailableBrowserVersionString(); }
        catch (Exception ex)
        {
            App.LogError("WebView2: runtime ausente", ex);
            version = null;
        }
        if (string.IsNullOrWhiteSpace(version))
        {
            ShowStartupError("WebView2 Runtime não encontrado.", $"Instale o WebView2 Runtime da Microsoft e abra o FrameForge de novo: {WebView2RepairUrl}");
            return false;
        }
        App.Log($"WebView2: runtime {version} loader={loader}");
        return true;
    }

    // Tela de erro clara no lugar do splash (nunca deixa a janela preta).
    private void ShowStartupError(string title, string detail)
    {
        _navWatchdog?.Stop();
        StopSplashAnimation();
        LoadingOverlay.BeginAnimation(OpacityProperty, null);
        LoadingOverlay.Opacity = 1;
        LoadingOverlay.Visibility = Visibility.Visible;
        App.Log($"tela de erro: {title} {detail}");
        LoadingText.Text = title;
        LoadingSub.Text = detail + "  Log: %LocalAppData%\\FrameForge\\.logs\\app-shell.log";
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
            if (kind == "ff-elevate") { RelaunchAsAdmin(); return; }
            if (kind == "ff-autostart")
            {
                bool want = root.TryGetProperty("enabled", out var en) ? en.GetBoolean() : !AppInstaller.GetAutostart();
                try { AppInstaller.SetAutostart(want); } catch { }
                PushNativeTelemetry();
                return;
            }
            if (kind == "ff-check-update") { _ = CheckUpdateAsync(); return; }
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

    private void SetupAdminButton()
    {
        if (AdminTopBtn == null) return;
        if (AppInstaller.IsElevated())
        {
            AdminTopBtn.Content = "ADMIN ATIVO";
            AdminTopBtn.Foreground = new SolidColorBrush(Color.FromRgb(0x6B, 0xD1, 0x8F));
            AdminTopBtn.IsEnabled = false;
            AdminTopBtn.ToolTip = "Executando com privilégios de Administrador";
        }
    }

    private void Elevate_Click(object sender, RoutedEventArgs e) => RelaunchAsAdmin();

    private void RelaunchAsAdmin()
    {
        if (AppInstaller.IsElevated()) return;
        try
        {
            string exe = Environment.ProcessPath ?? AppInstaller.InstalledExe;
            // So para o servidor depois do "Sim" no UAC: cancelar lancava excecao e deixava a janela sem motor.
            Process.Start(new ProcessStartInfo(exe, "--relaunch") { UseShellExecute = true, Verb = "runas" });
            StopServer();
            Close();
        }
        catch { }
    }

    private void SetupTray()
    {
        try
        {
            string icoPath = IOPath.Combine(ResolveAppRoot(), "favicon.ico");
            var icon = File.Exists(icoPath)
                ? new System.Drawing.Icon(icoPath)
                : System.Drawing.SystemIcons.Application;
            var menu = new WinForms.ContextMenuStrip();
            menu.Items.Add("Abrir FrameForge", null, (_, _) => Dispatcher.Invoke(RestoreFromTray));
            menu.Items.Add("Overlay FPS (Ctrl+Shift+F)", null, (_, _) => Dispatcher.Invoke(() => SetHudVisible(_hud == null || !_hud.IsVisible)));
            menu.Items.Add("Gravar Benchmark (Ctrl+Shift+R)", null, (_, _) => Dispatcher.Invoke(ToggleBench));
            if (!AppInstaller.IsElevated())
                menu.Items.Add("Reiniciar como Administrador", null, (_, _) => Dispatcher.Invoke(RelaunchAsAdmin));
            menu.Items.Add(new WinForms.ToolStripSeparator());
            menu.Items.Add("Sair", null, (_, _) => Dispatcher.Invoke(Close));

            _tray = new WinForms.NotifyIcon
            {
                Icon = icon,
                Text = "FrameForge v3.1.0",
                ContextMenuStrip = menu,
                Visible = true,
            };
            _tray.DoubleClick += (_, _) => Dispatcher.Invoke(RestoreFromTray);
        }
        catch { }
    }

    private void RestoreFromTray()
    {
        Show();
        if (WindowState == WindowState.Minimized) WindowState = WindowState.Normal;
        Activate();
    }

    private void PushNativeTelemetry()
    {
        try
        {
            var m = _fps.Read();
            Web.CoreWebView2?.PostWebMessageAsJson(JsonSerializer.Serialize(new
            {
                type = "ff-native-perf",
                cpuPct = m.CpuPct,
                ramUsedGb = Math.Round(m.RamUsedGb, 1),
                ramTotalGb = Math.Round(m.RamTotalGb, 1),
                ramPct = m.RamPct,
                elevated = AppInstaller.IsElevated(),
                autostart = AppInstaller.GetAutostart(),
                version = AppInstaller.AppVersion
            }));
        }
        catch { }
    }

    private async Task CheckUpdateAsync()
    {
        try
        {
            using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(6) };
            http.DefaultRequestHeaders.UserAgent.ParseAdd("FrameForge/" + AppInstaller.AppVersion);
            string json = await http.GetStringAsync("https://api.github.com/repos/Paulothedeveloper/FrameForge/tags?per_page=1");
            using var doc = JsonDocument.Parse(json);
            string latest = doc.RootElement.GetArrayLength() > 0
                ? (doc.RootElement[0].GetProperty("name").GetString() ?? "v" + AppInstaller.AppVersion)
                : "v" + AppInstaller.AppVersion;
            bool upToDate = string.Equals(latest.TrimStart('v'), AppInstaller.AppVersion, StringComparison.OrdinalIgnoreCase);
            Dispatcher.Invoke(() => Web.CoreWebView2?.PostWebMessageAsJson(JsonSerializer.Serialize(new
            {
                type = "ff-update-status",
                ok = true,
                latest,
                current = "v" + AppInstaller.AppVersion,
                upToDate
            })));
        }
        catch (Exception ex)
        {
            Dispatcher.Invoke(() => Web.CoreWebView2?.PostWebMessageAsJson(JsonSerializer.Serialize(new
            {
                type = "ff-update-status",
                ok = false,
                error = ex.Message
            })));
        }
    }

    private void OnClosed(object? sender, EventArgs e)
    {
        _closing = true;
        _navWatchdog?.Stop();
        _nativePerfTimer.Stop();
        try { if (_tray != null) { _tray.Visible = false; _tray.Dispose(); _tray = null; } } catch { }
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
