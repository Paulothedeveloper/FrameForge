// MIT License - Standalone anti-cheat-safe DXGI ETW FPS + CPU/RAM metrics tracker for FrameForge Desktop Shell.
using System.Diagnostics;
using System.Runtime.InteropServices;

namespace FrameForgeApp;

public readonly record struct FrameMetrics(
    int Fps,
    int OnePctLow,
    double FrametimeMs,
    double[] HistoryMs,
    string ProcessName,
    bool FpsActive,
    int CpuPct,
    double RamUsedGb,
    double RamTotalGb,
    int RamPct);

public sealed class FpsTracker : IDisposable
{
    private const string SessionName = "FrameForge_DXGI_FPS";
    private static readonly Guid DxgiProvider = new("CA11C036-0102-4A2D-A6AD-F03CFED5D3C9");
    private const ushort DxgiPresentStart = 42;
    private const uint ModeRealTime = 0x00000100;
    private const uint ModeEventRecord = 0x10000000;
    private const uint WnodeTracedGuid = 0x00020000;

    private readonly object _gate = new();
    private readonly double[] _ring = new double[120];
    private int _pos, _count;
    private long _lastTicks;
    private uint _trackedPid;
    private string _trackedName = "";
    private ulong _sessionHandle;
    private ulong _traceHandle = ulong.MaxValue;
    private EventCallback? _cbPin;
    private volatile bool _running;
    private readonly uint _selfPid = (uint)Environment.ProcessId;
    private (ulong idle, ulong kern, ulong usr)? _prevCpu;

    public bool Running => _running;

    public void Start()
    {
        if (_running) return;
        _running = true;
        new Thread(RunLoop) { IsBackground = true, Name = "FrameForge.FpsEtw" }.Start();
    }

    public FrameMetrics Read()
    {
        int cpu = ReadCpuPct();
        var (usedGb, totalGb, ramPct) = ReadRam();
        long now = Stopwatch.GetTimestamp();
        uint fg = GetFgPid();
        lock (_gate)
        {
            if (fg != 0 && fg != _selfPid && fg != _trackedPid)
            {
                _trackedPid = fg;
                _trackedName = TryProcName(fg);
                _pos = 0; _count = 0; _lastTicks = 0;
            }
            double ageSec = _lastTicks == 0 ? 99 : (now - _lastTicks) / (double)Stopwatch.Frequency;
            if (ageSec > 1.5 || _count < 2)
                return new FrameMetrics(0, 0, 0, Array.Empty<double>(), _trackedName, false, cpu, usedGb, totalGb, ramPct);

            int n = Math.Min(_count, _ring.Length);
            var ordered = new double[n];
            int start = (_pos - n + _ring.Length) % _ring.Length;
            double sum = 0;
            var sorted = new List<double>(n);
            for (int i = 0; i < n; i++)
            {
                double v = _ring[(start + i) % _ring.Length];
                ordered[i] = v;
                if (v is > 0.2 and < 2000) { sum += v; sorted.Add(v); }
            }
            if (sorted.Count == 0)
                return new FrameMetrics(0, 0, 0, Array.Empty<double>(), _trackedName, false, cpu, usedGb, totalGb, ramPct);

            double avg = sum / sorted.Count;
            int fps = (int)Math.Clamp(Math.Round(1000.0 / avg), 0, 9999);
            sorted.Sort();
            double p99 = sorted[Math.Clamp((int)Math.Ceiling(sorted.Count * 0.99) - 1, 0, sorted.Count - 1)];
            int low1 = (int)Math.Clamp(Math.Round(1000.0 / p99), 0, fps);
            int hl = Math.Min(48, ordered.Length);
            var hist = new double[hl];
            Array.Copy(ordered, ordered.Length - hl, hist, 0, hl);
            return new FrameMetrics(fps, low1, Math.Round(avg, 1), hist, _trackedName, fps > 0, cpu, usedGb, totalGb, ramPct);
        }
    }

