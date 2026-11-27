using System.Diagnostics;
using System.IO;
using System.Net;
using System.Net.Http;
using System.Net.Sockets;
using System.Windows;
using Microsoft.Web.WebView2.Core;

namespace FrameForgeApp;

public partial class MainWindow : Window
{
    private Process? _server;
    private int _port;

    public MainWindow()
    {
        InitializeComponent();
        Loaded += OnLoaded;
        Closed += OnClosed;
        AppDomain.CurrentDomain.ProcessExit += (_, _) => StopServer();
    }

    private static string ResolveAppRoot()
    {
        string baseDir = AppContext.BaseDirectory;
        if (File.Exists(Path.Combine(baseDir, "server.js"))) return baseDir;
        string? parent = Directory.GetParent(baseDir.TrimEnd(Path.DirectorySeparatorChar))?.FullName;
        if (parent != null && File.Exists(Path.Combine(parent, "server.js"))) return parent;
        string fallback = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "FrameForge");
        return fallback;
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
        try
        {
            string root = ResolveAppRoot();
            string serverJs = Path.Combine(root, "server.js");
            if (!File.Exists(serverJs))
            {
                LoadingText.Text = "server.js não encontrado.";
                LoadingSub.Text = root;
                return;
            }

            _port = FindFreePort();
            var psi = new ProcessStartInfo
            {
                FileName = "node",
                Arguments = $"\"{serverJs}\" --port {_port}",
                WorkingDirectory = root,
                UseShellExecute = false,
                CreateNoWindow = true,
                WindowStyle = ProcessWindowStyle.Hidden,
            };
            _server = Process.Start(psi);

            string url = $"http://127.0.0.1:{_port}/";
            using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(1) };
            bool ready = false;
            for (int i = 0; i < 60 && !ready; i++)
            {
                try
                {
                    using var r = await http.GetAsync(url);
                    if (r.IsSuccessStatusCode) ready = true;
                }
                catch { }
                if (!ready) await Task.Delay(200);
            }

            if (!ready)
            {
                LoadingText.Text = "O motor local não respondeu.";
                LoadingSub.Text = "Verifique se o Node.js está instalado.";
                return;
            }

            string userData = Path.Combine(root, "app-profile-wv2");
            var env = await CoreWebView2Environment.CreateAsync(null, userData);
            await Web.EnsureCoreWebView2Async(env);
            Web.CoreWebView2.Settings.AreDefaultContextMenusEnabled = false;
            Web.CoreWebView2.Settings.AreDevToolsEnabled = false;
            Web.CoreWebView2.Settings.IsStatusBarEnabled = false;
            Web.CoreWebView2.NavigationCompleted += (_, _) =>
            {
                LoadingOverlay.Visibility = Visibility.Collapsed;
                StatusHint.Text = "";
            };
            Web.CoreWebView2.Navigate(url);
        }
        catch (Exception ex)
        {
            LoadingText.Text = "Falha ao iniciar o FrameForge.";
            LoadingSub.Text = ex.Message;
        }
    }

    private void OnClosed(object? sender, EventArgs e) => StopServer();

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
