using System.Diagnostics;
using System.Threading;

namespace FrameForgeApp;

// Regras de instancia unica, reinicio como administrador e fechamento, sem depender da interface.
// Testadas em tests/shell (cenarios do commit 8ade42a): UAC cancelado, instancia antiga viva e fechamento com o motor ocupado.
internal static class ShellLifecycle
{
    internal const string RelaunchArg = "--relaunch";
    internal const int RelaunchWaitMs = 8000;

    // Instancia antiga ainda viva: o reinicio como administrador espera ela soltar o mutex; abertura comum desiste na hora.
    internal static bool ShouldRun(bool createdNew, IEnumerable<string> args, Func<int, bool> waitForOldInstance)
    {
        if (createdNew) return true;
        if (!args.Contains(RelaunchArg)) return false;
        try { return waitForOldInstance(RelaunchWaitMs); }
        catch (AbandonedMutexException) { return true; }
    }

    // So para o servidor e fecha depois do "Sim" no UAC: cancelar lanca excecao e a janela segue com o motor.
    internal static bool RelaunchAsAdmin(bool isElevated, Action startElevated, Action stopServer, Action close)
    {
        if (isElevated) return false;
        try { startElevated(); }
        catch { return false; }
        try
        {
            stopServer();
            close();
        }
        catch { }
        return true;
    }

    // Fechamento durante uma operacao: mata a arvore inteira (node e o PowerShell filho) e nunca lanca.
    internal static void StopServer(Process? server)
    {
        try
        {
            if (server is { HasExited: false })
                server.Kill(entireProcessTree: true);
        }
        catch { }
        try { server?.Dispose(); } catch { }
    }
}
