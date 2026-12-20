namespace FrameForgeApp;

// Decisoes de ciclo de vida da janela sem depender de WPF, para testar os cenarios
// que ja quebraram (tests/app-shell). Quem chama passa as acoes reais.
internal static class ShellLifecycle
{
    // Reinicio como administrador: so para o servidor e fecha depois do "Sim" no UAC.
    // Cancelar o UAC lanca excecao em startElevated e a janela segue com o motor ligado.
    internal static bool RelaunchAsAdmin(Action startElevated, Action stopServer, Action close)
    {
        try { startElevated(); }
        catch { return false; }
        stopServer();
        close();
        return true;
    }

    // Instancia unica: com --relaunch espera a instancia antiga soltar o mutex em vez de desistir.
    internal static bool AcquireInstance(bool createdNew, IEnumerable<string> args, Func<bool> waitForOld)
    {
        if (createdNew) return true;
        if (!args.Contains("--relaunch")) return false;
        try { return waitForOld(); }
        catch (AbandonedMutexException) { return true; }
    }

    // Servidor caiu: nao religa quando a janela esta fechando (o proprio fechamento matou o node).
    internal static bool ShouldRestartServer(bool closing, int recoveryAttempts) =>
        !closing && recoveryAttempts < 3;
}
