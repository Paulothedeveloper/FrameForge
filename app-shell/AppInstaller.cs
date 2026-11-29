using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Security.Principal;
using Microsoft.Win32;
using IOPath = System.IO.Path;

namespace FrameForgeApp;

/// <summary>
/// Installs or uninstalls FrameForge as a standard Windows desktop application in
/// %LOCALAPPDATA%\Programs\FrameForge with Start Menu + Desktop shortcuts and
/// Windows Installed Apps (Uninstall) registration. Zero .bat or PowerShell required to run.
/// </summary>
internal static class AppInstaller
{
    public const string AppVersion = "3.0.0";
    private const string UninstallKeyPath = @"Software\Microsoft\Windows\CurrentVersion\Uninstall\FrameForge";
    private const string RunKeyPath = @"Software\Microsoft\Windows\CurrentVersion\Run";

    public static string InstallDir =>
        IOPath.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Programs", "FrameForge");

    public static string InstalledExe => IOPath.Combine(InstallDir, "FrameForge.exe");

    public static bool IsElevated()
    {
        try
        {
            using var id = WindowsIdentity.GetCurrent();
            return new WindowsPrincipal(id).IsInRole(WindowsBuiltInRole.Administrator);
        }
        catch { return false; }
    }

    public static bool GetAutostart()
    {
        try
        {
            using var k = Registry.CurrentUser.OpenSubKey(RunKeyPath, false);
            return !string.IsNullOrWhiteSpace(k?.GetValue("FrameForge") as string);
        }
        catch { return false; }
    }

    public static void SetAutostart(bool enable)
    {
        using var k = Registry.CurrentUser.CreateSubKey(RunKeyPath, true);
        if (enable)
        {
            string exe = File.Exists(InstalledExe) ? InstalledExe : (Environment.ProcessPath ?? InstalledExe);
            k.SetValue("FrameForge", $"\"{exe}\"");
        }
        else
        {
            k.DeleteValue("FrameForge", false);
        }
    }

    public static void InstallFrom(string sourceRoot, bool createDesktopShortcut = true)
    {
        // Close any other running FrameForge instances cleanly
        int myPid = Environment.ProcessId;
        foreach (var p in Process.GetProcessesByName("FrameForge"))
        {
            if (p.Id == myPid) continue;
            try { p.Kill(entireProcessTree: true); p.WaitForExit(3000); } catch { }
        }

        string dest = InstallDir;
        Directory.CreateDirectory(dest);

        // 1. Copy compiled .exe and .NET dependencies from app-dist (or BaseDirectory)
        string distSrc = Directory.Exists(IOPath.Combine(sourceRoot, "app-dist"))
            ? IOPath.Combine(sourceRoot, "app-dist")
            : AppContext.BaseDirectory;
        CopyDirectory(distSrc, dest, overwrite: true);

        // 2. Copy runtime web/backend files so installed folder is 100% standalone
        string[] files =
        {
            "server.js", "index.html", "package.json", "favicon.ico",
            "hardware-detect.ps1", "optimizer.ps1", "LICENSE"
        };
        foreach (var f in files)
        {
            string s = IOPath.Combine(sourceRoot, f);
            if (File.Exists(s)) File.Copy(s, IOPath.Combine(dest, f), overwrite: true);
        }

        string[] dirs = { "lib", "assets", "fonts", "node_modules" };
        foreach (var d in dirs)
        {
            string s = IOPath.Combine(sourceRoot, d);
            if (Directory.Exists(s)) CopyDirectory(s, IOPath.Combine(dest, d), overwrite: true);
        }

        // 3. Create Start Menu + optional Desktop shortcuts pointing directly to FrameForge.exe
        string exe = InstalledExe;
        string startMenuDir = IOPath.Combine(Environment.GetFolderPath(Environment.SpecialFolder.StartMenu), "Programs");
        CreateShortcut(IOPath.Combine(startMenuDir, "FrameForge.lnk"), exe, dest, "FrameForge — Otimizador Universal de Windows & Overlay FPS");

        if (createDesktopShortcut)
        {
            string desktop = Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory);
            CreateShortcut(IOPath.Combine(desktop, "FrameForge.lnk"), exe, dest, "FrameForge — Otimizador Universal de Windows & Overlay FPS");
        }

        // 4. Register in Windows Installed Apps (Add/Remove Programs)
        using var uk = Registry.CurrentUser.CreateSubKey(UninstallKeyPath, true);
        uk.SetValue("DisplayName", "FrameForge");
        uk.SetValue("DisplayVersion", AppVersion);
        uk.SetValue("Publisher", "Paulothedeveloper");
        uk.SetValue("InstallLocation", dest);
        uk.SetValue("DisplayIcon", exe);
        uk.SetValue("UninstallString", $"\"{exe}\" --uninstall");
        uk.SetValue("URLInfoAbout", "https://github.com/Paulothedeveloper/FrameForge");
        uk.SetValue("NoModify", 1, RegistryValueKind.DWord);
        uk.SetValue("NoRepair", 1, RegistryValueKind.DWord);
        uk.SetValue("EstimatedSize", 45000, RegistryValueKind.DWord);
    }

    public static void Uninstall()
    {
        try { SetAutostart(false); } catch { }
        try { Registry.CurrentUser.DeleteSubKeyTree(UninstallKeyPath, false); } catch { }

        string startLink = IOPath.Combine(Environment.GetFolderPath(Environment.SpecialFolder.StartMenu), "Programs", "FrameForge.lnk");
        string deskLink = IOPath.Combine(Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory), "FrameForge.lnk");
        try { if (File.Exists(startLink)) File.Delete(startLink); } catch { }
        try { if (File.Exists(deskLink)) File.Delete(deskLink); } catch { }

        // Schedule directory removal after process exits
        string dir = InstallDir;
        if (Directory.Exists(dir))
        {
            try
            {
                Process.Start(new ProcessStartInfo("cmd.exe", $"/c timeout /t 2 /nobreak >nul & rmdir /s /q \"{dir}\"")
                {
                    UseShellExecute = false,
                    CreateNoWindow = true,
                    WindowStyle = ProcessWindowStyle.Hidden
                });
            }
            catch { }
        }
    }

    private static void CopyDirectory(string src, string dst, bool overwrite)
    {
        Directory.CreateDirectory(dst);
        foreach (var file in Directory.GetFiles(src))
        {
            string name = IOPath.GetFileName(file);
            File.Copy(file, IOPath.Combine(dst, name), overwrite);
        }
        foreach (var dir in Directory.GetDirectories(src))
        {
            string name = IOPath.GetFileName(dir);
            if (name.Equals(".git", StringComparison.OrdinalIgnoreCase)) continue;
            CopyDirectory(dir, IOPath.Combine(dst, name), overwrite);
        }
    }

    private static void CreateShortcut(string lnkPath, string targetExe, string workDir, string desc)
    {
        try
        {
            var shellType = Type.GetTypeFromProgID("WScript.Shell");
            if (shellType == null) return;
            dynamic shell = Activator.CreateInstance(shellType)!;
            dynamic sc = shell.CreateShortcut(lnkPath);
            sc.TargetPath = targetExe;
            sc.WorkingDirectory = workDir;
            sc.IconLocation = targetExe + ",0";
            sc.Description = desc;
            sc.Save();
        }
        catch { }
    }
}