    private void RunLoop()
    {
        try
        {
            StopStale();
            int size = Marshal.SizeOf<TraceProps>() + (SessionName.Length + 1) * 2 + 64;
            IntPtr ptr = Marshal.AllocHGlobal(size);
            try
            {
                Marshal.Copy(new byte[size], 0, ptr, size);
                var p = new TraceProps
                {
                    BufferSize = (uint)size,
                    Flags = WnodeTracedGuid,
                    ClientContext = 1,
                    LogFileMode = ModeRealTime,
                    LoggerNameOffset = (uint)Marshal.SizeOf<TraceProps>(),
                };
                Marshal.StructureToPtr(p, ptr, false);
                if (StartTraceW(out _sessionHandle, SessionName, ptr) != 0) { _running = false; return; }
                Guid g = DxgiProvider;
                EnableTraceEx2(_sessionHandle, ref g, 1, 4, 0, 0, 0, IntPtr.Zero);
            }
            finally { Marshal.FreeHGlobal(ptr); }

            _cbPin = OnRecord;
            var log = new TraceLogfile
            {
                LoggerName = SessionName,
                ProcessTraceMode = ModeRealTime | ModeEventRecord,
                EventRecordCallback = _cbPin,
            };
            _traceHandle = OpenTraceW(ref log);
            if (_traceHandle == ulong.MaxValue) { _running = false; return; }
            ProcessTrace(new[] { _traceHandle }, 1, IntPtr.Zero, IntPtr.Zero);
        }
        catch { }
        finally { _running = false; }
    }

    private void OnRecord(IntPtr rec)
    {
        if (!_running || rec == IntPtr.Zero) return;
        if ((ushort)Marshal.ReadInt16(rec, 36) != DxgiPresentStart) return;
        uint pid = (uint)Marshal.ReadInt32(rec, 8);
        if (pid == _selfPid) return;
        long now = Stopwatch.GetTimestamp();
        lock (_gate)
        {
            if (_trackedPid != 0 && pid != _trackedPid) return;
            if (_trackedPid == 0) { _trackedPid = pid; _trackedName = TryProcName(pid); }
            if (_lastTicks != 0)
            {
                double dt = (now - _lastTicks) * 1000.0 / Stopwatch.Frequency;
                if (dt is > 0.2 and < 1500.0)
                {
                    _ring[_pos] = dt;
                    _pos = (_pos + 1) % _ring.Length;
                    if (_count < _ring.Length) _count++;
                }
            }
            _lastTicks = now;
        }
    }

    private int ReadCpuPct()
    {
        if (!GetSystemTimes(out var i, out var k, out var u)) return 0;
        ulong idle = U(i), kern = U(k), usr = U(u);
        int r = 0;
        if (_prevCpu is { } p)
        {
            ulong sys = (kern - p.kern) + (usr - p.usr);
            ulong id = idle - p.idle;
            if (sys > 0) r = (int)((sys - id) * 100 / sys);
        }
        _prevCpu = (idle, kern, usr);
        return Math.Clamp(r, 0, 100);
    }

    private static (double used, double total, int pct) ReadRam()
    {
        var st = new MEMSTAT { dwLength = (uint)Marshal.SizeOf<MEMSTAT>() };
        if (!GlobalMemoryStatusEx(ref st) || st.ullTotalPhys == 0) return (0, 0, 0);
        double total = st.ullTotalPhys / (1024.0 * 1024.0 * 1024.0);
        double used = (st.ullTotalPhys - st.ullAvailPhys) / (1024.0 * 1024.0 * 1024.0);
        return (Math.Round(used, 1), Math.Round(total, 1), (int)Math.Clamp(st.dwMemoryLoad, 0u, 100u));
    }

