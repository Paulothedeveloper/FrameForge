// Cenarios que ja quebraram na janela principal (commit 8ade42a e afins).
// Uso: dotnet run --project tests/app-shell  (sai com codigo 1 se algo falhar)
using System.ComponentModel;
using FrameForgeApp;

int fails = 0;
void Check(string name, Action fn)
{
    try { fn(); Console.WriteLine("PASS  " + name); }
    catch (Exception e) { fails++; Console.WriteLine("FAIL  " + name + " -> " + e.Message); }
}
void Assert(bool cond, string msg) { if (!cond) throw new Exception(msg); }

Check("UAC cancelado nao para o servidor nem fecha a janela", () =>
{
    var steps = new List<string>();
    bool ok = ShellLifecycle.RelaunchAsAdmin(
        () => throw new Win32Exception(1223, "A operacao foi cancelada pelo usuario."),
        () => steps.Add("stop"),
        () => steps.Add("close"));
    Assert(!ok, "deveria informar que nao reiniciou");
    Assert(steps.Count == 0, "parou/fechou mesmo com UAC cancelado: " + string.Join(",", steps));
});

Check("UAC aceito: inicia o elevado antes de parar o servidor e fechar", () =>
{
    var steps = new List<string>();
    bool ok = ShellLifecycle.RelaunchAsAdmin(
        () => steps.Add("start"),
        () => steps.Add("stop"),
        () => steps.Add("close"));
    Assert(ok, "deveria informar que reiniciou");
    Assert(string.Join(",", steps) == "start,stop,close", "ordem errada: " + string.Join(",", steps));
});

Check("Instancia antiga viva: --relaunch espera ela sair e assume", () =>
{
    bool waited = false;
    bool ok = ShellLifecycle.AcquireInstance(false, new[] { "--relaunch" }, () => { waited = true; return true; });
    Assert(waited, "nao esperou a instancia antiga");
    Assert(ok, "nao assumiu depois que a antiga saiu");
});

Check("Instancia antiga nao sai a tempo: --relaunch desiste", () =>
{
    Assert(!ShellLifecycle.AcquireInstance(false, new[] { "--relaunch" }, () => false), "assumiu com a antiga viva");
});

Check("Instancia antiga morreu sem soltar o mutex: --relaunch assume", () =>
{
    Assert(ShellLifecycle.AcquireInstance(false, new[] { "--relaunch" }, () => throw new AbandonedMutexException()),
        "desistiu com mutex abandonado");
});

Check("Segunda abertura normal (sem --relaunch) nao espera e nao assume", () =>
{
    bool waited = false;
    bool ok = ShellLifecycle.AcquireInstance(false, Array.Empty<string>(), () => { waited = true; return true; });
    Assert(!ok && !waited, "segunda instancia normal deveria sair na hora");
});

Check("Primeira instancia assume sem esperar", () =>
{
    Assert(ShellLifecycle.AcquireInstance(true, Array.Empty<string>(), () => throw new Exception("nao devia esperar")),
        "primeira instancia nao assumiu");
});

Check("Fechamento durante operacao: servidor morto pelo fechamento nao e religado", () =>
{
    Assert(!ShellLifecycle.ShouldRestartServer(closing: true, recoveryAttempts: 0), "religou o servidor durante o fechamento");
});

Check("Queda do servidor com a janela aberta religa ate 3 vezes", () =>
{
    Assert(ShellLifecycle.ShouldRestartServer(false, 0), "nao religou na primeira queda");
    Assert(ShellLifecycle.ShouldRestartServer(false, 2), "nao religou na terceira queda");
    Assert(!ShellLifecycle.ShouldRestartServer(false, 3), "religou alem do limite");
});

Console.WriteLine(fails == 0 ? "OK" : fails + " falha(s)");
return fails == 0 ? 0 : 1;
