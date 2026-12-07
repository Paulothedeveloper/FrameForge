using System.IO;
using System.Threading;
using System.Windows;
using Application = System.Windows.Application;

namespace FrameForgeApp;

public partial class App : Application
{
    private const string MutexName = @"Local\FrameForge.DesktopApp";
    private const string ActivateEventName = @"Local\FrameForge.DesktopApp.Activate";
    private Mutex? _mutex;
    private EventWaitHandle? _activateEvent;
    private Thread? _activateListener;

    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);

        if (e.Args.Contains("--install", StringComparer.OrdinalIgnoreCase))
        {
            try
            {
                string src = FrameForgeApp.MainWindow.ResolveAppRoot();
                AppInstaller.InstallFrom(src, createDesktopShortcut: !e.Args.Contains("--no-desktop", StringComparer.OrdinalIgnoreCase));
                if (!e.Args.Contains("--silent", StringComparer.OrdinalIgnoreCase))
                    System.Windows.MessageBox.Show("FrameForge v3.0.0 instalado em Programas com atalhos no Menu Iniciar e Área de Trabalho.", "FrameForge", MessageBoxButton.OK, MessageBoxImage.Information);
            }
            catch (Exception ex)
            {
                LogError("Install", ex);
                if (!e.Args.Contains("--silent", StringComparer.OrdinalIgnoreCase))
                    System.Windows.MessageBox.Show("Falha ao instalar: " + ex.Message, "FrameForge", MessageBoxButton.OK, MessageBoxImage.Error);
                Environment.ExitCode = 1;
            }
            Shutdown();
            return;
        }

        if (e.Args.Contains("--uninstall", StringComparer.OrdinalIgnoreCase))
        {
            var ans = System.Windows.MessageBox.Show("Desinstalar o FrameForge do seu computador? (Os backups do histórico em ProgramData são preservados.)", "Desinstalar FrameForge", MessageBoxButton.YesNo, MessageBoxImage.Question);
            if (ans == MessageBoxResult.Yes) AppInstaller.Uninstall();
            Shutdown();
            return;
        }

        DispatcherUnhandledException += (_, ex) =>
        {
            LogError("DispatcherUnhandledException", ex.Exception);
            System.Windows.MessageBox.Show("Erro no FrameForge: " + ex.Exception.Message, "FrameForge", MessageBoxButton.OK, MessageBoxImage.Error);
            ex.Handled = true;
        };

        // Rastro no log: o app sumia depois do login sem deixar nada escrito.
        Log($"inicio pid={Environment.ProcessId} args=[{string.Join(' ', e.Args)}]");
        SessionEnding += (_, se) => Log($"sessao do Windows terminando: {se.ReasonSessionEnding}");
        _mutex = new Mutex(true, MutexName, out bool createdNew);
        // Reinicio como administrador: espera a instancia antiga sair em vez de desistir.
        if (!createdNew && e.Args.Contains("--relaunch"))
        {
            try { createdNew = _mutex.WaitOne(8000); }
            catch (AbandonedMutexException) { createdNew = true; }
        }
        if (!createdNew)
        {
            try
            {
                using var ev = EventWaitHandle.OpenExisting(ActivateEventName);
                ev.Set();
            }
            catch { }
            Log("saindo: ja havia outra instancia");
            Shutdown();
            return;
        }

        _activateEvent = new EventWaitHandle(false, EventResetMode.AutoReset, ActivateEventName);
        var win = new MainWindow();
        MainWindow = win;
        win.Show();
        win.Activate();

        _activateListener = new Thread(() =>
        {
            while (_activateEvent != null)
            {
                try
                {
                    if (!_activateEvent.WaitOne()) break;
                    Dispatcher.Invoke(() =>
                    {
                        if (MainWindow == null) return;
                        if (MainWindow.WindowState == WindowState.Minimized)
                            MainWindow.WindowState = WindowState.Normal;
                        MainWindow.Show();
                        MainWindow.Topmost = true;
                        MainWindow.Activate();
                        MainWindow.Topmost = false;
                    });
                }
                catch { break; }
            }
        }) { IsBackground = true };
        _activateListener.Start();
    }

    protected override void OnExit(ExitEventArgs e)
    {
        try { _activateEvent?.Dispose(); } catch { }
        _activateEvent = null;
        try { _mutex?.ReleaseMutex(); } catch { }
        _mutex?.Dispose();
        Log($"saida pid={Environment.ProcessId} codigo={e.ApplicationExitCode}");
        base.OnExit(e);
    }

    internal static void LogError(string context, Exception ex) => Log($"{context}: {ex}");

    internal static void Log(string text)
    {
        try
        {
            string dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "FrameForge", ".logs");
            Directory.CreateDirectory(dir);
            File.AppendAllText(Path.Combine(dir, "app-shell.log"), $"[{DateTime.Now:yyyy-MM-dd HH:mm:ss}] {text}\r\n");
        }
        catch { }
    }
}