    private static void StopStale()
    {
        int size = Marshal.SizeOf<TraceProps>() + (SessionName.Length + 1) * 2 + 64;
        IntPtr ptr = Marshal.AllocHGlobal(size);
        try
        {
            Marshal.Copy(new byte[size], 0, ptr, size);
            Marshal.WriteInt32(ptr, 0, size);
            Marshal.WriteInt32(ptr, Marshal.OffsetOf<TraceProps>(nameof(TraceProps.LoggerNameOffset)).ToInt32(), Marshal.SizeOf<TraceProps>());
            ControlTraceW(0, SessionName, ptr, 1);
        }
        catch { }
        finally { Marshal.FreeHGlobal(ptr); }
    }

    private static uint GetFgPid()
    {
        IntPtr h = GetForegroundWindow();
        if (h == IntPtr.Zero) return 0;
        GetWindowThreadProcessId(h, out uint pid);
        return pid;
    }

    private static string TryProcName(uint pid)
    {
        try { using var p = Process.GetProcessById((int)pid); return p.ProcessName; }
        catch { return ""; }
    }

    private static ulong U(FT ft) => ((ulong)(uint)ft.Hi << 32) | (uint)ft.Lo;

    public void Dispose()
    {
        _running = false;
        try { if (_traceHandle != ulong.MaxValue) { CloseTrace(_traceHandle); _traceHandle = ulong.MaxValue; } } catch { }
        try { StopStale(); _sessionHandle = 0; } catch { }
    }

    private delegate void EventCallback(IntPtr rec);
    [StructLayout(LayoutKind.Sequential)] private struct FT { public int Lo, Hi; }
    [StructLayout(LayoutKind.Sequential)] private struct MEMSTAT { public uint dwLength, dwMemoryLoad; public ulong ullTotalPhys, ullAvailPhys, ullTotalPageFile, ullAvailPageFile, ullTotalVirtual, ullAvailVirtual, ullAvailExtendedVirtual; }
    [StructLayout(LayoutKind.Sequential)] private struct TraceProps { public uint BufferSize, ProviderId; public ulong HistoricalContext; public long TimeStamp; public Guid Guid; public uint ClientContext, Flags, BufferSizeKb, MinimumBuffers, MaximumBuffers, MaximumFileSize, LogFileMode, FlushTimer, EnableFlags; public int AgeLimit; public uint NumberOfBuffers, FreeBuffers, EventsLost, BuffersWritten, LogBuffersLost, RealTimeBuffersLost; public IntPtr LoggerThreadId; public uint LogFileNameOffset, LoggerNameOffset; }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] private struct TraceLogfile { public string? LogFileName, LoggerName; public long CurrentTime; public uint BuffersRead, ProcessTraceMode; [MarshalAs(UnmanagedType.ByValArray, SizeConst = 120)] public byte[] CurrentEvent; [MarshalAs(UnmanagedType.ByValArray, SizeConst = 176)] public byte[] LogfileHeader; public IntPtr BufferCallback; public uint BufferSize, Filled, EventsLost; public EventCallback? EventRecordCallback; public uint IsKernelTrace; public IntPtr Context; }

    [DllImport("advapi32.dll", CharSet = CharSet.Unicode)] private static extern uint StartTraceW(out ulong h, string name, IntPtr props);
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode)] private static extern uint ControlTraceW(ulong h, string name, IntPtr props, uint code);
    [DllImport("advapi32.dll")] private static extern uint EnableTraceEx2(ulong h, ref Guid prov, uint code, byte level, ulong any, ulong all, uint timeout, IntPtr p);
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode)] private static extern ulong OpenTraceW(ref TraceLogfile log);
    [DllImport("advapi32.dll")] private static extern uint ProcessTrace(ulong[] handles, uint count, IntPtr s, IntPtr e);
    [DllImport("advapi32.dll")] private static extern uint CloseTrace(ulong h);
    [DllImport("kernel32.dll")] private static extern bool GetSystemTimes(out FT idle, out FT kernel, out FT user);
    [DllImport("kernel32.dll")] private static extern bool GlobalMemoryStatusEx(ref MEMSTAT buf);
    [DllImport("user32.dll")] private static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
}
