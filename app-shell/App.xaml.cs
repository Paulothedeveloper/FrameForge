using System.IO;
using System.Threading;
using System.Windows;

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
        DispatcherUnhandledException += (_, ex) =>
        {
            LogError("DispatcherUnhandledException", ex.Exception);
            MessageBox.Show("Erro no FrameForge: " + ex.Exception.Message, "FrameForge", MessageBoxButton.OK, MessageBoxImage.Error);
            ex.Handled = true;
        };

        _mutex = new Mutex(true, MutexName, out bool createdNew);
        if (!createdNew)
        {
            try
            {
                using var ev = EventWaitHandle.OpenExisting(ActivateEventName);
                ev.Set();
            }
            catch { }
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
        base.OnExit(e);
    }

    internal static void LogError(string context, Exception ex)
    {
        try
        {
            string dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "FrameForge", ".logs");
            Directory.CreateDirectory(dir);
            File.AppendAllText(Path.Combine(dir, "app-shell.log"), $"[{DateTime.Now:yyyy-MM-dd HH:mm:ss}] {context}: {ex}\r\n");
        }
        catch { }
    }
}
