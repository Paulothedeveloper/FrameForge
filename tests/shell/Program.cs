// Cenarios que ja quebraram na janela principal (commit 8ade42a), testados sem abrir janela.
// Uso: dotnet run --project tests/shell  (sai com codigo 1 se algo falhar)
using System.ComponentModel;
using System.Diagnostics;
using FrameForgeApp;

int fails = 0;
void Check(string name, Action fn)
{
    try { fn(); Console.WriteLine("PASS  " + name); }
    catch (Exception e) { fails++; Console.WriteLine("FAIL  " + name + " -> " + e.Message); }
}
void Assert(bool cond, string msg) { if (!cond) throw new Exception(msg); }

// ---------- Reinicio como administrador ----------

Check("UAC cancelado: nao para o servidor nem fecha a janela", () =>
{
    var passos = new List<string>();
    bool ok = ShellLifecycle.RelaunchAsAdmin(false,
        () => throw new Win32Exception(1223, "A operacao foi cancelada pelo usuario."),
        () => passos.Add("stop"), () => passos.Add("close"));
    Assert(!ok, "devia informar que nao reiniciou");
    Assert(passos.Count == 0, "parou ou fechou depois do cancelamento: " + string.Join(",", passos));
});

Check("UAC aceito: abre a nova instancia antes de parar o servidor e fechar", () =>
{
    var passos = new List<string>();
    bool ok = ShellLifecycle.RelaunchAsAdmin(false,
        () => passos.Add("start"), () => passos.Add("stop"), () => passos.Add("close"));
    Assert(ok, "devia reiniciar");
    Assert(string.Join(",", passos) == "start,stop,close", "ordem errada: " + string.Join(",", passos));
});

Check("Ja administrador: nao reinicia", () =>
{
    var passos = new List<string>();
    bool ok = ShellLifecycle.RelaunchAsAdmin(true,
        () => passos.Add("start"), () => passos.Add("stop"), () => passos.Add("close"));
    Assert(!ok && passos.Count == 0, "reiniciou estando elevado");
});

Check("Falha ao fechar depois do UAC aceito nao derruba o app", () =>
{
    bool ok = ShellLifecycle.RelaunchAsAdmin(false, () => { }, () => { },
        () => throw new InvalidOperationException("janela ja fechando"));
    Assert(ok, "devia considerar reiniciado");
});

// ---------- Instancia unica ----------

Check("Primeira instancia roda sem esperar", () =>
{
    bool esperou = false;
    Assert(ShellLifecycle.ShouldRun(true, Array.Empty<string>(), _ => { esperou = true; return false; }), "devia rodar");
    Assert(!esperou, "nao devia esperar");
});

Check("Segunda abertura comum desiste na hora (ativa a janela existente)", () =>
{
    bool esperou = false;
    Assert(!ShellLifecycle.ShouldRun(false, Array.Empty<string>(), _ => { esperou = true; return true; }), "nao devia rodar");
    Assert(!esperou, "nao devia esperar");
});

Check("Instancia antiga ainda viva: --relaunch espera ela sair e roda", () =>
{
    int espera = 0;
    Assert(ShellLifecycle.ShouldRun(false, new[] { "--relaunch" }, ms => { espera = ms; return true; }), "devia rodar");
    Assert(espera == ShellLifecycle.RelaunchWaitMs, "esperou " + espera + " ms");
});

Check("Instancia antiga nao saiu a tempo: --relaunch desiste", () =>
{
    Assert(!ShellLifecycle.ShouldRun(false, new[] { "--relaunch" }, _ => false), "nao devia rodar");
});

Check("Instancia antiga morreu sem soltar o mutex: --relaunch roda", () =>
{
    Assert(ShellLifecycle.ShouldRun(false, new[] { "--relaunch" }, _ => throw new AbandonedMutexException()), "devia rodar");
});

Check("Mutex real: --relaunch espera a outra dona soltar", () =>
{
    string nome = "FrameForge.Test." + Guid.NewGuid().ToString("N");
    using var solto = new ManualResetEventSlim();
    var antiga = new Thread(() =>
    {
        using var m = new Mutex(true, nome);
        solto.Wait(); Thread.Sleep(300);
        m.ReleaseMutex();
    });
    antiga.Start();
    Thread.Sleep(200);
    using var nova = new Mutex(true, nome, out bool createdNew);
    Assert(!createdNew, "a antiga devia ser a dona");
    solto.Set();
    bool roda = ShellLifecycle.ShouldRun(createdNew, new[] { "--relaunch" }, nova.WaitOne);
    Assert(roda, "devia rodar depois da antiga sair");
    nova.ReleaseMutex();
    antiga.Join();
});

// ---------- Fechamento durante operacao ----------

Check("Fechar com o motor ocupado mata o node e o processo filho", () =>
{
    string node = Environment.GetEnvironmentVariable("NODE_EXE") ?? "node";
    string script = "const c=require('child_process').spawn(process.execPath,['-e','setTimeout(()=>{},60000)'],{stdio:'ignore'});" +
                    "console.log(c.pid);setTimeout(()=>{},60000)";
    var psi = new ProcessStartInfo(node) { UseShellExecute = false, RedirectStandardOutput = true, CreateNoWindow = true };
    psi.ArgumentList.Add("-e"); psi.ArgumentList.Add(script);
    var server = Process.Start(psi)!;
    int filho = int.Parse(server.StandardOutput.ReadLine()!.Trim());
    var pai = server.Id;
    ShellLifecycle.StopServer(server);
    Assert(Morto(pai), "node continuou vivo");
    Assert(Morto(filho), "processo filho (operacao) continuou vivo");
});

Check("Fechar com o motor ja encerrado ou ausente nao lanca", () =>
{
    ShellLifecycle.StopServer(null);
    var psi = new ProcessStartInfo(Environment.GetEnvironmentVariable("NODE_EXE") ?? "node") { UseShellExecute = false, CreateNoWindow = true };
    psi.ArgumentList.Add("-e"); psi.ArgumentList.Add("0");
    var p = Process.Start(psi)!;
    p.WaitForExit();
    ShellLifecycle.StopServer(p);
    ShellLifecycle.StopServer(p); // fechar duas vezes (Closed + ProcessExit)
});

static bool Morto(int pid)
{
    for (int i = 0; i < 50; i++)
    {
        try { using var p = Process.GetProcessById(pid); if (p.HasExited) return true; }
        catch (ArgumentException) { return true; }
        Thread.Sleep(100);
    }
    return false;
}

Console.WriteLine(fails == 0 ? "\nTodos os testes passaram." : $"\n{fails} teste(s) falharam.");
return fails == 0 ? 0 : 1;
