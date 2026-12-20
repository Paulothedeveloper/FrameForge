using System.IO;
using System.Linq;
using System.Runtime.InteropServices;

namespace FrameForgeApp;

// Checagem antes de criar o WebView2: sem loader ou sem runtime a janela ficava preta sem explicar nada.
// Sem dependência de WPF/WebView2 para poder ser testada isolada (tests/webview-preflight.test.ps1).
public static class WebViewPreflight
{
    public const string LoaderDll = "WebView2Loader.dll";
    public const string RuntimeDownloadUrl = "https://go.microsoft.com/fwlink/p/?LinkId=2124703";

    public static string CurrentRid() => RuntimeInformation.ProcessArchitecture switch
    {
        Architecture.X86 => "win-x86",
        Architecture.Arm64 => "win-arm64",
        _ => "win-x64",
    };

    // O pacote copia o loader ao lado do exe (publish com RID) ou em runtimes\<rid>\native (build sem RID).
    public static string? FindLoader(string baseDir, string rid)
    {
        string[] candidates =
        {
            Path.Combine(baseDir, LoaderDll),
            Path.Combine(baseDir, "runtimes", rid, "native", LoaderDll),
        };
        return candidates.FirstOrDefault(File.Exists);
    }

    public static string? LoaderProblem(string baseDir, string rid) =>
        FindLoader(baseDir, rid) == null
            ? $"{LoaderDll} não encontrado em {baseDir} (nem em runtimes\\{rid}\\native)."
            : null;

    public static string? RuntimeProblem(string? version) =>
        string.IsNullOrWhiteSpace(version) ? "Runtime do Microsoft WebView2 não está instalado." : null;
}
