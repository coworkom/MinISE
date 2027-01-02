# Requires -Version 7.0
# MinISE - Lightweight PowerShell 7 script editor
# Copyright (c) 2026 coworkom
#
# This program is free software: you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation, either version 3 of the License, or
# (at your option) any later version.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
# GNU General Public License for more details.
#
# You should have received a copy of the GNU General Public License
# along with this program. If not, see <https://www.gnu.org/licenses/>.

param(
    [switch]$HideConsole,

    [Parameter(Position = 0, ValueFromRemainingArguments = $true)]
    [string[]]$FilePath
)

$Script:AppVersion = "2.28"
# Automatically hand off to the user-level update (%LocalAppData%) if newer than Program Files
$userMinIse = Join-Path -Path $env:LOCALAPPDATA -ChildPath "MinISE\MinISE.ps1"
if (-not [string]::IsNullOrWhiteSpace($PSCommandPath) -and
    ($PSCommandPath -ne $userMinIse) -and
    (Test-Path -LiteralPath $userMinIse)) {
    try {
        $verMatch = Select-String -LiteralPath $userMinIse -Pattern '^\$Script:AppVersion\s*=\s*"([^"]+)"' | Select-Object -First 1
        if ($verMatch -and ([version]$verMatch.Matches[0].Groups[1].Value -gt [version]$Script:AppVersion)) {
            & $userMinIse @PSBoundParameters
            return
        }
    } catch {}
}
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms

# Shared Windows identity (AppUserModelID) to group the icon on the taskbar
if (-not ('MinIseTaskbar' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class MinIseTaskbar {
    [StructLayout(LayoutKind.Sequential, Pack = 4)]
    struct PK { public Guid f; public uint p; public PK(string g, uint i) { f = new Guid(g); p = i; } }
    [StructLayout(LayoutKind.Sequential)]
    struct PV { public ushort vt, r1, r2, r3; public IntPtr ptr, ptr2; }
    [ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IPS {
        [PreserveSig] int GetCount(out uint c);
        [PreserveSig] int GetAt(uint i, out PK k);
        [PreserveSig] int GetValue(ref PK k, out PV v);
        [PreserveSig] int SetValue(ref PK k, ref PV v);
        [PreserveSig] int Commit();
    }
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    public static extern int SetCurrentProcessExplicitAppUserModelID(string id);
    [DllImport("shell32.dll")]
    static extern int SHGetPropertyStoreForWindow(IntPtr hwnd, ref Guid iid, [MarshalAs(UnmanagedType.Interface)] out IPS s);
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    static extern int SHGetPropertyStoreFromParsingName(string path, IntPtr pbc, int flags, ref Guid iid, [MarshalAs(UnmanagedType.Interface)] out IPS s);
    [DllImport("ole32.dll")]
    static extern int PropVariantClear(ref PV v);

    static readonly Guid IID  = new Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99");
    static readonly PK K_ID   = new PK("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3", 5);
    static readonly PK K_CMD  = new PK("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3", 2);
    static readonly PK K_ICO  = new PK("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3", 3);
    static readonly PK K_NAME = new PK("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3", 4);

    static int SetStr(IPS s, PK k, string val) {
        PV v = new PV { vt = 31, ptr = Marshal.StringToCoTaskMemUni(val) };
        try { return s.SetValue(ref k, ref v); } finally { PropVariantClear(ref v); }
    }
    public static int StampShortcut(string lnk, string id) {
        IPS s; Guid g = IID;
        int hr = SHGetPropertyStoreFromParsingName(lnk, IntPtr.Zero, 2, ref g, out s);
        if (hr != 0 || s == null) return hr;
        try { hr = SetStr(s, K_ID, id); return hr != 0 ? hr : s.Commit(); }
        finally { Marshal.ReleaseComObject(s); }
    }
    public static int StampWindow(IntPtr hwnd, string id, string cmd, string ico, string name) {
        IPS s; Guid g = IID;
        int hr = SHGetPropertyStoreForWindow(hwnd, ref g, out s);
        if (hr != 0 || s == null) return hr;
        try {
            hr = SetStr(s, K_ID, id); if (hr != 0) return hr;
            SetStr(s, K_CMD, cmd); SetStr(s, K_ICO, ico + ",0"); // SetStr(s, K_NAME, name);
            return s.Commit();
        } finally { Marshal.ReleaseComObject(s); }
    }
}
'@
}
[void][MinIseTaskbar]::SetCurrentProcessExplicitAppUserModelID("Coworkom.MinISE")

# Early log path & WPF Dispatcher guard (prevents Win32/HwndTarget message bursts from terminating pwsh.exe)
$Script:EarlyAppDir   = Join-Path $env:LOCALAPPDATA "MinISE"
$Script:EarlyCrashLog = Join-Path $Script:EarlyAppDir "crash.log"
if (-not (Test-Path $Script:EarlyAppDir)) {
    try { [void](New-Item -ItemType Directory -Path $Script:EarlyAppDir -Force) } catch {}
}

[System.Windows.Threading.Dispatcher]::CurrentDispatcher.Add_UnhandledException({
    param($s, $e)
    try {
        $ts = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
        [System.IO.File]::AppendAllText($Script:EarlyCrashLog, "[$ts] [Dispatcher] $($e.Exception)`r`n", [System.Text.Encoding]::UTF8)
    } catch {}
    $e.Handled = $true
})

# Check elevation status early for splash screen badge
$Script:IsAdmin = $false
try {
    $wp = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    $Script:IsAdmin = $wp.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
} catch {}

# Load window icon (MinISE.ico) purely via WPF BitmapFrame (no shortcuts, registry, or binary compilation)
$Script:AppIconSource = $null
try {
    $icoBaseDir   = if ($PSScriptRoot) { $PSScriptRoot } else { [System.AppContext]::BaseDirectory }
    $icoCandidate = Join-Path $icoBaseDir "MinISE.ico"
    if (Test-Path -LiteralPath $icoCandidate) {
        $icoMs = [System.IO.MemoryStream]::new([System.IO.File]::ReadAllBytes($icoCandidate))
        $decoder = [System.Windows.Media.Imaging.BitmapDecoder]::Create(
            $icoMs,
            [System.Windows.Media.Imaging.BitmapCreateOptions]::PreservePixelFormat,
            [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
        )
        $Script:AppIconSource = $decoder.Frames | Sort-Object PixelWidth -Descending | Select-Object -First 1
    }
} catch {}

# 0. Immediate WPF Splash Screen
$Script:SplashWindow = $null
$Script:SplashStatus = $null

function Update-SplashStatus {
    param([string]$Message)
    if ($null -eq $Script:SplashWindow -or $null -eq $Script:SplashStatus) { return }
    try {
        $Script:SplashStatus.Text = $Message
        $frame = New-Object System.Windows.Threading.DispatcherFrame
        $cb = [System.Windows.Threading.DispatcherOperationCallback]{
            param($arg)
            $arg.Continue = $false
            return $null
        }
        [void][System.Windows.Threading.Dispatcher]::CurrentDispatcher.BeginInvoke(
            [System.Windows.Threading.DispatcherPriority]::Background,
            $cb,
            $frame
        )
        [System.Windows.Threading.Dispatcher]::PushFrame($frame)
    } catch {}
}

try {
    $splashModeText  = if ($Script:IsAdmin) { "MODE ADMIN" } else { "MODE USER" }
    $splashBadgeBg   = if ($Script:IsAdmin) { "#E53E3E" } else { "#2B6CB0" }
    [xml]$SplashXaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="MinISE v$($Script:AppVersion)"
        Width="440" Height="165"
        WindowStartupLocation="CenterScreen"
        WindowStyle="None" ResizeMode="NoResize"
        Topmost="False" ShowInTaskbar="True"
        Background="#1E293B">
    <Border BorderBrush="#3182CE" BorderThickness="1.5" Padding="20,16">
        <Grid>
            <Grid.RowDefinitions>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="*"/>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="Auto"/>
            </Grid.RowDefinitions>

            <DockPanel Grid.Row="0">
                <Image Name="SplashLogo" DockPanel.Dock="Left" Width="38" Height="38" Margin="0,0,12,0" VerticalAlignment="Center" RenderOptions.BitmapScalingMode="HighQuality" Visibility="Collapsed"/>
                <Border Name="SplashBadge" DockPanel.Dock="Left" Background="#FFFFFF" CornerRadius="6" Padding="8,5" Margin="0,0,12,0" VerticalAlignment="Center">
                    <TextBlock Text="PS7" FontFamily="Consolas" FontWeight="Bold" FontSize="15" Foreground="#1E293B"/>
                </Border>
                <Border DockPanel.Dock="Right" Background="$splashBadgeBg" CornerRadius="4" Padding="8,3" VerticalAlignment="Center">
                    <TextBlock Text="$splashModeText" Foreground="White" FontWeight="Bold" FontSize="10.5"/>
                </Border>
                <StackPanel VerticalAlignment="Center">
                    <TextBlock Text="MinISE" Foreground="White" FontSize="15.5" FontWeight="Bold"/>
                    <TextBlock Text="Version $($Script:AppVersion) (PowerShell $($PSVersionTable.PSVersion))" Foreground="#90CDF4" FontSize="11.5" Margin="0,2,0,0"/>
                </StackPanel>
            </DockPanel>

            <TextBlock Name="SplashStatus" Grid.Row="2"
                       Text="Initializing native components..."
                       Foreground="#E2E8F0" FontFamily="Segoe UI" FontSize="12"
                       Margin="0,0,0,8"/>

            <ProgressBar Grid.Row="3" Height="6" IsIndeterminate="True"
                         Background="#011B40" Foreground="#00FFFF" BorderThickness="0"/>
        </Grid>
    </Border>
</Window>
"@
    $splashReader = New-Object System.Xml.XmlNodeReader $SplashXaml
    $Script:SplashWindow = [Windows.Markup.XamlReader]::Load($splashReader)
    if ($null -ne $Script:AppIconSource) {
        $Script:SplashWindow.Icon = $Script:AppIconSource
        $splashLogo  = $Script:SplashWindow.FindName("SplashLogo")
        $splashBadge = $Script:SplashWindow.FindName("SplashBadge")
        if ($null -ne $splashLogo) {
            $splashLogo.Source     = $Script:AppIconSource
            $splashLogo.Visibility = [System.Windows.Visibility]::Visible
        }
        if ($null -ne $splashBadge) {
            $splashBadge.Visibility = [System.Windows.Visibility]::Collapsed
        }
    }
    $Script:SplashStatus = $Script:SplashWindow.FindName("SplashStatus")
    $Script:SplashWindow.Show()
    Update-SplashStatus -Message "Compilation des composants natifs..."
} catch {}

try {

# Unified native C# helpers compiled in a single Roslyn pass for faster startup
if (-not ("MinIseLauncher" -as [type])) {
    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
using System.IO;
using System.Text;
using System.Threading.Tasks;
using System.Net.NetworkInformation;
using System.Collections.Generic;
using System.Collections.ObjectModel;
using System.Collections.Concurrent;
using System.Globalization;
using System.Management.Automation;
using System.Management.Automation.Host;
using System.Management.Automation.Runspaces;
using System.Security;

public static class MinIseLauncher {
    [DllImport("kernel32.dll")]
    public static extern IntPtr GetConsoleWindow();

    [DllImport("user32.dll")]
    public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

    [DllImport("user32.dll")]
    private static extern IntPtr GetShellWindow();

    [DllImport("user32.dll", SetLastError = true)]
    private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern IntPtr OpenProcess(uint dwDesiredAccess, bool bInheritHandle, uint dwProcessId);

    [DllImport("advapi32.dll", SetLastError = true)]
    private static extern bool OpenProcessToken(IntPtr ProcessHandle, uint DesiredAccess, out IntPtr TokenHandle);

    [DllImport("advapi32.dll", SetLastError = true)]
    private static extern bool DuplicateTokenEx(
        IntPtr hExistingToken,
        uint dwDesiredAccess,
        IntPtr lpTokenAttributes,
        int ImpersonationLevel,
        int TokenType,
        out IntPtr phNewToken);

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct STARTUPINFO {
        public int cb;
        public string lpReserved;
        public string lpDesktop;
        public string lpTitle;
        public int dwX;
        public int dwY;
        public int dwXSize;
        public int dwYSize;
        public int dwXCountChars;
        public int dwYCountChars;
        public int dwFillAttribute;
        public int dwFlags;
        public short wShowWindow;
        public short cbReserved2;
        public IntPtr lpReserved2;
        public IntPtr hStdInput;
        public IntPtr hStdOutput;
        public IntPtr hStdError;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct PROCESS_INFORMATION {
        public IntPtr hProcess;
        public IntPtr hThread;
        public int dwProcessId;
        public int dwThreadId;
    }

    [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern bool CreateProcessWithTokenW(
        IntPtr hToken,
        int dwLogonFlags,
        string lpApplicationName,
        string lpCommandLine,
        uint dwCreationFlags,
        IntPtr lpEnvironment,
        string lpCurrentDirectory,
        ref STARTUPINFO lpStartupInfo,
        out PROCESS_INFORMATION lpProcessInformation);

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct SHELLEXECUTEINFO {
        public int cbSize;
        public uint fMask;
        public IntPtr hwnd;
        public string lpVerb;
        public string lpFile;
        public string lpParameters;
        public string lpDirectory;
        public int nShow;
        public IntPtr hInstApp;
        public IntPtr lpIDList;
        public string lpClass;
        public IntPtr hkeyClass;
        public uint dwHotKey;
        public IntPtr hIcon;
        public IntPtr hProcess;
    }

    [DllImport("shell32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool ShellExecuteEx(ref SHELLEXECUTEINFO lpExecInfo);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool CloseHandle(IntPtr hObject);

    public static void HideOwnConsole() {
        try {
            IntPtr hWnd = GetConsoleWindow();
            if (hWnd != IntPtr.Zero) {
                ShowWindow(hWnd, 0); // SW_HIDE
            }
        } catch { }
    }

    [DllImport("user32.dll")]
    private static extern IntPtr GetForegroundWindow();

    [DllImport("user32.dll")]
    private static extern bool SetForegroundWindow(IntPtr hWnd);

    [DllImport("user32.dll")]
    private static extern bool BringWindowToTop(IntPtr hWnd);

    [DllImport("user32.dll")]
    private static extern bool IsIconic(IntPtr hWnd);

    [DllImport("user32.dll")]
    private static extern bool AttachThreadInput(uint idAttach, uint idAttachTo, bool fAttach);

    [DllImport("kernel32.dll")]
    private static extern uint GetCurrentThreadId();

    public static void ForceForeground(IntPtr hWnd) {
        if (hWnd == IntPtr.Zero) return;
        try {
            IntPtr fgWnd = GetForegroundWindow();
            uint dummyPid;
            uint fgThread  = (fgWnd != IntPtr.Zero) ? GetWindowThreadProcessId(fgWnd, out dummyPid) : 0;
            uint curThread = GetCurrentThreadId();

            bool attached = (fgThread != 0 && fgThread != curThread) && AttachThreadInput(curThread, fgThread, true);
            try {
                if (IsIconic(hWnd)) ShowWindow(hWnd, 9); // SW_RESTORE
                BringWindowToTop(hWnd);
                SetForegroundWindow(hWnd);
            } finally {
                if (attached) AttachThreadInput(curThread, fgThread, false);
            }
        } catch { }
    }

    public static bool StartElevatedHidden(string fileName, string arguments, string workingDir) {
        SHELLEXECUTEINFO sei = new SHELLEXECUTEINFO();
        sei.cbSize = Marshal.SizeOf(typeof(SHELLEXECUTEINFO));
        sei.fMask = 0x00000400; // SEE_MASK_FLAG_NO_UI
        sei.lpVerb = "runas";
        sei.lpFile = fileName;
        sei.lpParameters = arguments;
        sei.lpDirectory = workingDir;
        sei.nShow = 0; // SW_HIDE
        return ShellExecuteEx(ref sei);
    }

    public static bool StartUnelevatedHidden(string exePath, string arguments, string workingDir) {
        IntPtr hShellWnd = GetShellWindow();
        if (hShellWnd == IntPtr.Zero) return false;

        uint shellPid;
        GetWindowThreadProcessId(hShellWnd, out shellPid);
        if (shellPid == 0) return false;

        IntPtr hShellProc = OpenProcess(0x0400, false, shellPid); // PROCESS_QUERY_INFORMATION
        if (hShellProc == IntPtr.Zero) return false;

        IntPtr hShellToken = IntPtr.Zero;
        IntPtr hPrimaryToken = IntPtr.Zero;
        try {
            if (!OpenProcessToken(hShellProc, 0x0002, out hShellToken)) return false; // TOKEN_DUPLICATE
            if (!DuplicateTokenEx(hShellToken, 0x018B, IntPtr.Zero, 2, 1, out hPrimaryToken)) return false;

            STARTUPINFO si = new STARTUPINFO();
            si.cb = Marshal.SizeOf(typeof(STARTUPINFO));
            si.lpDesktop = @"winsta0\default";
            si.dwFlags = 0x00000001; // STARTF_USESHOWWINDOW
            si.wShowWindow = 0; // SW_HIDE

            PROCESS_INFORMATION pi;
            string cmdLine = "\"" + exePath + "\" " + arguments;
            // CREATE_NO_WINDOW (0x08000000) | CREATE_UNICODE_ENVIRONMENT (0x00000400)
            bool ok = CreateProcessWithTokenW(hPrimaryToken, 0, null, cmdLine, 0x08000400, IntPtr.Zero, workingDir, ref si, out pi);
            if (ok) {
                if (pi.hProcess != IntPtr.Zero) CloseHandle(pi.hProcess);
                if (pi.hThread != IntPtr.Zero) CloseHandle(pi.hThread);
            }
            return ok;
        } finally {
            if (hPrimaryToken != IntPtr.Zero) CloseHandle(hPrimaryToken);
            if (hShellToken != IntPtr.Zero) CloseHandle(hShellToken);
            CloseHandle(hShellProc);
        }
    }
}

public static class MinIseCrashGuard {
    private static readonly object _lock = new object();
    private static bool _registered = false;
    private static string _logPath = null;

    private static void WriteLog(string tag, object err) {
        if (string.IsNullOrEmpty(_logPath)) return;
        try {
            string line = string.Format("[{0:yyyy-MM-dd HH:mm:ss}] [{1}] {2}{3}",
                DateTime.Now, tag, err != null ? err.ToString() : "null", Environment.NewLine);
            lock (_lock) {
                File.AppendAllText(_logPath, line, Encoding.UTF8);
            }
        } catch { }
    }

    public static void Register(string crashLogPath) {
        lock (_lock) {
            _logPath = crashLogPath;
            if (_registered) return;
            _registered = true;

            TaskScheduler.UnobservedTaskException += (s, e) => {
                try { e.SetObserved(); } catch { }
                WriteLog("UnobservedTask", e.Exception);
            };

            AppDomain.CurrentDomain.UnhandledException += (s, e) => {
                WriteLog("AppDomain", e.ExceptionObject);
            };
        }
    }
}

public static class MinIseMonitor {
    [StructLayout(LayoutKind.Sequential)]
    private struct MIB_TCPROW_OWNER_PID {
        public uint state;
        public uint localAddr;
        public uint localPort;
        public uint remoteAddr;
        public uint remotePort;
        public int owningPid;
    }

    [DllImport("iphlpapi.dll", SetLastError = true)]
    private static extern uint GetExtendedTcpTable(
        IntPtr pTcpTable,
        ref int dwOutBufLen,
        bool sort,
        int ipVersion,
        int tblClass,
        uint reserved
    );

    public static long GetTotalNetBytes() {
        long total = 0;
        try {
            foreach (NetworkInterface ni in NetworkInterface.GetAllNetworkInterfaces()) {
                if (ni.OperationalStatus == OperationalStatus.Up &&
                    ni.NetworkInterfaceType != NetworkInterfaceType.Loopback &&
                    ni.NetworkInterfaceType != NetworkInterfaceType.Tunnel) {
                    IPv4InterfaceStatistics stats = ni.GetIPv4Statistics();
                    total += stats.BytesReceived + stats.BytesSent;
                }
            }
        } catch { }
        return total;
    }

    public static int GetProcessTcpCount(int pid) {
        int count = 0;
        int buffSize = 0;
        try {
            GetExtendedTcpTable(IntPtr.Zero, ref buffSize, false, 2, 5, 0);
            if (buffSize <= 0) return 0;
            IntPtr tcpTablePtr = Marshal.AllocHGlobal(buffSize);
            try {
                uint ret = GetExtendedTcpTable(tcpTablePtr, ref buffSize, false, 2, 5, 0);
                if (ret == 0) {
                    int rowCount = Marshal.ReadInt32(tcpTablePtr);
                    int rowSize = Marshal.SizeOf(typeof(MIB_TCPROW_OWNER_PID));
                    IntPtr rowPtr = IntPtr.Add(tcpTablePtr, 4);
                    for (int i = 0; i < rowCount; i++) {
                        MIB_TCPROW_OWNER_PID row = (MIB_TCPROW_OWNER_PID)Marshal.PtrToStructure(rowPtr, typeof(MIB_TCPROW_OWNER_PID));
                        if (row.owningPid == pid && row.state >= 2 && row.state <= 11) {
                            count++;
                        }
                        rowPtr = IntPtr.Add(rowPtr, rowSize);
                    }
                }
            } finally {
                Marshal.FreeHGlobal(tcpTablePtr);
            }
        } catch { }
        return count;
    }
}

public sealed class MinIseOutputMessage {
    public string Text;
    public string Color;
    public MinIseOutputMessage(string text, string color) {
        Text = text;
        Color = color;
    }
}

public sealed class MinIseConsoleTextWriter : TextWriter {
    private readonly ConcurrentQueue<MinIseOutputMessage> _queue;
    private readonly string _defaultColor;
    private readonly StringBuilder _buffer = new StringBuilder();
    private readonly object _lock = new object();

    public MinIseConsoleTextWriter(ConcurrentQueue<MinIseOutputMessage> queue, string defaultColor) {
        _queue = queue;
        _defaultColor = defaultColor;
    }

    public override Encoding Encoding { get { return Encoding.UTF8; } }

    public override void Write(char value) {
        lock (_lock) {
            if (value == '\n') {
                string line = _buffer.ToString().TrimEnd('\r');
                _buffer.Clear();
                if (!string.IsNullOrEmpty(line)) {
                    _queue.Enqueue(new MinIseOutputMessage(line, _defaultColor));
                }
            } else {
                _buffer.Append(value);
            }
        }
    }

    public override void Write(char[] buffer, int index, int count) {
        if (buffer == null || count <= 0) return;
        Write(new string(buffer, index, count));
    }

    public override void Write(string value) {
        if (string.IsNullOrEmpty(value)) return;
        lock (_lock) {
            _buffer.Append(value);
            string current = _buffer.ToString();
            int idx;
            while ((idx = current.IndexOf('\n')) >= 0) {
                string line = current.Substring(0, idx).TrimEnd('\r');
                if (!string.IsNullOrEmpty(line)) {
                    _queue.Enqueue(new MinIseOutputMessage(line, _defaultColor));
                }
                current = current.Substring(idx + 1);
            }
            _buffer.Clear();
            _buffer.Append(current);
        }
    }

    public override void WriteLine() {
        lock (_lock) {
            if (_buffer.Length > 0) {
                string line = _buffer.ToString().TrimEnd('\r');
                _buffer.Clear();
                if (!string.IsNullOrEmpty(line)) {
                    _queue.Enqueue(new MinIseOutputMessage(line, _defaultColor));
                }
            }
        }
    }

    public override void WriteLine(string value) {
        lock (_lock) {
            string combined = _buffer.Length > 0 ? (_buffer.ToString().TrimEnd('\r') + (value ?? string.Empty)) : (value ?? string.Empty);
            _buffer.Clear();
            if (!string.IsNullOrEmpty(combined)) {
                _queue.Enqueue(new MinIseOutputMessage(combined, _defaultColor));
            }
        }
    }

    public void FlushBuffer() {
        lock (_lock) {
            if (_buffer.Length > 0) {
                string line = _buffer.ToString().TrimEnd('\r');
                _buffer.Clear();
                if (!string.IsNullOrEmpty(line)) {
                    _queue.Enqueue(new MinIseOutputMessage(line, _defaultColor));
                }
            }
        }
    }
}

public sealed class MinIseRawUI : PSHostRawUserInterface {
    private ConsoleColor _fg = ConsoleColor.Gray;
    private ConsoleColor _bg = ConsoleColor.DarkBlue;
    private Coordinates _cursor = new Coordinates(0, 0);
    private Coordinates _winPos = new Coordinates(0, 0);
    private int _cursorSize = 25;
    private Size _bufSize = new Size(160, 3000);
    private Size _winSize = new Size(160, 50);
    private string _title = "MinISE";

    public override ConsoleColor ForegroundColor { get { return _fg; } set { _fg = value; } }
    public override ConsoleColor BackgroundColor { get { return _bg; } set { _bg = value; } }
    public override Coordinates CursorPosition { get { return _cursor; } set { _cursor = value; } }
    public override Coordinates WindowPosition { get { return _winPos; } set { _winPos = value; } }
    public override int CursorSize { get { return _cursorSize; } set { _cursorSize = value; } }
    public override Size BufferSize { get { return _bufSize; } set { _bufSize = value; } }
    public override Size WindowSize { get { return _winSize; } set { _winSize = value; } }
    public override Size MaxWindowSize { get { return new Size(240, 100); } }
    public override Size MaxPhysicalWindowSize { get { return new Size(240, 100); } }
    public override bool KeyAvailable { get { return false; } }
    public override string WindowTitle { get { return _title; } set { _title = value; } }

    public override KeyInfo ReadKey(ReadKeyOptions options) { return new KeyInfo(); }
    public override void FlushInputBuffer() { }
    public override void SetBufferContents(Coordinates origin, BufferCell[,] contents) { }
    public override void SetBufferContents(Rectangle rectangle, BufferCell fill) { }
    public override BufferCell[,] GetBufferContents(Rectangle rectangle) { return new BufferCell[0, 0]; }
    public override void ScrollBufferContents(Rectangle source, Coordinates destination, Rectangle clip, BufferCell fill) { }
}

public sealed class MinIseUI : PSHostUserInterface {
    private readonly MinIseRawUI _rawUI = new MinIseRawUI();
    private readonly ConcurrentQueue<MinIseOutputMessage> _queue;
    private readonly StringBuilder _lineBuffer = new StringBuilder();
    private readonly object _lock = new object();

    public Func<string, string> PromptReadLineHandler;
    public Func<string, SecureString> PromptSecureStringHandler;
    public Func<string, string, PSCredential> PromptCredentialHandler;

    public volatile bool ShowLinePrefix = false;
    public volatile int LineOffset = 0;
    public volatile int CurrentScriptLine = 0;
    public string CurrentScriptLineText = string.Empty;

    private int CaptureCurrentLocation() {
        try {
            Runspace rs = Runspace.DefaultRunspace;
            if (rs != null && rs.Debugger != null) {
                foreach (CallStackFrame frame in rs.Debugger.GetCallStack()) {
                    if (string.IsNullOrEmpty(frame.ScriptName) && frame.ScriptLineNumber > 0) {
                        int actualLine = frame.ScriptLineNumber + LineOffset;
                        CurrentScriptLine = actualLine;
                        if (frame.Position != null && !string.IsNullOrEmpty(frame.Position.Text)) {
                            string raw = frame.Position.Text.Replace("\r", " ").Replace("\n", " ").Trim();
                            CurrentScriptLineText = raw.Length > 90 ? raw.Substring(0, 90) + "..." : raw;
                        }
                        return actualLine;
                    }
                }
            }
        } catch { }
        return CurrentScriptLine;
    }

    public MinIseUI(ConcurrentQueue<MinIseOutputMessage> queue) {
        _queue = queue;
    }

    public override PSHostRawUserInterface RawUI { get { return _rawUI; } }

    private void Enqueue(string text, string color) {
        if (string.IsNullOrEmpty(text)) return;
        int line = CaptureCurrentLocation();
        string formatted = (ShowLinePrefix && line > 0)
            ? string.Format("[L.{0}] {1}", line, text)
            : text;
        _queue.Enqueue(new MinIseOutputMessage(formatted, color));
    }

    public void FlushBuffer() {
        lock (_lock) {
            if (_lineBuffer.Length > 0) {
                Enqueue(_lineBuffer.ToString(), "#EEEDF0");
                _lineBuffer.Clear();
            }
        }
    }

    public override void Write(string value) {
        if (string.IsNullOrEmpty(value)) return;
        lock (_lock) {
            _lineBuffer.Append(value);
            string s = _lineBuffer.ToString();
            int idx;
            while ((idx = s.IndexOf('\n')) >= 0) {
                Enqueue(s.Substring(0, idx).TrimEnd('\r'), "#EEEDF0");
                s = s.Substring(idx + 1);
            }
            _lineBuffer.Clear();
            _lineBuffer.Append(s);
        }
    }

    public override void Write(ConsoleColor foregroundColor, ConsoleColor backgroundColor, string value) {
        string hex = "#EEEDF0";
        if (foregroundColor == ConsoleColor.Yellow || foregroundColor == ConsoleColor.DarkYellow) hex = "#FFFF00";
        else if (foregroundColor == ConsoleColor.Red || foregroundColor == ConsoleColor.DarkRed) hex = "#FF4C4C";
        else if (foregroundColor == ConsoleColor.Cyan || foregroundColor == ConsoleColor.DarkCyan) hex = "#00FFFF";
        else if (foregroundColor == ConsoleColor.Green || foregroundColor == ConsoleColor.DarkGreen) hex = "#68D391";

        if (string.IsNullOrEmpty(value)) return;
        lock (_lock) {
            if (_lineBuffer.Length > 0) {
                Enqueue(_lineBuffer.ToString() + value.TrimEnd('\r', '\n'), hex);
                _lineBuffer.Clear();
            } else {
                Enqueue(value.TrimEnd('\r', '\n'), hex);
            }
        }
    }

    public override void WriteLine(string value) {
        lock (_lock) {
            if (_lineBuffer.Length > 0) {
                Enqueue(_lineBuffer.ToString() + (value ?? string.Empty), "#EEEDF0");
                _lineBuffer.Clear();
            } else if (!string.IsNullOrEmpty(value)) {
                Enqueue(value, "#EEEDF0");
            }
        }
    }

    public override void WriteErrorLine(string value) {
        Enqueue(value, "#FF4C4C");
    }

    public override void WriteDebugLine(string message) {
        Enqueue("DEBUG: " + message, "#A0AEC0");
    }

    public override void WriteVerboseLine(string message) {
        Enqueue("VERBOSE: " + message, "#CBD5E0");
    }

    public override void WriteWarningLine(string message) {
        Enqueue("WARNING: " + message, "#FFFF00");
    }

    public override void WriteProgress(long sourceId, ProgressRecord record) { }

    private readonly System.Threading.ManualResetEventSlim _inlineInputEvent = new System.Threading.ManualResetEventSlim(false);
    private string _inlineInputResult = string.Empty;
    public volatile bool IsWaitingForInput = false;

    public void SubmitInput(string text) {
        _inlineInputResult = text ?? string.Empty;
        IsWaitingForInput = false;
        Enqueue(_inlineInputResult, "#FFFFFF");
        _inlineInputEvent.Set();
    }

    public void CancelInput() {
        _inlineInputResult = string.Empty;
        IsWaitingForInput = false;
        _inlineInputEvent.Set();
    }

    private string WaitForInlineInput(string prompt) {
        _inlineInputResult = string.Empty;
        _inlineInputEvent.Reset();
        IsWaitingForInput = true;
        if (!string.IsNullOrWhiteSpace(prompt)) {
            Enqueue(prompt + " : ", "#FFFF00");
        }
        _inlineInputEvent.Wait();
        return _inlineInputResult;
    }

    public override string ReadLine() {
        return WaitForInlineInput("Input required");
    }

    public override SecureString ReadLineAsSecureString() {
        return PromptSecureStringHandler != null ? PromptSecureStringHandler("Password required") : new SecureString();
    }

    public override Dictionary<string, PSObject> Prompt(string caption, string message, Collection<FieldDescription> descriptions) {
        var dict = new Dictionary<string, PSObject>();
        if (descriptions == null) return dict;
        foreach (var fd in descriptions) {
            string p = string.IsNullOrWhiteSpace(caption) ? fd.Name : caption + " - " + fd.Name;
            if (fd.ParameterTypeFullName != null && fd.ParameterTypeFullName.Contains("SecureString")) {
                var sec = PromptSecureStringHandler != null ? PromptSecureStringHandler(p) : new SecureString();
                dict[fd.Name] = PSObject.AsPSObject(sec);
            } else {
                var val = WaitForInlineInput(p);
                dict[fd.Name] = PSObject.AsPSObject(val);
            }
        }
        return dict;
    }

    public override PSCredential PromptForCredential(string caption, string message, string userName, string targetName) {
        return PromptCredentialHandler != null ? PromptCredentialHandler(userName, string.IsNullOrWhiteSpace(message) ? caption : message) : null;
    }

    public override PSCredential PromptForCredential(string caption, string message, string userName, string targetName, PSCredentialTypes allowedCredentialTypes, PSCredentialUIOptions options) {
        return PromptCredentialHandler != null ? PromptCredentialHandler(userName, string.IsNullOrWhiteSpace(message) ? caption : message) : null;
    }

    public override int PromptForChoice(string caption, string message, Collection<ChoiceDescription> choices, int defaultChoice) {
        return defaultChoice >= 0 ? defaultChoice : 0;
    }
}

public sealed class MinIseHost : PSHost {
    private readonly Guid _id = Guid.NewGuid();
    private readonly Version _version = new Version(2, 7);
    private readonly MinIseUI _ui;

    public MinIseHost(ConcurrentQueue<MinIseOutputMessage> queue) {
        _ui = new MinIseUI(queue);
    }

    public MinIseUI MinUI { get { return _ui; } }
    public override string Name { get { return "MinISEHost"; } }
    public override Version Version { get { return _version; } }
    public override Guid InstanceId { get { return _id; } }
    public override PSHostUserInterface UI { get { return _ui; } }
    public override CultureInfo CurrentCulture { get { return CultureInfo.CurrentCulture; } }
    public override CultureInfo CurrentUICulture { get { return CultureInfo.CurrentUICulture; } }
    public override void SetShouldExit(int exitCode) { }
    public override void EnterNestedPrompt() { }
    public override void ExitNestedPrompt() { }
    public override void NotifyBeginApplication() { }
    public override void NotifyEndApplication() { }
}
"@
}

if ($HideConsole) {
    [MinIseLauncher]::HideOwnConsole()
}

# 1. Configuration, folders, working directory & crash log
$ExeDir     = [System.AppContext]::BaseDirectory
$ScriptDir  = if ($PSScriptRoot) { $PSScriptRoot } else { $ExeDir }
$AppDir     = Join-Path $env:LOCALAPPDATA "MinISE"
$LocalDll   = Join-Path $ScriptDir "ICSharpCode.AvalonEdit.dll"
$ExeDll     = Join-Path $ExeDir "ICSharpCode.AvalonEdit.dll"
$CacheDll   = Join-Path $AppDir "ICSharpCode.AvalonEdit.dll"
$RecentFile = Join-Path $AppDir "recent.json"
$ConfigFile = Join-Path $AppDir "config.json"
$CrashLog   = Join-Path $AppDir "crash.log"

if (-not (Test-Path $AppDir)) {
    [void](New-Item -ItemType Directory -Path $AppDir -Force)
}

# Set default working directory to user profile instead of C:\Windows\System32
if (-not [string]::IsNullOrWhiteSpace($env:USERPROFILE) -and (Test-Path $env:USERPROFILE)) {
    try { Set-Location -LiteralPath $env:USERPROFILE } catch {}
}

[MinIseCrashGuard]::Register($CrashLog)

function Test-UncServerReachable {
    param(
        [string]$Path,
        [int]$TimeoutMs = 800
    )
    if ([string]::IsNullOrWhiteSpace($Path)) { return $false }
    if ($Path -notmatch '^\\\\([^\\]+)(?:\\|$)') { return $true }
    $server = $Matches[1]

    $tcp = $null
    $cts = $null
    try {
        $tcp  = [System.Net.Sockets.TcpClient]::new()
        $cts  = [System.Threading.CancellationTokenSource]::new($TimeoutMs)
        $task = $tcp.ConnectAsync($server, 445, $cts.Token).AsTask()
        if ($task.Wait($TimeoutMs)) {
            return ($task.Status -eq [System.Threading.Tasks.TaskStatus]::RanToCompletion -and $tcp.Connected)
        }
        try { $cts.Cancel() } catch {}
        return $false
    } catch {
        return $false
    } finally {
        if ($null -ne $tcp) { $tcp.Dispose() }
        if ($null -ne $cts) { $cts.Dispose() }
    }
}

Update-SplashStatus -Message "Loading AvalonEdit editor..."

# --- Configuration GitHub Releases (remplace TON_PSEUDO par ton identifiant GitHub) ---
$Script:GitHubRepo = "coworkom/MinISE"
$Script:GitHubReleaseBaseUrl = if ($Script:GitHubRepo -and $Script:GitHubRepo -notmatch '^TON_PSEUDO/') {
    "https://github.com/$($Script:GitHubRepo)/releases/latest/download"
} else {
    ""
}

$AvalonDll = @($LocalDll, $ExeDll, $CacheDll) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $AvalonDll -and $Script:GitHubReleaseBaseUrl) {
    $dllUrl = "$($Script:GitHubReleaseBaseUrl)/ICSharpCode.AvalonEdit.dll"
    $uaVer  = if ($Script:AppVersion) { $Script:AppVersion } else { "0.0" }
    try {
        $cacheParent = Split-Path -Parent $CacheDll
        if ($cacheParent -and -not (Test-Path -LiteralPath $cacheParent)) {
            New-Item -ItemType Directory -Path $cacheParent -Force | Out-Null
        }
        Invoke-WebRequest -Uri $dllUrl -OutFile $CacheDll -TimeoutSec 10 -Headers @{ "User-Agent" = "MinISE/$uaVer" } -ErrorAction Stop
        if ((Test-Path -LiteralPath $CacheDll) -and (Get-Item -LiteralPath $CacheDll).Length -gt 0) {
            try { Unblock-File -LiteralPath $CacheDll -ErrorAction SilentlyContinue } catch {}
            $AvalonDll = $CacheDll
        }
    } catch {
        Remove-Item -LiteralPath $CacheDll -Force -ErrorAction SilentlyContinue
    }
}
if (-not $AvalonDll) {
    if ($Script:SplashWindow) { try { $Script:SplashWindow.Close(); $Script:SplashWindow = $null } catch {} }
    [System.Windows.MessageBox]::Show(
        "Missing dependency: ICSharpCode.AvalonEdit.dll`nPlace ICSharpCode.AvalonEdit.dll in '$ScriptDir' or '$AppDir'.",
        "MinISE v$($Script:AppVersion) - Missing DLL",
        [System.Windows.MessageBoxButton]::OK,
        [System.Windows.MessageBoxImage]::Error
    ) | Out-Null
    exit 1
}

if (-not ("ICSharpCode.AvalonEdit.TextEditor" -as [type])) {
    Add-Type -Path $AvalonDll
}

# Syntax error squiggly renderer for AvalonEdit (ISE-style red underline, .NET 10 / PS 7.6+ compatible)
if (-not ("MinIseSyntaxErrorRenderer" -as [type])) {
    $runtimeDir = [System.Runtime.InteropServices.RuntimeEnvironment]::GetRuntimeDirectory()
    $refAssemblies = @(
        $AvalonDll,
        (Join-Path $runtimeDir "System.Runtime.dll"),
        (Join-Path $runtimeDir "System.Collections.dll"),
        (Join-Path $runtimeDir "netstandard.dll"),
        [System.Windows.Point].Assembly.Location,
        [System.Windows.Media.Pen].Assembly.Location,
        [System.Windows.FrameworkElement].Assembly.Location
    ) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) -and (Test-Path $_) } | Select-Object -Unique

    Add-Type -IgnoreWarnings -WarningAction SilentlyContinue -ReferencedAssemblies $refAssemblies -TypeDefinition @"
using System;
using System.Windows;
using System.Windows.Media;
using ICSharpCode.AvalonEdit.Document;
using ICSharpCode.AvalonEdit.Rendering;

public sealed class MinIseSyntaxError : ISegment {
    public int Offset { get; private set; }
    public int Length { get; private set; }
    public int EndOffset { get { return Offset + Length; } }
    public string Message { get; private set; }

    public MinIseSyntaxError(int offset, int length, string message) {
        Offset = offset;
        Length = length;
        Message = message;
    }
}

public sealed class MinIseSyntaxErrorRenderer : IBackgroundRenderer {
    private MinIseSyntaxError[] _errors = new MinIseSyntaxError[0];
    private readonly Pen _pen;

    public MinIseSyntaxErrorRenderer() {
        _pen = new Pen(Brushes.Red, 1.2);
        _pen.Freeze();
    }

    public KnownLayer Layer { get { return KnownLayer.Selection; } }

    public void SetErrors(MinIseSyntaxError[] errors) {
        _errors = errors ?? new MinIseSyntaxError[0];
    }

    public string GetErrorAtOffset(int offset) {
        MinIseSyntaxError[] current = _errors;
        for (int i = 0; i < current.Length; i++) {
            MinIseSyntaxError err = current[i];
            if (offset >= err.Offset && offset <= err.EndOffset) {
                return err.Message;
            }
        }
        return null;
    }

    public void Draw(TextView textView, DrawingContext drawingContext) {
        MinIseSyntaxError[] current = _errors;
        if (current.Length == 0 || !textView.VisualLinesValid) return;

        for (int i = 0; i < current.Length; i++) {
            MinIseSyntaxError err = current[i];
            foreach (Rect rect in BackgroundGeometryBuilder.GetRectsForSegment(textView, err)) {
                double startX = rect.BottomLeft.X;
                double endX   = Math.Max(rect.BottomRight.X, startX + 6.0);
                double y      = rect.BottomLeft.Y;

                StreamGeometry geo = new StreamGeometry();
                using (StreamGeometryContext ctx = geo.Open()) {
                    ctx.BeginFigure(new Point(startX, y), false, false);
                    double x = startX;
                    bool up = true;
                    while (x < endX) {
                        x = Math.Min(x + 3.0, endX);
                        ctx.LineTo(new Point(x, up ? y - 2.0 : y), true, false);
                        up = !up;
                    }
                }
                geo.Freeze();
                drawingContext.DrawGeometry(null, _pen, geo);
            }
        }
    }
}
"@
}

# Dynamic class creation after AvalonEdit is loaded (compatible with .ps1 and ps2exe .exe)
. ([scriptblock]::Create(@'
class MinIseCompletionData : ICSharpCode.AvalonEdit.CodeCompletion.ICompletionData {
    [string]$Text
    [object]$Content
    [object]$Description
    [System.Windows.Media.ImageSource]$Image = $null
    [double]$Priority = 0

    MinIseCompletionData([string]$text, [string]$listText, [string]$description) {
        $this.Text = $text
        $this.Content = $listText
        $this.Description = if ([string]::IsNullOrWhiteSpace($description)) { $text } else { $description }
    }

    [System.Windows.Media.ImageSource] get_Image() { return $this.Image }
    [string] get_Text() { return $this.Text }
    [object] get_Content() { return $this.Content }
    [object] get_Description() { return $this.Description }
    [double] get_Priority() { return $this.Priority }

    [void] Complete([ICSharpCode.AvalonEdit.Editing.TextArea]$textArea, [ICSharpCode.AvalonEdit.Document.ISegment]$completionSegment, [System.EventArgs]$insertionRequestEventArgs) {
        $textArea.Document.Replace($completionSegment, $this.Text)
    }
}
'@))

$Script:ShowCmdPane   = $false
$Script:SaveBeforeRun = "Ask" # "Ask" | "Yes" | "No"
if (Test-Path $ConfigFile) {
    try {
        $cfg = Get-Content -Path $ConfigFile -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($null -ne $cfg.ShowCommandPane) { $Script:ShowCmdPane = [bool]$cfg.ShowCommandPane }
        if ($cfg.SaveBeforeRun -in @("Ask", "Yes", "No")) { $Script:SaveBeforeRun = $cfg.SaveBeforeRun }
    } catch {}
}

function Save-AppConfig {
    @{
        ShowCommandPane = $Script:ShowCmdPane
        SaveBeforeRun   = $Script:SaveBeforeRun
    } | ConvertTo-Json | Set-Content -Path $ConfigFile -Encoding UTF8
}

Update-SplashStatus -Message "Construction de l'interface graphique..."

# 2. PowerShell Syntax Highlighting (ISE theme)
[xml]$PsXshd = @"
<?xml version="1.0"?>
<SyntaxDefinition name="PowerShell" extensions=".ps1;.psm1;.psd1" xmlns="http://icsharpcode.net/sharpdevelop/syntaxdefinition/2008">
    <Color name="Comment" foreground="#006400" fontStyle="italic"/>
    <Color name="String" foreground="#8B0000"/>
    <Color name="Variable" foreground="#FF4500"/>
    <Color name="Keyword" foreground="#0000FF" fontWeight="bold"/>
    <Color name="Operator" foreground="#555555" fontWeight="bold"/>
    <Color name="Cmdlet" foreground="#00008B"/>
    <Color name="Number" foreground="#800080"/>
    <Color name="Type" foreground="#008080"/>

    <RuleSet>
        <Span color="Comment" begin="&lt;#" end="#&gt;" multiline="true"/>
        <Span color="Comment" begin="#" end="$"/>

        <Span color="String" multiline="true">
            <Begin>"</Begin>
            <End>"</End>
            <RuleSet>
                <Rule>\`.</Rule>
                <Rule color="Variable">\$[\w:]+</Rule>
            </RuleSet>
        </Span>

        <Span color="String" multiline="true">
            <Begin>'</Begin>
            <End>'</End>
        </Span>

        <Rule color="Variable">\$[\w:\{\}]+</Rule>
        <Rule color="Type">\[[\w\.\[\], ]+\]</Rule>
        <Rule color="Number">\b\d+(\.\d+)?\b</Rule>

        <Keywords color="Keyword">
            <Word>begin</Word><Word>break</Word><Word>catch</Word><Word>class</Word>
            <Word>continue</Word><Word>data</Word><Word>define</Word><Word>do</Word>
            <Word>dynamicparam</Word><Word>else</Word><Word>elseif</Word><Word>end</Word>
            <Word>enum</Word><Word>exit</Word><Word>filter</Word><Word>finally</Word>
            <Word>for</Word><Word>foreach</Word><Word>from</Word><Word>function</Word>
            <Word>if</Word><Word>in</Word><Word>inlinescript</Word><Word>parallel</Word>
            <Word>param</Word><Word>process</Word><Word>return</Word><Word>sequence</Word>
            <Word>switch</Word><Word>throw</Word><Word>trap</Word><Word>try</Word>
            <Word>until</Word><Word>using</Word><Word>var</Word><Word>while</Word><Word>workflow</Word>
        </Keywords>

        <Keywords color="Operator">
            <Word>-eq</Word><Word>-ne</Word><Word>-gt</Word><Word>-ge</Word><Word>-lt</Word><Word>-le</Word>
            <Word>-like</Word><Word>-notlike</Word><Word>-match</Word><Word>-notmatch</Word>
            <Word>-contains</Word><Word>-notcontains</Word><Word>-in</Word><Word>-notin</Word>
            <Word>-replace</Word><Word>-split</Word><Word>-join</Word>
            <Word>-and</Word><Word>-or</Word><Word>-xor</Word><Word>-not</Word>
            <Word>-is</Word><Word>-isnot</Word><Word>-as</Word><Word>-f</Word>
        </Keywords>

        <Rule color="Cmdlet">\b[A-Z][a-z]+-[A-Za-z0-9]+\b</Rule>
    </RuleSet>
</SyntaxDefinition>
"@

$XmlReader = New-Object System.Xml.XmlNodeReader $PsXshd
$PsHighlighting = [ICSharpCode.AvalonEdit.Highlighting.Xshd.HighlightingLoader]::Load($XmlReader, [ICSharpCode.AvalonEdit.Highlighting.HighlightingManager]::Instance)

# 3. WPF Interface
$AdminTitleTag = if ($Script:IsAdmin) { " [ADMIN]" } else { "" }
[xml]$Xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="MinISE v$($Script:AppVersion)$AdminTitleTag (PS $($PSVersionTable.PSVersion))" Height="790" Width="1340"
        WindowStartupLocation="CenterScreen" Background="#F0F0F0">
    <DockPanel>
        <ToolBarTray DockPanel.Dock="Top" Background="#F5F6F7">
            <ToolBar Band="1" BandIndex="1" Background="#F5F6F7" Padding="2">
                <Button Name="BtnNew" ToolTip="New Script (Ctrl+N)" Padding="6,4" Margin="1">
                    <Canvas Width="16" Height="16">
                        <Polygon Points="3,1 10,1 13,4 13,15 3,15" Fill="White" Stroke="#6E6E6E" StrokeThickness="1"/>
                        <Polyline Points="10,1 10,4 13,4" Stroke="#6E6E6E" StrokeThickness="1"/>
                        <Polygon Points="3,0 4,2 6,2 4.5,3.5 5,5.5 3,4.2 1,5.5 1.5,3.5 0,2 2,2" Fill="#F5A623" Stroke="#C67C00" StrokeThickness="0.5"/>
                    </Canvas>
                </Button>
                <Button Name="BtnOpen" ToolTip="Open Script (Ctrl+O)" Padding="6,4" Margin="1">
                    <Canvas Width="16" Height="16">
                        <Path Data="M 1,3 L 6,3 L 7.5,5 L 14,5 L 14,13 L 1,13 Z" Fill="#F7D36F" Stroke="#B5892E" StrokeThickness="1"/>
                        <Path Data="M 1,6 L 15,6 L 13.5,13 L 1,13 Z" Fill="#FCE39C" Stroke="#B5892E" StrokeThickness="1"/>
                    </Canvas>
                </Button>
                <Button Name="BtnRecent" ToolTip="Recent files" Padding="6,4" Margin="1">
                    <StackPanel Orientation="Horizontal">
                        <Canvas Width="16" Height="16">
                            <Ellipse Width="13" Height="13" Canvas.Left="1.5" Canvas.Top="1.5" Fill="White" Stroke="#2B6CB0" StrokeThickness="1.3"/>
                            <Polyline Points="8,4 8,8 11,9.5" Stroke="#2B6CB0" StrokeThickness="1.3"/>
                        </Canvas>
                        <TextBlock Text="Recent" Margin="4,0,2,0" VerticalAlignment="Center" FontSize="12"/>
                        <TextBlock Text="v" FontSize="9" VerticalAlignment="Center" Foreground="#555555"/>
                    </StackPanel>
                </Button>
                <Button Name="BtnSave" ToolTip="Save Script (Ctrl+S)" Padding="6,4" Margin="1">
                    <Canvas Width="16" Height="16">
                        <Polygon Points="1,1 12,1 15,4 15,15 1,15" Fill="#2B6CB0" Stroke="#1A4373" StrokeThickness="1"/>
                        <Rectangle Width="7" Height="4.5" Canvas.Left="4" Canvas.Top="1.5" Fill="White"/>
                        <Rectangle Width="9" Height="6" Canvas.Left="3.5" Canvas.Top="8.5" Fill="#EBF4FF" Stroke="#1A4373" StrokeThickness="0.6"/>
                    </Canvas>
                </Button>
                <Button Name="BtnSaveAs" ToolTip="Save As (Ctrl+Shift+S)" Padding="6,4" Margin="1">
                    <Canvas Width="16" Height="16">
                        <Polygon Points="1,1 11,1 14,4 14,14 1,14" Fill="#2B6CB0" Stroke="#1A4373" StrokeThickness="1"/>
                        <Rectangle Width="6" Height="4" Canvas.Left="3.5" Canvas.Top="1.5" Fill="White"/>
                        <Rectangle Width="8" Height="5" Canvas.Left="3" Canvas.Top="8" Fill="#EBF4FF" Stroke="#1A4373" StrokeThickness="0.6"/>
                        <Polygon Points="10,11 14.5,6.5 16,8 11.5,12.5 9.5,13" Fill="#F5A623" Stroke="#8C6214" StrokeThickness="0.6"/>
                    </Canvas>
                </Button>
                <Separator Margin="3,2"/>
                <Button Name="BtnCut" ToolTip="Cut (Ctrl+X)" Padding="6,4" Margin="1">
                    <Canvas Width="16" Height="16">
                        <Line X1="4" Y1="2" X2="11" Y2="11" Stroke="#2B6CB0" StrokeThickness="1.5"/>
                        <Line X1="12" Y1="2" X2="5" Y2="11" Stroke="#2B6CB0" StrokeThickness="1.5"/>
                        <Ellipse Width="4.5" Height="4.5" Canvas.Left="2" Canvas.Top="10.5" Fill="Transparent" Stroke="#2B6CB0" StrokeThickness="1.3"/>
                        <Ellipse Width="4.5" Height="4.5" Canvas.Left="9.5" Canvas.Top="10.5" Fill="Transparent" Stroke="#2B6CB0" StrokeThickness="1.3"/>
                    </Canvas>
                </Button>
                <Button Name="BtnCopy" ToolTip="Copy (Ctrl+C)" Padding="6,4" Margin="1">
                    <Canvas Width="16" Height="16">
                        <Rectangle Width="8" Height="10" Canvas.Left="2" Canvas.Top="1.5" Fill="White" Stroke="#6E6E6E" StrokeThickness="1"/>
                        <Rectangle Width="8" Height="10" Canvas.Left="6" Canvas.Top="4.5" Fill="White" Stroke="#2B6CB0" StrokeThickness="1"/>
                        <Line X1="8" Y1="7" X2="12" Y2="7" Stroke="#2B6CB0" StrokeThickness="1"/>
                        <Line X1="8" Y1="9.5" X2="12" Y2="9.5" Stroke="#2B6CB0" StrokeThickness="1"/>
                    </Canvas>
                </Button>
                <Button Name="BtnPaste" ToolTip="Paste (Ctrl+V)" Padding="6,4" Margin="1">
                    <Canvas Width="16" Height="16">
                        <Rectangle Width="11" Height="12" Canvas.Left="2.5" Canvas.Top="2.5" Fill="#D69E2E" Stroke="#8C6214" StrokeThickness="1" RadiusX="1" RadiusY="1"/>
                        <Rectangle Width="5" Height="2.5" Canvas.Left="5.5" Canvas.Top="1" Fill="#A0AEC0" Stroke="#4A5568" StrokeThickness="0.8"/>
                        <Rectangle Width="7" Height="8" Canvas.Left="4.5" Canvas.Top="5" Fill="White" Stroke="#6E6E6E" StrokeThickness="0.7"/>
                    </Canvas>
                </Button>
                <Separator Margin="3,2"/>
                <Button Name="BtnUndo" ToolTip="Undo (Ctrl+Z)" Padding="6,4" Margin="1">
                    <Canvas Width="16" Height="16">
                        <Path Data="M 4,6 C 7.5,2.5 13,4 13,9.5 C 13,12 11.5,13.5 9.5,14.5" Stroke="#2B6CB0" StrokeThickness="2" StrokeEndLineCap="Round"/>
                        <Polygon Points="2,3 2,8.5 7.5,8.5" Fill="#2B6CB0"/>
                    </Canvas>
                </Button>
                <Button Name="BtnRedo" ToolTip="Redo (Ctrl+Y)" Padding="6,4" Margin="1">
                    <Canvas Width="16" Height="16">
                        <Path Data="M 12,6 C 8.5,2.5 3,4 3,9.5 C 3,12 4.5,13.5 6.5,14.5" Stroke="#2B6CB0" StrokeThickness="2" StrokeEndLineCap="Round"/>
                        <Polygon Points="14,3 14,8.5 8.5,8.5" Fill="#2B6CB0"/>
                    </Canvas>
                </Button>
                <Separator Margin="3,2"/>
                <Button Name="BtnFind" ToolTip="Find (Ctrl+F)" Padding="6,4" Margin="1">
                    <Canvas Width="16" Height="16">
                        <Ellipse Width="9.5" Height="9.5" Canvas.Left="1.5" Canvas.Top="1.5" Fill="#EBF8FF" Stroke="#2B6CB0" StrokeThickness="1.5"/>
                        <Line X1="9.5" Y1="9.5" X2="14.5" Y2="14.5" Stroke="#2B6CB0" StrokeThickness="2"/>
                    </Canvas>
                </Button>
                <Button Name="BtnReplaceMode" ToolTip="Find and Replace (Ctrl+H)" Padding="6,4" Margin="1">
                    <Canvas Width="16" Height="16">
                        <Path Data="M 2,5 L 12,5 L 9.5,2.5 M 12,5 L 9.5,7.5" Stroke="#2B6CB0" StrokeThickness="1.5"/>
                        <Path Data="M 14,11 L 4,11 L 6.5,8.5 M 4,11 L 6.5,13.5" Stroke="#2F855A" StrokeThickness="1.5"/>
                    </Canvas>
                </Button>
                <Separator Margin="3,2"/>
                <Button Name="BtnRunAll" ToolTip="Run Script (F5)" Padding="8,4" Margin="1" FontWeight="Bold" Foreground="#1E6B2B">
                    <StackPanel Orientation="Horizontal">
                        <Canvas Width="16" Height="16">
                            <Polygon Points="3,1.5 14,8 3,14.5" Fill="#38A169" Stroke="#1E6B2B" StrokeThickness="1"/>
                        </Canvas>
                        <TextBlock Text="Run (F5)" Margin="4,0,0,0" VerticalAlignment="Center"/>
                    </StackPanel>
                </Button>
                <Button Name="BtnRunSel" ToolTip="Run Selection or Current Line (F8)" Padding="8,4" Margin="1" FontWeight="Bold" Foreground="#1E6B2B">
                    <StackPanel Orientation="Horizontal">
                        <Canvas Width="16" Height="16">
                            <Rectangle Width="9" Height="12" Canvas.Left="1" Canvas.Top="2" Fill="White" Stroke="#6E6E6E" StrokeThickness="1"/>
                            <Line X1="3" Y1="5" X2="8" Y2="5" Stroke="#2B6CB0" StrokeThickness="1"/>
                            <Line X1="3" Y1="7.5" X2="7" Y2="7.5" Stroke="#6E6E6E" StrokeThickness="1"/>
                            <Line X1="3" Y1="10" X2="6" Y2="10" Stroke="#6E6E6E" StrokeThickness="1"/>
                            <Polygon Points="8,5.5 15.5,10 8,14.5" Fill="#38A169" Stroke="#1E6B2B" StrokeThickness="1"/>
                        </Canvas>
                        <TextBlock Text="Selection (F8)" Margin="4,0,0,0" VerticalAlignment="Center"/>
                    </StackPanel>
                </Button>
                <Button Name="BtnStopRun" ToolTip="Stop Running Command (Ctrl+Break)" Padding="8,4" Margin="1" FontWeight="Bold" Foreground="#C53030" IsEnabled="False" Opacity="0.4">
                    <StackPanel Orientation="Horizontal">
                        <Canvas Width="16" Height="16">
                            <Rectangle Width="11" Height="11" Canvas.Left="2.5" Canvas.Top="2.5" Fill="#E53E3E" Stroke="#9B2C2C" StrokeThickness="1"/>
                        </Canvas>
                        <TextBlock Text="Stop" Margin="4,0,0,0" VerticalAlignment="Center"/>
                    </StackPanel>
                </Button>
                <Separator Margin="3,2"/>
                <Button Name="BtnAnalyze" ToolTip="Analyze open script: syntax errors, modules &amp; commands (Ctrl+Shift+A)" Padding="8,4" Margin="1" FontWeight="SemiBold" Foreground="#1E293B">
                    <StackPanel Orientation="Horizontal">
                        <Canvas Width="16" Height="16">
                            <Ellipse Width="10" Height="10" Canvas.Left="1" Canvas.Top="1" Fill="#EBF8FF" Stroke="#2B6CB0" StrokeThickness="1.4"/>
                            <Polyline Points="3.5,6 5.2,7.8 8.5,4" Stroke="#2F855A" StrokeThickness="1.5"/>
                            <Line X1="9.5" Y1="9.5" X2="14.5" Y2="14.5" Stroke="#2B6CB0" StrokeThickness="2"/>
                        </Canvas>
                        <TextBlock Text="Analyze" Margin="4,0,0,0" VerticalAlignment="Center"/>
                    </StackPanel>
                </Button>
                <Separator Margin="3,2"/>
                <Button Name="BtnClearOut" ToolTip="Clear Console Pane" Padding="6,4" Margin="1">
                    <Canvas Width="16" Height="16">
                        <Line X1="3" Y1="13" X2="8.5" Y2="7.5" Stroke="#2B6CB0" StrokeThickness="2"/>
                        <Polygon Points="5,3 14,12 12,14 3,5" Fill="#63B3ED" Stroke="#1A4373" StrokeThickness="1"/>
                    </Canvas>
                </Button>
                <Button Name="BtnResetSession" ToolTip="Reset PowerShell Runspace" Padding="6,4" Margin="1">
                    <Canvas Width="16" Height="16">
                        <Path Data="M 13,8 A 5,5 0 1 1 11.5,4.2" Stroke="#C53030" StrokeThickness="1.6"/>
                        <Polygon Points="11.5,1.5 14.5,4.5 10.5,5.5" Fill="#C53030"/>
                    </Canvas>
                </Button>
                <Separator Margin="3,2"/>
                <ToggleButton Name="BtnToggleCmdPane" ToolTip="Show/Hide Command Help Pane" Padding="7,4" Margin="1">
                    <StackPanel Orientation="Horizontal">
                        <Canvas Width="16" Height="16">
                            <Rectangle Width="14" Height="12" Canvas.Left="1" Canvas.Top="2" Fill="White" Stroke="#2B6CB0" StrokeThickness="1.2"/>
                            <Rectangle Width="5" Height="12" Canvas.Left="10" Canvas.Top="2" Fill="#BEE3F8" Stroke="#2B6CB0" StrokeThickness="1.2"/>
                        </Canvas>
                        <TextBlock Text="Commands" Margin="4,0,0,0" VerticalAlignment="Center"/>
                    </StackPanel>
                </ToggleButton>
                <Separator/>
                <Button Name="BtnLayoutTopBottom" ToolTip="Show Script Pane Top (Horizontal Split)" Padding="5,4" Margin="1">
                    <Canvas Width="16" Height="16">
                        <Rectangle Width="14" Height="12" Canvas.Left="1" Canvas.Top="2" Fill="White" Stroke="#4A5568" StrokeThickness="1.2"/>
                        <Rectangle Width="12" Height="4" Canvas.Left="2" Canvas.Top="9" Fill="#012456"/>
                        <Line X1="1" Y1="8.5" X2="15" Y2="8.5" Stroke="#4A5568" StrokeThickness="1"/>
                    </Canvas>
                </Button>
                <Button Name="BtnLayoutSideBySide" ToolTip="Show Script Pane Left (Vertical Split)" Padding="5,4" Margin="1">
                    <Canvas Width="16" Height="16">
                        <Rectangle Width="14" Height="12" Canvas.Left="1" Canvas.Top="2" Fill="White" Stroke="#4A5568" StrokeThickness="1.2"/>
                        <Rectangle Width="5" Height="10" Canvas.Left="9" Canvas.Top="3" Fill="#012456"/>
                        <Line X1="8.5" Y1="2" X2="8.5" Y2="14" Stroke="#4A5568" StrokeThickness="1"/>
                    </Canvas>
                </Button>
                <Button Name="BtnLayoutFullScript" ToolTip="Maximize Script Pane (Hide Console)" Padding="5,4" Margin="1">
                    <Canvas Width="16" Height="16">
                        <Rectangle Width="14" Height="12" Canvas.Left="1" Canvas.Top="2" Fill="White" Stroke="#4A5568" StrokeThickness="1.2"/>
                        <Rectangle Width="12" Height="2.5" Canvas.Left="2" Canvas.Top="3" Fill="#2B6CB0"/>
                    </Canvas>
                </Button>
                <Separator/>
                <Button Name="BtnExtPs7" ToolTip="Start PowerShell 7 in External Window" Padding="5,4" Margin="1">
                    <Canvas Width="16" Height="16">
                        <Rectangle Width="14" Height="12" Canvas.Left="1" Canvas.Top="2" RadiusX="1.5" RadiusY="1.5" Fill="#012456" Stroke="#1A4373" StrokeThickness="1"/>
                        <Path Data="M 4,6 L 7.5,8.5 L 4,11 M 8.5,11 L 12,11" Stroke="White" StrokeThickness="1.5" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
                    </Canvas>
                </Button>
                <Button Name="BtnRemotePs7" ToolTip="New Remote PowerShell 7 Session (Enter-PSSession)" Padding="5,4" Margin="1">
                    <Canvas Width="16" Height="16">
                        <Rectangle Width="12" Height="9" Canvas.Left="2" Canvas.Top="2" RadiusX="1" RadiusY="1" Fill="#2B6CB0" Stroke="#1A4373" StrokeThickness="1"/>
                        <Path Data="M 4.5,5 L 7,6.7 L 4.5,8.4" Stroke="White" StrokeThickness="1.3"/>
                        <Line X1="8" Y1="11" X2="8" Y2="13.5" Stroke="#4A5568" StrokeThickness="1.5"/>
                        <Line X1="4" Y1="13.5" X2="12" Y2="13.5" Stroke="#4A5568" StrokeThickness="1.5"/>
                    </Canvas>
                </Button>
                <Separator/>
                <Button Name="BtnAdminMode" ToolTip="Switch User / Admin Mode" Padding="7,4" Margin="2,1">
                    <StackPanel Orientation="Horizontal">
                        <Canvas Width="16" Height="16">
                            <Path Name="ShieldPath" Data="M 8,1 L 14,3.5 L 14,8.5 C 14,12 11.2,14.2 8,15.5 C 4.8,14.2 2,12 2,8.5 L 2,3.5 Z" Fill="#2B6CB0" Stroke="#1A4373" StrokeThickness="1"/>
                        </Canvas>
                        <TextBlock Name="TxtAdminMode" Text="User Mode" Margin="5,0,0,0" VerticalAlignment="Center" FontWeight="SemiBold"/>
                    </StackPanel>
                </Button>
                <Button Name="BtnAbout" ToolTip="About PowerShell 7 MinISE" Padding="6,4" Margin="1">
                    <Canvas Width="16" Height="16">
                        <Ellipse Width="14" Height="14" Canvas.Left="1" Canvas.Top="1" Fill="#2B6CB0" Stroke="#1A4373" StrokeThickness="1"/>
                        <TextBlock Text="?" Canvas.Left="5" Canvas.Top="-0.5" Foreground="White" FontWeight="Bold" FontSize="12"/>
                    </Canvas>
                </Button>
            </ToolBar>
        </ToolBarTray>

        <Border Name="FindPanel" DockPanel.Dock="Top" Background="#E8E8EC" BorderBrush="#CCCCCC" BorderThickness="0,0,0,1" Padding="6,4" Visibility="Collapsed">
            <StackPanel Orientation="Horizontal">
                <TextBlock Text="Find:" VerticalAlignment="Center" Margin="2,0,4,0"/>
                <TextBox Name="TxtFind" Width="210" Padding="3,2" VerticalContentAlignment="Center"/>
                <Button Name="BtnFindPrev" Content="Previous" Padding="6,2" Margin="4,0,2,0"/>
                <Button Name="BtnFindNext" Content="Next (F3)" Padding="6,2" Margin="2,0"/>
                <CheckBox Name="ChkMatchCase" Content="Match case" VerticalAlignment="Center" Margin="8,0"/>
                <StackPanel Name="ReplaceGroup" Orientation="Horizontal" Margin="12,0,0,0">
                    <TextBlock Text="Replace with:" VerticalAlignment="Center" Margin="0,0,4,0"/>
                    <TextBox Name="TxtReplace" Width="210" Padding="3,2" VerticalContentAlignment="Center"/>
                    <Button Name="BtnReplace" Content="Replace" Padding="8,2" Margin="4,0,2,0"/>
                    <Button Name="BtnReplaceAll" Content="Replace All" Padding="8,2" Margin="2,0"/>
                </StackPanel>
                <Button Name="BtnCloseFind" Content="X" ToolTip="Close (Esc)" FontWeight="Bold" Padding="6,2" Margin="12,0,0,0"/>
            </StackPanel>
        </Border>

        <StatusBar DockPanel.Dock="Bottom" Background="#1E293B" Foreground="White">
            <StatusBarItem>
                <TextBlock Name="StatusVersion" Text="MinISE v$($Script:AppVersion)" Width="112" FontWeight="Bold" Foreground="#00FFFF" Padding="4,1"/>
            </StatusBarItem>
            <Separator Background="#335588"/>
            <StatusBarItem>
                <TextBlock Name="StatusAppMetrics" Text="App: RAM    0.0 MB | CPU   0.0% | Net    0 KB/s ( 0 TCP)" Width="410" Foreground="#E2E8F0" FontFamily="Consolas" FontSize="11.5" Padding="4,1"/>
            </StatusBarItem>
            <Separator Background="#335588"/>
            <StatusBarItem>
                <TextBlock Name="StatusScriptMetrics" Text="Script [Idle] : --:-- | CPU    --% | RAM     -- MB | Net      -- KB ( - TCP)" Width="540" Foreground="#9AE6B4" FontFamily="Consolas" FontSize="11.5" Padding="4,1"/>
            </StatusBarItem>
            <Separator Background="#335588"/>
            <StatusBarItem Name="StatusBadgeReadOnly" Visibility="Collapsed" Margin="4,0,0,0">
                <Border Name="BdrBadgeReadOnly" Background="#B45309" CornerRadius="3" Padding="6,1">
                    <TextBlock Text="READ-ONLY" Foreground="#FFFFFF" FontFamily="Consolas" FontSize="10.5" FontWeight="Bold"/>
                </Border>
            </StatusBarItem>
            <StatusBarItem Name="StatusBadgeSigned" Visibility="Collapsed" Margin="4,0,0,0">
                <Border Name="BdrBadgeSigned" Background="#166534" CornerRadius="3" Padding="6,1">
                    <TextBlock Name="TxtBadgeSigned" Text="SIGNED" Foreground="#FFFFFF" FontFamily="Consolas" FontSize="10.5" FontWeight="Bold"/>
                </Border>
            </StatusBarItem>
            <StatusBarItem>
                <TextBlock Name="StatusText" Text="Ready | PS $($PSVersionTable.PSVersion)" Padding="4,1"/>
            </StatusBarItem>
        </StatusBar>

        <Grid Name="MainLayoutGrid">
            <Grid.ColumnDefinitions>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Name="CmdSplitterCol" Width="0"/>
                <ColumnDefinition Name="CmdPaneCol" Width="0"/>
            </Grid.ColumnDefinitions>

            <Grid Name="WorkGrid" Grid.Column="0">
                <Grid.RowDefinitions>
                    <RowDefinition Name="WorkRowScript" Height="2*"/>
                    <RowDefinition Name="WorkRowSplitter" Height="6"/>
                    <RowDefinition Name="WorkRowConsole" Height="1*"/>
                </Grid.RowDefinitions>
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Name="WorkColScript" Width="*"/>
                    <ColumnDefinition Name="WorkColSplitter" Width="0"/>
                    <ColumnDefinition Name="WorkColConsole" Width="0"/>
                </Grid.ColumnDefinitions>
                <TabControl Name="Tabs" Grid.Row="0" Grid.Column="0" Background="White" BorderBrush="#CCCCCC" BorderThickness="1" Margin="4,4,4,0"/>
                <GridSplitter Name="WorkSplitter" Grid.Row="1" Grid.Column="0" Height="6" HorizontalAlignment="Stretch" VerticalAlignment="Stretch" Background="#E1E1E1"/>
                <Border Name="ConsoleBorder" Grid.Row="2" Grid.Column="0" BorderBrush="#CCCCCC" BorderThickness="1" Margin="4,0,4,4" Background="#012456">
                    <Grid>
                        <Grid.RowDefinitions>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="*"/>
                            <RowDefinition Height="Auto"/>
                        </Grid.RowDefinitions>
                        <Border Name="ScriptRestoreBar" Grid.Row="0" Background="#F0F2F5" BorderBrush="#CCCCCC" BorderThickness="0,0,0,1" Padding="6,2" Visibility="Collapsed">
                            <DockPanel LastChildFill="False">
                                <Button Name="BtnRestoreScript" DockPanel.Dock="Right" Padding="6,1" Background="#FFFFFF" BorderBrush="#B8C0CC" ToolTip="Show Script Pane">
                                    <StackPanel Orientation="Horizontal">
                                        <TextBlock Text="Script" Foreground="#1A202C" FontSize="12" VerticalAlignment="Center" Margin="0,0,5,0"/>
                                        <Canvas Width="14" Height="14">
                                            <Ellipse Width="12" Height="12" Canvas.Left="1" Canvas.Top="1" Fill="#EBF4FF" Stroke="#2B6CB0" StrokeThickness="1"/>
                                            <Path Data="M 4.2,5.8 L 7,8.8 L 9.8,5.8" Stroke="#2B6CB0" StrokeThickness="1.6" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
                                        </Canvas>
                                    </StackPanel>
                                </Button>
                            </DockPanel>
                        </Border>
                        <RichTextBox Name="ConsoleBox" Grid.Row="1" Background="#012456" Foreground="#EEEDF0"
                                     FontFamily="Consolas" FontSize="13.5" IsReadOnly="True"
                                     IsUndoEnabled="False" UndoLimit="0"
                                     VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto"
                                     BorderThickness="0" Padding="8,8,8,2"/>
                        <DockPanel Grid.Row="2" Background="#011B40" Margin="0">
                            <TextBlock DockPanel.Dock="Left" Text="PS7&gt; " Foreground="#00FFFF"
                                       FontFamily="Consolas" FontSize="13.5" FontWeight="Bold"
                                       VerticalAlignment="Top" Padding="8,4,2,4"/>
                            <TextBox Name="PromptInput" Background="#011B40" Foreground="#FFFFFF"
                                     CaretBrush="#00FFFF" FontFamily="Consolas" FontSize="13.5"
                                     BorderThickness="0" Padding="2,4,8,4"
                                     AcceptsReturn="True" TextWrapping="Wrap" MaxHeight="130"
                                     VerticalScrollBarVisibility="Auto"
                                     ToolTip="Type or paste PowerShell 7 commands (Tab = Autocomplete, Enter = Run, Shift+Enter = New line)"/>
                        </DockPanel>
                    </Grid>
                </Border>
            </Grid>

            <GridSplitter Name="CmdSplitter" Grid.Column="1" Width="5" HorizontalAlignment="Stretch" Background="#E1E1E1" Visibility="Collapsed"/>

            <Border Name="CmdPane" Grid.Column="2" Background="#F8F9FA" BorderBrush="#CCCCCC" BorderThickness="1" Margin="0,4,4,4" Visibility="Collapsed">
                <Grid>
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="1.1*"/>
                        <RowDefinition Height="5"/>
                        <RowDefinition Height="1*"/>
                        <RowDefinition Height="Auto"/>
                    </Grid.RowDefinitions>

                    <Border Grid.Row="0" Background="#1E293B" Padding="8,5">
                        <DockPanel>
                            <Button Name="BtnCloseCmdPane" DockPanel.Dock="Right" Content="x" Foreground="White" Background="Transparent" BorderThickness="0" FontWeight="Bold" Padding="4,0"/>
                            <TextBlock Text="Commands &amp; Help" Foreground="White" FontWeight="Bold" FontSize="12"/>
                        </DockPanel>
                    </Border>

                    <StackPanel Grid.Row="1" Margin="6,6,6,4">
                        <TextBlock Text="Name filter:" FontSize="11" Foreground="#333333" Margin="0,0,0,2"/>
                        <TextBox Name="TxtCmdFilter" Padding="4,2" Margin="0,0,0,6"/>
                        <TextBlock Text="Module:" FontSize="11" Foreground="#333333" Margin="0,0,0,2"/>
                        <ComboBox Name="CmbCmdModule" Padding="4,2" Margin="0,0,0,6"/>
                        <CheckBox Name="ChkAllModules" Content="Include all installed modules" FontSize="11" Foreground="#1E293B"
                                  ToolTip="Scans all modules installed in PSModulePath (e.g., ActiveDirectory, Microsoft.Graph, Az, Exchange, if installed on this machine). First scan may take a few seconds. Ctrl+Click to rescan."/>
                    </StackPanel>

                    <ListBox Name="LstCommands" Grid.Row="2" Margin="6,2,6,2" FontFamily="Consolas" FontSize="12"
                             BorderBrush="#CCCCCC" BorderThickness="1"
                             VirtualizingPanel.IsVirtualizing="True" VirtualizingPanel.VirtualizationMode="Recycling"/>
                    <GridSplitter Grid.Row="3" Height="5" HorizontalAlignment="Stretch" Background="#E1E1E1"/>
                    <TextBox Name="TxtCmdHelp" Grid.Row="4" Margin="6,2,6,4" IsReadOnly="True"
                             TextWrapping="Wrap" VerticalScrollBarVisibility="Auto"
                             FontFamily="Consolas" FontSize="11.5" Background="White"
                             BorderBrush="#CCCCCC" BorderThickness="1" Padding="5"
                             Text="Select a command to view its syntax."/>
                    <StackPanel Grid.Row="5" Orientation="Horizontal" HorizontalAlignment="Right" Margin="6,2,6,6">
                        <Button Name="BtnCmdInsert" Content="Insert" Padding="10,4" Margin="0,0,6,0" Background="#1E293B" Foreground="White" FontWeight="SemiBold"/>
                        <Button Name="BtnCmdCopy" Content="Copy" Padding="10,4"/>
                    </StackPanel>
                </Grid>
            </Border>
        </Grid>
    </DockPanel>
</Window>
"@

$Script:AppIconSource = $null
try {
    $icoCandidate = @(
        (Join-Path $PSScriptRoot "MinISE.ico"),
        (Join-Path $env:LOCALAPPDATA "MinISE\MinISE.ico"),
        "C:\Program Files\PowerShell\7\Modules\MinISE\MinISE.ico"
    ) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) -and (Test-Path -LiteralPath $_) } | Select-Object -First 1

    if ($icoCandidate) {
        $icoUri  = New-Object System.Uri($icoCandidate, [System.UriKind]::Absolute)
        $decoder = [System.Windows.Media.Imaging.BitmapDecoder]::Create(
            $icoUri,
            [System.Windows.Media.Imaging.BitmapCreateOptions]::PreservePixelFormat,
            [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
        )
        $Script:AppIconSource = $decoder.Frames | Sort-Object PixelWidth -Descending | Select-Object -First 1
    }
} catch {}

$Reader = New-Object System.Xml.XmlNodeReader $Xaml
$Window = [Windows.Markup.XamlReader]::Load($Reader)
if ($null -ne $Script:AppIconSource) { $Window.Icon = $Script:AppIconSource }

$Tabs                = $Window.FindName("Tabs")
$ConsoleBox          = $Window.FindName("ConsoleBox")
$PromptInput         = $Window.FindName("PromptInput")
$StatusAppMetrics    = $Window.FindName("StatusAppMetrics")
$StatusScriptMetrics = $Window.FindName("StatusScriptMetrics")
$StatusText          = $Window.FindName("StatusText")

$StatusBadgeReadOnly = $Window.FindName("StatusBadgeReadOnly")
$BdrBadgeReadOnly    = $Window.FindName("BdrBadgeReadOnly")
$StatusBadgeSigned   = $Window.FindName("StatusBadgeSigned")
$BdrBadgeSigned      = $Window.FindName("BdrBadgeSigned")
$TxtBadgeSigned      = $Window.FindName("TxtBadgeSigned")
$BtnNew              = $Window.FindName("BtnNew")
$BtnOpen             = $Window.FindName("BtnOpen")
$BtnRecent           = $Window.FindName("BtnRecent")
$BtnSave             = $Window.FindName("BtnSave")
$BtnSaveAs           = $Window.FindName("BtnSaveAs")
$BtnCut              = $Window.FindName("BtnCut")
$BtnCopy             = $Window.FindName("BtnCopy")
$BtnPaste            = $Window.FindName("BtnPaste")
$BtnUndo             = $Window.FindName("BtnUndo")
$BtnRedo             = $Window.FindName("BtnRedo")
$BtnFind             = $Window.FindName("BtnFind")
$BtnReplaceMode      = $Window.FindName("BtnReplaceMode")
$BtnRunAll           = $Window.FindName("BtnRunAll")
$BtnRunSel           = $Window.FindName("BtnRunSel")
$BtnStopRun          = $Window.FindName("BtnStopRun")
$BtnAnalyze          = $Window.FindName("BtnAnalyze")
$BtnClearOut         = $Window.FindName("BtnClearOut")
$BtnResetSession     = $Window.FindName("BtnResetSession")
$BtnToggleCmdPane    = $Window.FindName("BtnToggleCmdPane")
$BtnAdminMode        = $Window.FindName("BtnAdminMode")
$ShieldPath          = $Window.FindName("ShieldPath")
$TxtAdminMode        = $Window.FindName("TxtAdminMode")
$BtnAbout            = $Window.FindName("BtnAbout")

$CmdSplitterCol      = $Window.FindName("CmdSplitterCol")
$CmdPaneCol          = $Window.FindName("CmdPaneCol")
$CmdSplitter         = $Window.FindName("CmdSplitter")
$CmdPane             = $Window.FindName("CmdPane")
$BtnCloseCmdPane     = $Window.FindName("BtnCloseCmdPane")
$TxtCmdFilter        = $Window.FindName("TxtCmdFilter")
$CmbCmdModule        = $Window.FindName("CmbCmdModule")
$ChkAllModules       = $Window.FindName("ChkAllModules")
$LstCommands         = $Window.FindName("LstCommands")
$TxtCmdHelp          = $Window.FindName("TxtCmdHelp")
$BtnCmdInsert        = $Window.FindName("BtnCmdInsert")
$BtnCmdCopy          = $Window.FindName("BtnCmdCopy")

$FindPanel           = $Window.FindName("FindPanel")
$TxtFind             = $Window.FindName("TxtFind")
$BtnFindPrev         = $Window.FindName("BtnFindPrev")
$BtnFindNext         = $Window.FindName("BtnFindNext")
$ChkMatchCase        = $Window.FindName("ChkMatchCase")
$ReplaceGroup        = $Window.FindName("ReplaceGroup")
$TxtReplace          = $Window.FindName("TxtReplace")
$BtnReplace          = $Window.FindName("BtnReplace")
$BtnReplaceAll       = $Window.FindName("BtnReplaceAll")
$BtnCloseFind        = $Window.FindName("BtnCloseFind")

# Configure User / Admin mode button visual state
if ($Script:IsAdmin) {
    $TxtAdminMode.Text       = "Admin Mode"
    $TxtAdminMode.Foreground = "#9B2C2C"
    $ShieldPath.Fill         = "#E53E3E"
    $ShieldPath.Stroke       = "#742A2A"
    $BtnAdminMode.Background = "#FED7D7"
    $BtnAdminMode.ToolTip    = "Running in Admin Mode. Click to switch to User Mode."
} else {
    $TxtAdminMode.Text       = "User Mode"
    $TxtAdminMode.Foreground = "#1A365D"
    $ShieldPath.Fill         = "#2B6CB0"
    $ShieldPath.Stroke       = "#1A4373"
    $BtnAdminMode.ToolTip    = "Running in User Mode. Click to relaunch in Admin Mode (UAC)."
}

function Switch-UserAdminMode {
    $targetLabel = if ($Script:IsAdmin) { "Mode User (standard)" } else { "Mode Administrateur (UAC)" }
    $confirm = [System.Windows.MessageBox]::Show(
        "Relaunch MinISE in ${targetLabel}?`nOpen saved files will be reopened automatically.",
        "MinISE v$($Script:AppVersion) - Switch Mode",
        [System.Windows.MessageBoxButton]::YesNo,
        [System.Windows.MessageBoxImage]::Question
    )
    if ($confirm -ne [System.Windows.MessageBoxResult]::Yes) { return }

    # Prompt to save modified tabs before closing
    $allTabs = @($Tabs.Items)
    foreach ($t in $allTabs) {
        $ed = [ICSharpCode.AvalonEdit.TextEditor]$t.Content
        if ($ed.IsModified) {
            $Tabs.SelectedItem = $t
            $cleanName = (Get-TabTitle -Tab $t).TrimEnd('*')
            $res = [System.Windows.MessageBox]::Show(
                "The file '$cleanName' has been modified.`nDo you want to save it before relaunching?",
                "MinISE v$($Script:AppVersion)",
                [System.Windows.MessageBoxButton]::YesNoCancel,
                [System.Windows.MessageBoxImage]::Warning
            )
            if ($res -eq [System.Windows.MessageBoxResult]::Yes) {
                if (-not (Save-Tab -Tab $t -SaveAs $false)) { return }
            }
            elseif ($res -eq [System.Windows.MessageBoxResult]::Cancel) {
                return
            }
        }
    }

    # Mark all tabs unmodified so Window_Closing doesn't re-prompt
    foreach ($t in $Tabs.Items) {
        ([ICSharpCode.AvalonEdit.TextEditor]$t.Content).IsModified = $false
    }

    $openPaths = @()
    foreach ($t in $Tabs.Items) {
        $p = ([ICSharpCode.AvalonEdit.TextEditor]$t.Content).Tag
        if (-not [string]::IsNullOrWhiteSpace($p) -and (Test-Path $p)) {
            $openPaths += $p
        }
    }

    $pwshExe = (Get-Process -Id $PID).Path
    $scriptSelf = $PSCommandPath
    if ([string]::IsNullOrWhiteSpace($scriptSelf)) {
        $scriptSelf = Join-Path $ScriptDir "MinISE.ps1"
    }

    $argItems = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "`"$scriptSelf`"", "-HideConsole")
    foreach ($op in $openPaths) {
        $argItems += "`"$op`""
    }
    $argString = $argItems -join " "

    try {
        if (-not $Script:IsAdmin) {
            $startLnk = @(
                (Join-Path $env:ProgramData "Microsoft\Windows\Start Menu\Programs\MinISE.lnk"),
                (Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs\MinISE.lnk")
            ) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1

            $openArgs = ($openPaths | ForEach-Object { "`"$_`"" }) -join " "
            $launched = if ($startLnk) {
                [MinIseLauncher]::StartElevatedHidden($startLnk, $openArgs, $env:USERPROFILE)
            } else {
                [MinIseLauncher]::StartElevatedHidden($pwshExe, $argString, $env:USERPROFILE)
            }

            if (-not $launched) {
                throw "UAC elevation canceled or denied."
            }
            $Window.Close()
        } else {
            if (-not [MinIseLauncher]::StartUnelevatedHidden($pwshExe, $argString, $env:USERPROFILE)) {
                $innerCmd = "`"$pwshExe`" $argString" -replace '"', '\"'
                $runasArgs = "/trustlevel:0x20000 `"$innerCmd`""
                Start-Process -FilePath "runas.exe" -ArgumentList $runasArgs -WindowStyle Hidden -ErrorAction Stop | Out-Null
            }
            $Window.Close()
        }
    }
    catch {
        Write-Console "Mode switch canceled or failed: $($_.Exception.Message)" "#FFFF00"
    }
}

# Enforce a clean title bar showing the active AD account
$Window.Title = "MinISE v$Script:AppVersion (PS $($PSVersionTable.PSVersion)) - $([System.Security.Principal.WindowsIdentity]::GetCurrent().Name)"

function Start-MinIseAsOtherAccount {
    param(
        [bool]$AsAdmin = $false,
        [Parameter(Mandatory)][pscredential]$Credential
    )

    $targetScript = @(
        "C:\Program Files\PowerShell\7\Modules\MinISE\MinISE.ps1",
        $(if (-not [string]::IsNullOrWhiteSpace($PSCommandPath)) { $PSCommandPath } else { "" })
    ) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) -and (Test-Path -LiteralPath $_ -ErrorAction SilentlyContinue) } | Select-Object -First 1

    if (-not $targetScript) {
        Write-Console "Unable to find an accessible copy of MinISE.ps1 (install in Program Files\PowerShell\7\Modules\MinISE)." "#FFFF00"
        return
    }

    $pwshExe    = (Get-Process -Id $PID).Path
    $commonArgs = "-NoProfile -ExecutionPolicy Bypass -File `"$targetScript`" -HideConsole"

    try {
        if (-not $AsAdmin) {
            Start-Process -FilePath $pwshExe `
                -ArgumentList $commonArgs `
                -Credential $Credential `
                -WorkingDirectory "C:\" `
                -WindowStyle Hidden `
                -ErrorAction Stop | Out-Null
            Write-Console "MinISE (User Mode) launched as $($Credential.UserName)." "#80FF80"
        } else {
            $escapedExe    = $pwshExe.Replace("'", "''")
            $escapedScript = $targetScript.Replace("'", "''")
            $elevateScript = "Start-Process -FilePath '$escapedExe' -ArgumentList '-NoProfile -ExecutionPolicy Bypass -File `"$escapedScript`" -HideConsole' -Verb RunAs -WorkingDirectory 'C:\' -WindowStyle Hidden"
            $encodedCmd    = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($elevateScript))
            Start-Process -FilePath $pwshExe `
                -ArgumentList "-NoProfile -WindowStyle Hidden -EncodedCommand $encodedCmd" `
                -Credential $Credential `
                -WorkingDirectory "C:\" `
                -WindowStyle Hidden `
                -ErrorAction Stop | Out-Null
            Write-Console "MinISE (Admin Mode) requested as $($Credential.UserName) (approve UAC)." "#80FF80"
        }
    }
    catch {
        Write-Console "Failed to launch as $($Credential.UserName): $($_.Exception.Message)" "#FF6666"
    }
}

function Show-MinIseModeDialog {
    $currentAccount = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
    $currentModeTxt = if ($Script:IsAdmin) { "Admin Mode" } else { "User Mode" }

    $dlg = New-Object System.Windows.Window
    $dlg.Title = "Switch Mode / Account"
    $dlg.Owner = $Window
    $dlg.WindowStartupLocation = "CenterOwner"
    $dlg.SizeToContent = "WidthAndHeight"
    $dlg.ResizeMode = "NoResize"
    $dlg.ShowInTaskbar = $false
    $dlg.Background = [System.Windows.Media.Brushes]::WhiteSmoke

    $panel = New-Object System.Windows.Controls.StackPanel
    $panel.Margin = "16"
    $panel.Width = 360

    $lblInfo = New-Object System.Windows.Controls.TextBlock
    $lblInfo.Text = "Active session: $currentAccount ($currentModeTxt)"
    $lblInfo.FontWeight = "SemiBold"
    $lblInfo.Margin = "0,0,0,12"
    [void]$panel.Children.Add($lblInfo)

    # Target mode selection (pre-selects the opposite mode)
    $modePanel = New-Object System.Windows.Controls.StackPanel
    $modePanel.Orientation = "Horizontal"
    $modePanel.Margin = "0,0,0,12"

    $rbAdmin = New-Object System.Windows.Controls.RadioButton
    $rbAdmin.Content = "Admin Mode"
    $rbAdmin.GroupName = "TargetMode"
    $rbAdmin.IsChecked = (-not $Script:IsAdmin)
    $rbAdmin.Margin = "0,0,20,0"
    [void]$modePanel.Children.Add($rbAdmin)

    $rbUser = New-Object System.Windows.Controls.RadioButton
    $rbUser.Content = "User Mode"
    $rbUser.GroupName = "TargetMode"
    $rbUser.IsChecked = $Script:IsAdmin
    [void]$modePanel.Children.Add($rbUser)

    [void]$panel.Children.Add($modePanel)

    # AD account selection
    $rbCurrent = New-Object System.Windows.Controls.RadioButton
    $rbCurrent.Content = "Current account ($currentAccount)"
    $rbCurrent.GroupName = "TargetAccount"
    $rbCurrent.IsChecked = $true
    $rbCurrent.Margin = "0,0,0,6"
    [void]$panel.Children.Add($rbCurrent)

    $rbOther = New-Object System.Windows.Controls.RadioButton
    $rbOther.Content = "Other AD account:"
    $rbOther.GroupName = "TargetAccount"
    $rbOther.Margin = "0,0,0,6"
    [void]$panel.Children.Add($rbOther)

    $credPanel = New-Object System.Windows.Controls.StackPanel
    $credPanel.Margin = "20,0,0,14"
    $credPanel.IsEnabled = $false

    $txtUser = New-Object System.Windows.Controls.TextBox
    $txtUser.Text = "$env:USERDOMAIN\"
    $txtUser.Padding = "4"
    $txtUser.Margin = "0,0,0,6"
    [void]$credPanel.Children.Add($txtUser)

    $pwdBox = New-Object System.Windows.Controls.PasswordBox
    $pwdBox.Padding = "4"
    [void]$credPanel.Children.Add($pwdBox)

    [void]$panel.Children.Add($credPanel)

    $rbCurrent.Add_Checked({ $credPanel.IsEnabled = $false })
    $rbOther.Add_Checked({
        $credPanel.IsEnabled = $true
        $txtUser.Focus() | Out-Null
        $txtUser.CaretIndex = $txtUser.Text.Length
    })

    # Run / Cancel buttons
    $btnPanel = New-Object System.Windows.Controls.StackPanel
    $btnPanel.Orientation = "Horizontal"
    $btnPanel.HorizontalAlignment = "Right"

    $btnOk = New-Object System.Windows.Controls.Button
    $btnOk.Content = "Launch"
    $btnOk.Width = 85
    $btnOk.Padding = "6,3"
    $btnOk.Margin = "0,0,8,0"
    $btnOk.IsDefault = $true
    $btnOk.Add_Click({
        if ($rbOther.IsChecked -and [string]::IsNullOrWhiteSpace($txtUser.Text)) { return }
        $dlg.DialogResult = $true
        $dlg.Close()
    })
    [void]$btnPanel.Children.Add($btnOk)

    $btnCancel = New-Object System.Windows.Controls.Button
    $btnCancel.Content = "Cancel"
    $btnCancel.Width = 85
    $btnCancel.Padding = "6,3"
    $btnCancel.IsCancel = $true
    [void]$btnPanel.Children.Add($btnCancel)

    [void]$panel.Children.Add($btnPanel)
    $dlg.Content = $panel

    if ($dlg.ShowDialog() -ne $true) { return }

    $wantAdmin = [bool]$rbAdmin.IsChecked
    if ($rbCurrent.IsChecked) {
        if ($wantAdmin -ne $Script:IsAdmin) {
            Switch-UserAdminMode
        }
    } else {
        $cred = [pscredential]::new($txtUser.Text.Trim(), $pwdBox.SecurePassword)
        Start-MinIseAsOtherAccount -AsAdmin $wantAdmin -Credential $cred
    }
}

$BtnAdminMode.ToolTip = "Switch mode (User / Admin) or AD account"
$BtnAdminMode.Add_Click({ Show-MinIseModeDialog })

# Real-time Resource Monitor (App & Current Script: RAM / CPU / Network with Normal DispatcherPriority)
$Script:CurrentProcess     = [System.Diagnostics.Process]::GetCurrentProcess()
$Script:LastMetricsTime    = [DateTime]::UtcNow
$Script:LastMetricsCpu     = $Script:CurrentProcess.TotalProcessorTime
$Script:LastMetricsNet     = [MinIseMonitor]::GetTotalNetBytes()
$Script:LastAppCpuPct      = 0.0
$Script:LastNetRateStr     = "0 KB/s"
$Script:RunStopwatch       = $null
$Script:RunStartRam        = 0L
$Script:RunStartCpu        = [TimeSpan]::Zero
$Script:RunStartNet        = 0L

function Format-FixedRamDelta {
    param([double]$DeltaMb)
    $sign = if ($DeltaMb -ge 0) { "+" } else { "-" }
    $absVal = ("{0:N1}" -f [Math]::Abs($DeltaMb)).PadLeft(5)
    return "${sign}${absVal} MB"
}

function Format-FixedNetDelta {
    param([long]$DeltaBytes)
    if ($DeltaBytes -ge 1MB) {
        $v = ("{0:N1}" -f ($DeltaBytes / 1MB)).PadLeft(5)
        return "+${v} MB"
    } else {
        $v = ("{0:N0}" -f ($DeltaBytes / 1KB)).PadLeft(5)
        return "+${v} KB"
    }
}

function Update-ResourceMetrics {
    try {
        $Script:CurrentProcess.Refresh()
        $now = [DateTime]::UtcNow
        $elapsedMs = ($now - $Script:LastMetricsTime).TotalMilliseconds
        if ($elapsedMs -ge 200) {
            $curCpu = $Script:CurrentProcess.TotalProcessorTime
            $cpuMs  = ($curCpu - $Script:LastMetricsCpu).TotalMilliseconds
            $cpuPct = ($cpuMs / ($elapsedMs * [Environment]::ProcessorCount)) * 100.0
            $Script:LastAppCpuPct   = [Math]::Max(0.0, [Math]::Min(100.0, $cpuPct))
            $Script:LastMetricsTime = $now
            $Script:LastMetricsCpu  = $curCpu

            $curNet = [MinIseMonitor]::GetTotalNetBytes()
            $netBps = [Math]::Max(0.0, (($curNet - $Script:LastMetricsNet) * 1000.0) / $elapsedMs)
            $Script:LastMetricsNet = $curNet
            $Script:LastNetRateStr = if ($netBps -ge 1MB) { "{0:N1} MB/s" -f ($netBps / 1MB) } else { "{0:N0} KB/s" -f ($netBps / 1KB) }
        }

        $ramStr   = ("{0:N1}" -f ($Script:CurrentProcess.WorkingSet64 / 1MB)).PadLeft(6)
        $cpuStr   = ("{0:N1}" -f $Script:LastAppCpuPct).PadLeft(5)
        $netStr   = $Script:LastNetRateStr.PadLeft(9)
        $tcpVal   = [MinIseMonitor]::GetProcessTcpCount($PID)
        $tcpStr   = ("$tcpVal").PadLeft(2)
        $StatusAppMetrics.Text = "App: RAM $ramStr MB | CPU $cpuStr% | Net $netStr ($tcpStr TCP)"

        if ($null -ne $Script:ActivePowerShell -and $null -ne $Script:RunStopwatch) {
            $el = $Script:RunStopwatch.Elapsed
            $tStr = if ($el.TotalHours -ge 1) { $el.ToString("hh\:mm\:ss").PadLeft(5) } else { $el.ToString("mm\:ss").PadLeft(5) }
            $dRamStr = Format-FixedRamDelta -DeltaMb (($Script:CurrentProcess.WorkingSet64 - $Script:RunStartRam) / 1MB)
            $dNetStr = Format-FixedNetDelta -DeltaBytes ([Math]::Max(0L, [MinIseMonitor]::GetTotalNetBytes() - $Script:RunStartNet))
            $StatusScriptMetrics.Text = "Script [Run ] : $tStr | CPU $cpuStr% | RAM $dRamStr | Net $dNetStr ($tcpStr TCP)"
            $StatusScriptMetrics.Foreground = "#FBD38D"
        }
    } catch {}
}

$Script:MetricsTimer = New-Object System.Windows.Threading.DispatcherTimer([System.Windows.Threading.DispatcherPriority]::Normal)
$Script:MetricsTimer.Interval = [TimeSpan]::FromMilliseconds(500)
$Script:MetricsTimer.Add_Tick({ Update-ResourceMetrics })
$Script:MetricsTimer.Start()

# Independent Zoom management (Ctrl + MouseWheel & Ctrl + 0)
$Script:DefaultEditorFontSize  = 14.0
$Script:CurrentEditorFontSize  = 14.0
$Script:DefaultConsoleFontSize = 13.5
$Script:CurrentConsoleFontSize = 13.5

function Set-EditorZoom {
    param([double]$NewSize)
    $clamped = [Math]::Max(8.0, [Math]::Min(48.0, [Math]::Round($NewSize, 1)))
    $Script:CurrentEditorFontSize = $clamped
    foreach ($t in $Tabs.Items) {
        if ($t.Content -is [ICSharpCode.AvalonEdit.TextEditor]) {
            $t.Content.FontSize = $clamped
        }
    }
    $pct = [Math]::Round(($clamped / $Script:DefaultEditorFontSize) * 100)
    $StatusText.Text = "Editor Zoom: ${pct}% ($clamped pt) | Ctrl+0 = Reset"
}

function Set-ConsoleZoom {
    param([double]$NewSize)
    $clamped = [Math]::Max(8.0, [Math]::Min(48.0, [Math]::Round($NewSize, 1)))
    $Script:CurrentConsoleFontSize = $clamped
    $ConsoleBox.FontSize  = $clamped
    $PromptInput.FontSize = $clamped
    $pct = [Math]::Round(($clamped / $Script:DefaultConsoleFontSize) * 100)
    $StatusText.Text = "Console Zoom: ${pct}% ($clamped pt) | Ctrl+0 = Reset"
}

$ConsoleBox.Add_PreviewMouseWheel({
    param($s, $e)
    if (([System.Windows.Input.Keyboard]::Modifiers -band [System.Windows.Input.ModifierKeys]::Control) -ne 0) {
        $step = if ($e.Delta -gt 0) { 1.0 } else { -1.0 }
        Set-ConsoleZoom -NewSize ($Script:CurrentConsoleFontSize + $step)
        $e.Handled = $true
    }
})

$PromptInput.Add_PreviewMouseWheel({
    param($s, $e)
    if (([System.Windows.Input.Keyboard]::Modifiers -band [System.Windows.Input.ModifierKeys]::Control) -ne 0) {
        $step = if ($e.Delta -gt 0) { 1.0 } else { -1.0 }
        Set-ConsoleZoom -NewSize ($Script:CurrentConsoleFontSize + $step)
        $e.Handled = $true
    }
})

$Window.Add_PreviewKeyDown({
    param($s, $e)
    $ctrl = ([System.Windows.Input.Keyboard]::Modifiers -band [System.Windows.Input.ModifierKeys]::Control) -ne 0
    if ($ctrl -and ($e.Key -eq [System.Windows.Input.Key]::D0 -or $e.Key -eq [System.Windows.Input.Key]::NumPad0)) {
        if ($ConsoleBox.IsKeyboardFocusWithin -or $PromptInput.IsKeyboardFocusWithin) {
            Set-ConsoleZoom -NewSize $Script:DefaultConsoleFontSize
        } elseif ($Tabs.SelectedItem -and ([ICSharpCode.AvalonEdit.TextEditor]$Tabs.SelectedItem.Content).IsKeyboardFocusWithin) {
            Set-EditorZoom -NewSize $Script:DefaultEditorFontSize
        } else {
            Set-EditorZoom -NewSize $Script:DefaultEditorFontSize
            Set-ConsoleZoom -NewSize $Script:DefaultConsoleFontSize
        }
        $e.Handled = $true
    }
    elseif ($ctrl -and $e.Key -eq [System.Windows.Input.Key]::Cancel) {
        if ($Script:ActivePowerShell) {
            try { $Script:ActivePowerShell.Stop() } catch {}
            $e.Handled = $true
        }
    }
})

function Update-UndoRedoState {
    if ($Tabs.SelectedItem) {
        $ed = [ICSharpCode.AvalonEdit.TextEditor]$Tabs.SelectedItem.Content
        $BtnUndo.IsEnabled = $ed.CanUndo
        $BtnRedo.IsEnabled = $ed.CanRedo
        $BtnUndo.Opacity   = if ($ed.CanUndo) { 1.0 } else { 0.4 }
        $BtnRedo.Opacity   = if ($ed.CanRedo) { 1.0 } else { 0.4 }
    } else {
        $BtnUndo.IsEnabled = $false
        $BtnRedo.IsEnabled = $false
        $BtnUndo.Opacity   = 0.4
        $BtnRedo.Opacity   = 0.4
    }
}

$Script:FileProtectionCache = @{}
$Script:LastProtTab         = $null
$Script:LastProtPath        = ""
$Script:AuthWatcherTimer    = $null
$Script:AuthWatcherTicks    = 0
$Script:AuthSeenHwnds       = $null

if (-not ("MinISE.Win32Focus" -as [type])) {
    Add-Type -TypeDefinition @"
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;

namespace MinISE {
    public static class Win32Focus {
        public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

        [DllImport("user32.dll")]
        public static extern bool AllowSetForegroundWindow(int dwProcessId);

        [DllImport("user32.dll")]
        private static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);

        [DllImport("user32.dll")]
        private static extern bool IsWindowVisible(IntPtr hWnd);

        [DllImport("user32.dll")]
        private static extern bool IsIconic(IntPtr hWnd);

        [DllImport("user32.dll")]
        private static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

        [DllImport("user32.dll")]
        private static extern bool SetForegroundWindow(IntPtr hWnd);

        [DllImport("user32.dll")]
        private static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);

        [DllImport("user32.dll")]
        private static extern int GetWindowTextLength(IntPtr hWnd);

        [DllImport("user32.dll")]
        private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);

        public static IntPtr[] FindAuthWindows(IntPtr excludeHwnd, string[] procNames, string[] titleHints) {
            var results = new List<IntPtr>();
            var currentPid = (uint)Process.GetCurrentProcess().Id;

            EnumWindows((hWnd, lParam) => {
                if (hWnd == excludeHwnd || !IsWindowVisible(hWnd)) return true;

                uint pid = 0;
                GetWindowThreadProcessId(hWnd, out pid);

                bool matched = false;
                if (pid != 0 && pid != currentPid && procNames != null) {
                    try {
                        string pName = Process.GetProcessById((int)pid).ProcessName;
                        for (int i = 0; i < procNames.Length; i++) {
                            if (string.Equals(pName, procNames[i], StringComparison.OrdinalIgnoreCase)) {
                                matched = true;
                                break;
                            }
                        }
                    } catch {}
                }

                if (!matched && titleHints != null) {
                    int len = GetWindowTextLength(hWnd);
                    if (len > 0) {
                        var sb = new StringBuilder(len + 1);
                        GetWindowText(hWnd, sb, sb.Capacity);
                        string title = sb.ToString();
                        bool isSelfUi = title.IndexOf("MinISE", StringComparison.OrdinalIgnoreCase) >= 0
                                     || title.StartsWith("MinISE", StringComparison.OrdinalIgnoreCase)
                                     || title.StartsWith("About - PowerShell 7 MinISE", StringComparison.OrdinalIgnoreCase);
                        if (!isSelfUi) {
                            for (int i = 0; i < titleHints.Length; i++) {
                                if (title.IndexOf(titleHints[i], StringComparison.OrdinalIgnoreCase) >= 0) {
                                    matched = true;
                                    break;
                                }
                            }
                        }
                    }
                }

                if (matched) results.Add(hWnd);
                return true;
            }, IntPtr.Zero);

            return results.ToArray();
        }

        public static void BringToFrontOnce(IntPtr hWnd) {
            if (hWnd == IntPtr.Zero) return;
            if (IsIconic(hWnd)) ShowWindow(hWnd, 9);
            AllowSetForegroundWindow(-1);
            SetWindowPos(hWnd, new IntPtr(-1), 0, 0, 0, 0, 0x0043);
            SetWindowPos(hWnd, new IntPtr(-2), 0, 0, 0, 0, 0x0043);
            SetForegroundWindow(hWnd);
        }
    }
}
"@
}

function Stop-AuthWindowWatcher {
    if ($null -ne $Script:AuthWatcherTimer) {
        try { $Script:AuthWatcherTimer.Stop() } catch {}
        $Script:AuthWatcherTimer = $null
    }
    $Script:AuthWatcherTicks = 0
    $Script:AuthSeenHwnds    = $null
}

function Start-AuthWindowWatcher {
    Stop-AuthWindowWatcher
    $selfHwnd = [IntPtr]::Zero
    try { $selfHwnd = [System.Windows.Interop.WindowInteropHelper]::new($Window).Handle } catch {}
    $Script:AuthProcNames  = @("Microsoft.AAD.BrokerPlugin", "CredentialUIBroker")
    $Script:AuthTitleHints = @(
        "Sign in to your account", "Se connecter $([char]0x00E0) votre compte",
        "Pick an account", "Choisir un compte",
        "Windows Security", "S$([char]0x00E9)curit$([char]0x00E9) Windows",
        "Microsoft account", "Compte Microsoft",
        "Work or school account", "Compte professionnel ou scolaire"
    )
    $Script:AuthSelfHwnd   = $selfHwnd
    $Script:AuthSeenHwnds  = [System.Collections.Generic.HashSet[IntPtr]]::new()

    foreach ($h in [MinISE.Win32Focus]::FindAuthWindows($Script:AuthSelfHwnd, $Script:AuthProcNames, $Script:AuthTitleHints)) {
        [void]$Script:AuthSeenHwnds.Add($h)
    }

    $timer = New-Object System.Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(400)
    $timer.Add_Tick({
        $Script:AuthWatcherTicks++
        if ($null -eq $Script:ActivePowerShell -or $Script:AuthWatcherTicks -gt 150) {
            Stop-AuthWindowWatcher
            return
        }
        try {
            $found = [MinISE.Win32Focus]::FindAuthWindows($Script:AuthSelfHwnd, $Script:AuthProcNames, $Script:AuthTitleHints)
            foreach ($h in $found) {
                if ($Script:AuthSeenHwnds.Add($h)) {
                    [MinISE.Win32Focus]::BringToFrontOnce($h)
                }
            }
        } catch {}
    })
    $Script:AuthWatcherTimer = $timer
    $timer.Start()
}

function Test-FileProtectionState {
    param(
        [string]$Path,
        [switch]$ForceRefresh
    )

    if ([string]::IsNullOrWhiteSpace($Path) -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        return [PSCustomObject]@{
            Path            = $Path
            Writable        = $true
            ReadOnlyReason  = "New"
            IsSigned        = $false
            SignatureStatus = "None"
            Signer          = ""
            SignToolTip     = ""
        }
    }

    $writable = $true
    $roReason = "OK"
    $item     = $null
    try {
        $item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
        if ($item.Attributes -band [System.IO.FileAttributes]::ReadOnly) {
            $writable = $false
            $roReason = "Read-only attribute"
        } else {
            $fsW = [System.IO.File]::Open(
                $Path,
                [System.IO.FileMode]::Open,
                [System.IO.FileAccess]::Write,
                [System.IO.FileShare]::ReadWrite
            )
            $fsW.Dispose()
        }
    }
    catch [System.UnauthorizedAccessException] {
        $writable = $false
        $roReason = "Access denied (NTFS/Share)"
    }
    catch [System.IO.IOException] {
        $writable = $false
        $roReason = "Locked or read-only share"
    }
    catch {
        $writable = $false
        $roReason = $_.Exception.Message
    }

    $cacheKey = if ($item) { "$($item.FullName.ToLowerInvariant())|$($item.Length)|$($item.LastWriteTimeUtc.Ticks)" } else { "" }
    $sigInfo  = $null

    if (-not $ForceRefresh -and $cacheKey -and $Script:FileProtectionCache.ContainsKey($cacheKey)) {
        $sigInfo = $Script:FileProtectionCache[$cacheKey]
    } else {
        $isSigned  = $false
        $sigStatus = "None"
        $signer    = ""
        $signTip   = ""

        $fsR = $null; $sr = $null
        try {
            $fsR = [System.IO.File]::Open(
                $Path,
                [System.IO.FileMode]::Open,
                [System.IO.FileAccess]::Read,
                [System.IO.FileShare]::ReadWrite
            )
            $offset = [Math]::Max(0L, $fsR.Length - 65536L)
            [void]$fsR.Seek($offset, [System.IO.SeekOrigin]::Begin)
            $sr   = [System.IO.StreamReader]::new($fsR, [System.Text.Encoding]::UTF8, $true)
            $tail = $sr.ReadToEnd()
        }
        catch {
            $tail = ""
        }
        finally {
            if ($sr) { $sr.Dispose() }
            elseif ($fsR) { $fsR.Dispose() }
        }

        if ($tail -match '(?m)^# SIG # Begin signature block\r?\n(?:#[^\r\n]*\r?\n)*# SIG # End signature block\s*\z') {
            $isSigned = $true
            try {
                $sig       = Get-AuthenticodeSignature -LiteralPath $Path -ErrorAction Stop
                $sigStatus = [string]$sig.Status
                if ($sig.SignerCertificate) {
                    $signer = $sig.SignerCertificate.GetNameInfo(
                        [System.Security.Cryptography.X509Certificates.X509NameType]::SimpleName, $false
                    )
                }
                $signTip = if ($sig.Status -eq 'Valid') {
                    "Authenticode: Valid ($signer) - saving will invalidate the signature."
                } else {
                    "Authenticode: $sigStatus$(if ($signer) { " ($signer)" })"
                }
            }
            catch {
                $sigStatus = "Error"
                $signTip   = "Authenticode check failed: $($_.Exception.Message)"
            }
        }

        $sigInfo = [PSCustomObject]@{
            IsSigned        = $isSigned
            SignatureStatus = $sigStatus
            Signer          = $signer
            SignToolTip     = $signTip
        }
        if ($cacheKey) { $Script:FileProtectionCache[$cacheKey] = $sigInfo }
    }

    [PSCustomObject]@{
        Path            = $Path
        Writable        = $writable
        ReadOnlyReason  = $roReason
        IsSigned        = $sigInfo.IsSigned
        SignatureStatus = $sigInfo.SignatureStatus
        Signer          = $sigInfo.Signer
        SignToolTip     = $sigInfo.SignToolTip
    }
}

function Update-TabProtectionState {
    param(
        [System.Windows.Controls.TabItem]$Tab,
        [psobject]$State = $null,
        [switch]$ForceRefresh
    )

    if (-not $Tab -or -not ($Tab.Content -is [ICSharpCode.AvalonEdit.TextEditor])) {
        if ($StatusBadgeReadOnly) { $StatusBadgeReadOnly.Visibility = [System.Windows.Visibility]::Collapsed }
        if ($StatusBadgeSigned)   { $StatusBadgeSigned.Visibility   = [System.Windows.Visibility]::Collapsed }
        if ($BtnSave) {
            $BtnSave.IsEnabled = $true
            $BtnSave.Opacity   = 1.0
            $BtnSave.ToolTip   = "Save Script (Ctrl+S)"
        }
        return
    }

    $editor = [ICSharpCode.AvalonEdit.TextEditor]$Tab.Content
    $path   = [string]$editor.Tag
    if ($null -eq $State) {
        $State = Test-FileProtectionState -Path $path -ForceRefresh:$ForceRefresh
    }

    if ($BtnSave) {
        $BtnSave.IsEnabled = [bool]$State.Writable
        $BtnSave.Opacity   = if ($State.Writable) { 1.0 } else { 0.45 }
        $BtnSave.ToolTip   = if ($State.Writable) {
            "Save Script (Ctrl+S)"
        } else {
            "Read-only: $($State.ReadOnlyReason) - use Save As (Ctrl+Shift+S)"
        }
    }

    $tipParts = [System.Collections.Generic.List[string]]::new()
    if (-not [string]::IsNullOrWhiteSpace($path)) { $tipParts.Add($path) }

    if ($StatusBadgeReadOnly) {
        if (-not $State.Writable) {
            $roTip = "Read-only: $($State.ReadOnlyReason) - use Save As (Ctrl+Shift+S)"
            $StatusBadgeReadOnly.Visibility = [System.Windows.Visibility]::Visible
            $StatusBadgeReadOnly.ToolTip    = $roTip
            if ($BdrBadgeReadOnly) { $BdrBadgeReadOnly.ToolTip = $roTip }
            $tipParts.Add("[READ-ONLY: $($State.ReadOnlyReason)]")
        } else {
            $StatusBadgeReadOnly.Visibility = [System.Windows.Visibility]::Collapsed
        }
    }

    if ($StatusBadgeSigned) {
        if ($State.IsSigned) {
            $isValid = ($State.SignatureStatus -eq 'Valid')
            $StatusBadgeSigned.Visibility = [System.Windows.Visibility]::Visible
            $StatusBadgeSigned.ToolTip    = $State.SignToolTip
            if ($BdrBadgeSigned) {
                $BdrBadgeSigned.Background = if ($isValid) { "#166534" } else { "#B91C1C" }
                $BdrBadgeSigned.ToolTip    = $State.SignToolTip
            }
            if ($TxtBadgeSigned) {
                $TxtBadgeSigned.Text = if ($isValid) { "SIGNED" } else { "SIGNED!" }
            }
            $tipParts.Add("[$(if ($isValid) { 'SIGNED' } else { "SIGNED: $($State.SignatureStatus)" })]")
        } else {
            $StatusBadgeSigned.Visibility = [System.Windows.Visibility]::Collapsed
        }
    }

    if ($tipParts.Count -gt 0) {
        $Tab.ToolTip = $tipParts -join "`n"
    }

    if (-not $Script:ActivePowerShell -and $StatusText) {
        if (-not $State.Writable) {
            $StatusText.Text = "READ-ONLY | $($State.ReadOnlyReason) | Use Save As (Ctrl+Shift+S)"
        } elseif ($StatusText.Text -like "READ-ONLY |*") {
            $StatusText.Text = "Ready | PS $($PSVersionTable.PSVersion)"
        }
    }
}

$Tabs.Add_SelectionChanged({
    Update-UndoRedoState
    $selTab     = $Tabs.SelectedItem
    $tagAtEvent = ""
    if ($selTab -and $selTab.Content -is [ICSharpCode.AvalonEdit.TextEditor]) {
        Update-EditorSyntaxErrors -Editor $selTab.Content
        $tagAtEvent = [string]$selTab.Content.Tag
    }
    $Script:LastProtTab  = $selTab
    $Script:LastProtPath = $tagAtEvent
    Update-TabProtectionState -Tab $selTab
    [void][System.Windows.Threading.Dispatcher]::CurrentDispatcher.BeginInvoke(
        [System.Windows.Threading.DispatcherPriority]::Background,
        [Action]{
            $cur = $Tabs.SelectedItem
            if ($cur -and $cur -eq $Script:LastProtTab -and $cur.Content -is [ICSharpCode.AvalonEdit.TextEditor]) {
                if ([string]$cur.Content.Tag -ne [string]$Script:LastProtPath) {
                    $Script:LastProtPath = [string]$cur.Content.Tag
                    Update-TabProtectionState -Tab $cur -ForceRefresh
                }
            }
        }
    )
})

function Set-CommandPaneVisibility {
    param([bool]$Visible)
    $Script:ShowCmdPane = $Visible
    $BtnToggleCmdPane.IsChecked = $Visible
    if ($Visible) {
        $CmdSplitterCol.Width   = [System.Windows.GridLength]::new(5)
        $CmdPaneCol.Width       = [System.Windows.GridLength]::new(290)
        $CmdSplitter.Visibility = [System.Windows.Visibility]::Visible
        $CmdPane.Visibility     = [System.Windows.Visibility]::Visible
        if ($Script:ImportedCommands.Count -eq 0) {
            Initialize-CommandBrowser
        }
    } else {
        $CmdSplitterCol.Width   = [System.Windows.GridLength]::new(0)
        $CmdPaneCol.Width       = [System.Windows.GridLength]::new(0)
        $CmdSplitter.Visibility = [System.Windows.Visibility]::Collapsed
        $CmdPane.Visibility     = [System.Windows.Visibility]::Collapsed
    }
    Save-AppConfig
}

$BtnToggleCmdPane.Add_Click({ Set-CommandPaneVisibility -Visible ([bool]$BtnToggleCmdPane.IsChecked) })
$BtnCloseCmdPane.Add_Click({ Set-CommandPaneVisibility -Visible $false })

$Script:ImportedCommands = @()
$Script:AllDiskCommands  = @()
$Script:HelpCache          = @{}
$Script:SuppressCmdRefresh = $false

function Refresh-ModuleComboBox {
    param([array]$CommandSource)
    $prevSuppress = $Script:SuppressCmdRefresh
    $Script:SuppressCmdRefresh = $true
    try {
        $prevSelection = if ($CmbCmdModule.SelectedIndex -gt 0 -and $null -ne $CmbCmdModule.SelectedItem) { $CmbCmdModule.SelectedItem.ToString() } else { "" }
        $modules = $CommandSource | Select-Object -ExpandProperty ModuleName -Unique | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Sort-Object

        [void]$CmbCmdModule.Items.Clear()
        [void]$CmbCmdModule.Items.Add("(All modules)")
        foreach ($m in $modules) {
            [void]$CmbCmdModule.Items.Add($m)
        }

        if (-not [string]::IsNullOrEmpty($prevSelection) -and $CmbCmdModule.Items.Contains($prevSelection)) {
            $CmbCmdModule.SelectedItem = $prevSelection
        } else {
            $CmbCmdModule.SelectedIndex = 0
        }
    } finally {
        $Script:SuppressCmdRefresh = $prevSuppress
    }
}

function Initialize-CommandBrowser {
    $Script:ImportedCommands = @(Get-Command -CommandType Cmdlet, Function -ListImported | Select-Object Name, ModuleName | Sort-Object Name)
    Refresh-ModuleComboBox -CommandSource $Script:ImportedCommands
    Update-CommandList
}

function Ensure-AllDiskCommands {
    if ($Script:AllDiskCommands.Count -eq 0) {
        $Window.Cursor = [System.Windows.Input.Cursors]::Wait
        $StatusText.Text = "Indexing installed modules..."
        $Window.Dispatcher.Invoke([Action]{}, [System.Windows.Threading.DispatcherPriority]::Render)
        try {
            $Script:AllDiskCommands = @(Get-Command -CommandType Cmdlet, Function -ErrorAction SilentlyContinue | Select-Object Name, ModuleName | Sort-Object Name)
        } finally {
            $Window.Cursor = $null
            $StatusText.Text = "Ready | PS $($PSVersionTable.PSVersion)"
        }
    }
}

function Update-CommandList {
    if ($Script:SuppressCmdRefresh) { return }
    $useAll = [bool]$ChkAllModules.IsChecked
    if ($useAll) {
        Ensure-AllDiskCommands
        $source = $Script:AllDiskCommands
    } else {
        $source = $Script:ImportedCommands
    }

    $filter = $TxtCmdFilter.Text.Trim()
    $selMod = if ($CmbCmdModule.SelectedIndex -gt 0 -and $null -ne $CmbCmdModule.SelectedItem) { $CmbCmdModule.SelectedItem.ToString() } else { "" }

    $filtered = $source
    if (-not [string]::IsNullOrEmpty($selMod)) {
        $filtered = $filtered | Where-Object { $_.ModuleName -eq $selMod }
    }
    if (-not [string]::IsNullOrEmpty($filter)) {
        $filtered = $filtered | Where-Object { $_.Name -like "*$filter*" }
    }

    $LstCommands.ItemsSource = @($filtered | Select-Object -ExpandProperty Name)
}

$ChkAllModules.Add_Click({
    $ctrlDown = [System.Windows.Input.Keyboard]::IsKeyDown([System.Windows.Input.Key]::LeftCtrl) -or
                [System.Windows.Input.Keyboard]::IsKeyDown([System.Windows.Input.Key]::RightCtrl)
    if ($ctrlDown) {
        $Script:AllDiskCommands = @()
        $Script:HelpCache.Clear()
        $ChkAllModules.IsChecked = $true
    }
    if ($ChkAllModules.IsChecked) {
        Ensure-AllDiskCommands
        Refresh-ModuleComboBox -CommandSource $Script:AllDiskCommands
    } else {
        Refresh-ModuleComboBox -CommandSource $Script:ImportedCommands
    }
    Update-CommandList
})

$TxtCmdFilter.Add_TextChanged({ Update-CommandList })
$CmbCmdModule.Add_SelectionChanged({ Update-CommandList })

$LstCommands.Add_SelectionChanged({
    $cmdName = $LstCommands.SelectedItem
    if ([string]::IsNullOrWhiteSpace($cmdName)) {
        $TxtCmdHelp.Text = "Select a command to view its syntax."
        return
    }
    $selMod = if ($CmbCmdModule.SelectedIndex -gt 0 -and $null -ne $CmbCmdModule.SelectedItem) { $CmbCmdModule.SelectedItem.ToString() } else { "" }
    $cacheKey = "$selMod|$cmdName"
    if ($Script:HelpCache.ContainsKey($cacheKey)) {
        $TxtCmdHelp.Text = $Script:HelpCache[$cacheKey]
        return
    }
    try {
        $cmdParams = @{ Name = $cmdName; ErrorAction = 'SilentlyContinue' }
        if (-not [string]::IsNullOrEmpty($selMod)) { $cmdParams['Module'] = $selMod }
        $cmdInfo = Get-Command @cmdParams | Select-Object -First 1
        if (-not $cmdInfo) {
            $TxtCmdHelp.Text = "$cmdName`r`n`r`nCommand metadata unavailable in this PowerShell session."
            return
        }
        $modName = if ($cmdInfo.ModuleName) { "Module: $($cmdInfo.ModuleName)" } else { "" }
        $synParams = @{ Name = $cmdInfo.Name; Syntax = $true; ErrorAction = 'SilentlyContinue' }
        if (-not [string]::IsNullOrEmpty($cmdInfo.ModuleName)) { $synParams['Module'] = $cmdInfo.ModuleName }
        $syntax  = (Get-Command @synParams | Out-String).Trim()
        if ([string]::IsNullOrWhiteSpace($syntax)) {
            $TxtCmdHelp.Text = "$cmdName`r`n$modName`r`n`r`nSYNTAX:`r`n(Unavailable - module may have failed to load or require RSAT / Windows PowerShell compatibility.)"
            return
        }
        $text = "$cmdName`r`n$modName`r`n`r`nSYNTAX:`r`n$syntax"
        if ($Script:HelpCache.Count -gt 200) { $Script:HelpCache.Clear() }
        $Script:HelpCache[$cacheKey] = $text
        $TxtCmdHelp.Text = $text
    } catch {
        $TxtCmdHelp.Text = "$cmdName`r`n`r`nError loading syntax: $($_.Exception.Message)"
    }
})

function Insert-SelectedCommandToEditor {
    $cmdName = $LstCommands.SelectedItem
    if ([string]::IsNullOrWhiteSpace($cmdName) -or -not $Tabs.SelectedItem) { return }
    $ed = [ICSharpCode.AvalonEdit.TextEditor]$Tabs.SelectedItem.Content
    $insertText = "$cmdName "
    $startOffset = $ed.SelectionStart
    $ed.Document.Replace($startOffset, $ed.SelectionLength, $insertText)
    $ed.CaretOffset = [Math]::Min($startOffset + $insertText.Length, $ed.Document.TextLength)
    $ed.SelectionLength = 0
    [void]$ed.Focus()
}

$LstCommands.Add_MouseDoubleClick({ Insert-SelectedCommandToEditor })
$BtnCmdInsert.Add_Click({ Insert-SelectedCommandToEditor })

$BtnCmdCopy.Add_Click({
    $cmdName = $LstCommands.SelectedItem
    if (-not [string]::IsNullOrWhiteSpace($cmdName)) {
        [System.Windows.Clipboard]::SetText($cmdName)
    }
})

function Clear-MinIseConsole {
    [void]$ConsoleBox.Document.Blocks.Clear()
    [System.GC]::Collect()
}

$Script:LastErrorLine = 0
$Script:LastErrorTab  = $null

$ConsoleMenu = New-Object System.Windows.Controls.ContextMenu
$ConsoleCopyItem = New-Object System.Windows.Controls.MenuItem
$ConsoleCopyItem.Header = "Copy"
$ConsoleCopyItem.Add_Click({ $ConsoleBox.Copy() })

$ConsoleJumpErrItem = New-Object System.Windows.Controls.MenuItem
$ConsoleJumpErrItem.Name = "MiJumpErr"
$ConsoleJumpErrItem.Header = "Go to last error line"
$ConsoleJumpErrItem.Add_Click({
    if ($Script:LastErrorTab -and $Tabs.Items.Contains($Script:LastErrorTab) -and $Script:LastErrorLine -gt 0) {
        $Tabs.SelectedItem = $Script:LastErrorTab
        $ed = [ICSharpCode.AvalonEdit.TextEditor]$Script:LastErrorTab.Content
        $targetLine = [Math]::Min($Script:LastErrorLine, $ed.LineCount)
        $lineObj = $ed.Document.GetLineByNumber($targetLine)
        $ed.Select($lineObj.Offset, $lineObj.Length)
        $ed.ScrollToLine($targetLine)
        [void]$ed.Focus()
    }
})

$ConsoleClearItem = New-Object System.Windows.Controls.MenuItem
$ConsoleClearItem.Header = "Clear console"
$ConsoleClearItem.Add_Click({ Clear-MinIseConsole })

$ConsoleMenu.Add_Opened({
    foreach ($item in $this.Items) {
        if ($item -is [System.Windows.Controls.MenuItem] -and $item.Name -eq "MiJumpErr") {
            $item.IsEnabled = ($null -ne $Script:LastErrorTab -and $Tabs.Items.Contains($Script:LastErrorTab) -and $Script:LastErrorLine -gt 0)
        }
    }
})

[void]$ConsoleMenu.Items.Add($ConsoleCopyItem)
[void]$ConsoleMenu.Items.Add($ConsoleJumpErrItem)
[void]$ConsoleMenu.Items.Add((New-Object System.Windows.Controls.Separator))
[void]$ConsoleMenu.Items.Add($ConsoleClearItem)
$ConsoleBox.ContextMenu = $ConsoleMenu

$Script:UpdateBaseUrl = $Script:GitHubReleaseBaseUrl

function Sync-MinIseUninstallRegistry {
    param(
        [string]$InstallDir = (Join-Path $env:LOCALAPPDATA 'MinISE'),
        [string]$Version    = $Script:AppVersion,
        [switch]$Force
    )

    try {
        $regPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\MinISE'
        # Respect portable mode: do not create anything if install.ps1 has not registered MinISE
        if (-not (Test-Path -Path $regPath)) { return }
        if ([string]::IsNullOrWhiteSpace($Version)) { return }

        # Hors appel explicite (-Force), ignorer une copie dev (ex: C:\DEV\MinISE-GitHub)
        if (-not $Force) {
            $runningPath = if ($PSCommandPath) { $PSCommandPath } else { $MyInvocation.MyCommand.ScriptBlock.File }
            if ([string]::IsNullOrWhiteSpace($runningPath)) { return }
            $runningDir = (Split-Path -Parent $runningPath).TrimEnd('\')
            $targetDir  = $InstallDir.TrimEnd('\')
            if (-not $runningDir.Equals($targetDir, [System.StringComparison]::OrdinalIgnoreCase)) { return }
        }

        if (-not (Test-Path -LiteralPath $InstallDir -PathType Container)) { return }

        $current = Get-ItemProperty -Path $regPath -ErrorAction SilentlyContinue
        $curVer  = if ($current -and $current.PSObject.Properties['DisplayVersion']) { [string]$current.DisplayVersion } else { '' }
        $curSize = if ($current -and $current.PSObject.Properties['EstimatedSize'])  { [int]$current.EstimatedSize }     else { -1 }

        # Avoid rescanning the disk on every launch if already aligned
        if (-not $Force -and $curVer -eq $Version -and $curSize -gt 0) { return }

        $sumObj = Get-ChildItem -LiteralPath $InstallDir -Recurse -File -ErrorAction SilentlyContinue |
            Where-Object {
                $_.Extension -ne '.tmp' -and
                $_.DirectoryName -notmatch '[\\/]Updates([\\/]|$)'
            } |
            Measure-Object -Property Length -Sum
        $bytes  = if ($sumObj -and $null -ne $sumObj.Sum) { [double]$sumObj.Sum } else { 0 }
        $sizeKB = [int][math]::Max(1, [math]::Round($bytes / 1KB))

        if ($Force -or $curVer -ne $Version) {
            New-ItemProperty -Path $regPath -Name 'DisplayVersion' -Value $Version -PropertyType String -Force | Out-Null
            New-ItemProperty -Path $regPath -Name 'InstallDate'    -Value (Get-Date -Format 'yyyyMMdd') -PropertyType String -Force | Out-Null
        }
        if ($Force -or $curSize -ne $sizeKB) {
            New-ItemProperty -Path $regPath -Name 'EstimatedSize' -Value $sizeKB -PropertyType DWord -Force | Out-Null
        }
    } catch {
        # Never block startup or auto-update due to a registry write
    }
}

function Invoke-MinIseUpdateCheck {
    param(
        [Alias("ShareRoot")][string]$BaseUrl = $Script:GitHubReleaseBaseUrl,
        [string]$DownloadDir = (Join-Path $env:LOCALAPPDATA "MinISE\Updates"),
        [System.Windows.Window]$OwnerDialog = $null
    )

    if ([string]::IsNullOrWhiteSpace($BaseUrl)) {
        [System.Windows.MessageBox]::Show(
            "GitHub update URL is not configured yet.`nSet `$Script:GitHubRepo = `"USER/MinISE`" near the top of MinISE.ps1.",
            "MinISE Update Check",
            [System.Windows.MessageBoxButton]::OK,
            [System.Windows.MessageBoxImage]::Information
        ) | Out-Null
        return
    }

    $baseClean   = $BaseUrl.TrimEnd('/')
    $manifestUrl = "$baseClean/MinISE-latest.json"
    $uaVer       = if ($Script:AppVersion) { $Script:AppVersion } else { "0.0" }
    $ghHeaders   = @{ "User-Agent" = "MinISE/$uaVer" }
    function Sync-MiIconAsset {
        param(
            [string]$BaseClean,
            [string]$TargetDir,
            [string]$ExpectedSha,
            [hashtable]$Headers,
            [string]$ExtraDir,
            [switch]$ForceIfNoHash
        )
        $icoPath = Join-Path -Path $TargetDir -ChildPath "MinISE.ico"
        $exp     = if ($ExpectedSha) { $ExpectedSha.Trim().ToUpperInvariant() } else { "" }
        if (Test-Path -LiteralPath $icoPath -PathType Leaf) {
            if (-not $exp -and -not $ForceIfNoHash) { return $false }
            if ($exp) {
                $cur = (Get-FileHash -LiteralPath $icoPath -Algorithm SHA256).Hash.ToUpperInvariant()
                if ($cur -eq $exp) { return $false }
            }
        }
        if (-not (Test-Path -LiteralPath $TargetDir)) {
            New-Item -ItemType Directory -Path $TargetDir -Force | Out-Null
        }
        $tmpIco = Join-Path ([System.IO.Path]::GetTempPath()) ("MinISE-ico_{0}.ico" -f [guid]::NewGuid().ToString("N"))
        try {
            Invoke-WebRequest -Uri "$BaseClean/MinISE.ico" -OutFile $tmpIco -TimeoutSec 15 -Headers $Headers -ErrorAction Stop
            if ($exp) {
                $got = (Get-FileHash -LiteralPath $tmpIco -Algorithm SHA256).Hash.ToUpperInvariant()
                if ($got -ne $exp) { return $false }
            }
            Copy-Item -LiteralPath $tmpIco -Destination $icoPath -Force -ErrorAction Stop
            try { Unblock-File -LiteralPath $icoPath -ErrorAction SilentlyContinue } catch {}
            if ($ExtraDir -and ($ExtraDir -ne $TargetDir) -and (Test-Path -LiteralPath $ExtraDir)) {
                $extraIco = Join-Path -Path $ExtraDir -ChildPath "MinISE.ico"
                Copy-Item -LiteralPath $tmpIco -Destination $extraIco -Force -ErrorAction SilentlyContinue
                try { Unblock-File -LiteralPath $extraIco -ErrorAction SilentlyContinue } catch {}
            }
            try {
                $icoMs = [System.IO.MemoryStream]::new([System.IO.File]::ReadAllBytes($icoPath))
                $Script:AppIconSource = [System.Windows.Media.Imaging.BitmapFrame]::Create(
                    $icoMs,
                    [System.Windows.Media.Imaging.BitmapCreateOptions]::PreservePixelFormat,
                    [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
                )
                if ($null -ne $Window) { $Window.Icon = $Script:AppIconSource }
            } catch {}
            try {
                $ie4u = Join-Path $env:SystemRoot "System32\ie4uinit.exe"
                if (Test-Path -LiteralPath $ie4u -PathType Leaf) {
                    Start-Process -FilePath $ie4u -ArgumentList "-show" -WindowStyle Hidden -ErrorAction SilentlyContinue
                }
            } catch {}
            return $true
        } catch {
            return $false
        } finally {
            Remove-Item -LiteralPath $tmpIco -Force -ErrorAction SilentlyContinue
        }
    }

    try {
        $tmpManifest = Join-Path ([System.IO.Path]::GetTempPath()) ("MinISE-latest_{0}.json" -f [guid]::NewGuid().ToString("N"))
        try {
            Invoke-WebRequest -Uri $manifestUrl -OutFile $tmpManifest -TimeoutSec 8 -Headers $ghHeaders -ErrorAction Stop
            $remote = [System.IO.File]::ReadAllText($tmpManifest, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        } finally {
            Remove-Item -LiteralPath $tmpManifest -Force -ErrorAction SilentlyContinue
        }

        $vLocal  = [version](([string]$Script:AppVersion).Trim().TrimStart('v', 'V'))
        $vRemote = [version](([string]$remote.version).Trim().TrimStart('v', 'V'))

        if ($vRemote -le $vLocal) {
            $icoExpSha    = if ($remote.PSObject.Properties['iconSha256']) { [string]$remote.iconSha256 } else { "" }
            $icoRefreshed = Sync-MiIconAsset -BaseClean $baseClean -TargetDir $AppDir -ExpectedSha $icoExpSha -Headers $ghHeaders -ExtraDir $DownloadDir
            $upToDateMsg  = if ($icoRefreshed) {
                "MinISE is up to date (v$($Script:AppVersion)).`n`nThe application icon (MinISE.ico) has been updated automatically."
            } else {
                "MinISE is up to date (v$($Script:AppVersion))."
            }
            [System.Windows.MessageBox]::Show(
                $upToDateMsg,
                "MinISE Update Check",
                [System.Windows.MessageBoxButton]::OK,
                [System.Windows.MessageBoxImage]::Information
            ) | Out-Null
            return
        }

        $answer = [System.Windows.MessageBox]::Show(
            "A newer version of MinISE is available: v$($remote.version) (current: v$($Script:AppVersion)).`n`nDo you want to download and install the update now?",
            "MinISE Update Available",
            [System.Windows.MessageBoxButton]::YesNo,
            [System.Windows.MessageBoxImage]::Question
        )
        if ($answer -ne [System.Windows.MessageBoxResult]::Yes) { return }

        $assetName = if ($remote.fileName) { [string]$remote.fileName } else { "MinISE.ps1" }
        $scriptUrl = if ($remote.downloadUrl -and ([string]$remote.downloadUrl -match '^https://')) {
            [string]$remote.downloadUrl
        } else {
            "$baseClean/$assetName"
        }

        $tmpScript = Join-Path ([System.IO.Path]::GetTempPath()) ("MinISE-update_{0}.ps1" -f [guid]::NewGuid().ToString("N"))
        try {
            Invoke-WebRequest -Uri $scriptUrl -OutFile $tmpScript -TimeoutSec 30 -Headers $ghHeaders -ErrorAction Stop

            if ($remote.sha256) {
                $expectedHash = ([string]$remote.sha256).Trim()
                $actualHash   = (Get-FileHash -LiteralPath $tmpScript -Algorithm SHA256).Hash
                if ($actualHash -ine $expectedHash) {
                    throw "Integrity check failed (invalid SHA-256 hash)."
                }
            }

            if (-not (Test-Path -LiteralPath $AppDir)) {
                New-Item -ItemType Directory -Path $AppDir -Force | Out-Null
            }
            $fixedFile = Join-Path -Path $AppDir -ChildPath "MinISE.ps1"
            Copy-Item -LiteralPath $tmpScript -Destination $fixedFile -Force
            try { Unblock-File -LiteralPath $fixedFile -ErrorAction SilentlyContinue } catch {}

            $icoExpSha = if ($remote.PSObject.Properties['iconSha256']) { [string]$remote.iconSha256 } else { "" }
            [void](Sync-MiIconAsset -BaseClean $baseClean -TargetDir $AppDir -ExpectedSha $icoExpSha -Headers $ghHeaders -ExtraDir $DownloadDir -ForceIfNoHash)

            if (-not [string]::IsNullOrWhiteSpace($PSCommandPath) -and (Test-Path -LiteralPath $PSCommandPath)) {
                try {
                    Copy-Item -LiteralPath $tmpScript -Destination $PSCommandPath -Force -ErrorAction Stop
                    Unblock-File -LiteralPath $PSCommandPath -ErrorAction SilentlyContinue
                } catch {}
            }
        } finally {
            Remove-Item -LiteralPath $tmpScript -Force -ErrorAction SilentlyContinue
        }


        # Keep window icon available when running from the local Updates folder
        $srcIco = Join-Path -Path $ScriptDir -ChildPath "MinISE.ico"
        $dstIco = Join-Path -Path $DownloadDir -ChildPath "MinISE.ico"
        if ((Test-Path -LiteralPath $srcIco) -and -not (Test-Path -LiteralPath $dstIco)) {
            Copy-Item -LiteralPath $srcIco -Destination $dstIco -Force -ErrorAction SilentlyContinue
        }

        # Update per-user shortcuts (Start Menu + Desktop) preserving conhost --headless and AppUserModelID
        try {
            $scPwsh = @(
                (Join-Path $env:ProgramFiles "PowerShell\7\pwsh.exe"),
                (Join-Path $env:LOCALAPPDATA "Microsoft\WindowsApps\pwsh.exe"),
                (Get-Process -Id $PID).Path
            ) | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Leaf) } | Select-Object -First 1
            $scCon = Join-Path $env:SystemRoot "System32\conhost.exe"
            $scIco = Join-Path -Path $AppDir -ChildPath "MinISE.ico"
            $userLinks = @()
            $userStartMenu = Join-Path $env:APPDATA "Microsoft\Windows\Start Menu"
            $smLinks = Get-ChildItem -Path $userStartMenu -Filter "*MinISE*.lnk" -Recurse -ErrorAction SilentlyContinue
            if ($smLinks) { $userLinks += $smLinks }
            $deskLnk = Join-Path ([Environment]::GetFolderPath("Desktop")) "MinISE.lnk"
            if (Test-Path -LiteralPath $deskLnk -PathType Leaf) { $userLinks += Get-Item -LiteralPath $deskLnk }
            if ($userLinks) {
                $wsh = New-Object -ComObject WScript.Shell
                foreach ($lnk in $userLinks) {
                    if (-not $lnk) { continue }
                    $sc = $wsh.CreateShortcut($lnk.FullName)
                    if ($sc.Arguments -match 'MinISE.*\.ps1') {
                        $sc.TargetPath       = $scCon
                        $sc.Arguments        = '--headless "{0}" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{1}" -HideConsole' -f $scPwsh, $fixedFile
                        $sc.WorkingDirectory = $AppDir
                        $sc.IconLocation     = "$scIco,0"
                        $sc.Description      = "PowerShell 7 MinISE"
                        $sc.Save()
                        if ('MinIseTaskbar' -as [type]) {
                            [void][MinIseTaskbar]::StampShortcut($lnk.FullName, "Coworkom.MinISE")
                        }
                    }
                }
            }
        } catch {}

        $cleanRemoteVer = ([string]$remote.version).Trim().TrimStart('v', 'V')
        Sync-MinIseUninstallRegistry -InstallDir $AppDir -Version $cleanRemoteVer -Force

        $restartNow = [System.Windows.MessageBox]::Show(
            "MinISE v$($remote.version) has been downloaded and verified.`n`nRestart MinISE now to apply the update?",
            "Update Ready",
            [System.Windows.MessageBoxButton]::YesNo,
            [System.Windows.MessageBoxImage]::Information
        )
        if ($restartNow -eq [System.Windows.MessageBoxResult]::Yes) {
            foreach ($t in @($Tabs.Items)) {
                $ed = [ICSharpCode.AvalonEdit.TextEditor]$t.Content
                if ($ed.IsModified) {
                    $Tabs.SelectedItem = $t
                    $cleanName = (Get-TabTitle -Tab $t).TrimEnd('*')
                    $res = [System.Windows.MessageBox]::Show(
                        "The file '$cleanName' has unsaved changes.`nDo you want to save it before restarting?",
                        "MinISE v$($Script:AppVersion)",
                        [System.Windows.MessageBoxButton]::YesNoCancel,
                        [System.Windows.MessageBoxImage]::Warning
                    )
                    if ($res -eq [System.Windows.MessageBoxResult]::Yes) {
                        if (-not (Save-Tab -Tab $t -SaveAs $false)) { return }
                    }
                    elseif ($res -eq [System.Windows.MessageBoxResult]::Cancel) {
                        return
                    }
                }
            }

            $openPaths = @()
            foreach ($t in $Tabs.Items) {
                $ed = [ICSharpCode.AvalonEdit.TextEditor]$t.Content
                $ed.IsModified = $false
                $p = $ed.Tag
                if (-not [string]::IsNullOrWhiteSpace($p) -and (Test-Path -LiteralPath $p)) {
                    $openPaths += $p
                }
            }

            $pwshExe = @(
                (Join-Path $env:ProgramFiles "PowerShell\7\pwsh.exe"),
                (Join-Path $env:LOCALAPPDATA "Microsoft\WindowsApps\pwsh.exe"),
                (Get-Process -Id $PID).Path
            ) | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Leaf) } | Select-Object -First 1
            $conExe = Join-Path $env:SystemRoot "System32\conhost.exe"
            $relaunchTarget = if (-not [string]::IsNullOrWhiteSpace($PSCommandPath) -and (Test-Path -LiteralPath $PSCommandPath) -and ((Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256).Hash -eq $remote.sha256)) {
                $PSCommandPath
            } else {
                $fixedFile
            }
            $argList = @("--headless", "`"$pwshExe`"", "-NoProfile", "-ExecutionPolicy", "Bypass", "-WindowStyle", "Hidden", "-File", "`"$relaunchTarget`"", "-HideConsole")
            foreach ($op in $openPaths) {
                $argList += "`"$op`""
            }
            Start-Process -FilePath $conExe -ArgumentList $argList -WorkingDirectory $AppDir
            if ($null -ne $OwnerDialog) { try { $OwnerDialog.Close() } catch {} }
            $Window.Close()
        }
    } catch {
        $safeMsg = $_.Exception.Message
        if (-not [string]::IsNullOrWhiteSpace($BaseUrl)) {
            $safeMsg = $safeMsg.Replace($BaseUrl, "[Update Server]")
        }
        [System.Windows.MessageBox]::Show(
            "Update check failed:`n$safeMsg",
            "MinISE Update Error",
            [System.Windows.MessageBoxButton]::OK,
            [System.Windows.MessageBoxImage]::Error
        ) | Out-Null
    }
}

function Get-MinISEIntegrityStatus {
    param(
        [string]$ScriptPath         = "",
        [string]$ManifestPath       = "",
        [string]$ExpectedIssuer     = "",  # optionnel : DN complet exact de la CA interne
        [string]$ExpectedThumbprint = "",  # optionnel : empreinte SHA-1 du certificat
        [string]$LocalVersion       = "",
        [switch]$SkipManifest
    )

    if ([string]::IsNullOrWhiteSpace($ScriptPath)) {
        $ScriptPath = if (-not [string]::IsNullOrWhiteSpace($PSCommandPath)) { $PSCommandPath }
                      elseif (-not [string]::IsNullOrWhiteSpace($MyInvocation.ScriptName)) { $MyInvocation.ScriptName }
                      else { "" }
    }

    if ([string]::IsNullOrWhiteSpace($ScriptPath) -or -not (Test-Path -LiteralPath $ScriptPath -PathType Leaf)) {
        $msg = "Integrity check unavailable (script path not found)."
        return [PSCustomObject]@{
            OverallStatus  = "UNKNOWN"
            AuthenticodeOK = $false
            ManifestMatch  = $null
            Sha256         = "N/A"
            Summary        = $msg
            FullReport     = $msg
        }
    }

    if ([string]::IsNullOrWhiteSpace($LocalVersion)) {
        $LocalVersion = if ($Script:AppVersion) { [string]$Script:AppVersion } else { "Unknown" }
    }

    try {
        $sha256 = (Get-FileHash -LiteralPath $ScriptPath -Algorithm SHA256 -ErrorAction Stop).Hash
        $sig    = Get-AuthenticodeSignature -LiteralPath $ScriptPath -ErrorAction Stop
        $cert   = $sig.SignerCertificate
    }
    catch {
        $msg = "Integrity check failed: $($_.Exception.Message)"
        return [PSCustomObject]@{
            OverallStatus  = "UNKNOWN"
            AuthenticodeOK = $false
            ManifestMatch  = $null
            Sha256         = "N/A"
            Summary        = $msg
            FullReport     = "$msg`r`nFile: $ScriptPath"
        }
    }

    # 1. Authenticode (Code Signing EKU + optional exact Issuer DN + expiry)
    $ekuOids = @()
    if ($cert) {
        $ekuExt = $cert.Extensions | Where-Object {
            $_ -is [System.Security.Cryptography.X509Certificates.X509EnhancedKeyUsageExtension]
        }
        if ($ekuExt) {
            $ekuOids = @($ekuExt.EnhancedKeyUsages | ForEach-Object { $_.Value })
        }
    }

    $issuerOk    = [string]::IsNullOrWhiteSpace($ExpectedIssuer) -or ($cert -and $cert.Issuer -ieq $ExpectedIssuer)
    $thumbOk     = [string]::IsNullOrWhiteSpace($ExpectedThumbprint) -or ($cert -and $cert.Thumbprint -ieq $ExpectedThumbprint)
    $ekuOk       = ($ekuOids -contains '1.3.6.1.5.5.7.3.3')
    $isExpired   = ($cert -and (Get-Date) -gt $cert.NotAfter)
    $isTimestamp = ($null -ne $sig.TimeStamperCertificate)

    $sigOk = ($sig.Status -eq 'Valid' -and $issuerOk -and $thumbOk -and $ekuOk)
    $sigShort = if ($sigOk) {
        $expTag = if ($isExpired -and $isTimestamp) { "expired, timestamped" }
                  elseif ($isExpired) { "expired" }
                  else { "until $($cert.NotAfter.ToString('yyyy-MM-dd'))" }
        "Valid ($($cert.GetNameInfo([System.Security.Cryptography.X509Certificates.X509NameType]::SimpleName, $false)), $expTag)"
    } elseif ($sig.Status -eq 'Valid' -and (-not $issuerOk -or -not $thumbOk -or -not $ekuOk)) {
        "Valid signature, unexpected signer/EKU"
    } else {
        "$($sig.Status)"
    }

    $sigFull = if ($cert) {
        "$sigShort | Subject: $($cert.Subject) | Issuer: $($cert.Issuer)"
    } else {
        "$sigShort (No certificate)"
    }

    # 2. SHA-256 comparison against the published manifest
    $manifestStatus = "Skipped"
    $manifestMatch  = $null
    if (-not $SkipManifest) {
        try {
            if (-not [string]::IsNullOrWhiteSpace($ManifestPath) -and (Test-Path -LiteralPath $ManifestPath -ErrorAction Stop)) {
                $m = Get-Content -LiteralPath $ManifestPath -Raw -Encoding utf8 -ErrorAction Stop | ConvertFrom-Json
                if ($sha256 -ieq [string]$m.sha256) {
                    $manifestStatus = "Matches manifest (v$($m.version))"
                    $manifestMatch  = $true
                } elseif ([string]$m.version -ne $LocalVersion) {
                    [version]$vLoc = $null; [version]$vPub = $null
                    $okL = [version]::TryParse($LocalVersion, [ref]$vLoc)
                    $okP = [version]::TryParse([string]$m.version, [ref]$vPub)
                    if ($okL -and $okP -and $vLoc -gt $vPub) {
                        $manifestStatus = "Pre-release (local v$LocalVersion, published v$($m.version))"
                    } elseif ($okL -and $okP -and $vLoc -lt $vPub) {
                        $manifestStatus = "Outdated build (local v$LocalVersion, published v$($m.version))"
                    } else {
                        $manifestStatus = "Different version (local v$LocalVersion, published v$($m.version))"
                    }
                    $manifestMatch = $false
                } else {
                    $manifestStatus = "MISMATCH (same version v$($m.version), different SHA-256)"
                    $manifestMatch  = $false
                }
            } else {
                $manifestStatus = "Manifest unreachable (offline or not configured)"
            }
        }
        catch {
            $manifestStatus = "Manifest check failed ($($_.Exception.Message))"
        }
    }

    # 3. Concise factual status
    $sigTampered = ($sig.Status -in @('HashMismatch', 'NotTimeValid', 'NotTimeNested', 'Revoked')) -or
                   ($sig.Status -eq 'Valid' -and (-not $issuerOk -or -not $thumbOk -or -not $ekuOk))
    $overall = if ($manifestStatus -like "MISMATCH*" -or $sigTampered) {
        "WARNING"
    } elseif ($manifestMatch -eq $true -and ($sigOk -or $sig.Status -eq 'NotSigned')) {
        "VERIFIED"
    } else {
        "LOCAL_ONLY"
    }

    $summary = @(
        "Authenticode : $sigShort"
        "SHA-256      : $sha256"
        "Manifest     : $manifestStatus"
        "Note: Self-check only; verify externally for independent proof."
    ) -join "`r`n"

    $fullReport = @(
        "Integrity Status : $overall"
        "Local Version    : $LocalVersion"
        "Authenticode     : $sigFull"
        "SHA-256 (local)  : $sha256"
        "Manifest check   : $manifestStatus"
        "Manifest path    : $ManifestPath"
        "File             : $ScriptPath"
        "Note             : Self-check confirms signature and manifest match; use an external tool for independent verification."
    ) -join "`r`n"

    [PSCustomObject]@{
        OverallStatus  = $overall
        AuthenticodeOK = $sigOk
        ManifestMatch  = $manifestMatch
        Sha256         = $sha256
        Summary        = $summary
        FullReport     = $fullReport
    }
}
function ConvertTo-PS7NormVer {
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return $null }
    if ($Text -match '(\d+)\.(\d+)\.(\d+)(?:\.(\d+))?') {
        $rev = if ($Matches[4]) { [int]$Matches[4] } else { 0 }
        return [version]::new([int]$Matches[1], [int]$Matches[2], [int]$Matches[3], $rev)
    }
    return $null
}

function Get-PS7UpdateStatus {
    param(
        [string]$SharePath = "",
        [switch]$SkipShare,
        [switch]$CheckGitHub
    )

    if ([string]::IsNullOrWhiteSpace($SharePath)) { $SkipShare = $true }

    $currentRaw = $PSVersionTable.PSVersion.ToString()
    $currentVer = ConvertTo-PS7NormVer -Text $currentRaw
    $isAdmin    = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator
    )

    $result = [ordered]@{
        CurrentVersion   = $currentRaw
        CurrentVerObj    = $currentVer
        IsAdmin          = $isAdmin
        ShareChecked     = (-not $SkipShare)
        ShareMsiVersion  = $null
        ShareMsiPath     = $null
        ShareUpdateAvail = $false
        ShareError       = $null
        GitHubChecked    = [bool]$CheckGitHub
        GitHubMsiVersion = $null
        GitHubMsiUrl     = $null
        GitHubLatestVer  = $null
        GitHubLatestUrl  = $null
        GitHubError      = $null
    }

    if (-not $SkipShare -and $SharePath.StartsWith('\\') -and -not (Test-UncServerReachable -Path $SharePath -TimeoutMs 800)) {
        $result.ShareError = "network path unreachable"
    } elseif (-not $SkipShare) {
        try {
            $msi = Get-ChildItem -LiteralPath $SharePath -Filter "PowerShell-*-win-x64.msi" -File -ErrorAction Stop |
                ForEach-Object {
                    if ($_.Name -match '^PowerShell-(\d+\.\d+\.\d+(?:\.\d+)?)-win-x64\.msi$') {
                        $v = ConvertTo-PS7NormVer -Text $Matches[1]
                        if ($null -ne $v) {
                            [PSCustomObject]@{ VerRaw = $Matches[1]; Ver = $v; FullName = $_.FullName }
                        }
                    }
                } |
                Sort-Object Ver -Descending |
                Select-Object -First 1

            if ($msi) {
                $result.ShareMsiVersion  = $msi.VerRaw
                $result.ShareMsiPath     = $msi.FullName
                $result.ShareUpdateAvail = ($null -ne $currentVer -and $msi.Ver -gt $currentVer)
            }
        } catch {
            $result.ShareError = $_.Exception.Message
        }
    }

    if ($CheckGitHub) {
        try {
            $headers  = @{ "User-Agent" = "MinISE-PS7-UpdateCheck"; "Accept" = "application/vnd.github+json" }
            $releases = @(Invoke-RestMethod -Uri "https://api.github.com/repos/PowerShell/PowerShell/releases?per_page=30" -Headers $headers -TimeoutSec 6 -ErrorAction Stop)
            $stable   = @($releases | Where-Object { -not $_.prerelease -and -not $_.draft } |
                ForEach-Object {
                    $v = ConvertTo-PS7NormVer -Text $_.tag_name
                    if ($null -ne $v) {
                        $hasMsi = @($_.assets | Where-Object { $_.name -match '^PowerShell-\d+\.\d+\.\d+-win-x64\.msi$' }).Count -gt 0
                        [PSCustomObject]@{
                            VerRaw  = ($_.tag_name -replace '^v', '')
                            Ver     = $v
                            Url     = [string]$_.html_url
                            HasMsi  = $hasMsi
                        }
                    }
                })

            $latestAll = $stable | Sort-Object Ver -Descending | Select-Object -First 1
            if ($latestAll) {
                $result.GitHubLatestVer = $latestAll.VerRaw
                $result.GitHubLatestUrl = $latestAll.Url
            }

            $latestMsi = $stable | Where-Object { $_.HasMsi } | Sort-Object Ver -Descending | Select-Object -First 1
            if ($latestMsi) {
                $result.GitHubMsiVersion = $latestMsi.VerRaw
                $result.GitHubMsiUrl     = $latestMsi.Url
            }
        } catch {
            $result.GitHubError = $_.Exception.Message
        }
    }

    return [PSCustomObject]$result
}

function Start-SafePS7UpdateFromMinISE {
    param(
        [string]$InstallerPath = (Join-Path $env:LOCALAPPDATA "MinISE\Install-PS7.ps1"),
        [string]$MsiPath = ""
    )

    $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator
    )
    $ps51     = Join-Path $env:WINDIR "System32\WindowsPowerShell\v1.0\powershell.exe"
    $safeInst = $InstallerPath.Replace("'", "''")
    $safeMsi  = ([string]$MsiPath).Replace("'", "''")

    $launcherLines = @(
        '$ErrorActionPreference = "Continue"',
        '$Host.UI.RawUI.WindowTitle = "PowerShell 7 Updater (Windows PowerShell 5.1)"',
        "`$minIsePid = $PID",
        "`$installer = '$safeInst'",
        "`$msiPath   = '$safeMsi'",
        'Write-Host "=== PowerShell 7 Safe Updater (PS 5.1) ===" -ForegroundColor Cyan',
        'Write-Host "Waiting for MinISE (PID $minIsePid) to close..." -ForegroundColor Yellow',
        'while (Get-Process -Id $minIsePid -ErrorAction SilentlyContinue) { Start-Sleep -Milliseconds 500 }',
        '$ps7Dir = (Join-Path $env:ProgramFiles "PowerShell\7") + "\"',
        'do {',
        '    $others = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Id -ne $PID -and ($_.ProcessName -eq "pwsh" -or ($_.Path -and $_.Path.StartsWith($ps7Dir, [System.StringComparison]::OrdinalIgnoreCase))) })',
        '    if ($others.Count -gt 0) {',
        '        $list = ($others | ForEach-Object { "$($_.ProcessName) (PID $($_.Id))" }) -join ", "',
        '        Write-Host "Other PowerShell 7 process(es) still running: $list" -ForegroundColor Yellow',
        '        $null = Read-Host "Close all pwsh.exe windows, then press Enter to continue (or Ctrl+C to abort)"',
        '    }',
        '} while ($others.Count -gt 0)',
        'if (-not (Test-Path -LiteralPath $installer -PathType Leaf)) {',
        '    Write-Host "ERROR: Installer not reachable: $installer" -ForegroundColor Red',
        '    Write-Host "(Verify Install-PS7.ps1 is present in your local MinISE folder.)" -ForegroundColor DarkGray',
        '    return',
        '}',
        'try {',
        '    if ([string]::IsNullOrWhiteSpace($msiPath)) {',
        '        Write-Host "Running: $installer" -ForegroundColor Cyan',
        '        & $installer',
        '    } else {',
        '        Write-Host "Running: $installer -MsiPath `"$msiPath`"" -ForegroundColor Cyan',
        '        & $installer -MsiPath $msiPath',
        '    }',
        '} catch {',
        '    Write-Host "ERROR: $($_.Exception.Message)" -ForegroundColor Red',
        '}',
        'Write-Host "`nFinished. You can reopen MinISE." -ForegroundColor Green'
    )
    $launcherCode = $launcherLines -join "`r`n"
    $encoded      = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($launcherCode))

    $spArgs = @{
        FilePath     = $ps51
        ArgumentList = @("-NoProfile", "-NoExit", "-EncodedCommand", $encoded)
    }
    if (-not $isAdmin) {
        $spArgs.Verb = "RunAs"
    }
    Start-Process @spArgs | Out-Null
}

function Show-AboutDialog {
    $dlg = New-Object System.Windows.Window
    $dlg.Title = ("About - PowerShell 7 MinISE v$($Script:AppVersion)") + " - " + [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
    $dlg.Width = 530
    $dlg.SizeToContent = [System.Windows.SizeToContent]::Height
    $dlg.WindowStartupLocation = [System.Windows.WindowStartupLocation]::CenterOwner
    $dlg.Owner = $Window
    $dlg.ResizeMode = [System.Windows.ResizeMode]::NoResize
    $dlg.Background = "#FFFFFF"

    $root = New-Object System.Windows.Controls.StackPanel

    $banner = New-Object System.Windows.Controls.Border
    $banner.Background = "#1E293B"
    $banner.Padding = New-Object System.Windows.Thickness(20, 16, 20, 16)

    $bannerStack = New-Object System.Windows.Controls.StackPanel
    $bannerStack.Orientation = [System.Windows.Controls.Orientation]::Horizontal
    $bannerStack.VerticalAlignment = [System.Windows.VerticalAlignment]::Center

    if ($null -ne $Window.Icon) {
        $dlg.Icon = $Window.Icon
        $logoImg = New-Object System.Windows.Controls.Image
        $logoImg.Source = $Window.Icon
        $logoImg.Width = 40
        $logoImg.Height = 40
        $logoImg.Margin = New-Object System.Windows.Thickness(0, 0, 14, 0)
        $logoImg.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
        [System.Windows.Media.RenderOptions]::SetBitmapScalingMode($logoImg, [System.Windows.Media.BitmapScalingMode]::HighQuality)
        [void]$bannerStack.Children.Add($logoImg)
    }
    else {
        $logoCard = New-Object System.Windows.Controls.Border
        $logoCard.Background = "#FFFFFF"
        $logoCard.CornerRadius = New-Object System.Windows.CornerRadius(6)
        $logoCard.Padding = New-Object System.Windows.Thickness(10, 6, 10, 6)
        $logoCard.Margin = New-Object System.Windows.Thickness(0, 0, 14, 0)
        $logoCard.VerticalAlignment = [System.Windows.VerticalAlignment]::Center

        $logoText = New-Object System.Windows.Controls.TextBlock
        $logoText.Text = "PS7"
        $logoText.FontFamily = "Consolas"
        $logoText.FontWeight = "Bold"
        $logoText.FontSize = 18
        $logoText.Foreground = "#1E293B"
        $logoCard.Child = $logoText
        [void]$bannerStack.Children.Add($logoCard)
    }

    $titleStack = New-Object System.Windows.Controls.StackPanel
    $tMain = New-Object System.Windows.Controls.TextBlock
    $tMain.Text = "PowerShell 7 MinISE"
    $tMain.Foreground = "#FFFFFF"
    $tMain.FontSize = 16
    $tMain.FontWeight = "Bold"

    $modeLabel = if ($Script:IsAdmin) { "Administrator Mode" } else { "User Mode" }
    $tSub = New-Object System.Windows.Controls.TextBlock
    $tSub.Text = "Version $($Script:AppVersion) - PS $($PSVersionTable.PSVersion) ($modeLabel)"
    $tSub.Foreground = "#B8D0EB"
    $tSub.FontSize = 12
    $tSub.Margin = New-Object System.Windows.Thickness(0, 2, 0, 0)

    [void]$titleStack.Children.Add($tMain)
    [void]$titleStack.Children.Add($tSub)
    [void]$bannerStack.Children.Add($titleStack)
    $banner.Child = $bannerStack
    [void]$root.Children.Add($banner)

    $body = New-Object System.Windows.Controls.StackPanel
    $body.Margin = New-Object System.Windows.Thickness(20, 14, 20, 14)

    $tbDesc = New-Object System.Windows.Controls.TextBlock
    $tbDesc.Text = "Lightweight script editor built in native PowerShell 7 & WPF.`nDesigned for fast script execution (F5 / F8) with custom PSHost, Console.Out capture, live resource telemetry & MTA Runspace."
    $tbDesc.TextWrapping = "Wrap"
    $tbDesc.FontSize = 12.5
    $tbDesc.Foreground = "#222222"
    $tbDesc.Margin = New-Object System.Windows.Thickness(0, 0, 0, 12)
    [void]$body.Children.Add($tbDesc)

    $boxShortcuts = New-Object System.Windows.Controls.Border
    $boxShortcuts.Background = "#F4F6F9"
    $boxShortcuts.BorderBrush = "#D0D7DE"
    $boxShortcuts.BorderThickness = New-Object System.Windows.Thickness(1)
    $boxShortcuts.CornerRadius = New-Object System.Windows.CornerRadius(4)
    $boxShortcuts.Padding = New-Object System.Windows.Thickness(10)
    $boxShortcuts.Margin = New-Object System.Windows.Thickness(0, 0, 0, 12)

    $tbShortcuts = New-Object System.Windows.Controls.TextBlock
    $tbShortcuts.Text = "Keyboard Shortcuts:`n- F5 : Run entire script`n- F8 : Run selection or current line`n- Ctrl+Shift+A : Analyze script (syntax, modules & commands)`n- Ctrl+Break / Stop : Interrupt running command`n- Ctrl+A : Select all & scroll to last line`n- Ctrl+Space : Editor IntelliSense completion`n- Tab in PS7> : Command / Path completion`n- Ctrl+Wheel / Ctrl+0 : Independent zoom / Reset (100%)`n- Ctrl+Z / Ctrl+Y : Undo / Redo`n- Ctrl+F / Ctrl+H : Find / Replace (F3 / Shift+F3)`n- Ctrl+S / Ctrl+Shift+S / Ctrl+W : Save / Save As / Close tab"
    $tbShortcuts.FontFamily = "Consolas"
    $tbShortcuts.FontSize = 11.5
    $tbShortcuts.Foreground = "#1E293B"
    $boxShortcuts.Child = $tbShortcuts
    [void]$body.Children.Add($boxShortcuts)

    # Save-before-F5 preference row
    $prefRow = New-Object System.Windows.Controls.DockPanel
    $prefRow.Margin = New-Object System.Windows.Thickness(0, 0, 0, 12)
    $lblPref = New-Object System.Windows.Controls.TextBlock
    $lblPref.Text = "Save before F5: $($Script:SaveBeforeRun)"
    $lblPref.FontSize = 11.5
    $lblPref.Foreground = "#333333"
    $lblPref.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
    [void]$prefRow.Children.Add($lblPref)

    if ($Script:SaveBeforeRun -ne "Ask") {
        $btnResetPref = New-Object System.Windows.Controls.Button
        $btnResetPref.Content = "Reset (Ask)"
        $btnResetPref.Padding = New-Object System.Windows.Thickness(8, 2, 8, 2)
        $btnResetPref.Margin = New-Object System.Windows.Thickness(10, 0, 0, 0)
        $btnResetPref.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Right
        $btnResetPref.Add_Click({
            $Script:SaveBeforeRun = "Ask"
            Save-AppConfig
            $lblPref.Text = "Save before F5: Ask"
            $this.IsEnabled = $false
        })
        [void]$prefRow.Children.Add($btnResetPref)
    }
    [void]$body.Children.Add($prefRow)

    $tbLicense = New-Object System.Windows.Controls.TextBlock
    $tbLicense.Text = "Licensing & Credits:`n- PowerShell 7 MinISE: Open-source project by Coworkom (MIT License).`n- Syntax editor component: AvalonEdit (ICSharpCode) - MIT License."
    $tbLicense.TextWrapping = "Wrap"
    $tbLicense.FontSize = 11.5
    $tbLicense.Foreground = "#555555"
    $tbLicense.Margin = New-Object System.Windows.Thickness(0, 0, 0, 14)
    [void]$body.Children.Add($tbLicense)

    # Integrity check box (Authenticode + SHA-256 vs published manifest)
    $tmpManifest = $null
    $integrity = $null
    if ($Script:GitHubReleaseBaseUrl) {
        $uaVer = if ($Script:AppVersion) { $Script:AppVersion } else { "0.0" }
        try {
            $tmpManifest = Join-Path ([System.IO.Path]::GetTempPath()) ("MinISE-latest_{0}.json" -f [guid]::NewGuid().ToString("N"))
            Invoke-WebRequest -Uri "$($Script:GitHubReleaseBaseUrl)/MinISE-latest.json" -OutFile $tmpManifest -TimeoutSec 3 -Headers @{ "User-Agent" = "MinISE/$uaVer" } -ErrorAction Stop
            $integrity = Get-MinISEIntegrityStatus -ManifestPath $tmpManifest
        } catch {
            $integrity = Get-MinISEIntegrityStatus -SkipManifest
        } finally {
            if ($tmpManifest) { Remove-Item -LiteralPath $tmpManifest -Force -ErrorAction SilentlyContinue }
        }
    } else {
        $integrity = Get-MinISEIntegrityStatus -SkipManifest
    }
    $intPalette = switch ($integrity.OverallStatus) {
        "VERIFIED"   { @{ Bg = "#ECFDF5"; Border = "#16A34A"; Title = "#166534" } }
        "LOCAL_ONLY" { @{ Bg = "#FFFBEB"; Border = "#D97706"; Title = "#92400E" } }
        "WARNING"    { @{ Bg = "#FEF2F2"; Border = "#DC2626"; Title = "#991B1B" } }
        default      { @{ Bg = "#F4F6F9"; Border = "#64748B"; Title = "#334155" } }
    }

    $boxIntegrity = New-Object System.Windows.Controls.Border
    $boxIntegrity.Background = $intPalette.Bg
    $boxIntegrity.BorderBrush = $intPalette.Border
    $boxIntegrity.BorderThickness = New-Object System.Windows.Thickness(1)
    $boxIntegrity.CornerRadius = New-Object System.Windows.CornerRadius(4)
    $boxIntegrity.Padding = New-Object System.Windows.Thickness(10, 8, 10, 8)
    $boxIntegrity.Margin = New-Object System.Windows.Thickness(0, 0, 0, 12)

    $intStack = New-Object System.Windows.Controls.StackPanel
    $intHeader = New-Object System.Windows.Controls.DockPanel
    $intHeader.Margin = New-Object System.Windows.Thickness(0, 0, 0, 4)

    $btnCopyInt = New-Object System.Windows.Controls.Button
    $btnCopyInt.Content = "Copy"
    $btnCopyInt.Padding = New-Object System.Windows.Thickness(8, 1, 8, 1)
    $btnCopyInt.FontSize = 10.5
    $btnCopyInt.ToolTip = "Copy full integrity report to clipboard"
    $btnCopyInt.Tag = $integrity.FullReport
    [System.Windows.Controls.DockPanel]::SetDock($btnCopyInt, [System.Windows.Controls.Dock]::Right)
    $btnCopyInt.Add_Click({
        try {
            [System.Windows.Clipboard]::SetText([string]$this.Tag)
            $this.Content = "Copied!"
        } catch {
            try {
                Set-Clipboard -Value ([string]$this.Tag)
                $this.Content = "Copied!"
            } catch {}
        }
    })
    [void]$intHeader.Children.Add($btnCopyInt)

    $lblIntTitle = New-Object System.Windows.Controls.TextBlock
    $lblIntTitle.Text = "Integrity: $($integrity.OverallStatus)"
    $lblIntTitle.FontWeight = "Bold"
    $lblIntTitle.FontSize = 11.5
    $lblIntTitle.Foreground = $intPalette.Title
    $lblIntTitle.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
    [void]$intHeader.Children.Add($lblIntTitle)
    [void]$intStack.Children.Add($intHeader)

    $tbIntegrity = New-Object System.Windows.Controls.TextBox
    $tbIntegrity.Text = $integrity.Summary
    $tbIntegrity.IsReadOnly = $true
    $tbIntegrity.IsTabStop = $false
    $tbIntegrity.BorderThickness = New-Object System.Windows.Thickness(0)
    $tbIntegrity.Background = "Transparent"
    $tbIntegrity.Padding = New-Object System.Windows.Thickness(0)
    $tbIntegrity.FontFamily = "Consolas"
    $tbIntegrity.FontSize = 10
    $tbIntegrity.Foreground = "#222222"
    $tbIntegrity.TextWrapping = "Wrap"
    [void]$intStack.Children.Add($tbIntegrity)

    $boxIntegrity.Child = $intStack
    [void]$body.Children.Add($boxIntegrity)

    # PowerShell 7 update status box (optional local MSI check + GitHub API + safe PS 5.1 updater)
    $ps7State = @{
        Info      = $null
        ShareRoot = ""
        Installer = (Join-Path $env:LOCALAPPDATA "MinISE\Install-PS7.ps1")
        UrlToOpen = $null
    }

    $boxPS7 = New-Object System.Windows.Controls.Border
    $boxPS7.Background = "#F4F6F9"
    $boxPS7.BorderBrush = "#D0D7DE"
    $boxPS7.BorderThickness = New-Object System.Windows.Thickness(1)
    $boxPS7.CornerRadius = New-Object System.Windows.CornerRadius(4)
    $boxPS7.Padding = New-Object System.Windows.Thickness(10, 8, 10, 8)
    $boxPS7.Margin = New-Object System.Windows.Thickness(0, 0, 0, 12)

    $ps7Stack = New-Object System.Windows.Controls.StackPanel
    $ps7Header = New-Object System.Windows.Controls.DockPanel
    $ps7Header.Margin = New-Object System.Windows.Thickness(0, 0, 0, 4)

    $ps7Btns = New-Object System.Windows.Controls.StackPanel
    $ps7Btns.Orientation = [System.Windows.Controls.Orientation]::Horizontal
    [System.Windows.Controls.DockPanel]::SetDock($ps7Btns, [System.Windows.Controls.Dock]::Right)

    $btnCheckPS7 = New-Object System.Windows.Controls.Button
    $btnCheckPS7.Content = "Check"
    $btnCheckPS7.Padding = New-Object System.Windows.Thickness(8, 1, 8, 1)
    $btnCheckPS7.FontSize = 10.5
    $btnCheckPS7.ToolTip = "Check local share for a newer PowerShell 7 MSI"
    [void]$ps7Btns.Children.Add($btnCheckPS7)

    $btnCheckGH = New-Object System.Windows.Controls.Button
    $btnCheckGH.Content = "GitHub"
    $btnCheckGH.Padding = New-Object System.Windows.Thickness(8, 1, 8, 1)
    $btnCheckGH.FontSize = 10.5
    $btnCheckGH.Margin = New-Object System.Windows.Thickness(4, 0, 0, 0)
    $btnCheckGH.ToolTip = "Check GitHub Releases API (requires Internet access)"
    [void]$ps7Btns.Children.Add($btnCheckGH)

    $btnOpenPS7Url = New-Object System.Windows.Controls.Button
    $btnOpenPS7Url.Content = "Releases..."
    $btnOpenPS7Url.Padding = New-Object System.Windows.Thickness(8, 1, 8, 1)
    $btnOpenPS7Url.FontSize = 10.5
    $btnOpenPS7Url.Margin = New-Object System.Windows.Thickness(4, 0, 0, 0)
    $btnOpenPS7Url.Visibility = [System.Windows.Visibility]::Collapsed
    $btnOpenPS7Url.ToolTip = "Open PowerShell GitHub Release page"
    [void]$ps7Btns.Children.Add($btnOpenPS7Url)

    $btnInstallPS7 = New-Object System.Windows.Controls.Button
    $btnInstallPS7.Content = "Install Update..."
    $btnInstallPS7.Padding = New-Object System.Windows.Thickness(8, 1, 8, 1)
    $btnInstallPS7.FontSize = 10.5
    $btnInstallPS7.FontWeight = "SemiBold"
    $btnInstallPS7.Margin = New-Object System.Windows.Thickness(4, 0, 0, 0)
    $btnInstallPS7.Background = "#1E293B"
    $btnInstallPS7.Foreground = "#FFFFFF"
    $btnInstallPS7.Visibility = [System.Windows.Visibility]::Collapsed
    $btnInstallPS7.ToolTip = "Launch safe detached Windows PowerShell 5.1 updater (checks Admin, closes MinISE)"
    [void]$ps7Btns.Children.Add($btnInstallPS7)

    [void]$ps7Header.Children.Add($ps7Btns)

    $lblPS7Title = New-Object System.Windows.Controls.TextBlock
    $lblPS7Title.Text = "PowerShell 7: $($PSVersionTable.PSVersion)"
    $lblPS7Title.FontWeight = "Bold"
    $lblPS7Title.FontSize = 11.5
    $lblPS7Title.Foreground = "#334155"
    $lblPS7Title.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
    [void]$ps7Header.Children.Add($lblPS7Title)
    [void]$ps7Stack.Children.Add($ps7Header)

    $tbPS7 = New-Object System.Windows.Controls.TextBox
    $tbPS7.IsReadOnly = $true
    $tbPS7.IsTabStop = $false
    $tbPS7.BorderThickness = New-Object System.Windows.Thickness(0)
    $tbPS7.Background = "Transparent"
    $tbPS7.Padding = New-Object System.Windows.Thickness(0)
    $tbPS7.FontFamily = "Consolas"
    $tbPS7.FontSize = 10
    $tbPS7.Foreground = "#222222"
    $tbPS7.TextWrapping = "Wrap"
    [void]$ps7Stack.Children.Add($tbPS7)

    $boxPS7.Child = $ps7Stack
    [void]$body.Children.Add($boxPS7)

    $runPS7Check = {
        param([bool]$CheckGitHub, [bool]$SkipShare)
        $info = Get-PS7UpdateStatus -SharePath $ps7State.ShareRoot -SkipShare:$SkipShare -CheckGitHub:$CheckGitHub
        $ps7State.Info = $info
        $ps7State.UrlToOpen = $null

        $adminTxt = if ($info.IsAdmin) { "Administrator" } else { "Standard User (UAC required to install)" }
        $lines    = [System.Collections.Generic.List[string]]::new()
        $lines.Add("Installed : $($info.CurrentVersion) | Rights: $adminTxt")

        $shareNewer = $info.ShareUpdateAvail
        $ghMsiNewer = $false
        $ghAnyNewer = $false

        if (-not $info.ShareChecked) {
            $lines.Add("Local MSI : not configured (use GitHub button to check PS7)")
        } elseif ($info.ShareError) {
            $lines.Add("Local MSI : unreachable ($($info.ShareError))")
        } elseif ($info.ShareMsiVersion) {
            $stateTag = if ($shareNewer) { "UPDATE AVAILABLE" } else { "current/older" }
            $lines.Add("Local MSI : $($info.ShareMsiVersion) ($stateTag)")
        } else {
            $lines.Add("Local MSI : none found")
        }

        if ($info.GitHubChecked) {
            if ($info.GitHubError) {
                $lines.Add("GitHub    : check failed ($($info.GitHubError))")
            } else {
                $ghMsiVer = ConvertTo-PS7NormVer -Text $info.GitHubMsiVersion
                $ghLatVer = ConvertTo-PS7NormVer -Text $info.GitHubLatestVer
                if ($null -ne $ghMsiVer -and $null -ne $info.CurrentVerObj -and $ghMsiVer -gt $info.CurrentVerObj) {
                    $ghMsiNewer = $true
                }
                if ($null -ne $ghLatVer -and $null -ne $info.CurrentVerObj -and $ghLatVer -gt $info.CurrentVerObj) {
                    $ghAnyNewer = $true
                }
                $ghParts = @()
                if ($info.GitHubMsiVersion) { $ghParts += "LTS MSI $($info.GitHubMsiVersion)" }
                if ($info.GitHubLatestVer -and $info.GitHubLatestVer -ne $info.GitHubMsiVersion) {
                    $ghParts += "Latest $($info.GitHubLatestVer) (no MSI - ZIP/MSIX)"
                }
                if ($ghParts.Count -gt 0) { $lines.Add("GitHub    : " + ($ghParts -join " | ")) }

                if ($ghMsiNewer -and $info.GitHubMsiUrl) { $ps7State.UrlToOpen = $info.GitHubMsiUrl }
                elseif ($ghAnyNewer -and $info.GitHubLatestUrl) { $ps7State.UrlToOpen = $info.GitHubLatestUrl }
            }
        }

        if ($shareNewer) {
            $boxPS7.Background  = "#EFF6FF"
            $boxPS7.BorderBrush = "#2563EB"
            $lblPS7Title.Foreground = "#1E40AF"
            $lblPS7Title.Text = "PowerShell 7: Update available ($($info.ShareMsiVersion))"
            $btnInstallPS7.Content = "Install v$($info.ShareMsiVersion)..."
            $btnInstallPS7.Visibility = [System.Windows.Visibility]::Visible
            $lines.Add("Action    : runs detached in Windows PowerShell 5.1 after MinISE closes")
        } elseif ($ghMsiNewer -or $ghAnyNewer) {
            $boxPS7.Background  = "#FFFBEB"
            $boxPS7.BorderBrush = "#D97706"
            $lblPS7Title.Foreground = "#92400E"
            $lblPS7Title.Text = if ($ghMsiNewer) {
                "PowerShell 7: $($info.GitHubMsiVersion) MSI available on GitHub"
            } else {
                "PowerShell 7: $($info.GitHubLatestVer) on GitHub (no MSI)"
            }
            $btnInstallPS7.Visibility = [System.Windows.Visibility]::Collapsed
        } elseif ($info.ShareMsiVersion) {
            $boxPS7.Background  = "#ECFDF5"
            $boxPS7.BorderBrush = "#16A34A"
            $lblPS7Title.Foreground = "#166534"
            $lblPS7Title.Text = "PowerShell 7: Up to date ($($info.CurrentVersion))"
            $btnInstallPS7.Visibility = [System.Windows.Visibility]::Collapsed
        } else {
            $boxPS7.Background  = "#F4F6F9"
            $boxPS7.BorderBrush = "#64748B"
            $lblPS7Title.Foreground = "#334155"
            $lblPS7Title.Text = "PowerShell 7: $($info.CurrentVersion)"
            $btnInstallPS7.Visibility = [System.Windows.Visibility]::Collapsed
        }

        $btnOpenPS7Url.Visibility = if ($ps7State.UrlToOpen) {
            [System.Windows.Visibility]::Visible
        } else {
            [System.Windows.Visibility]::Collapsed
        }
        $tbPS7.Text = ($lines -join "`r`n")
    }

    $btnCheckPS7.Add_Click({
        $btnCheckPS7.IsEnabled = $false
        $btnCheckPS7.Content = "..."
        try {
            & $runPS7Check $false $false
        } finally {
            $btnCheckPS7.Content = "Check"
            $btnCheckPS7.IsEnabled = $true
        }
    })

    $btnCheckGH.Add_Click({
        $btnCheckGH.IsEnabled = $false
        $btnCheckGH.Content = "..."
        try {
            [System.Windows.Threading.Dispatcher]::CurrentDispatcher.Invoke(
                [action]{}, [System.Windows.Threading.DispatcherPriority]::Render
            )
            & $runPS7Check $true $false
        } finally {
            $btnCheckGH.Content = "GitHub"
            $btnCheckGH.IsEnabled = $true
        }
    })

    $btnOpenPS7Url.Add_Click({
        $u = [string]$ps7State.UrlToOpen
        if ($u -match '^https://github\.com/PowerShell/PowerShell/') {
            Start-Process -FilePath $u
        }
    })

    $btnInstallPS7.Add_Click({
        $info = $ps7State.Info
        if ($null -eq $info -or -not $info.ShareUpdateAvail -or [string]::IsNullOrWhiteSpace($info.ShareMsiPath)) {
            return
        }

        $adminNote = if ($info.IsAdmin) {
            "Current session: Administrator (no extra UAC prompt expected)."
        } else {
            "Current session: Standard User.`nUAC elevation will be requested. If UAC switches accounts, verify access to the update share."
        }

        $confirm = [System.Windows.MessageBox]::Show(
            "PowerShell $($info.ShareMsiVersion) is available (installed: $($info.CurrentVersion)).`n`n$adminNote`n`nTo avoid terminating the active host, MinISE will launch a detached Windows PowerShell 5.1 updater and close itself. Any other open pwsh.exe windows will also need to be closed.`n`nContinue?",
            "PowerShell 7 Safe Update",
            [System.Windows.MessageBoxButton]::YesNo,
            [System.Windows.MessageBoxImage]::Information
        )
        if ($confirm -ne [System.Windows.MessageBoxResult]::Yes) { return }

        # Save check before launching the detached updater
        foreach ($t in @($Tabs.Items)) {
            $ed = [ICSharpCode.AvalonEdit.TextEditor]$t.Content
            if ($ed.IsModified) {
                $Tabs.SelectedItem = $t
                $cleanName = (Get-TabTitle -Tab $t).TrimEnd('*')
                $res = [System.Windows.MessageBox]::Show(
                    "The file '$cleanName' has unsaved changes.`nDo you want to save it before closing MinISE for the update?",
                    "MinISE v$($Script:AppVersion)",
                    [System.Windows.MessageBoxButton]::YesNoCancel,
                    [System.Windows.MessageBoxImage]::Warning
                )
                if ($res -eq [System.Windows.MessageBoxResult]::Yes) {
                    if (-not (Save-Tab -Tab $t -SaveAs $false)) { return }
                } elseif ($res -eq [System.Windows.MessageBoxResult]::Cancel) {
                    return
                }
            }
        }

        try {
            Start-SafePS7UpdateFromMinISE -InstallerPath $ps7State.Installer -MsiPath $info.ShareMsiPath
        } catch {
            [System.Windows.MessageBox]::Show(
                "Could not start the Windows PowerShell 5.1 updater:`n$($_.Exception.Message)`n`nMinISE will remain open.",
                "Update Cancelled / Error",
                [System.Windows.MessageBoxButton]::OK,
                [System.Windows.MessageBoxImage]::Warning
            ) | Out-Null
            return
        }

        foreach ($t in @($Tabs.Items)) {
            $ed = [ICSharpCode.AvalonEdit.TextEditor]$t.Content
            $ed.IsModified = $false
        }
        $dlg.Close()
        $Window.Close()
    })

    # Initial check: query share automatically only if Get-MinISEIntegrityStatus already reached the manifest
    & $runPS7Check $false (-not $shareReachable -or $null -eq $integrity.ManifestMatch)
    $btnBar = New-Object System.Windows.Controls.DockPanel
    $btnUpdate = New-Object System.Windows.Controls.Button
    $btnUpdate.Content = "Check for Updates..."
    $btnUpdate.Padding = New-Object System.Windows.Thickness(12, 5, 12, 5)
    $btnUpdate.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Left
    $btnUpdate.Background = "#EDF2F7"
    $btnUpdate.Foreground = "#1E293B"
    $btnUpdate.FontWeight = "SemiBold"
    $btnUpdate.ToolTip = "Check for a newer version of MinISE"
    $btnUpdate.Add_Click({
        if ([string]::IsNullOrWhiteSpace($Script:GitHubReleaseBaseUrl)) {
            [System.Windows.MessageBox]::Show(
                "GitHub update URL is not configured yet.`nSet `$Script:GitHubRepo = `"USER/MinISE`" near the top of MinISE.ps1.",
                "MinISE Update",
                [System.Windows.MessageBoxButton]::OK,
                [System.Windows.MessageBoxImage]::Information
            ) | Out-Null
            return
        }
        Invoke-MinIseUpdateCheck -OwnerDialog $dlg
    })
    [System.Windows.Controls.DockPanel]::SetDock($btnUpdate, [System.Windows.Controls.Dock]::Left)
    [void]$btnBar.Children.Add($btnUpdate)

    $btnOk = New-Object System.Windows.Controls.Button
    $btnOk.Content = "Close"
    $btnOk.Width = 100
    $btnOk.Padding = New-Object System.Windows.Thickness(8, 5, 8, 5)
    $btnOk.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Right
    $btnOk.Background = "#1E293B"
    $btnOk.Foreground = "#FFFFFF"
    $btnOk.FontWeight = "SemiBold"
    $btnOk.IsDefault = $true
    $btnOk.Add_Click({ $dlg.Close() })
    [void]$btnBar.Children.Add($btnOk)
    [void]$body.Children.Add($btnBar)

    [void]$root.Children.Add($body)
    $dlg.SizeToContent = [System.Windows.SizeToContent]::Height
    $dlg.Content = $root
    [void]$dlg.ShowDialog()
}

$BtnAbout.Add_Click({ Show-AboutDialog })

$Script:CompletionWindow = $null

function Show-EditorCompletion {
    param([ICSharpCode.AvalonEdit.TextEditor]$Editor)
    try {
        $comp = [System.Management.Automation.CommandCompletion]::CompleteInput($Editor.Text, $Editor.CaretOffset, $null)
        if ($comp.CompletionMatches.Count -eq 0) { return }

        $win = New-Object ICSharpCode.AvalonEdit.CodeCompletion.CompletionWindow($Editor.TextArea)
        $win.StartOffset = $comp.ReplacementIndex
        $win.EndOffset   = $comp.ReplacementIndex + $comp.ReplacementLength
        $win.Width       = 320

        $dataList = $win.CompletionList.CompletionData
        foreach ($m in $comp.CompletionMatches) {
            [void]$dataList.Add((New-Object MinIseCompletionData($m.CompletionText, $m.ListItemText, $m.ToolTip)))
        }

        $Script:CompletionWindow = $win
        $win.Add_Closed({ $Script:CompletionWindow = $null })
        $win.Show()
    } catch {}
}

function Set-TabTitle {
    param([System.Windows.Controls.TabItem]$Tab, [string]$Title)
    $Tab.Tag = $Title
    if ($Tab.Header -is [System.Windows.Controls.StackPanel]) {
        $Tab.Header.Children[0].Text = $Title
    }
}

function Get-TabTitle {
    param([System.Windows.Controls.TabItem]$Tab)
    if ($Tab.Header -is [System.Windows.Controls.StackPanel]) {
        return $Tab.Header.Children[0].Text
    }
    return $Tab.Tag.ToString()
}

function Show-FindPanel {
    param([bool]$WithReplace = $false)
    $FindPanel.Visibility = [System.Windows.Visibility]::Visible
    $ReplaceGroup.Visibility = if ($WithReplace) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }

    if ($Tabs.SelectedItem) {
        $ed = [ICSharpCode.AvalonEdit.TextEditor]$Tabs.SelectedItem.Content
        if ($ed.SelectionLength -gt 0 -and -not $ed.SelectedText.Contains("`n")) {
            $TxtFind.Text = $ed.SelectedText
        }
    }
    [void]$TxtFind.Focus()
    $TxtFind.SelectAll()
}

function Invoke-FindText {
    param([bool]$Backward = $false)
    if (-not $Tabs.SelectedItem) { return $false }
    $ed = [ICSharpCode.AvalonEdit.TextEditor]$Tabs.SelectedItem.Content
    $query = $TxtFind.Text
    if ([string]::IsNullOrEmpty($query)) { return $false }

    $text = $ed.Text
    $comparison = if ($ChkMatchCase.IsChecked) { [System.StringComparison]::Ordinal } else { [System.StringComparison]::OrdinalIgnoreCase }

    if (-not $Backward) {
        $startIndex = $ed.SelectionStart + $ed.SelectionLength
        $idx = $text.IndexOf($query, $startIndex, $comparison)
        if ($idx -lt 0 -and $startIndex -gt 0) {
            $idx = $text.IndexOf($query, 0, $comparison)
        }
    } else {
        $startIndex = if ($ed.SelectionStart -gt 0) { $ed.SelectionStart - 1 } else { $text.Length - 1 }
        $idx = if ($startIndex -ge 0 -and $text.Length -gt 0) { $text.LastIndexOf($query, $startIndex, $comparison) } else { -1 }
        if ($idx -lt 0 -and $text.Length -gt 0) {
            $idx = $text.LastIndexOf($query, $text.Length - 1, $comparison)
        }
    }

    if ($idx -ge 0) {
        $ed.Select($idx, $query.Length)
        $loc = $ed.Document.GetLocation($idx)
        $ed.ScrollTo($loc.Line, $loc.Column)
        $StatusText.Text = "Match found (Line $($loc.Line))"
        return $true
    } else {
        $StatusText.Text = "No match found for '$query'"
        return $false
    }
}

function Invoke-ReplaceCurrent {
    if (-not $Tabs.SelectedItem) { return }
    $ed = [ICSharpCode.AvalonEdit.TextEditor]$Tabs.SelectedItem.Content
    $query = $TxtFind.Text
    if ([string]::IsNullOrEmpty($query)) { return }

    $comparison = if ($ChkMatchCase.IsChecked) { [System.StringComparison]::Ordinal } else { [System.StringComparison]::OrdinalIgnoreCase }

    if ($ed.SelectionLength -gt 0 -and [string]::Equals($ed.SelectedText, $query, $comparison)) {
        $ed.Document.Replace($ed.SelectionStart, $ed.SelectionLength, $TxtReplace.Text)
    }
    [void](Invoke-FindText -Backward $false)
}

function Invoke-ReplaceAll {
    if (-not $Tabs.SelectedItem) { return }
    $ed = [ICSharpCode.AvalonEdit.TextEditor]$Tabs.SelectedItem.Content
    $query = $TxtFind.Text
    if ([string]::IsNullOrEmpty($query)) { return }

    $replacement = $TxtReplace.Text
    $comparison = if ($ChkMatchCase.IsChecked) { [System.StringComparison]::Ordinal } else { [System.StringComparison]::OrdinalIgnoreCase }

    $text = $ed.Text
    $count = 0
    $idx = 0
    $sb = New-Object System.Text.StringBuilder

    while ($idx -lt $text.Length) {
        $found = $text.IndexOf($query, $idx, $comparison)
        if ($found -lt 0) {
            [void]$sb.Append($text.Substring($idx))
            break
        }
        [void]$sb.Append($text.Substring($idx, $found - $idx))
        [void]$sb.Append($replacement)
        $idx = $found + $query.Length
        $count++
    }

    if ($count -gt 0) {
        $ed.Document.BeginUpdate()
        $ed.Document.Text = $sb.ToString()
        $ed.Document.EndUpdate()
        $StatusText.Text = "$count occurrence(s) replaced."
    } else {
        $StatusText.Text = "No occurrence to replace."
    }
}

$BtnFind.Add_Click({ Show-FindPanel -WithReplace $false })
$BtnReplaceMode.Add_Click({ Show-FindPanel -WithReplace $true })
$BtnFindNext.Add_Click({ [void](Invoke-FindText -Backward $false) })
$BtnFindPrev.Add_Click({ [void](Invoke-FindText -Backward $true) })
$BtnReplace.Add_Click({ Invoke-ReplaceCurrent })
$BtnReplaceAll.Add_Click({ Invoke-ReplaceAll })
$BtnCloseFind.Add_Click({
    $FindPanel.Visibility = [System.Windows.Visibility]::Collapsed
    if ($Tabs.SelectedItem) { [void]([ICSharpCode.AvalonEdit.TextEditor]$Tabs.SelectedItem.Content).Focus() }
})

$TxtFind.Add_PreviewKeyDown({
    param($s, $e)
    if ($e.Key -eq [System.Windows.Input.Key]::Enter) {
        $back = ([System.Windows.Input.Keyboard]::Modifiers -band [System.Windows.Input.ModifierKeys]::Shift) -ne 0
        [void](Invoke-FindText -Backward $back)
        $e.Handled = $true
    }
    elseif ($e.Key -eq [System.Windows.Input.Key]::Escape) {
        $FindPanel.Visibility = [System.Windows.Visibility]::Collapsed
        if ($Tabs.SelectedItem) { [void]([ICSharpCode.AvalonEdit.TextEditor]$Tabs.SelectedItem.Content).Focus() }
        $e.Handled = $true
    }
})

$TxtReplace.Add_PreviewKeyDown({
    param($s, $e)
    if ($e.Key -eq [System.Windows.Input.Key]::Enter) {
        Invoke-ReplaceCurrent
        $e.Handled = $true
    }
    elseif ($e.Key -eq [System.Windows.Input.Key]::Escape) {
        $FindPanel.Visibility = [System.Windows.Visibility]::Collapsed
        if ($Tabs.SelectedItem) { [void]([ICSharpCode.AvalonEdit.TextEditor]$Tabs.SelectedItem.Content).Focus() }
        $e.Handled = $true
    }
})

$Script:RecentFiles = [System.Collections.Generic.List[string]]::new()
if (Test-Path $RecentFile) {
    try {
        $loaded = Get-Content -Path $RecentFile -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($item in $loaded) {
            if (-not [string]::IsNullOrWhiteSpace($item)) {
                [void]$Script:RecentFiles.Add($item)
            }
        }
    } catch {}
}

function Add-RecentFile {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return }
    $full = [System.IO.Path]::GetFullPath($Path)
    [void]$Script:RecentFiles.RemoveAll({ param($x) $x -ieq $full })
    [void]$Script:RecentFiles.Insert(0, $full)
    while ($Script:RecentFiles.Count -gt 15) {
        [void]$Script:RecentFiles.RemoveAt($Script:RecentFiles.Count - 1)
    }
    $Script:RecentFiles | ConvertTo-Json | Set-Content -Path $RecentFile -Encoding UTF8
}

function Open-ScriptFile {
    param([string]$FilePath)
    if (-not (Test-Path $FilePath)) {
        Write-Console "File not found: $FilePath" "#FF4C4C"
        [void]$Script:RecentFiles.Remove($FilePath)
        $Script:RecentFiles | ConvertTo-Json | Set-Content -Path $RecentFile -Encoding UTF8
        return
    }
    foreach ($t in $Tabs.Items) {
        $ed = [ICSharpCode.AvalonEdit.TextEditor]$t.Content
        if ($ed.Tag -ieq $FilePath) {
            $Tabs.SelectedItem = $t
            return
        }
    }
    $content = Get-Content -Path $FilePath -Raw -Encoding UTF8
    Add-EditorTab -Title (Split-Path $FilePath -Leaf) -Content $content -FilePath $FilePath
    Add-RecentFile -Path $FilePath
}

$Script:HostOutputQueue  = [System.Collections.Concurrent.ConcurrentQueue[MinIseOutputMessage]]::new()
$Script:CustomHost       = [MinIseHost]::new($Script:HostOutputQueue)
$Script:ConsoleOutWriter = [MinIseConsoleTextWriter]::new($Script:HostOutputQueue, "#FFFF00")
$Script:ConsoleErrWriter = [MinIseConsoleTextWriter]::new($Script:HostOutputQueue, "#FF4C4C")
$Script:OrigConsoleOut   = $null
$Script:OrigConsoleErr   = $null

function Enable-ConsoleRedirection {
    if ($null -eq $Script:OrigConsoleOut) {
        $Script:OrigConsoleOut = [System.Console]::Out
        $Script:OrigConsoleErr = [System.Console]::Error
        [System.Console]::SetOut($Script:ConsoleOutWriter)
        [System.Console]::SetError($Script:ConsoleErrWriter)
    }
}

function Restore-ConsoleRedirection {
    if ($null -ne $Script:OrigConsoleOut) {
        $Script:ConsoleOutWriter.FlushBuffer()
        $Script:ConsoleErrWriter.FlushBuffer()
        [System.Console]::SetOut($Script:OrigConsoleOut)
        [System.Console]::SetError($Script:OrigConsoleErr)
        $Script:OrigConsoleOut = $null
        $Script:OrigConsoleErr = $null
    }
}

# Delegates invoked directly on the UI Dispatcher thread by MinIseUI
$Script:PromptCredCallback = [Func[string, string, System.Management.Automation.PSCredential]]{
    param($UserName, $Message)
    if ($null -ne $Window -and -not $Window.Dispatcher.CheckAccess()) {
        return $Window.Dispatcher.Invoke([Func[System.Management.Automation.PSCredential]]{
            & $Script:PromptCredCallback $UserName $Message
        })
    }
    [xml]$dx = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        Title="PowerShell Authentication" Width="380" SizeToContent="Height"
        WindowStartupLocation="CenterOwner" ResizeMode="NoResize"
        Background="#F3F4F6" FontFamily="Segoe UI" FontSize="12">
  <Grid Margin="15">
    <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
    <TextBlock Name="TxtMsg" Grid.Row="0" TextWrapping="Wrap" Margin="0,0,0,10" FontWeight="SemiBold"/>
    <StackPanel Grid.Row="1" Margin="0,0,0,8"><TextBlock Text="Username (DOMAIN\User):" Margin="0,0,0,3"/><TextBox Name="TxtUser" Height="26" Padding="4,3"/></StackPanel>
    <StackPanel Grid.Row="2" Margin="0,0,0,12"><TextBlock Text="Password:" Margin="0,0,0,3"/><PasswordBox Name="PwdBox" Height="26" Padding="4,3"/></StackPanel>
    <StackPanel Grid.Row="3" Orientation="Horizontal" HorizontalAlignment="Right">
      <Button Name="BtnOk" Content="OK" Width="80" Height="26" IsDefault="True" Margin="0,0,8,0"/>
      <Button Name="BtnCancel" Content="Cancel" Width="80" Height="26" IsCancel="True"/>
    </StackPanel>
  </Grid>
</Window>
"@
    $w = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $dx))
    $w.Owner = $Window
    $w.FindName("TxtMsg").Text = if ([string]::IsNullOrWhiteSpace($Message)) { "Enter your credentials" } else { $Message }
    $tbU = $w.FindName("TxtUser"); $pbP = $w.FindName("PwdBox")
    $tbU.Text = if ($UserName) { [string]$UserName } else { "$env:USERDOMAIN\$env:USERNAME" }
    $pbP.Focus() | Out-Null
    $script:__cred = $null
    $w.FindName("BtnOk").Add_Click({
        if (-not [string]::IsNullOrWhiteSpace($tbU.Text)) {
            $script:__cred = New-Object System.Management.Automation.PSCredential($tbU.Text, $pbP.SecurePassword)
            $w.DialogResult = $true; $w.Close()
        }
    })
    if ($w.ShowDialog() -eq $true) { return $script:__cred }
    return $null
}

$Script:PromptLineCallback = [Func[string, string]]{
    param($Prompt)
    if ($null -ne $Window -and -not $Window.Dispatcher.CheckAccess()) {
        return $Window.Dispatcher.Invoke([Func[string]]{
            & $Script:PromptLineCallback $Prompt
        })
    }
    [xml]$dx = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        Title="MinISE - Input" Width="390" SizeToContent="Height"
        WindowStartupLocation="CenterOwner" ResizeMode="NoResize"
        Background="#F3F4F6" FontFamily="Segoe UI" FontSize="12">
  <Grid Margin="15">
    <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
    <TextBlock Name="TxtP" Grid.Row="0" TextWrapping="Wrap" Margin="0,0,0,8" FontWeight="SemiBold"/>
    <TextBox Name="InBox" Grid.Row="1" Height="26" Padding="4,3" Margin="0,0,0,12"/>
    <StackPanel Grid.Row="2" Orientation="Horizontal" HorizontalAlignment="Right">
      <Button Name="BtnOk" Content="OK" Width="80" Height="26" IsDefault="True" Margin="0,0,8,0"/>
      <Button Name="BtnCancel" Content="Cancel" Width="80" Height="26" IsCancel="True"/>
    </StackPanel>
  </Grid>
</Window>
"@
    $w = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $dx))
    $w.Owner = $Window
    $w.FindName("TxtP").Text = $Prompt
    $inBox = $w.FindName("InBox"); $inBox.Focus() | Out-Null
    $script:__val = ""
    $w.FindName("BtnOk").Add_Click({
        $script:__val = $inBox.Text
        $w.DialogResult = $true; $w.Close()
    })
    [void]$w.ShowDialog()
    return $script:__val
}

$Script:PromptSecCallback = [Func[string, System.Security.SecureString]]{
    param($Prompt)
    if ($null -ne $Window -and -not $Window.Dispatcher.CheckAccess()) {
        return $Window.Dispatcher.Invoke([Func[System.Security.SecureString]]{
            & $Script:PromptSecCallback $Prompt
        })
    }
    [xml]$dx = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        Title="MinISE - Secure Input" Width="390" SizeToContent="Height"
        WindowStartupLocation="CenterOwner" ResizeMode="NoResize"
        Background="#F3F4F6" FontFamily="Segoe UI" FontSize="12">
  <Grid Margin="15">
    <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
    <TextBlock Name="TxtP" Grid.Row="0" TextWrapping="Wrap" Margin="0,0,0,8" FontWeight="SemiBold"/>
    <PasswordBox Name="InBox" Grid.Row="1" Height="26" Padding="4,3" Margin="0,0,0,12"/>
    <StackPanel Grid.Row="2" Orientation="Horizontal" HorizontalAlignment="Right">
      <Button Name="BtnOk" Content="OK" Width="80" Height="26" IsDefault="True" Margin="0,0,8,0"/>
      <Button Name="BtnCancel" Content="Cancel" Width="80" Height="26" IsCancel="True"/>
    </StackPanel>
  </Grid>
</Window>
"@
    $w = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $dx))
    $w.Owner = $Window
    $w.FindName("TxtP").Text = $Prompt
    $inBox = $w.FindName("InBox"); $inBox.Focus() | Out-Null
    $script:__sec = New-Object System.Security.SecureString
    $w.FindName("BtnOk").Add_Click({
        $script:__sec = $inBox.SecurePassword
        $w.DialogResult = $true; $w.Close()
    })
    [void]$w.ShowDialog()
    return $script:__sec
}

$Script:CustomHost.MinUI.PromptCredentialHandler   = $Script:PromptCredCallback
$Script:CustomHost.MinUI.PromptReadLineHandler     = $Script:PromptLineCallback
$Script:CustomHost.MinUI.PromptSecureStringHandler = $Script:PromptSecCallback

Update-SplashStatus -Message "Starting PowerShell 7 Runspace..."

function New-PersistentRunspace {
    $rs = [runspacefactory]::CreateRunspace($Script:CustomHost)
    $rs.ApartmentState = "MTA"
    $rs.ThreadOptions  = "ReuseThread"
    [void]$rs.Open()
    if (-not [string]::IsNullOrWhiteSpace($env:USERPROFILE) -and (Test-Path $env:USERPROFILE)) {
        try { [void]$rs.SessionStateProxy.Path.SetLocation($env:USERPROFILE) } catch {}
    }
    if ($rs -is [array]) {
        $rs = $rs | Where-Object { $_ -is [System.Management.Automation.Runspaces.Runspace] } | Select-Object -First 1
    }
    return ([System.Management.Automation.Runspaces.Runspace]$rs)
}

$Script:Runspace         = New-PersistentRunspace
$Script:ActivePowerShell = $null
$Script:ActiveAsync      = $null
$Script:ActiveInfoIdx    = 0
$Script:ActiveWarnIdx    = 0
$Script:ExecStartLine    = 1
$Script:ExecSourceTab    = $null
$Script:MaxConsoleBlocks = 800

function Write-Console {
    param([string]$Text, [string]$Color = "#EEEDF0")
    if ([string]::IsNullOrEmpty($Text)) { return }

    if ($Text.Length -gt 250000) {
        $Text = $Text.Substring(0, 250000) + "`r`n... [Output truncated at 250 KB to preserve memory] ..."
    }

    $p = New-Object System.Windows.Documents.Paragraph
    $p.Margin = New-Object System.Windows.Thickness(0)
    $r = New-Object System.Windows.Documents.Run($Text)
    $r.Foreground = $Color
    [void]$p.Inlines.Add($r)
    [void]$ConsoleBox.Document.Blocks.Add($p)

    while ($ConsoleBox.Document.Blocks.Count -gt $Script:MaxConsoleBlocks) {
        [void]$ConsoleBox.Document.Blocks.Remove($ConsoleBox.Document.Blocks.FirstBlock)
    }

    $ConsoleBox.ScrollToEnd()
}

function Format-DetailedErrorRecord {
    param(
        [System.Management.Automation.ErrorRecord]$Err,
        [int]$BaseLineOffset = 1
    )
    if ($null -eq $Err) { return "" }

    $sb = New-Object System.Text.StringBuilder
    $inv = $Err.InvocationInfo
    $msg = if ($Err.Exception) { $Err.Exception.Message } else { $Err.ToString() }

    if ($Err.Exception -is [System.Management.Automation.RemoteException] -and
        $Err.FullyQualifiedErrorId -match '^NativeCommandError') {
        return $msg.TrimEnd()
    }

    if ($null -ne $inv -and $inv.ScriptLineNumber -gt 0) {
        $isExternalFile = (-not [string]::IsNullOrWhiteSpace($inv.ScriptName)) -and ($inv.ScriptName -ne "MinISE.ps1")
        $lineNum = if ($isExternalFile) { $inv.ScriptLineNumber } else { $BaseLineOffset + $inv.ScriptLineNumber - 1 }
        $colNum  = $inv.OffsetInLine
        $srcFile = if ($isExternalFile) { " ($(Split-Path $inv.ScriptName -Leaf))" } else { "" }

        if (-not $isExternalFile -and $lineNum -gt 0) {
            $Script:LastErrorLine = $lineNum
            $Script:LastErrorTab  = $Script:ExecSourceTab
        }

        [void]$sb.AppendLine("[Error - Line $lineNum, Col $colNum$srcFile] $msg")
        if (-not [string]::IsNullOrWhiteSpace($inv.Line)) {
            [void]$sb.AppendLine("  --> $($inv.Line.Trim())")
        }
    } else {
        [void]$sb.AppendLine("[Error] $msg")
    }

    if (-not [string]::IsNullOrWhiteSpace($Err.ScriptStackTrace)) {
        $stackLines = $Err.ScriptStackTrace -split "`r?`n"
        if ($stackLines.Count -gt 1) {
            [void]$sb.AppendLine("  Pile : $($stackLines -join ' <- ')")
        }
    }

    return $sb.ToString().TrimEnd()
}

function Set-ExecutionUiState {
    param([bool]$IsRunning)
    $BtnRunAll.IsEnabled  = -not $IsRunning
    $BtnRunAll.Opacity    = if ($IsRunning) { 0.4 } else { 1.0 }
    $BtnRunSel.IsEnabled  = -not $IsRunning
    $BtnRunSel.Opacity    = if ($IsRunning) { 0.4 } else { 1.0 }
    $BtnStopRun.IsEnabled = $IsRunning
    $BtnStopRun.Opacity   = if ($IsRunning) { 1.0 } else { 0.4 }
}

function Drain-RunspaceStreams {
    param($ps, [int]$MaxItems = 200)
    $msg = $null
    $count = 0
    while ($count -lt $MaxItems -and $Script:HostOutputQueue.TryDequeue([ref]$msg)) {
        $count++
        if ($null -ne $msg -and -not [string]::IsNullOrEmpty($msg.Text)) {
            Write-Console $msg.Text $msg.Color
            # Auto-copy Device Authentication code to clipboard when MSAL displays it
            if ($msg.Text -match '(?:microsoft\.com/device|devicelogin).*?\bcode\s+([A-Z0-9]{6,15})\b') {
                $devCode = $Matches[1]
                try {
                    [System.Windows.Clipboard]::SetText($devCode)
                    Write-Console "[MinISE] Authentication code copied to clipboard: $devCode" "#68D391"
                    $StatusText.Text = "Device Code copied: $devCode | Open https://login.microsoft.com/device"
                } catch {}
            }
        }
    }
    if ($null -ne $ps) {
        while ($Script:ActiveInfoIdx -lt $ps.Streams.Information.Count) {
            $rec = $ps.Streams.Information[$Script:ActiveInfoIdx]
            $Script:ActiveInfoIdx++
            # Skip PSHOST records (already written with color via MinIseUI.Write)
            if ($null -ne $rec -and ($rec.Tags -notcontains 'PSHOST') -and -not [string]::IsNullOrWhiteSpace($rec.ToString())) {
                Write-Console $rec.ToString() "#E2E8F0"
            }
        }
        while ($Script:ActiveWarnIdx -lt $ps.Streams.Warning.Count) {
            $wRec = $ps.Streams.Warning[$Script:ActiveWarnIdx]
            $Script:ActiveWarnIdx++
            if ($null -ne $wRec) {
                Write-Console "WARNING: $($wRec.Message)" "#FFFF00"
            }
        }
    }
}

# Pure WPF DispatcherTimer (no WinForms DoEvents re-entrancy)
function Step-ExecutionTimer {
    $ps    = $Script:ActivePowerShell
    $async = $Script:ActiveAsync
    if ($null -eq $ps -or $null -eq $async) {
        $Script:ExecTimer.Stop()
        Restore-ConsoleRedirection
        return
    }

    try {
        Drain-RunspaceStreams -ps $ps -MaxItems 200
    } catch {}

    $done = $false
    try { $done = [bool]$async.IsCompleted } catch { $done = $true }
    if (-not $done) {
        $curLine = $Script:CustomHost.MinUI.CurrentScriptLine
        if ($curLine -gt 0) {
            $curCode = $Script:CustomHost.MinUI.CurrentScriptLineText
            $StatusText.Text = if ([string]::IsNullOrWhiteSpace($curCode)) {
                "Running: Line $curLine (Stop = Ctrl+Break)"
            } else {
                "Running: Line $curLine | $curCode"
            }
        }
        return
    }

    $Script:ExecTimer.Stop()
    $hadError   = $false
    $wasStopped = $false

    try {
        $results = $ps.EndInvoke($async)
        Restore-ConsoleRedirection
        $Script:CustomHost.MinUI.FlushBuffer()
        Drain-RunspaceStreams -ps $ps -MaxItems 5000

        if ($null -ne $results -and @($results).Count -gt 0) {
            $nonEmpty = @()
            foreach ($item in $results) {
                if (-not [string]::IsNullOrEmpty([string]$item)) {
                    $nonEmpty += [string]$item
                }
            }
            if ($nonEmpty.Count -gt 0) {
                $joined = ($nonEmpty -join "`r`n").TrimEnd()
                if (-not [string]::IsNullOrEmpty($joined)) {
                    Write-Console $joined "#EEEDF0"
                }
            }
        }

        if ($ps.Streams.Error.Count -gt 0) {
            $hadError = $true
            $errLines = @()
            foreach ($errRec in $ps.Streams.Error) {
                $errLines += (Format-DetailedErrorRecord -Err $errRec -BaseLineOffset $Script:ExecStartLine)
            }
            Write-Console ($errLines -join "`r`n") "#FF4C4C"
        }
    }
    catch [System.Management.Automation.PipelineStoppedException] {
        $wasStopped = $true
        Write-Console "=== Command stopped by user ===" "#FFFF00"
    }
    catch {
        $hadError = $true
        $inner = $_.Exception.InnerException
        if ($null -ne $inner -and ($inner -is [System.Management.Automation.RuntimeException]) -and $null -ne $inner.ErrorRecord) {
            Write-Console (Format-DetailedErrorRecord -Err $inner.ErrorRecord -BaseLineOffset $Script:ExecStartLine) "#FF4C4C"
        } else {
            Write-Console ([string]$_.Exception.Message) "#FF4C4C"
        }
    }

    Restore-ConsoleRedirection
    if ($null -ne $Script:RunStopwatch) {
        $Script:RunStopwatch.Stop()
        $el = $Script:RunStopwatch.Elapsed
        if ($el.TotalHours -ge 1) {
            $tStr = $el.ToString("hh\:mm\:ss").PadLeft(5)
        } else {
            $tStr = $el.ToString("mm\:ss").PadLeft(5)
        }
        $Script:CurrentProcess.Refresh()
        $dRamMb  = ($Script:CurrentProcess.WorkingSet64 - $Script:RunStartRam) / 1MB
        $dRamStr = Format-FixedRamDelta -DeltaMb $dRamMb
        $dNetVal = [Math]::Max(0L, [MinIseMonitor]::GetTotalNetBytes() - $Script:RunStartNet)
        $dNetStr = Format-FixedNetDelta -DeltaBytes $dNetVal
        $cpuEndStr = ("{0:N1}" -f $Script:LastAppCpuPct).PadLeft(5)
        $tcpEndVal = [MinIseMonitor]::GetProcessTcpCount($PID)
        $tcpEndStr = ("$tcpEndVal").PadLeft(2)

        $endTag = "[OK  ]"
        $endFg  = "#9AE6B4"
        if ($hadError) {
            $endTag = "[Err ]"
            $endFg  = "#FEB2B2"
        } elseif ($wasStopped) {
            $endTag = "[Stop]"
            $endFg  = "#FBD38D"
        }

        $StatusScriptMetrics.Text = "Script $endTag : $tStr | CPU $cpuEndStr% | RAM $dRamStr | Net $dNetStr ($tcpEndStr TCP)"
        $StatusScriptMetrics.Foreground = $endFg
    }

    $Script:CustomHost.MinUI.ShowLinePrefix        = $false
    $Script:CustomHost.MinUI.CurrentScriptLine     = 0
    $Script:CustomHost.MinUI.CurrentScriptLineText = ""
    $Script:RunStopwatch     = $null
    $Script:ActivePowerShell = $null
    $Script:ActiveAsync      = $null
    try { $ps.Dispose() } catch {}
    Set-ExecutionUiState -IsRunning $false
    $StatusText.Text = "Ready | PS $($PSVersionTable.PSVersion)"
}

$Script:ExecTimer = New-Object System.Windows.Threading.DispatcherTimer
$Script:ExecTimer.Interval = [TimeSpan]::FromMilliseconds(45)
$Script:ExecTimer.Add_Tick({ Step-ExecutionTimer })

$BtnStopRun.Add_Click({
    if ($Script:ActivePowerShell) {
        $StatusText.Text = "Stopping command..."
        try { $Script:ActivePowerShell.Stop() } catch {}
    }
})

function Invoke-PowerShellCommand {
    param(
        [string]$Code,
        [int]$StartLine = 1,
        [System.Windows.Controls.TabItem]$SourceTab = $null,
        [string]$ScriptLabel = ""
    )
    if ([string]::IsNullOrWhiteSpace($Code)) { return }
    if ($Script:ActivePowerShell) {
        Write-Console "A command is already running. Click Stop first." "#FFFF00"
        return
    }

    if ($Code.Trim() -in @("cls", "clear", "Clear-Host")) {
        Clear-MinIseConsole
        return
    }

    try {
        # Ensure Runspace is healthy and open before starting execution
        if ($null -eq $Script:Runspace -or $Script:Runspace.RunspaceStateInfo.State -ne 'Opened') {
            if ($null -ne $Script:Runspace) {
                try { $Script:Runspace.Dispose() } catch {}
            }
            $Script:Runspace = New-PersistentRunspace
        }

        $isScriptRun = ($null -ne $SourceTab)
        $Script:CustomHost.MinUI.ShowLinePrefix        = $isScriptRun
        $Script:CustomHost.MinUI.LineOffset            = $StartLine - 1
        $Script:CustomHost.MinUI.CurrentScriptLine     = 0
        $Script:CustomHost.MinUI.CurrentScriptLineText = ""

        $StatusText.Text = "Running... (Stop = Ctrl+Break)"
        Set-ExecutionUiState -IsRunning $true

        if (-not [string]::IsNullOrWhiteSpace($ScriptLabel)) {
            Write-Console "PS7> [F5] Running script: $ScriptLabel" "#00FFFF"
        } else {
            Write-Console "PS7> $($Code.Trim())" "#00FFFF"
        }

        Enable-ConsoleRedirection

        $Script:CurrentProcess.Refresh()
        $Script:RunStopwatch  = [System.Diagnostics.Stopwatch]::StartNew()
        $Script:RunStartRam   = $Script:CurrentProcess.WorkingSet64
        $Script:RunStartCpu   = $Script:CurrentProcess.TotalProcessorTime
        $Script:RunStartNet   = [MinIseMonitor]::GetTotalNetBytes()
        $Script:ExecStartLine = $StartLine
        $Script:ExecSourceTab = $SourceTab

        $ps = [powershell]::Create()
        $targetRs = if ($Script:Runspace -is [array]) {
            $Script:Runspace | Where-Object { $_ -is [System.Management.Automation.Runspaces.Runspace] } | Select-Object -First 1
        } else {
            $Script:Runspace
        }
        $ps.Runspace = ([System.Management.Automation.Runspaces.Runspace]$targetRs)
        [void]$ps.AddScript($Code)
        [void]$ps.AddCommand("Out-String")

        $Script:ActiveInfoIdx    = 0
        $Script:ActiveWarnIdx    = 0
        $Script:ActivePowerShell = $ps
        Update-ResourceMetrics
        [void][MinISE.Win32Focus]::AllowSetForegroundWindow(-1)
        if ($Code -match '(?i)\b(Connect-ExchangeOnline|Connect-MgGraph|Connect-AzAccount|Connect-IPPSSession|Connect-MicrosoftTeams|Connect-PnPOnline)\b') {
            Write-Console "[Auth] Interactive sign-in window may open behind MinISE (bringing it to front; check taskbar or Alt+Tab if needed)." "#FBBF24"
            Start-AuthWindowWatcher
        }
        $Script:ActiveAsync      = $ps.BeginInvoke()
        $Script:ExecTimer.Start()
    }
    catch {
        Stop-AuthWindowWatcher
        Restore-ConsoleRedirection
        $Script:CustomHost.MinUI.ShowLinePrefix = $false
        $Script:RunStopwatch     = $null
        $Script:ActivePowerShell = $null
        $Script:ActiveAsync      = $null
        Set-ExecutionUiState -IsRunning $false
        $StatusText.Text = "Ready | PS $($PSVersionTable.PSVersion)"
        Write-Console "[Launch error] $($_.Exception.Message)" "#FF4C4C"
    }
}

function Show-SaveBeforeRunDialog {
    param([string]$FileName)
    $dlg = New-Object System.Windows.Window
    $dlg.Title = ("MinISE v$($Script:AppVersion) - Save before running") + " - " + [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
    $dlg.Width = 430
    $dlg.SizeToContent = [System.Windows.SizeToContent]::Height
    $dlg.WindowStartupLocation = [System.Windows.WindowStartupLocation]::CenterOwner
    $dlg.Owner = $Window
    $dlg.ResizeMode = [System.Windows.ResizeMode]::NoResize
    $dlg.Background = "#F8F9FA"

    $sp = New-Object System.Windows.Controls.StackPanel
    $sp.Margin = New-Object System.Windows.Thickness(18)

    $txt = New-Object System.Windows.Controls.TextBlock
    $txt.Text = "The script '$FileName' has been modified.`nDo you want to save it before running (F5)?"
    $txt.TextWrapping = "Wrap"
    $txt.FontSize = 12.5
    $txt.Foreground = "#1A202C"
    $txt.Margin = New-Object System.Windows.Thickness(0, 0, 0, 12)
    [void]$sp.Children.Add($txt)

    $chk = New-Object System.Windows.Controls.CheckBox
    $chk.Name = "ChkRememberSave"
    $chk.Content = "Remember my choice"
    $chk.FontSize = 12
    $chk.Foreground = "#2D3748"
    $chk.Margin = New-Object System.Windows.Thickness(0, 0, 0, 16)
    [void]$sp.Children.Add($chk)

    $btnPanel = New-Object System.Windows.Controls.StackPanel
    $btnPanel.Orientation = [System.Windows.Controls.Orientation]::Horizontal
    $btnPanel.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Right

    $script:__saveChoice   = "Cancel"
    $script:__rememberSave = $false

    $btnYes = New-Object System.Windows.Controls.Button
    $btnYes.Content = "Yes"
    $btnYes.Width = 85
    $btnYes.Padding = New-Object System.Windows.Thickness(6, 4, 6, 4)
    $btnYes.Margin = New-Object System.Windows.Thickness(0, 0, 8, 0)
    $btnYes.Background = "#1E293B"
    $btnYes.Foreground = "#FFFFFF"
    $btnYes.FontWeight = "SemiBold"
    $btnYes.IsDefault = $true
    $btnYes.Tag = @{ Window = $dlg; CheckBox = $chk }
    $btnYes.Add_Click({
        $script:__saveChoice   = "Yes"
        $script:__rememberSave = [bool]$this.Tag.CheckBox.IsChecked
        $this.Tag.Window.Close()
    })

    $btnNo = New-Object System.Windows.Controls.Button
    $btnNo.Content = "No"
    $btnNo.Width = 85
    $btnNo.Padding = New-Object System.Windows.Thickness(6, 4, 6, 4)
    $btnNo.Margin = New-Object System.Windows.Thickness(0, 0, 8, 0)
    $btnNo.Tag = @{ Window = $dlg; CheckBox = $chk }
    $btnNo.Add_Click({
        $script:__saveChoice   = "No"
        $script:__rememberSave = [bool]$this.Tag.CheckBox.IsChecked
        $this.Tag.Window.Close()
    })

    $btnCancel = New-Object System.Windows.Controls.Button
    $btnCancel.Content = "Cancel"
    $btnCancel.Width = 85
    $btnCancel.Padding = New-Object System.Windows.Thickness(6, 4, 6, 4)
    $btnCancel.IsCancel = $true
    $btnCancel.Tag = $dlg
    $btnCancel.Add_Click({
        $script:__saveChoice = "Cancel"
        $this.Tag.Close()
    })

    [void]$btnPanel.Children.Add($btnYes)
    [void]$btnPanel.Children.Add($btnNo)
    [void]$btnPanel.Children.Add($btnCancel)
    [void]$sp.Children.Add($btnPanel)

    $dlg.Content = $sp
    [void]$dlg.ShowDialog()

    if ($script:__rememberSave -and $script:__saveChoice -in @("Yes", "No")) {
        $Script:SaveBeforeRun = $script:__saveChoice
        Save-AppConfig
    }
    return $script:__saveChoice
}

function New-EditorContextMenu {
    $ctx = New-Object System.Windows.Controls.ContextMenu

    $miRunSel = New-Object System.Windows.Controls.MenuItem
    $miRunSel.Name = "MiRunSel"
    $miRunSel.Header = "Run selection (F8)"
    $miRunSel.FontWeight = "Bold"
    $miRunSel.Add_Click({ Invoke-EditorCode -SelectionOnly $true })

    $miUndo = New-Object System.Windows.Controls.MenuItem
    $miUndo.Name = "MiUndo"
    $miUndo.Header = "Undo (Ctrl+Z)"
    $miUndo.Add_Click({ [void]$this.Parent.PlacementTarget.Undo() })

    $miRedo = New-Object System.Windows.Controls.MenuItem
    $miRedo.Name = "MiRedo"
    $miRedo.Header = "Redo (Ctrl+Y)"
    $miRedo.Add_Click({ [void]$this.Parent.PlacementTarget.Redo() })

    $miCut = New-Object System.Windows.Controls.MenuItem
    $miCut.Name = "MiCut"
    $miCut.Header = "Cut (Ctrl+X)"
    $miCut.Add_Click({ $this.Parent.PlacementTarget.Cut() })

    $miCopy = New-Object System.Windows.Controls.MenuItem
    $miCopy.Name = "MiCopy"
    $miCopy.Header = "Copy (Ctrl+C)"
    $miCopy.Add_Click({ $this.Parent.PlacementTarget.Copy() })

    $miPaste = New-Object System.Windows.Controls.MenuItem
    $miPaste.Name = "MiPaste"
    $miPaste.Header = "Paste (Ctrl+V)"
    $miPaste.Add_Click({ $this.Parent.PlacementTarget.Paste() })

    $miFind = New-Object System.Windows.Controls.MenuItem
    $miFind.Header = "Find (Ctrl+F)"
    $miFind.Add_Click({ Show-FindPanel -WithReplace $false })

    $miReplace = New-Object System.Windows.Controls.MenuItem
    $miReplace.Header = "Replace (Ctrl+H)"
    $miReplace.Add_Click({ Show-FindPanel -WithReplace $true })

    $miSelectAll = New-Object System.Windows.Controls.MenuItem
    $miSelectAll.Header = "Select All (Ctrl+A)"
    $miSelectAll.Add_Click({
        $ed = $this.Parent.PlacementTarget
        $ed.SelectAll()
        if ($ed.LineCount -gt 0) { $ed.ScrollToLine($ed.LineCount) }
    })

    $miSaveAs = New-Object System.Windows.Controls.MenuItem
    $miSaveAs.Header = "Save As... (Ctrl+Shift+S)"
    $miSaveAs.Add_Click({ Save-CurrentTabAs })

    $ctx.Add_Opened({
        $ed = $this.PlacementTarget
        if (-not $ed) { return }
        $hasSel = ($ed.SelectionLength -gt 0)

        foreach ($item in $this.Items) {
            if ($item -is [System.Windows.Controls.MenuItem]) {
                switch ($item.Name) {
                    "MiUndo"   { $item.IsEnabled = $ed.CanUndo }
                    "MiRedo"   { $item.IsEnabled = $ed.CanRedo }
                    "MiCut"    { $item.IsEnabled = $hasSel }
                    "MiCopy"   { $item.IsEnabled = $hasSel }
                    "MiPaste"  { $item.IsEnabled = [System.Windows.Clipboard]::ContainsText() }
                    "MiRunSel" { $item.Header = if ($hasSel) { "Run selection (F8)" } else { "Run current line (F8)" } }
                }
            }
        }
    })

    [void]$ctx.Items.Add($miRunSel)
    [void]$ctx.Items.Add((New-Object System.Windows.Controls.Separator))
    [void]$ctx.Items.Add($miUndo)
    [void]$ctx.Items.Add($miRedo)
    [void]$ctx.Items.Add((New-Object System.Windows.Controls.Separator))
    [void]$ctx.Items.Add($miCut)
    [void]$ctx.Items.Add($miCopy)
    [void]$ctx.Items.Add($miPaste)
    [void]$ctx.Items.Add((New-Object System.Windows.Controls.Separator))
    [void]$ctx.Items.Add($miFind)
    [void]$ctx.Items.Add($miReplace)
    [void]$ctx.Items.Add((New-Object System.Windows.Controls.Separator))
    [void]$ctx.Items.Add($miSelectAll)
    [void]$ctx.Items.Add((New-Object System.Windows.Controls.Separator))
    [void]$ctx.Items.Add($miSaveAs)

    return $ctx
}

function Save-Tab {
    param([System.Windows.Controls.TabItem]$Tab, [bool]$SaveAs = $false)
    if (-not $Tab) { return $false }

    $editor = [ICSharpCode.AvalonEdit.TextEditor]$Tab.Content
    $path = $editor.Tag
    $baseTitle = (Get-TabTitle -Tab $Tab).TrimEnd('*')

    if (-not $SaveAs -and -not [string]::IsNullOrEmpty($path)) {
        $prot = Test-FileProtectionState -Path $path -ForceRefresh
        if (-not $prot.Writable) {
            Update-TabProtectionState -Tab $Tab -State $prot
            $StatusText.Text = "READ-ONLY | $($prot.ReadOnlyReason) | Use Save As (Ctrl+Shift+S)"
            $res = [System.Windows.MessageBox]::Show(
                "This file is read-only ($($prot.ReadOnlyReason)):`n$path`n`nCannot overwrite it. Do you want to use 'Save As' instead?",
                "MinISE v$($Script:AppVersion) - Read-only file",
                [System.Windows.MessageBoxButton]::YesNo,
                [System.Windows.MessageBoxImage]::Warning
            )
            if ($res -eq [System.Windows.MessageBoxResult]::Yes) {
                return (Save-Tab -Tab $Tab -SaveAs $true)
            }
            return $false
        }
        if ($prot.IsSigned) {
            $sigMsg = if ($prot.SignatureStatus -eq 'Valid') {
                "This script is Authenticode-signed (Valid - $($prot.Signer)).`nSaving changes will invalidate the signature.`n`nDo you still want to save?"
            } else {
                "This script contains an Authenticode signature block ($($prot.SignatureStatus)).`nSaving changes will invalidate or modify it.`n`nDo you still want to save?"
            }
            $sigRes = [System.Windows.MessageBox]::Show(
                $sigMsg,
                "MinISE v$($Script:AppVersion) - Signed script",
                [System.Windows.MessageBoxButton]::YesNo,
                [System.Windows.MessageBoxImage]::Warning
            )
            if ($sigRes -ne [System.Windows.MessageBoxResult]::Yes) {
                return $false
            }
        }
    }

    if ($SaveAs -or [string]::IsNullOrEmpty($path)) {
        $dlg = New-Object System.Windows.Forms.SaveFileDialog
        $dlg.Filter = "PowerShell Scripts (*.ps1)|*.ps1|PowerShell Modules (*.psm1;*.psd1)|*.psm1;*.psd1|Python Scripts (*.py)|*.py|HTML Files (*.html;*.htm)|*.html;*.htm|PHP Files (*.php)|*.php|Text Files (*.txt)|*.txt|All files (*.*)|*.*"
        $curExt = if (-not [string]::IsNullOrEmpty($path)) { [System.IO.Path]::GetExtension($path).ToLowerInvariant() } else { ".ps1" }
        $dlg.FilterIndex = switch ($curExt) {
            ".ps1"                      { 1 }
            { $_ -in ".psm1", ".psd1" } { 2 }
            ".py"                       { 3 }
            { $_ -in ".html", ".htm" }  { 4 }
            ".php"                      { 5 }
            ".txt"                      { 6 }
            default                     { 7 }
        }
        if (-not [string]::IsNullOrEmpty($path)) {
            $dlg.InitialDirectory = Split-Path $path -Parent
            $dlg.FileName = Split-Path $path -Leaf
        } else {
            $dlg.FileName = $baseTitle
        }
        if ($dlg.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return $false }
        $path = $dlg.FileName
    }

    try {
        $saveExt = [System.IO.Path]::GetExtension($path).ToLowerInvariant()
        $saveEnc = if ($saveExt -in @(".php", ".py", ".html", ".htm", ".css", ".js", ".json", ".xml", ".md")) { "utf8NoBOM" } else { "UTF8BOM" }
        Set-Content -LiteralPath $path -Value $editor.Text -Encoding $saveEnc -ErrorAction Stop
    }
    catch {
        Update-TabProtectionState -Tab $Tab -ForceRefresh
        $StatusText.Text = "Save failed: $($_.Exception.Message)"
        [void][System.Windows.MessageBox]::Show(
            "Unable to save '$path':`n$($_.Exception.Message)`n`nUse 'Save As' to save to another location.",
            "MinISE v$($Script:AppVersion) - Save error",
            [System.Windows.MessageBoxButton]::OK,
            [System.Windows.MessageBoxImage]::Error
        )
        return $false
    }

    $editor.Tag = $path
    $Tab.ToolTip = $path
    $editor.IsModified = $false
    Set-TabTitle -Tab $Tab -Title (Split-Path $path -Leaf)
    Add-RecentFile -Path $path
    $StatusText.Text = "Saved: $path"
    Update-TabProtectionState -Tab $Tab -ForceRefresh
    return $true
}

function Save-CurrentTab {
    [void](Save-Tab -Tab $Tabs.SelectedItem -SaveAs $false)
}

function Save-CurrentTabAs {
    [void](Save-Tab -Tab $Tabs.SelectedItem -SaveAs $true)
}

function Close-TabWithPrompt {
    param([System.Windows.Controls.TabItem]$Tab)
    if (-not $Tab) { return $true }

    $editor = [ICSharpCode.AvalonEdit.TextEditor]$Tab.Content
    if ($editor.IsModified) {
        $Tabs.SelectedItem = $Tab
        $cleanName = (Get-TabTitle -Tab $Tab).TrimEnd('*')
        $res = [System.Windows.MessageBox]::Show(
            "The file '$cleanName' has been modified.`nDo you want to save changes before closing?",
            "MinISE v$($Script:AppVersion)",
            [System.Windows.MessageBoxButton]::YesNoCancel,
            [System.Windows.MessageBoxImage]::Question
        )
        if ($res -eq [System.Windows.MessageBoxResult]::Yes) {
            if (-not (Save-Tab -Tab $Tab -SaveAs $false)) { return $false }
        }
        elseif ($res -eq [System.Windows.MessageBoxResult]::Cancel) {
            return $false
        }
    }

    if ($Script:SyntaxRenderers.ContainsKey($editor)) {
        [void]$Script:SyntaxRenderers.Remove($editor)
    }
    [void]$Tabs.Items.Remove($Tab)
    Update-UndoRedoState
    return $true
}

# Real-time PowerShell syntax checker (ISE-style red squiggly underline + hover tooltip)
$Script:SyntaxRenderers = @{}
$Script:LastHoverError  = $null

function Update-EditorSyntaxErrors {
    param([ICSharpCode.AvalonEdit.TextEditor]$Editor)
    if ($null -eq $Editor) { return }
    $renderer = $Script:SyntaxRenderers[$Editor]
    if ($null -eq $renderer) { return }

    # Cache default PowerShell syntax highlighting on first pass
    if ($null -eq $Script:PsSyntaxHighlighting -and $null -ne $Editor.SyntaxHighlighting) {
        $Script:PsSyntaxHighlighting = $Editor.SyntaxHighlighting
    }

    # Retrieve the file path associated with the tab (Tag or ToolTip)
    $filePath = $null
    $tab = $Tabs.Items | Where-Object { $_.Content -eq $Editor } | Select-Object -First 1
    foreach ($candidate in @($Editor.Tag, $(if ($tab) { $tab.Tag }), $(if ($tab) { $tab.ToolTip }))) {
        if ($candidate -is [string] -and -not [string]::IsNullOrWhiteSpace($candidate)) {
            $filePath = $candidate; break
        } elseif ($null -ne $candidate -and $candidate.PSObject.Properties['FilePath'] -and $candidate.FilePath) {
            $filePath = [string]$candidate.FilePath; break
        } elseif ($null -ne $candidate -and $candidate.PSObject.Properties['Path'] -and $candidate.Path) {
            $filePath = [string]$candidate.Path; break
        }
    }

    # Disable syntax highlighting and underlines only for an actual non-PowerShell file on disk
    $isPsFile = $true
    if (-not [string]::IsNullOrWhiteSpace($filePath)) {
        $cleanPath = $filePath.Trim().TrimEnd('*').Trim()
        if ($cleanPath -match '^[A-Za-z]:\\|^\\\\') {
            $ext = [System.IO.Path]::GetExtension($cleanPath).ToLowerInvariant()
            if ($ext -and $ext -notin @('.ps1', '.psm1', '.psd1', '.ps1xml', '.pssc')) {
                $isPsFile = $false
            }
        }
    }
    if (-not $isPsFile) {
        if ($ext -eq '.py') {
            if ($null -eq $Script:PySyntaxHighlighting) {
                $pyXshd = '<SyntaxDefinition name="Python" xmlns="http://icsharpcode.net/sharpdevelop/syntaxdefinition/2008"><Color name="Comment" foreground="#008000" fontStyle="italic" /><Color name="String" foreground="#A31515" /><Color name="Keyword" foreground="#0000FF" fontWeight="bold" /><Color name="BuiltIn" foreground="#2B91AF" /><Color name="Number" foreground="#098658" /><Color name="Decorator" foreground="#808000" /><RuleSet><Span color="Comment" begin="#" /><Span color="String" multiline="true" begin="&quot;&quot;&quot;" end="&quot;&quot;&quot;" /><Span color="String" multiline="true" begin="&#39;&#39;&#39;" end="&#39;&#39;&#39;" /><Span color="String" begin="&quot;" end="&quot;"><RuleSet><Span begin="\\" end="." /></RuleSet></Span><Span color="String" begin="&#39;" end="&#39;"><RuleSet><Span begin="\\" end="." /></RuleSet></Span><Rule color="Decorator">@[A-Za-z_][A-Za-z0-9_\.]*</Rule><Keywords color="Keyword"><Word>False</Word><Word>None</Word><Word>True</Word><Word>and</Word><Word>as</Word><Word>assert</Word><Word>async</Word><Word>await</Word><Word>break</Word><Word>class</Word><Word>continue</Word><Word>def</Word><Word>del</Word><Word>elif</Word><Word>else</Word><Word>except</Word><Word>finally</Word><Word>for</Word><Word>from</Word><Word>global</Word><Word>if</Word><Word>import</Word><Word>in</Word><Word>is</Word><Word>lambda</Word><Word>nonlocal</Word><Word>not</Word><Word>or</Word><Word>pass</Word><Word>raise</Word><Word>return</Word><Word>try</Word><Word>while</Word><Word>with</Word><Word>yield</Word><Word>match</Word><Word>case</Word></Keywords><Keywords color="BuiltIn"><Word>print</Word><Word>len</Word><Word>range</Word><Word>str</Word><Word>int</Word><Word>float</Word><Word>list</Word><Word>dict</Word><Word>set</Word><Word>tuple</Word><Word>bool</Word><Word>open</Word><Word>type</Word><Word>isinstance</Word><Word>enumerate</Word><Word>zip</Word><Word>map</Word><Word>filter</Word><Word>sum</Word><Word>min</Word><Word>max</Word><Word>abs</Word><Word>round</Word><Word>sorted</Word><Word>input</Word><Word>self</Word><Word>super</Word><Word>Exception</Word></Keywords><Rule color="Number">\b0[xX][0-9a-fA-F]+\b|\b\d+(\.\d+)?([eE][+-]?\d+)?\b</Rule></RuleSet></SyntaxDefinition>'
                $xr = [System.Xml.XmlReader]::Create([System.IO.StringReader]::new($pyXshd))
                try {
                    $Script:PySyntaxHighlighting = [ICSharpCode.AvalonEdit.Highlighting.Xshd.HighlightingLoader]::Load($xr, [ICSharpCode.AvalonEdit.Highlighting.HighlightingManager]::Instance)
                } finally { $xr.Dispose() }
            }
            $Editor.SyntaxHighlighting = $Script:PySyntaxHighlighting
            foreach ($br in $Editor.TextArea.TextView.BackgroundRenderers) { if ($br.GetType().Name -eq "MinIsePyIndentGuideRenderer") { $br.Enabled = $true } }; $Editor.TextArea.TextView.InvalidateLayer([ICSharpCode.AvalonEdit.Rendering.KnownLayer]::Background)
            $Editor.Options.ShowSpaces = $true
            $Editor.Options.ShowTabs = $true
        } elseif ($ext -in @(".html", ".htm", ".php", ".css", ".js", ".json", ".xml", ".md")) {
            $Editor.SyntaxHighlighting = [ICSharpCode.AvalonEdit.Highlighting.HighlightingManager]::Instance.GetDefinitionByExtension($ext)
            foreach ($br in $Editor.TextArea.TextView.BackgroundRenderers) { if ($br.GetType().Name -eq "MinIsePyIndentGuideRenderer") { $br.Enabled = $false } }; $Editor.TextArea.TextView.InvalidateLayer([ICSharpCode.AvalonEdit.Rendering.KnownLayer]::Background)
            $Editor.Options.ShowSpaces = $false
            $Editor.Options.ShowTabs = $false
        } else {
            $Editor.SyntaxHighlighting = $null
            foreach ($br in $Editor.TextArea.TextView.BackgroundRenderers) { if ($br.GetType().Name -eq "MinIsePyIndentGuideRenderer") { $br.Enabled = $false } }; $Editor.TextArea.TextView.InvalidateLayer([ICSharpCode.AvalonEdit.Rendering.KnownLayer]::Background)
            $Editor.Options.ShowSpaces = $false
            $Editor.Options.ShowTabs = $false
        }
        $renderer.SetErrors([MinIseSyntaxError[]]@())
        $Editor.TextArea.TextView.InvalidateLayer([ICSharpCode.AvalonEdit.Rendering.KnownLayer]::Selection)
        if ($StatusText.Text -like "Syntax:*" -or $StatusText.Text -like "Syntaxe :*") {
            $StatusText.Text = "Ready | PS $($PSVersionTable.PSVersion)"
        }
        return
    } elseif ($null -ne $Script:PsSyntaxHighlighting -and $Editor.SyntaxHighlighting -ne $Script:PsSyntaxHighlighting) {
        $Editor.SyntaxHighlighting = $Script:PsSyntaxHighlighting
foreach ($br in $Editor.TextArea.TextView.BackgroundRenderers) { if ($br.GetType().Name -eq "MinIsePyIndentGuideRenderer") { $br.Enabled = $false } }; $Editor.TextArea.TextView.InvalidateLayer([ICSharpCode.AvalonEdit.Rendering.KnownLayer]::Background)
        $Editor.Options.ShowSpaces = $false
        $Editor.Options.ShowTabs = $false
    }

    try {
        $text = $Editor.Text
        $tokens = $null
        $parseErrors = $null
        [void][System.Management.Automation.Language.Parser]::ParseInput($text, [ref]$tokens, [ref]$parseErrors)

        $list = [System.Collections.Generic.List[MinIseSyntaxError]]::new()
        $docLen = $text.Length

        foreach ($pe in $parseErrors) {
            $start = [Math]::Max(0, [Math]::Min($pe.Extent.StartOffset, $docLen))
            $end   = [Math]::Max($start, [Math]::Min($pe.Extent.EndOffset, $docLen))
            $len   = $end - $start

            # Highlight last character when error reaches EOF (e.g., missing closing '}')
            if ($len -eq 0 -and $docLen -gt 0) {
                $start = [Math]::Max(0, $start - 1)
                $len   = 1
            }

            $msg = "Line $($pe.Extent.StartLineNumber): $($pe.Message)"
            $list.Add([MinIseSyntaxError]::new($start, $len, $msg))
        }

        $renderer.SetErrors([MinIseSyntaxError[]]$list.ToArray())
        $Editor.TextArea.TextView.InvalidateLayer([ICSharpCode.AvalonEdit.Rendering.KnownLayer]::Selection)

        if ($list.Count -gt 0) {
            $StatusText.Text = "Syntax: $($list.Count) error(s) | $($list[0].Message)"
        } elseif ($StatusText.Text -like "Syntaxe :*") {
            $StatusText.Text = "Ready | PS $($PSVersionTable.PSVersion)"
        }
    } catch {}
}

$Script:SyntaxTimer = New-Object System.Windows.Threading.DispatcherTimer
$Script:SyntaxTimer.Interval = [TimeSpan]::FromMilliseconds(400)
$Script:SyntaxTimer.Add_Tick({
    $Script:SyntaxTimer.Stop()
    if ($Tabs.SelectedItem -and $Tabs.SelectedItem.Content -is [ICSharpCode.AvalonEdit.TextEditor]) {
        Update-EditorSyntaxErrors -Editor $Tabs.SelectedItem.Content
    }
})

function Add-EditorTab {
    param([string]$Title = "", [string]$Content = "", [string]$FilePath = "", [bool]$MarkModified = $false)

    if ([string]::IsNullOrEmpty($Title)) {
        $count = $Tabs.Items.Count + 1
        $Title = "Untitled$count.ps1"
    }

    $editor = New-Object ICSharpCode.AvalonEdit.TextEditor
    $editor.Text = $Content
    $editor.FontFamily = "Consolas"
    $editor.FontSize = $Script:CurrentEditorFontSize
    $editor.ShowLineNumbers = $true
    $editor.LineNumbersForeground = [System.Windows.Media.Brushes]::Gray
    $editor.Background = [System.Windows.Media.Brushes]::White
    $editor.Foreground = [System.Windows.Media.Brushes]::Black
    $editor.SyntaxHighlighting = $PsHighlighting
    $editor.Options.IndentationSize = 4
    $editor.Options.ConvertTabsToSpaces = $true
    if (-not ('MinIsePyIndentGuideRenderer' -as [type])) {
        $guideCs = @"
using System;
using System.Windows;
using System.Windows.Media;
using ICSharpCode.AvalonEdit.Rendering;

public class MinIsePyIndentGuideRenderer : IBackgroundRenderer
{
    public bool Enabled { get; set; }
    private static readonly Pen GuidePen;

    static MinIsePyIndentGuideRenderer()
    {
        var brush = new SolidColorBrush(Color.FromArgb(75, 130, 130, 130));
        brush.Freeze();
        GuidePen = new Pen(brush, 1.0);
        GuidePen.Freeze();
    }

    public KnownLayer Layer { get { return KnownLayer.Background; } }

    public void Draw(TextView textView, DrawingContext drawingContext)
    {
        if (!Enabled || !textView.VisualLinesValid || textView.Document == null) return;
        double spaceWidth = textView.WideSpaceWidth;
        if (spaceWidth <= 0) return;

        foreach (VisualLine vl in textView.VisualLines)
        {
            if (vl.FirstDocumentLine == null) continue;
            string lineText = textView.Document.GetText(vl.FirstDocumentLine.Offset, vl.FirstDocumentLine.Length);
            int spaces = 0;
            for (int i = 0; i < lineText.Length; i++)
            {
                if (lineText[i] == ' ') spaces++;
                else if (lineText[i] == '\t') spaces += 4;
                else break;
            }
            if (spaces < 4) continue;

            double yTop = vl.VisualTop - textView.VerticalOffset;
            double yBot = yTop + vl.Height;
            for (int col = 4; col <= spaces; col += 4)
            {
                double x = Math.Floor(col * spaceWidth - textView.HorizontalOffset) + 0.5;
                if (x > 0)
                {
                    drawingContext.DrawLine(GuidePen, new Point(x, yTop), new Point(x, yBot));
                }
            }
        }
    }
}
"@
        Add-Type -TypeDefinition $guideCs -IgnoreWarnings -WarningAction SilentlyContinue -ReferencedAssemblies @(
            [ICSharpCode.AvalonEdit.TextEditor].Assembly.Location,
            [System.Windows.Media.DrawingContext].Assembly.Location,
            [System.Windows.Point].Assembly.Location,
            [System.Windows.UIElement].Assembly.Location
        )
    }
    $editor.TextArea.TextView.BackgroundRenderers.Add((New-Object 'MinIsePyIndentGuideRenderer'))
    $editor.Options.IndentationSize = 4

    # PythonAutoIndent: auto-indent (+4 spaces after ':') on Enter for .py files
    $editor.TextArea.Add_PreviewKeyDown({
        param($sender, $e)
        if ($e.Key -ne [System.Windows.Input.Key]::Return -or $e.KeyboardDevice.Modifiers -ne [System.Windows.Input.ModifierKeys]::None) { return }
        $ed = $sender.TextView.Services.GetService([ICSharpCode.AvalonEdit.TextEditor])
        if ($null -eq $ed) { return }
        if ($null -eq $Script:PySyntaxHighlighting -or $ed.SyntaxHighlighting -ne $Script:PySyntaxHighlighting) { return }

        $doc = $ed.Document
        $offset = $ed.CaretOffset
        $line = $doc.GetLineByOffset($offset)
        $beforeCaret = $doc.GetText($line.Offset, $offset - $line.Offset)
        $indent = if ($beforeCaret -match '^([ \t]*)') { $matches[1] } else { '' }
        $codePart = ($beforeCaret -replace '#.*$', '').TrimEnd()
        if ($codePart.EndsWith(':')) {
            $indent += '    '
        }

        $nlStr = if ($doc.Text.Contains("`r`n")) { "`r`n" } else { "`n" }
        if ($ed.SelectionLength -gt 0) {
            $doc.Replace($ed.SelectionStart, $ed.SelectionLength, $nlStr + $indent)
        } else {
            $doc.Insert($offset, $nlStr + $indent)
        }
        $e.Handled = $true
    })
    $editor.Options.HighlightCurrentLine = $true
    $editor.Tag = $FilePath
    $editor.IsModified = $MarkModified
    $editor.ContextMenu = New-EditorContextMenu

    $syntaxRenderer = New-Object MinIseSyntaxErrorRenderer
    $editor.TextArea.TextView.BackgroundRenderers.Add($syntaxRenderer)
    $Script:SyntaxRenderers[$editor] = $syntaxRenderer

    $editor.Add_MouseHover({
        param($sender, $e)
        try {
            $pos = $sender.GetPositionFromPoint($e.GetPosition($sender))
            $errMsg = $null
            if ($null -ne $pos -and $pos.Line -ge 1 -and $pos.Line -le $sender.Document.LineCount) {
                $offset = $sender.Document.GetOffset($pos.Line, $pos.Column)
                $r = $Script:SyntaxRenderers[$sender]
                if ($null -ne $r) {
                    $errMsg = $r.GetErrorAtOffset($offset)
                }
            }
            if ($errMsg -ne $Script:LastHoverError) {
                $Script:LastHoverError = $errMsg
                $sender.ToolTip = $errMsg
                if (-not [string]::IsNullOrEmpty($errMsg)) {
                    $StatusText.Text = "Syntax: $errMsg"
                }
            }
        } catch {}
    })

    $editor.Add_MouseHoverStopped({
        param($sender, $e)
        if ($null -ne $Script:LastHoverError) {
            $Script:LastHoverError = $null
            $sender.ToolTip = $null
        }
    })

    $editor.Add_PreviewMouseWheel({
        param($sender, $e)
        if (([System.Windows.Input.Keyboard]::Modifiers -band [System.Windows.Input.ModifierKeys]::Control) -ne 0) {
            $step = if ($e.Delta -gt 0) { 1.0 } else { -1.0 }
            Set-EditorZoom -NewSize ($Script:CurrentEditorFontSize + $step)
            $e.Handled = $true
        }
    })

    $tab = New-Object System.Windows.Controls.TabItem
    $displayTitle = if ($MarkModified) { "$Title*" } else { $Title }
    $tab.Tag = $displayTitle
    $tab.ToolTip = if ($FilePath) { $FilePath } else { $Title }
    $tab.Content = $editor

    $headerPanel = New-Object System.Windows.Controls.StackPanel
    $headerPanel.Orientation = [System.Windows.Controls.Orientation]::Horizontal

    $titleBlock = New-Object System.Windows.Controls.TextBlock
    $titleBlock.Text = $displayTitle
    $titleBlock.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
    $titleBlock.Margin = New-Object System.Windows.Thickness(0, 0, 6, 0)

    $closeBtn = New-Object System.Windows.Controls.Button
    $closeBtn.Content = "x"
    $closeBtn.FontWeight = "Bold"
    $closeBtn.FontSize = 11
    $closeBtn.Padding = New-Object System.Windows.Thickness(4, 0, 4, 1)
    $closeBtn.Background = [System.Windows.Media.Brushes]::Transparent
    $closeBtn.BorderThickness = New-Object System.Windows.Thickness(0)
    $closeBtn.Foreground = [System.Windows.Media.Brushes]::DimGray
    $closeBtn.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
    $closeBtn.ToolTip = "Close tab (Ctrl+W)"
    $closeBtn.Tag = $tab
    $closeBtn.Add_Click({
        param($s, $e)
        $e.Handled = $true
        [void](Close-TabWithPrompt -Tab $s.Tag)
    })

    [void]$headerPanel.Children.Add($titleBlock)
    [void]$headerPanel.Children.Add($closeBtn)
    $tab.Header = $headerPanel

    $editor.Add_TextChanged({
        $ed = $this
        foreach ($t in $Tabs.Items) {
            if ($t.Content -eq $ed) {
                $ed.IsModified = $true
                $cur = Get-TabTitle -Tab $t
                if (-not $cur.EndsWith("*")) {
                    Set-TabTitle -Tab $t -Title "$cur*"
                }
                break
            }
        }
        Update-UndoRedoState
        $Script:SyntaxTimer.Stop()
        $Script:SyntaxTimer.Start()
    })

    $editor.Add_PreviewKeyDown({
        param($sender, $e)
        $ctrl = ([System.Windows.Input.Keyboard]::Modifiers -band [System.Windows.Input.ModifierKeys]::Control) -ne 0
        $shift = ([System.Windows.Input.Keyboard]::Modifiers -band [System.Windows.Input.ModifierKeys]::Shift) -ne 0

        if ($ctrl -and $shift -and $e.Key -eq [System.Windows.Input.Key]::A) {
            Show-ScriptAnalysisDialog
            $e.Handled = $true
        }
        elseif ($ctrl -and -not $shift -and $e.Key -eq [System.Windows.Input.Key]::A) {
            $sender.SelectAll()
            if ($sender.LineCount -gt 0) {
                $sender.ScrollToLine($sender.LineCount)
            }
            $e.Handled = $true
        }
        elseif ($ctrl -and $e.Key -eq [System.Windows.Input.Key]::Space) {
            Show-EditorCompletion -Editor $sender
            $e.Handled = $true
        }
        elseif ($e.Key -eq [System.Windows.Input.Key]::F5) {
            Invoke-EditorCode -SelectionOnly $false
            $e.Handled = $true
        }
        elseif ($e.Key -eq [System.Windows.Input.Key]::F8) {
            Invoke-EditorCode -SelectionOnly $true
            $e.Handled = $true
        }
        elseif ($e.Key -eq [System.Windows.Input.Key]::F3) {
            [void](Invoke-FindText -Backward $shift)
            $e.Handled = $true
        }
        elseif ($ctrl -and $shift -and $e.Key -eq [System.Windows.Input.Key]::S) {
            Save-CurrentTabAs
            $e.Handled = $true
        }
        elseif ($ctrl -and $e.Key -eq [System.Windows.Input.Key]::S) {
            Save-CurrentTab
            $e.Handled = $true
        }
        elseif ($ctrl -and $e.Key -eq [System.Windows.Input.Key]::N) {
            Add-EditorTab
            $e.Handled = $true
        }
        elseif ($ctrl -and $e.Key -eq [System.Windows.Input.Key]::W) {
            [void](Close-TabWithPrompt -Tab $Tabs.SelectedItem)
            $e.Handled = $true
        }
        elseif ($ctrl -and $e.Key -eq [System.Windows.Input.Key]::F) {
            Show-FindPanel -WithReplace $false
            $e.Handled = $true
        }
        elseif ($ctrl -and $e.Key -eq [System.Windows.Input.Key]::H) {
            Show-FindPanel -WithReplace $true
            $e.Handled = $true
        }
    })

    [void]$Tabs.Items.Add($tab)
    $Tabs.SelectedItem = $tab
    [void]$editor.Focus()
    Update-UndoRedoState
    Update-EditorSyntaxErrors -Editor $editor
}

function Invoke-EditorCode {
    param([bool]$SelectionOnly)

    try {
        $currentTab = $Tabs.SelectedItem
        if (-not $currentTab) { return }
        $editor = [ICSharpCode.AvalonEdit.TextEditor]$currentTab.Content

        if ($SelectionOnly) {
            if ($editor.SelectionLength -gt 0) {
                $code = $editor.SelectedText
                $startLine = $editor.Document.GetLineByOffset($editor.SelectionStart).LineNumber
            } else {
                $line = $editor.Document.GetLineByOffset($editor.CaretOffset)
                $code = $editor.Document.GetText($line.Offset, $line.Length)
                $startLine = $line.LineNumber
            }
            $tabName = (Get-TabTitle -Tab $currentTab).TrimEnd('*')
            $pyPath = $null
            foreach ($cand in @($editor.Tag, $currentTab.Tag, $currentTab.ToolTip)) {
                if ($cand -is [string] -and -not [string]::IsNullOrWhiteSpace($cand)) { $pyPath = $cand; break }
                elseif ($null -ne $cand -and $cand.PSObject.Properties['FilePath'] -and $cand.FilePath) { $pyPath = [string]$cand.FilePath; break }
                elseif ($null -ne $cand -and $cand.PSObject.Properties['Path'] -and $cand.Path) { $pyPath = [string]$cand.Path; break }
            }
            $isPy = ($tabName -like '*.py') -or ($pyPath -and [System.IO.Path]::GetExtension($pyPath.Trim().TrimEnd('*')).ToLowerInvariant() -eq '.py')
            $f8Ext = ''
            if ($pyPath) {
                $f8CleanPath = $pyPath.Trim().TrimEnd('*').Trim()
                if ($f8CleanPath -match '^[A-Za-z]:\\|^\\\\') {
                    $f8Ext = [System.IO.Path]::GetExtension($f8CleanPath).ToLowerInvariant()
                }
            }
            if (-not $f8Ext -and $tabName) {
                $f8Ext = [System.IO.Path]::GetExtension($tabName).ToLowerInvariant()
            }
            $nonPsRunExts = @('.php', '.css', '.js', '.json', '.xml', '.md', '.txt')

            if ($f8Ext -in @('.html', '.htm')) {
                Write-Console "[HTML] F8 is disabled for HTML files ($tabName). Press F5 to open in the default browser." "#FFD166"
            } elseif ($f8Ext -in $nonPsRunExts) {
                Write-Console "[Run] Execution blocked: '$tabName' ($f8Ext) is not a PowerShell script." "#FFD166"
            } elseif ($isPy) {
                $lines = $code -split "\r?\n"
                $minIndent = ($lines | Where-Object { $_ -match '\S' } | ForEach-Object { if ($_ -match '^([ \t]+)') { $matches[1].Length } else { 0 } } | Measure-Object -Minimum).Minimum
                if ($minIndent -gt 0) {
                    $code = ($lines | ForEach-Object { if ($_.Length -ge $minIndent) { $_.Substring($minIndent) } else { $_ } }) -join "`n"
                }
                $tmpPy = Join-Path ([System.IO.Path]::GetTempPath()) ("MinISE_sel_" + [guid]::NewGuid().ToString('N') + ".py")
                [System.IO.File]::WriteAllText($tmpPy, $code, [System.Text.UTF8Encoding]::new($false))
                $esc = $tmpPy.Replace("'", "''")
                $pyCmd = "`$py = Get-Command py, python, python3 -ErrorAction SilentlyContinue | Where-Object { `$_.Source -notlike '*\WindowsApps\*' } | Select-Object -First 1; try { if (-not `$py) { Write-Error 'Python not found in PATH.' } else { `$env:PYTHONIOENCODING='utf-8'; `$env:PYTHONUTF8='1'; [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new(`$false); & `$py.Source -u '$esc' } } finally { Remove-Item -LiteralPath '$esc' -Force -ErrorAction SilentlyContinue }"
                Invoke-PowerShellCommand -Code $pyCmd -StartLine 1 -SourceTab $currentTab
            } else {
                Invoke-PowerShellCommand -Code $code -StartLine $startLine -SourceTab $currentTab
            }
        } else {
            # Block PowerShell execution for non-runnable files (PHP, web assets, docs, text)
            $preTabName = (Get-TabTitle -Tab $currentTab).TrimEnd('*')
            $prePath = $null
            foreach ($cand in @($editor.Tag, $currentTab.Tag, $currentTab.ToolTip)) {
                if ($cand -is [string] -and -not [string]::IsNullOrWhiteSpace($cand)) { $prePath = $cand.Trim().TrimEnd('*').Trim(); break }
                elseif ($null -ne $cand -and $cand.PSObject.Properties['FilePath'] -and $cand.FilePath) { $prePath = ([string]$cand.FilePath).Trim().TrimEnd('*').Trim(); break }
                elseif ($null -ne $cand -and $cand.PSObject.Properties['Path'] -and $cand.Path) { $prePath = ([string]$cand.Path).Trim().TrimEnd('*').Trim(); break }
            }
            $preExt = if ($prePath -and ($prePath -match '^[A-Za-z]:\\|^\\\\')) { [System.IO.Path]::GetExtension($prePath).ToLowerInvariant() } else { '' }
            if (-not $preExt -and $preTabName) { $preExt = [System.IO.Path]::GetExtension($preTabName).ToLowerInvariant() }
            if ($preExt -in @('.php', '.css', '.js', '.json', '.xml', '.md', '.txt')) {
                Write-Console "[Run] Execution blocked: '$preTabName' ($preExt) is not a PowerShell script." "#FFD166"
                return
            }

            # Propose saving modified script on Run (F5) according to user preference
            if ($editor.IsModified) {
                $cleanName = (Get-TabTitle -Tab $currentTab).TrimEnd('*')
                if ($Script:SaveBeforeRun -eq "Yes") {
                    if (-not (Save-Tab -Tab $currentTab -SaveAs $false)) { return }
                }
                elseif ($Script:SaveBeforeRun -eq "Ask") {
                    $choice = Show-SaveBeforeRunDialog -FileName $cleanName
                    if ($choice -eq "Cancel") { return }
                    if ($choice -eq "Yes") {
                        if (-not (Save-Tab -Tab $currentTab -SaveAs $false)) { return }
                    }
                }
            }
            $code = $editor.Text
            $startLine = 1
            $tabName = (Get-TabTitle -Tab $currentTab).TrimEnd('*')

            # Detect Python file (.py) -> run via python/py inside the MinISE console
            $pyPath = $null
            foreach ($cand in @($editor.Tag, $currentTab.Tag, $currentTab.ToolTip)) {
                if ($cand -is [string] -and -not [string]::IsNullOrWhiteSpace($cand)) { $pyPath = $cand; break }
                elseif ($null -ne $cand -and $cand.PSObject.Properties['FilePath'] -and $cand.FilePath) { $pyPath = [string]$cand.FilePath; break }
                elseif ($null -ne $cand -and $cand.PSObject.Properties['Path'] -and $cand.Path) { $pyPath = [string]$cand.Path; break }
            }
            $isPy = ($tabName -like '*.py') -or ($pyPath -and [System.IO.Path]::GetExtension($pyPath.Trim().TrimEnd('*')).ToLowerInvariant() -eq '.py')
            $f5Ext = ''
            if ($pyPath) {
                $f5CleanPath = $pyPath.Trim().TrimEnd('*').Trim()
                if ($f5CleanPath -match '^[A-Za-z]:\\|^\\\\') {
                    $f5Ext = [System.IO.Path]::GetExtension($f5CleanPath).ToLowerInvariant()
                }
            }
            if (-not $f5Ext -and $tabName) {
                $f5Ext = [System.IO.Path]::GetExtension($tabName).ToLowerInvariant()
            }

            if ($f5Ext -in @('.html', '.htm')) {
                $cleanHtmlPath = if ($pyPath) { $pyPath.Trim().TrimEnd('*').Trim() } else { $null }
                $useSavedHtml = ($cleanHtmlPath -and ($cleanHtmlPath -match '^[A-Za-z]:\\|^\\\\') -and (Test-Path -LiteralPath $cleanHtmlPath) -and -not $editor.IsModified)
                if ($useSavedHtml) {
                    $htmlTarget = $cleanHtmlPath
                } else {
                    $safeName = ($tabName -replace '[^A-Za-z0-9_.-]', '_')
                    if (-not $safeName.ToLowerInvariant().EndsWith('.html') -and -not $safeName.ToLowerInvariant().EndsWith('.htm')) {
                        $safeName += '.html'
                    }
                    $htmlTarget = Join-Path ([System.IO.Path]::GetTempPath()) ("MinISE_preview_" + $safeName)
                    [System.IO.File]::WriteAllText($htmlTarget, $code, [System.Text.UTF8Encoding]::new($false))
                }
                Start-Process -FilePath $htmlTarget
                $previewNote = if ($useSavedHtml) { $htmlTarget } else { "$htmlTarget (unsaved preview)" }
                Write-Console "[HTML] Opened in default browser: $previewNote" "#4EC9B0"
            } elseif ($isPy) {
                $useSaved = ($pyPath -and (Test-Path -LiteralPath $pyPath) -and -not $editor.IsModified)
                if ($useSaved) {
                    $esc = $pyPath.Replace("'", "''")
                    $pyCmd = "`$py = Get-Command python, py -ErrorAction SilentlyContinue | Select-Object -First 1; if (-not `$py) { Write-Error 'Python not found in PATH.' } else { `$env:PYTHONIOENCODING='utf-8'; `$env:PYTHONUTF8='1'; [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new(`$false); & `$py.Source -u '$esc' }"
                } else {
                    $tmpPy = Join-Path ([System.IO.Path]::GetTempPath()) ("MinISE_" + [guid]::NewGuid().ToString('N') + ".py")
                    [System.IO.File]::WriteAllText($tmpPy, $code, [System.Text.UTF8Encoding]::new($false))
                    $esc = $tmpPy.Replace("'", "''")
                    $pyCmd = "`$py = Get-Command python, py -ErrorAction SilentlyContinue | Select-Object -First 1; try { if (-not `$py) { Write-Error 'Python not found in PATH.' } else { `$env:PYTHONIOENCODING='utf-8'; `$env:PYTHONUTF8='1'; [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new(`$false); & `$py.Source -u '$esc' } } finally { Remove-Item -LiteralPath '$esc' -Force -ErrorAction SilentlyContinue }"
                }
                Invoke-PowerShellCommand -Code $pyCmd -StartLine 1 -SourceTab $currentTab -ScriptLabel $tabName
            } else {
                Invoke-PowerShellCommand -Code $code -StartLine $startLine -SourceTab $currentTab -ScriptLabel $tabName
            }
        }
    }
    catch {
        Write-Console "[Editor error] $($_.Exception.Message)" "#FF4C4C"
    }
}

$Window.Add_Closing({
    param($sender, $e)
    $Script:ExecTimer.Stop()
    $Script:MetricsTimer.Stop()
    $Script:SyntaxTimer.Stop()
    Restore-ConsoleRedirection
    if ($Script:ActivePowerShell) {
        try { $Script:ActivePowerShell.Stop() } catch {}
    }
    $allTabs = @($Tabs.Items)
    foreach ($t in $allTabs) {
        $ed = [ICSharpCode.AvalonEdit.TextEditor]$t.Content
        if ($ed.IsModified) {
            $Tabs.SelectedItem = $t
            $cleanName = (Get-TabTitle -Tab $t).TrimEnd('*')
            $res = [System.Windows.MessageBox]::Show(
                "The file '$cleanName' has unsaved changes.`nDo you want to save it before exiting?",
                "MinISE v$($Script:AppVersion)",
                [System.Windows.MessageBoxButton]::YesNoCancel,
                [System.Windows.MessageBoxImage]::Warning
            )
            if ($res -eq [System.Windows.MessageBoxResult]::Yes) {
                if (-not (Save-Tab -Tab $t -SaveAs $false)) {
                    $e.Cancel = $true
                    return
                }
            }
            elseif ($res -eq [System.Windows.MessageBoxResult]::Cancel) {
                $e.Cancel = $true
                return
            }
        }
    }
})

$Script:CmdHistory = [System.Collections.Generic.List[string]]::new()
$Script:CmdHistoryIndex = -1
$Script:TabCompState = $null

$Window.Add_Closing({
    if ($null -ne $Script:CustomHost -and $null -ne $Script:CustomHost.MinUI) {
        $Script:CustomHost.MinUI.CancelInput()
    }
})

# Visual highlight + auto-focus on PromptInput during Read-Host
$Script:OrigPromptBg     = $PromptInput.Background
$Script:OrigPromptBorder = $PromptInput.BorderBrush
$Script:OrigPromptThick  = $PromptInput.BorderThickness
$Script:LastWaitVisual   = $false

$Script:ReadHostUiTimer = [System.Windows.Threading.DispatcherTimer]::new()
$Script:ReadHostUiTimer.Interval = [TimeSpan]::FromMilliseconds(100)
$Script:ReadHostUiTimer.Add_Tick({
    $waiting = ($null -ne $Script:CustomHost -and $null -ne $Script:CustomHost.MinUI -and $Script:CustomHost.MinUI.IsWaitingForInput)
    if ($waiting -and -not $Script:LastWaitVisual) {
        $Script:LastWaitVisual       = $true
        $PromptInput.IsEnabled       = $true
        $PromptInput.Background      = [System.Windows.Media.BrushConverter]::new().ConvertFromString("#332B00")
        $PromptInput.BorderBrush     = [System.Windows.Media.Brushes]::Yellow
        $PromptInput.BorderThickness = [System.Windows.Thickness]::new(2)
        $PromptInput.CaretBrush      = [System.Windows.Media.Brushes]::Yellow
        $PromptInput.Focus() | Out-Null
        [System.Windows.Input.Keyboard]::Focus($PromptInput) | Out-Null
    } elseif (-not $waiting -and $Script:LastWaitVisual) {
        $Script:LastWaitVisual       = $false
        $PromptInput.Background      = $Script:OrigPromptBg
        $PromptInput.BorderBrush     = $Script:OrigPromptBorder
        $PromptInput.BorderThickness = $Script:OrigPromptThick
        $PromptInput.CaretBrush      = [System.Windows.Media.Brushes]::White
    }
})
$Script:ReadHostUiTimer.Start()

$PromptInput.Add_PreviewKeyDown({
    param($sender, $e)
    if ($null -ne $Script:CustomHost -and $null -ne $Script:CustomHost.MinUI -and $Script:CustomHost.MinUI.IsWaitingForInput) {
        if ($e.Key -eq [System.Windows.Input.Key]::Return) {
            $e.Handled = $true
            $val = $PromptInput.Text
            $PromptInput.Text = ""
            $Script:CustomHost.MinUI.SubmitInput($val)
            return
        }
        if ($e.Key -eq [System.Windows.Input.Key]::Escape) {
            $e.Handled = $true
            $PromptInput.Text = ""
            $Script:CustomHost.MinUI.CancelInput()
            return
        }
    }
    $shift = ([System.Windows.Input.Keyboard]::Modifiers -band [System.Windows.Input.ModifierKeys]::Shift) -ne 0

    if ($e.Key -eq [System.Windows.Input.Key]::Tab) {
        $text = $PromptInput.Text
        $caret = $PromptInput.CaretIndex

        if ($Script:TabCompState -and $Script:TabCompState.LastText -eq $text -and $Script:TabCompState.LastCaret -eq $caret) {
            $matches = $Script:TabCompState.Matches
            if ($matches.Count -gt 0) {
                if ($shift) {
                    $Script:TabCompState.Index = ($Script:TabCompState.Index - 1 + $matches.Count) % $matches.Count
                } else {
                    $Script:TabCompState.Index = ($Script:TabCompState.Index + 1) % $matches.Count
                }
                $chosen = $matches[$Script:TabCompState.Index].CompletionText
                $prefix = $Script:TabCompState.BaseText.Substring(0, $Script:TabCompState.RepIndex)
                $suffix = $Script:TabCompState.BaseText.Substring($Script:TabCompState.RepIndex + $Script:TabCompState.RepLen)
                $newText = $prefix + $chosen + $suffix
                $newCaret = $prefix.Length + $chosen.Length

                $PromptInput.Text = $newText
                $PromptInput.CaretIndex = $newCaret
                $Script:TabCompState.LastText  = $newText
                $Script:TabCompState.LastCaret = $newCaret
            }
        } else {
            $comp = [System.Management.Automation.CommandCompletion]::CompleteInput($text, $caret, $null)
            if ($comp.CompletionMatches.Count -gt 0) {
                $chosen = $comp.CompletionMatches[0].CompletionText
                $prefix = $text.Substring(0, $comp.ReplacementIndex)
                $suffix = $text.Substring($comp.ReplacementIndex + $comp.ReplacementLength)
                $newText = $prefix + $chosen + $suffix
                $newCaret = $prefix.Length + $chosen.Length

                $PromptInput.Text = $newText
                $PromptInput.CaretIndex = $newCaret

                $Script:TabCompState = @{
                    BaseText  = $text
                    RepIndex  = $comp.ReplacementIndex
                    RepLen    = $comp.ReplacementLength
                    Matches   = $comp.CompletionMatches
                    Index     = 0
                    LastText  = $newText
                    LastCaret = $newCaret
                }
            }
        }
        $e.Handled = $true
        return
    }
    else {
        $Script:TabCompState = $null
    }

    if ($e.Key -eq [System.Windows.Input.Key]::Enter -and -not $shift) {
        $cmd = $PromptInput.Text
        if (-not [string]::IsNullOrWhiteSpace($cmd)) {
            [void]$Script:CmdHistory.Add($cmd)
            $Script:CmdHistoryIndex = $Script:CmdHistory.Count
            $PromptInput.Clear()
            Invoke-PowerShellCommand -Code $cmd -StartLine 1 -SourceTab $null
        }
        $e.Handled = $true
    }
    elseif ($e.Key -eq [System.Windows.Input.Key]::Up -and $PromptInput.LineCount -le 1) {
        if ($Script:CmdHistory.Count -gt 0 -and $Script:CmdHistoryIndex -gt 0) {
            $Script:CmdHistoryIndex--
            $PromptInput.Text = $Script:CmdHistory[$Script:CmdHistoryIndex]
            $PromptInput.CaretIndex = $PromptInput.Text.Length
        }
        $e.Handled = $true
    }
    elseif ($e.Key -eq [System.Windows.Input.Key]::Down -and $PromptInput.LineCount -le 1) {
        if ($Script:CmdHistoryIndex -lt ($Script:CmdHistory.Count - 1)) {
            $Script:CmdHistoryIndex++
            $PromptInput.Text = $Script:CmdHistory[$Script:CmdHistoryIndex]
            $PromptInput.CaretIndex = $PromptInput.Text.Length
        } else {
            $Script:CmdHistoryIndex = $Script:CmdHistory.Count
            $PromptInput.Clear()
        }
        $e.Handled = $true
    }
})

$BtnRecent.Add_Click({
    $menu = New-Object System.Windows.Controls.ContextMenu

    if ($Script:RecentFiles.Count -eq 0) {
        $emptyItem = New-Object System.Windows.Controls.MenuItem
        $emptyItem.Header = "(No recent files)"
        $emptyItem.IsEnabled = $false
        [void]$menu.Items.Add($emptyItem)
    } else {
        foreach ($file in $Script:RecentFiles) {
            $mi = New-Object System.Windows.Controls.MenuItem
            $mi.Header = $file
            $mi.Tag = $file
            $mi.Add_Click({
                param($s, $args)
                Open-ScriptFile -FilePath $s.Tag
            })
            [void]$menu.Items.Add($mi)
        }
        [void]$menu.Items.Add((New-Object System.Windows.Controls.Separator))
        $clearItem = New-Object System.Windows.Controls.MenuItem
        $clearItem.Header = "Clear history"
        $clearItem.Add_Click({
            [void]$Script:RecentFiles.Clear()
            if (Test-Path $RecentFile) { Remove-Item $RecentFile -Force }
        })
        [void]$menu.Items.Add($clearItem)
    }

    $menu.PlacementTarget = $BtnRecent
    $menu.Placement = [System.Windows.Controls.Primitives.PlacementMode]::Bottom
    $menu.IsOpen = $true
})

$BtnNew.Add_Click({ Add-EditorTab })

$BtnOpen.Add_Click({
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Filter = "PowerShell Scripts (*.ps1;*.psm1;*.psd1)|*.ps1;*.psm1;*.psd1|Python Scripts (*.py)|*.py|HTML Files (*.html;*.htm)|*.html;*.htm|PHP Files (*.php)|*.php|Text Files (*.txt)|*.txt|All files (*.*)|*.*"
    $dlg.Multiselect = $true
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        foreach ($file in $dlg.FileNames) {
            Open-ScriptFile -FilePath $file
        }
    }
})

$BtnSave.Add_Click({ Save-CurrentTab })
$BtnSaveAs.Add_Click({ Save-CurrentTabAs })

$BtnCut.Add_Click({
    if ($Tabs.SelectedItem) { ([ICSharpCode.AvalonEdit.TextEditor]$Tabs.SelectedItem.Content).Cut() }
})
$BtnCopy.Add_Click({
    if ($Tabs.SelectedItem) { ([ICSharpCode.AvalonEdit.TextEditor]$Tabs.SelectedItem.Content).Copy() }
})
$BtnPaste.Add_Click({
    if ($Tabs.SelectedItem) { ([ICSharpCode.AvalonEdit.TextEditor]$Tabs.SelectedItem.Content).Paste() }
})
$BtnUndo.Add_Click({
    if ($Tabs.SelectedItem) {
        [void]([ICSharpCode.AvalonEdit.TextEditor]$Tabs.SelectedItem.Content).Undo()
        Update-UndoRedoState
    }
})
$BtnRedo.Add_Click({
    if ($Tabs.SelectedItem) {
        [void]([ICSharpCode.AvalonEdit.TextEditor]$Tabs.SelectedItem.Content).Redo()
        Update-UndoRedoState
    }
})

# Static AST Script Analyzer (100% read-only: syntax errors, modules, commands & unused variables)
$Script:AnalysisWindow = $null

function Get-ScriptStaticAnalysis {
    param(
        [string]$Code,
        [string]$ScriptName = "Script.ps1",
        [scriptblock]$OnProgress = $null
    )

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    if ($null -ne $OnProgress) { & $OnProgress "Parsing PowerShell AST..." }

    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($Code, [ref]$tokens, [ref]$parseErrors)

    $lineCount = if ([string]::IsNullOrEmpty($Code)) { 0 } else { ($Code -split "`r?`n").Count }

    # 1. Syntax Errors
    $errorsList = [System.Collections.Generic.List[psobject]]::new()
    foreach ($pe in $parseErrors) {
        $snip = if ($pe.Extent -and -not [string]::IsNullOrWhiteSpace($pe.Extent.Text)) {
            ($pe.Extent.Text -replace '\r?\n', ' ').Trim()
        } else { "" }
        if ($snip.Length -gt 75) { $snip = $snip.Substring(0, 75) + "..." }
        [void]$errorsList.Add([PSCustomObject]@{
            Severity         = "Syntax Error"
            Line             = [int]$pe.Extent.StartLineNumber
            Column           = [int]$pe.Extent.StartColumnNumber
            Detail           = if ($snip) { "$($pe.Message)  [$snip]" } else { $pe.Message }
            VarName          = ""
            CanComment       = $false
            ButtonVisibility = "Collapsed"
            ActionLabel      = ""
        })
    }

    # 2. Internal functions defined inside the script
    $internalFuncs = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $funcDefs = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)
    foreach ($fd in $funcDefs) {
        if (-not [string]::IsNullOrWhiteSpace($fd.Name)) {
            [void]$internalFuncs.Add($fd.Name)
        }
    }

    # Core built-in PowerShell 7 modules
    $coreModules = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($cm in @(
        "Microsoft.PowerShell.Core", "Microsoft.PowerShell.Utility", "Microsoft.PowerShell.Management",
        "Microsoft.PowerShell.Security", "Microsoft.PowerShell.Diagnostics", "Microsoft.PowerShell.Host",
        "Microsoft.WSMan.Management", "CimCmdlets", "PSReadLine", "PackageManagement", "PowerShellGet"
    )) {
        [void]$coreModules.Add($cm)
    }

    # Heuristic prefix mapping for common M365 / AD / Infra modules when not installed locally
    $prefixHints = @(
        @{ Pattern = '^(?:Connect|Disconnect|Get|New|Set|Remove|Update|Invoke|Add|Find)-Mg[A-Z]'; Module = 'Microsoft.Graph' },
        @{ Pattern = '^(?:Connect|Disconnect)-ExchangeOnline$|^Get-(?:EXO|Mailbox|DistributionGroup|UnifiedGroup|AcceptedDomain|TransportRule|MessageTrace)'; Module = 'ExchangeOnlineManagement' },
        @{ Pattern = '^(?:Get|Set|New|Remove|Add|Enable|Disable|Unlock|Search)-AD[A-Z]'; Module = 'ActiveDirectory' },
        @{ Pattern = '^(?:Connect|Disconnect)-Az[A-Z]|^(?:Get|New|Set|Remove|Invoke)-Az[A-Z]'; Module = 'Az.Accounts / Az' },
        @{ Pattern = '^(?:Connect|Disconnect)-VIServer$|^(?:Get|New|Set|Remove|Move|Start|Stop)-VM(?:Host|Datastore|Network|Snapshot)?$'; Module = 'VMware.PowerCLI' },
        @{ Pattern = '^(?:Connect|Disconnect)-MicrosoftTeams$|^(?:Get|New|Set|Remove|Add)-Cs[A-Z]|^Get-Team'; Module = 'MicrosoftTeams' }
    )

    # Track modules: key = ModuleName -> hashtable
    $moduleTracker = @{}
    function Add-TrackedModule {
        param([string]$ModName, [string]$Origin, [string]$CmdLabel)
        if ([string]::IsNullOrWhiteSpace($ModName)) { return }
        if (-not $moduleTracker.ContainsKey($ModName)) {
            $moduleTracker[$ModName] = @{
                Name     = $ModName
                Origins  = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
                Commands = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            }
        }
        if (-not [string]::IsNullOrWhiteSpace($Origin))   { [void]$moduleTracker[$ModName].Origins.Add($Origin) }
        if (-not [string]::IsNullOrWhiteSpace($CmdLabel)) { [void]$moduleTracker[$ModName].Commands.Add($CmdLabel) }
    }

    # 3. #Requires -Modules
    if ($null -ne $ast.ScriptRequirements -and $null -ne $ast.ScriptRequirements.RequiredModules) {
        foreach ($reqMod in $ast.ScriptRequirements.RequiredModules) {
            if (-not [string]::IsNullOrWhiteSpace($reqMod.Name)) {
                Add-TrackedModule -ModName $reqMod.Name -Origin "#Requires" -CmdLabel ""
            }
        }
    }

    # 4. Walk all CommandAst nodes
    $cmdTracker = @{}
    $cmdCache   = @{}
    $dynamicCallCount = 0

    $cmdAsts = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true)
    foreach ($ca in $cmdAsts) {
        $rawName = $ca.GetCommandName()
        if ([string]::IsNullOrWhiteSpace($rawName)) {
            $dynamicCallCount++
            continue
        }

        $lineNum = [int]$ca.Extent.StartLineNumber

        # Check explicit Import-Module / ipmo arguments
        if ($rawName -in @("Import-Module", "ipmo")) {
            for ($i = 1; $i -lt $ca.CommandElements.Count; $i++) {
                $el = $ca.CommandElements[$i]
                if ($el -is [System.Management.Automation.Language.CommandParameterAst]) {
                    if ($el.ParameterName -in @("Name", "FullyQualifiedName") -and ($i + 1) -lt $ca.CommandElements.Count) {
                        $nextEl = $ca.CommandElements[$i + 1]
                        if ($nextEl -is [System.Management.Automation.Language.StringConstantExpressionAst]) {
                            $modArg = $nextEl.Value
                            if ($modArg -notmatch '[\\/]' -and -not $modArg.EndsWith('.psm1') -and -not $modArg.EndsWith('.dll')) {
                                Add-TrackedModule -ModName $modArg -Origin "Import-Module" -CmdLabel ""
                            }
                        }
                        $i++
                    }
                    continue
                }
                if ($el -is [System.Management.Automation.Language.StringConstantExpressionAst]) {
                    $modArg = $el.Value
                    if ($modArg -notmatch '[\\/]' -and -not $modArg.EndsWith('.psm1') -and -not $modArg.EndsWith('.dll')) {
                        Add-TrackedModule -ModName $modArg -Origin "Import-Module" -CmdLabel ""
                    }
                    break
                }
            }
        }

        if (-not $cmdTracker.ContainsKey($rawName)) {
            $cmdTracker[$rawName] = @{
                Name  = $rawName
                Count = 0
                Lines = [System.Collections.Generic.List[int]]::new()
            }
        }
        $cmdTracker[$rawName].Count++
        if (-not $cmdTracker[$rawName].Lines.Contains($lineNum)) {
            [void]$cmdTracker[$rawName].Lines.Add($lineNum)
        }
    }

    # Resolve each unique command
    $commandsList = [System.Collections.Generic.List[psobject]]::new()
    $missingCmdCount = 0
    $totalUniqueCmds = $cmdTracker.Count
    $resolvedIdx = 0

    foreach ($kv in $cmdTracker.GetEnumerator()) {
        $resolvedIdx++
        if ($null -ne $OnProgress -and ($resolvedIdx -eq 1 -or ($resolvedIdx % 25) -eq 0)) {
            & $OnProgress "Resolving commands ($resolvedIdx / $totalUniqueCmds)..."
        }

        $cName = $kv.Key
        $entry = $kv.Value
        $sortedLines = @($entry.Lines | Sort-Object)
        $firstLine = if ($sortedLines.Count -gt 0) { $sortedLines[0] } else { 1 }
        $linesStr  = if ($sortedLines.Count -le 8) {
            $sortedLines -join ", "
        } else {
            (($sortedLines | Select-Object -First 8) -join ", ") + " (+" + ($sortedLines.Count - 8) + ")"
        }

        if ($internalFuncs.Contains($cName)) {
            [void]$commandsList.Add([PSCustomObject]@{
                SortOrder = 2
                Command   = $cName
                Type      = "Internal Function"
                Module    = "(Local Script)"
                Count     = $entry.Count
                Lines     = $linesStr
                FirstLine = $firstLine
            })
            continue
        }

        if (-not $cmdCache.ContainsKey($cName)) {
            $cmdCache[$cName] = Get-Command -Name $cName -ErrorAction SilentlyContinue | Select-Object -First 1
        }
        $info = $cmdCache[$cName]

        if ($null -ne $info) {
            $resolvedInfo = $info
            $typeLabel = [string]$info.CommandType
            if ($info.CommandType -eq [System.Management.Automation.CommandTypes]::Alias -and -not [string]::IsNullOrWhiteSpace($info.ResolvedCommandName)) {
                $typeLabel = "Alias -> $($info.ResolvedCommandName)"
                if ($null -ne $info.ResolvedCommand) {
                    $resolvedInfo = $info.ResolvedCommand
                }
            }
            $modName = if (-not [string]::IsNullOrWhiteSpace($resolvedInfo.ModuleName)) {
                $resolvedInfo.ModuleName
            } elseif ($resolvedInfo.CommandType -eq [System.Management.Automation.CommandTypes]::Application) {
                "(External Executable)"
            } else {
                "(Core / Session)"
            }

            if (-not [string]::IsNullOrWhiteSpace($resolvedInfo.ModuleName)) {
                Add-TrackedModule -ModName $resolvedInfo.ModuleName -Origin "Cmdlet" -CmdLabel $cName
            }

            $isCore = (-not [string]::IsNullOrWhiteSpace($resolvedInfo.ModuleName)) -and $coreModules.Contains($resolvedInfo.ModuleName)
            [void]$commandsList.Add([PSCustomObject]@{
                SortOrder = if ($isCore) { 3 } else { 1 }
                Command   = $cName
                Type      = $typeLabel
                Module    = $modName
                Count     = $entry.Count
                Lines     = $linesStr
                FirstLine = $firstLine
            })
        } else {
            $missingCmdCount++
            $guessedMod = $null
            foreach ($h in $prefixHints) {
                if ($cName -match $h.Pattern) {
                    $guessedMod = $h.Module
                    break
                }
            }
            if ($guessedMod) {
                Add-TrackedModule -ModName $guessedMod -Origin "Inferred" -CmdLabel $cName
            }
            [void]$commandsList.Add([PSCustomObject]@{
                SortOrder = 0
                Command   = $cName
                Type      = "NOT FOUND"
                Module    = if ($guessedMod) { "$guessedMod (missing)" } else { "<Not Found>" }
                Count     = $entry.Count
                Lines     = $linesStr
                FirstLine = $firstLine
            })
        }
    }

    $sortedCommands = @($commandsList | Sort-Object SortOrder, Command)

    # 5. Evaluate availability of tracked modules
    if ($null -ne $OnProgress) { & $OnProgress "Checking installed PowerShell modules..." }

    $installedModulesCache = @{}
    foreach ($m in (Get-Module -ListAvailable -ErrorAction SilentlyContinue)) {
        if (-not $installedModulesCache.ContainsKey($m.Name)) {
            $installedModulesCache[$m.Name] = $m.Version.ToString()
        }
    }

    $modulesList = [System.Collections.Generic.List[psobject]]::new()
    $externalNonCoreModules = [System.Collections.Generic.List[string]]::new()
    $missingModuleCount = 0

    foreach ($mkv in $moduleTracker.GetEnumerator()) {
        $mName = $mkv.Key
        $mData = $mkv.Value
        $isCore = $coreModules.Contains($mName)

        if ($isCore) {
            $status = "Built-in PS7"
            $sortM  = 2
        } elseif ($installedModulesCache.ContainsKey($mName)) {
            $status = "Installed (v$($installedModulesCache[$mName]))"
            $sortM  = 1
            [void]$externalNonCoreModules.Add($mName)
        } else {
            $status = "MISSING (not installed)"
            $sortM  = 0
            $missingModuleCount++
            [void]$externalNonCoreModules.Add($mName)
        }

        $cmdsArr = @($mData.Commands | Sort-Object)
        $cmdsSample = if ($cmdsArr.Count -eq 0) {
            "-"
        } elseif ($cmdsArr.Count -le 6) {
            $cmdsArr -join ", "
        } else {
            (($cmdsArr | Select-Object -First 6) -join ", ") + " (+" + ($cmdsArr.Count - 6) + ")"
        }

        [void]$modulesList.Add([PSCustomObject]@{
            SortOrder     = $sortM
            Module        = $mName
            Status        = $status
            Origins       = ((@($mData.Origins | Sort-Object)) -join ", ")
            CommandCount  = $cmdsArr.Count
            CommandsList  = $cmdsSample
            IsExternal    = (-not $isCore)
        })
    }

    $sortedModules = @($modulesList | Sort-Object SortOrder, Module)
    $sortedRequiresModules = @($externalNonCoreModules | Sort-Object -Unique)

    # 6. Unused assigned variables detection
    if ($null -ne $OnProgress) { & $OnProgress "Scanning variables & building report..." }

    $ignoredVars = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($iv in @(
        "_", "PSItem", "null", "true", "false", "args", "input", "this",
        "MyInvocation", "PSScriptRoot", "PSCommandPath", "PWD", "HOME", "HOST", "PID",
        "PSVersionTable", "LastExitCode", "?", "^", "$", "Error", "foreach", "switch", "Matches",
        "ErrorActionPreference", "ProgressPreference", "VerbosePreference", "DebugPreference",
        "WarningPreference", "InformationPreference", "WhatIfPreference", "ConfirmPreference", "OFS"
    )) {
        [void]$ignoredVars.Add($iv)
    }

    $assignedVars = @{}
    $assignAsts = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] }, $true)
    $lhsVarNodes = [System.Collections.Generic.HashSet[object]]::new()

    foreach ($as in $assignAsts) {
        if ($as.Left -is [System.Management.Automation.Language.VariableExpressionAst]) {
            $vAst = $as.Left
            [void]$lhsVarNodes.Add($vAst)
            $vp = $vAst.VariablePath
            if ($vp.IsDriveQualified -or $vp.IsGlobal -or $vp.IsScript -or $vp.IsUsing) { continue }
            $vName = $vp.UserPath
            if ($ignoredVars.Contains($vName)) { continue }
            if (-not $assignedVars.ContainsKey($vName)) {
                $assignedVars[$vName] = [int]$vAst.Extent.StartLineNumber
            }
        }
    }

    $readCounts = @{}
    $allVarAsts = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.VariableExpressionAst] }, $true)
    foreach ($va in $allVarAsts) {
        if ($lhsVarNodes.Contains($va)) { continue }
        $vName = $va.VariablePath.UserPath
        if (-not [string]::IsNullOrWhiteSpace($vName)) {
            $readCounts[$vName] = ($readCounts[$vName] ?? 0) + 1
        }
    }

    $unusedVarsList = [System.Collections.Generic.List[psobject]]::new()
    foreach ($av in ($assignedVars.GetEnumerator() | Sort-Object Value, Key)) {
        if (($readCounts[$av.Key] ?? 0) -eq 0) {
            [void]$unusedVarsList.Add([PSCustomObject]@{
                Severity         = "Unused Variable"
                Line             = $av.Value
                Column           = 1
                Detail           = "`$$($av.Key) is assigned on line $($av.Value) but never read afterwards."
                VarName          = $av.Key
                CanComment       = $true
                ButtonVisibility = "Visible"
                ActionLabel      = "Comment line"
            })
        }
    }

    $allDiagnostics = @($errorsList) + @($unusedVarsList)
    
        # 4. Security / SOC static analysis (AST + regex, no execution)
    $secFindings     = [System.Collections.Generic.List[psobject]]::new()
    $secCapabilities = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

    $addSecFinding = {
        param([int]$Line, [string]$Severity, [string]$Category, [string]$Rule, [string]$Detail, [string]$Snippet)
        $cleanSnip = ($Snippet -replace '\r?\n', ' ').Trim()
        if ($cleanSnip.Length -gt 90) { $cleanSnip = $cleanSnip.Substring(0, 87) + "..." }
        [void]$secFindings.Add([PSCustomObject]@{
            Severity = $Severity
            Category = $Category
            Line     = $Line
            Rule     = $Rule
            Detail   = $Detail
            Snippet  = $cleanSnip
        })
    }

    $secCmdRules = @{
        "Invoke-Expression"      = @{ Sev = "CRITICAL"; Cat = "Execution";      Cap = "Dynamic code execution (IEX)";          Detail = "Executes arbitrary string as code (high injection/obfuscation risk)." }
        "iex"                    = @{ Sev = "CRITICAL"; Cat = "Execution";      Cap = "Dynamic code execution (IEX)";          Detail = "Alias for Invoke-Expression." }
        "Invoke-WebRequest"      = @{ Sev = "HIGH";     Cat = "Network";        Cap = "Outbound HTTP/HTTPS requests";          Detail = "Downloads or sends data over HTTP/HTTPS." }
        "iwr"                    = @{ Sev = "HIGH";     Cat = "Network";        Cap = "Outbound HTTP/HTTPS requests";          Detail = "Alias for Invoke-WebRequest." }
        "Invoke-RestMethod"      = @{ Sev = "HIGH";     Cat = "Network";        Cap = "Outbound REST/API requests";            Detail = "Interacts with remote REST APIs." }
        "irm"                    = @{ Sev = "HIGH";     Cat = "Network";        Cap = "Outbound REST/API requests";            Detail = "Alias for Invoke-RestMethod." }
        "Start-BitsTransfer"     = @{ Sev = "HIGH";     Cat = "Network";        Cap = "Background file transfer (BITS)";       Detail = "Transfers files via BITS." }
        "Add-Type"               = @{ Sev = "HIGH";     Cat = "NativeCode";     Cap = "Inline C# / Win32 API compilation";     Detail = "Compiles C# or loads DLLs (may trigger EDR/AppLocker)." }
        "Set-ExecutionPolicy"    = @{ Sev = "HIGH";     Cat = "DefenseEvasion"; Cap = "Modifies PowerShell ExecutionPolicy";   Detail = "Attempts to weaken script execution restrictions." }
        "Add-MpPreference"       = @{ Sev = "CRITICAL"; Cat = "DefenseEvasion"; Cap = "Modifies Windows Defender";             Detail = "Modifies Defender settings or exclusions." }
        "Set-MpPreference"       = @{ Sev = "CRITICAL"; Cat = "DefenseEvasion"; Cap = "Modifies Windows Defender";             Detail = "Modifies Defender settings or disables protection." }
        "Remove-Item"            = @{ Sev = "MEDIUM";   Cat = "FileSystem";     Cap = "Deletes files or registry keys";        Detail = "Destructive operation; verify target paths and -Recurse/-Force." }
        "Set-ItemProperty"       = @{ Sev = "MEDIUM";   Cat = "Registry/FS";    Cap = "Modifies registry or file properties";  Detail = "Can be used for persistence (Run keys) or config changes." }
        "New-ScheduledTask"      = @{ Sev = "HIGH";     Cat = "Persistence";    Cap = "Creates scheduled tasks";               Detail = "Common persistence mechanism." }
        "Register-ScheduledTask" = @{ Sev = "HIGH";     Cat = "Persistence";    Cap = "Registers scheduled tasks";             Detail = "Common persistence mechanism." }
        "New-Service"            = @{ Sev = "HIGH";     Cat = "Persistence";    Cap = "Creates Windows services";              Detail = "Creates a new system service (requires admin)." }
        "ConvertTo-SecureString" = @{ Sev = "MEDIUM";   Cat = "Credentials";    Cap = "Handles credentials/passwords";         Detail = "Check for hardcoded plaintext passwords (-AsPlainText)." }
        "Start-Process"          = @{ Sev = "MEDIUM";   Cat = "Execution";      Cap = "Launches external processes";           Detail = "Spawns external executables; check arguments and -Verb RunAs." }
    }

    $secCmdAsts = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true)
    foreach ($sc in $secCmdAsts) {
        $cName = $sc.GetCommandName()
        if ($cName -and $secCmdRules.ContainsKey($cName)) {
            $r = $secCmdRules[$cName]
            [void]$secCapabilities.Add($r.Cap)
            & $addSecFinding $sc.Extent.StartLineNumber $r.Sev $r.Cat $cName $r.Detail $sc.Extent.Text
        }
    }

    $secRegexRules = @(
        @{ Name = "EncodedCommand";   Sev = "CRITICAL"; Cat = "Obfuscation";    Cap = "Encoded PowerShell command";            Pattern = '(?i)-(e|ec|enc|encodedcommand)\s+[A-Za-z0-9+/=]{16,}'; Detail = "Base64 encoded command detected." }
        @{ Name = "FromBase64String"; Sev = "HIGH";     Cat = "Obfuscation";    Cap = "Base64 decoding in memory";             Pattern = '(?i)FromBase64String\s*\('; Detail = "Decodes Base64 payload at runtime." }
        @{ Name = "NetWebClient";     Sev = "HIGH";     Cat = "Network";        Cap = "Direct .NET WebClient/HttpClient";    Pattern = '(?i)(Net\.WebClient|DownloadString|DownloadFile)'; Detail = "Direct .NET network download." }
        @{ Name = "HardcodedSecret";  Sev = "HIGH";     Cat = "Credentials";    Cap = "Possible hardcoded secret/token";       Pattern = '(?i)(password|passwd|pwd|apikey|api_key|token|secret)\s*=\s*["''][^"'']{6,}["'']'; Detail = "Potential plaintext secret or password in script." }
        @{ Name = "BypassFlags";      Sev = "HIGH";     Cat = "DefenseEvasion"; Cap = "ExecutionPolicy Bypass / Hidden";       Pattern = '(?i)(-ExecutionPolicy\s+Bypass|-ep\s+bypass|-w\s+hidden|-WindowStyle\s+Hidden)'; Detail = "Attempts to hide execution or bypass policy." }
    )

    $codeLines = $Code -split "`r?`n"
    for ($i = 0; $i -lt $codeLines.Count; $i++) {
        $lTxt = $codeLines[$i]
        if ($lTxt -match '^\s*#') { continue }
        foreach ($rr in $secRegexRules) {
            if ($lTxt -match $rr.Pattern) {
                [void]$secCapabilities.Add($rr.Cap)
                & $addSecFinding ($i + 1) $rr.Sev $rr.Cat $rr.Name $rr.Detail $lTxt
            }
        }
    }

    $secRiskLevel = "LOW"
    if ($secFindings.Severity -contains "CRITICAL") { $secRiskLevel = "CRITICAL" }
    elseif ($secFindings.Severity -contains "HIGH") { $secRiskLevel = "HIGH" }
    elseif ($secFindings.Severity -contains "MEDIUM") { $secRiskLevel = "MEDIUM" }

    $sortedSecFindings     = @($secFindings | Sort-Object Line, Severity)
    $sortedSecCapabilities = @($secCapabilities | Sort-Object)

    
    $sw.Stop()

    # Build plain-text report
    $sb = [System.Text.StringBuilder]::new()
    [void]$sb.AppendLine("======================================================================")
    [void]$sb.AppendLine(" STATIC ANALYSIS REPORT - $ScriptName")
    [void]$sb.AppendLine(" MinISE v$($Script:AppVersion) | $lineCount lines | Analyzed in $($sw.ElapsedMilliseconds) ms")
    [void]$sb.AppendLine("======================================================================")
    [void]$sb.AppendLine("")
    [void]$sb.AppendLine("[SUMMARY]")
    [void]$sb.AppendLine("  - Syntax errors     : $($errorsList.Count)")
    [void]$sb.AppendLine("  - Detected modules  : $($sortedModules.Count) ($missingModuleCount missing)")
    [void]$sb.AppendLine("  - Unique commands   : $($sortedCommands.Count) ($missingCmdCount not found, $dynamicCallCount dynamic call(s))")
    [void]$sb.AppendLine("  - Unused variables  : $($unusedVarsList.Count)")
    [void]$sb.AppendLine("  - Security risk     : $secRiskLevel ($($sortedSecFindings.Count) finding(s))")
    [void]$sb.AppendLine("")

    [void]$sb.AppendLine("[1. MODULES USED]")
    if ($sortedModules.Count -eq 0) {
        [void]$sb.AppendLine("  No modules detected.")
    } else {
        foreach ($m in $sortedModules) {
            [void]$sb.AppendLine(("  - {0,-32} | {1,-24} | Origin: {2}" -f $m.Module, $m.Status, $m.Origins))
        }
    }
    [void]$sb.AppendLine("")

    [void]$sb.AppendLine("[2. COMMANDS & CMDLETS USED]")
    if ($sortedCommands.Count -eq 0) {
        [void]$sb.AppendLine("  No commands detected.")
    } else {
        foreach ($c in $sortedCommands) {
            [void]$sb.AppendLine(("  - {0,-32} | {1,-24} | {2,-26} | x{3} (L.{4})" -f $c.Command, $c.Type, $c.Module, $c.Count, $c.Lines))
        }
    }
    [void]$sb.AppendLine("")

    [void]$sb.AppendLine("[3. SYNTAX ERRORS & WARNINGS]")
    if ($allDiagnostics.Count -eq 0) {
        [void]$sb.AppendLine("  No syntax errors or unused variables detected.")
    } else {
        foreach ($d in $allDiagnostics) {
            [void]$sb.AppendLine(("  - [{0}] Line {1} : {2}" -f $d.Severity, $d.Line, $d.Detail))
        }
    }
    
        [void]$sb.AppendLine("")
    [void]$sb.AppendLine("[4. SECURITY & SOC SUMMARY]")
    [void]$sb.AppendLine("  - Overall Risk Level : $secRiskLevel ($($sortedSecFindings.Count) finding(s))")
    if ($sortedSecCapabilities.Count -eq 0) {
        [void]$sb.AppendLine("  - Detected Behavior  : No high-risk capabilities detected.")
    } else {
        [void]$sb.AppendLine("  - Detected Behavior  :")
        foreach ($cap in $sortedSecCapabilities) {
            [void]$sb.AppendLine("      * $cap")
        }
    }
    if ($sortedSecFindings.Count -gt 0) {
        [void]$sb.AppendLine("  - Findings           :")
        foreach ($sf in $sortedSecFindings) {
            [void]$sb.AppendLine(("      - [{0,-8}] Line {1,-4} | {2,-14} | {3} : {4}" -f $sf.Severity, $sf.Line, $sf.Category, $sf.Rule, $sf.Detail))
        }
    }

    
    return [PSCustomObject]@{
        ScriptName         = $ScriptName
        LineCount          = $lineCount
        ElapsedMs          = $sw.ElapsedMilliseconds
        Errors             = @($errorsList)
        UnusedVars         = @($unusedVarsList)
        Diagnostics        = @($allDiagnostics)
        Modules            = $sortedModules
        MissingModuleCount = $missingModuleCount
        RequiresModules    = $sortedRequiresModules
        Commands           = $sortedCommands
        MissingCmdCount    = $missingCmdCount
        DynamicCallCount   = $dynamicCallCount
        TextReport         = $sb.ToString()
        SecurityRiskLevel    = $secRiskLevel
        SecurityCapabilities = $sortedSecCapabilities
        SecurityFindings     = $sortedSecFindings

    }
}

function Show-ScriptAnalysisDialog {
    $currentTab = $Tabs.SelectedItem
    if (-not $currentTab -or -not ($currentTab.Content -is [ICSharpCode.AvalonEdit.TextEditor])) { return }

    # Close any previous analysis window before refreshing
    if ($null -ne $Script:AnalysisWindow) {
        try { $Script:AnalysisWindow.Close() } catch {}
        $Script:AnalysisWindow = $null
    }

    $editor     = [ICSharpCode.AvalonEdit.TextEditor]$currentTab.Content
    $scriptName = (Get-TabTitle -Tab $currentTab).TrimEnd('*')

    # Show immediate "Analyzing..." visual indicator & pump WPF Dispatcher so it renders before AST/module scan
    $progressWin = $null
    $progressTxt = $null
    $pumpDispatcher = {
        try {
            $frame = New-Object System.Windows.Threading.DispatcherFrame
            $cb = [System.Windows.Threading.DispatcherOperationCallback]{
                param($arg)
                $arg.Continue = $false
                return $null
            }
            [void][System.Windows.Threading.Dispatcher]::CurrentDispatcher.BeginInvoke(
                [System.Windows.Threading.DispatcherPriority]::Background,
                $cb,
                $frame
            )
            [System.Windows.Threading.Dispatcher]::PushFrame($frame)
        } catch {}
    }

    try {
        $Window.Cursor   = [System.Windows.Input.Cursors]::Wait
        $StatusText.Text = "Analyzing '$scriptName'... Please wait"

        [xml]$progXaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Analyzing..." Width="390" Height="105"
        WindowStartupLocation="CenterOwner"
        WindowStyle="None" ResizeMode="NoResize"
        ShowInTaskbar="False" Background="#1E293B">
    <Border BorderBrush="#3182CE" BorderThickness="1.5" Padding="16,12">
        <StackPanel VerticalAlignment="Center">
            <TextBlock Text="Analyzing '$scriptName'..." Foreground="White" FontSize="13.5" FontWeight="Bold"/>
            <TextBlock Name="TxtProgStep" Text="Parsing PowerShell AST..." Foreground="#90CDF4" FontSize="11.5" Margin="0,3,0,8"/>
            <ProgressBar Height="5" IsIndeterminate="True" Background="#011B40" Foreground="#00FFFF" BorderThickness="0"/>
        </StackPanel>
    </Border>
</Window>
"@
        $progressWin = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $progXaml))
        $progressWin.Owner = $Window
        $progressTxt = $progressWin.FindName("TxtProgStep")
        $progressWin.Show()
        & $pumpDispatcher

        $onProgress = {
            param([string]$StepMsg)
            $StatusText.Text = "Analyzing '$scriptName'... $StepMsg"
            if ($null -ne $progressTxt) { $progressTxt.Text = $StepMsg }
            & $pumpDispatcher
        }

        $analysis = Get-ScriptStaticAnalysis -Code $editor.Text -ScriptName $scriptName -OnProgress $onProgress
    } catch {
        $StatusText.Text = "Ready | PS $($PSVersionTable.PSVersion)"
        Write-Console "[Analyze Error] $($_.Exception.Message)" "#FF4C4C"
        return
    } finally {
        if ($null -ne $progressWin) {
            try { $progressWin.Close() } catch {}
        }
        $Window.Cursor = $null
    }

    $StatusText.Text = "Analysis complete ($($analysis.ElapsedMs) ms): $($analysis.Errors.Count) error(s), $($analysis.Modules.Count) module(s), $($analysis.Commands.Count) command(s)"

    $errColor  = if ($analysis.Errors.Count -gt 0) { "#C53030" } else { "#2F855A" }
    $modColor  = if ($analysis.MissingModuleCount -gt 0) { "#C53030" } else { "#1E293B" }
    $cmdColor  = if ($analysis.MissingCmdCount -gt 0) { "#C53030" } else { "#1E293B" }
    $varColor  = if ($analysis.UnusedVars.Count -gt 0) { "#B7791F" } else { "#2F855A" }
    $secColor  = switch ($analysis.SecurityRiskLevel) {
        "CRITICAL" { "#9B2C2C" }
        "HIGH"     { "#C53030" }
        "MEDIUM"   { "#B7791F" }
        default    { "#2F855A" }
    }
    $secSub    = "$($analysis.SecurityFindings.Count) finding(s)"
    $modSub    = if ($analysis.MissingModuleCount -gt 0) { "$($analysis.MissingModuleCount) missing" } else { "All available" }
    $cmdSub    = if ($analysis.MissingCmdCount -gt 0) { "$($analysis.MissingCmdCount) not found" } else { "All resolved" }

    [xml]$dlgXaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Static Analysis - $scriptName (MinISE v$($Script:AppVersion))"
        Width="910" Height="630" MinWidth="740" MinHeight="480"
        WindowStartupLocation="CenterOwner" Background="#F4F6F9">
    <DockPanel>
        <Border DockPanel.Dock="Top" Background="#1E293B" Padding="18,12">
            <DockPanel>
                <Border DockPanel.Dock="Right" Background="#1E40AF" CornerRadius="4" Padding="10,4" VerticalAlignment="Center">
                    <TextBlock Text="100% Static (no execution)" Foreground="#93C5FD" FontSize="11" FontWeight="SemiBold"/>
                </Border>
                <StackPanel>
                    <TextBlock Text="Static Analysis: $scriptName" Foreground="White" FontSize="15.5" FontWeight="Bold"/>
                    <TextBlock Text="$($analysis.LineCount) lines analyzed in $($analysis.ElapsedMs) ms via PowerShell AST" Foreground="#B8D0EB" FontSize="11.5" Margin="0,2,0,0"/>
                </StackPanel>
            </DockPanel>
        </Border>

        <UniformGrid DockPanel.Dock="Top" Columns="5" Margin="12,10,12,6">
            <Border Background="White" BorderBrush="#CBD5E1" BorderThickness="1" CornerRadius="5" Padding="10,8" Margin="0,0,6,0">
                <StackPanel>
                    <TextBlock Text="SYNTAX ERRORS" FontSize="10" FontWeight="Bold" Foreground="#64748B"/>
                    <TextBlock Text="$($analysis.Errors.Count)" FontSize="20" FontWeight="Bold" Foreground="$errColor" Margin="0,2,0,0"/>
                    <TextBlock Text="PowerShell Parser" FontSize="10.5" Foreground="#64748B"/>
                </StackPanel>
            </Border>
            <Border Background="White" BorderBrush="#CBD5E1" BorderThickness="1" CornerRadius="5" Padding="10,8" Margin="3,0,3,0">
                <StackPanel>
                    <TextBlock Text="DETECTED MODULES" FontSize="10" FontWeight="Bold" Foreground="#64748B"/>
                    <TextBlock Text="$($analysis.Modules.Count)" FontSize="20" FontWeight="Bold" Foreground="$modColor" Margin="0,2,0,0"/>
                    <TextBlock Text="$modSub" FontSize="10.5" Foreground="#64748B"/>
                </StackPanel>
            </Border>
            <Border Background="White" BorderBrush="#CBD5E1" BorderThickness="1" CornerRadius="5" Padding="10,8" Margin="3,0,3,0">
                <StackPanel>
                    <TextBlock Text="UNIQUE COMMANDS" FontSize="10" FontWeight="Bold" Foreground="#64748B"/>
                    <TextBlock Text="$($analysis.Commands.Count)" FontSize="20" FontWeight="Bold" Foreground="$cmdColor" Margin="0,2,0,0"/>
                    <TextBlock Text="$cmdSub" FontSize="10.5" Foreground="#64748B"/>
                </StackPanel>
            </Border>
            <Border Background="White" BorderBrush="#CBD5E1" BorderThickness="1" CornerRadius="5" Padding="10,8" Margin="6,0,0,0">
                <StackPanel>
                    <TextBlock Text="UNUSED VARIABLES" FontSize="10" FontWeight="Bold" Foreground="#64748B"/>
                    <TextBlock Text="$($analysis.UnusedVars.Count)" FontSize="20" FontWeight="Bold" Foreground="$varColor" Margin="0,2,0,0"/>
                    <TextBlock Text="Assigned, never read" FontSize="10.5" Foreground="#64748B"/>
                </StackPanel>
            </Border>
            <Border Background="White" BorderBrush="#CBD5E1" BorderThickness="1" CornerRadius="5" Padding="10,8" Margin="6,0,0,0">
                <StackPanel>
                    <TextBlock Text="SECURITY (SOC)" FontSize="10" FontWeight="Bold" Foreground="#64748B"/>
                    <TextBlock Text="$($analysis.SecurityRiskLevel)" FontSize="20" FontWeight="Bold" Foreground="$secColor" Margin="0,2,0,0"/>
                    <TextBlock Text="$secSub" FontSize="10.5" Foreground="#64748B"/>
                </StackPanel>
            </Border>
        </UniformGrid>

        <Border DockPanel.Dock="Bottom" Background="#E2E8F0" BorderBrush="#CBD5E1" BorderThickness="0,1,0,0" Padding="12,8">
            <DockPanel>
                <Button Name="BtnInsertRequires" DockPanel.Dock="Left" Content="Insert #Requires -Modules"
                        Padding="12,5" Background="#2B6CB0" Foreground="White" FontWeight="SemiBold"
                        ToolTip="Add or update #Requires -Modules directive at the top of the script"/>
                <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
                    <TextBlock Text="Double-click a row to jump to line (window stays open)" VerticalAlignment="Center" Foreground="#475569" FontSize="11" Margin="0,0,12,0"/>
                    <Button Name="BtnRefreshAnalysis" Content="Refresh" Padding="10,5" Margin="0,0,8,0" ToolTip="Re-run static analysis on the active script"/>
                    <Button Name="BtnCopyReport" Content="Copy Report" Padding="10,5" Margin="0,0,8,0"/>
                    <Button Name="BtnCloseAnalysis" Content="Close" Width="85" Padding="10,5" Background="#1E293B" Foreground="White" FontWeight="SemiBold" IsCancel="True"/>
                </StackPanel>
            </DockPanel>
        </Border>

        <TabControl Name="AnalysisTabs" Margin="12,4,12,8" Background="White" BorderBrush="#CBD5E1">
            <TabItem Header="Modules ($($analysis.Modules.Count))">
                <DataGrid Name="GridModules" AutoGenerateColumns="False" IsReadOnly="True"
                          HeadersVisibility="Column" GridLinesVisibility="Horizontal"
                          HorizontalGridLinesBrush="#E2E8F0" AlternatingRowBackground="#F8FAFC"
                          RowHeight="25" FontFamily="Consolas" FontSize="12" BorderThickness="0">
                    <DataGrid.Columns>
                        <DataGridTextColumn Header="Module" Binding="{Binding Module}" Width="220" FontWeight="Bold"/>
                        <DataGridTextColumn Header="Status" Binding="{Binding Status}" Width="175"/>
                        <DataGridTextColumn Header="Origin" Binding="{Binding Origins}" Width="135"/>
                        <DataGridTextColumn Header="Cmds" Binding="{Binding CommandCount}" Width="55"/>
                        <DataGridTextColumn Header="Detected Commands" Binding="{Binding CommandsList}" Width="*"/>
                    </DataGrid.Columns>
                </DataGrid>
            </TabItem>

            <TabItem Header="Commands ($($analysis.Commands.Count))">
                <DataGrid Name="GridCommands" AutoGenerateColumns="False" IsReadOnly="True"
                          HeadersVisibility="Column" GridLinesVisibility="Horizontal"
                          HorizontalGridLinesBrush="#E2E8F0" AlternatingRowBackground="#F8FAFC"
                          RowHeight="25" FontFamily="Consolas" FontSize="12" BorderThickness="0">
                    <DataGrid.Columns>
                        <DataGridTextColumn Header="Command" Binding="{Binding Command}" Width="230" FontWeight="Bold"/>
                        <DataGridTextColumn Header="Type" Binding="{Binding Type}" Width="175"/>
                        <DataGridTextColumn Header="Module" Binding="{Binding Module}" Width="210"/>
                        <DataGridTextColumn Header="Calls" Binding="{Binding Count}" Width="60"/>
                        <DataGridTextColumn Header="Lines" Binding="{Binding Lines}" Width="*"/>
                    </DataGrid.Columns>
                </DataGrid>
            </TabItem>

            <TabItem Header="Errors &amp; Variables ($($analysis.Diagnostics.Count))">
                <DataGrid Name="GridDiagnostics" AutoGenerateColumns="False" IsReadOnly="True"
                          HeadersVisibility="Column" GridLinesVisibility="Horizontal"
                          HorizontalGridLinesBrush="#E2E8F0" AlternatingRowBackground="#F8FAFC"
                          RowHeight="27" FontFamily="Consolas" FontSize="12" BorderThickness="0">
                    <DataGrid.Columns>
                        <DataGridTextColumn Header="Type" Binding="{Binding Severity}" Width="145" FontWeight="Bold"/>
                        <DataGridTextColumn Header="Line" Binding="{Binding Line}" Width="60"/>
                        <DataGridTextColumn Header="Detail" Binding="{Binding Detail}" Width="*"/>
                        <DataGridTemplateColumn Header="Action" Width="115">
                            <DataGridTemplateColumn.CellTemplate>
                                <DataTemplate>
                                    <Button Content="{Binding ActionLabel}"
                                            Visibility="{Binding ButtonVisibility}"
                                            IsEnabled="{Binding CanComment}"
                                            Tag="{Binding}"
                                            Padding="8,1" Margin="2,1" FontSize="11"
                                            FontFamily="Segoe UI" FontWeight="SemiBold"
                                            Background="#EDF2F7" Foreground="#1A202C" BorderBrush="#CBD5E1"/>
                                </DataTemplate>
                            </DataGridTemplateColumn.CellTemplate>
                        </DataGridTemplateColumn>
                    </DataGrid.Columns>
                </DataGrid>
            </TabItem>
            
            <TabItem Header="Security (SOC) ($($analysis.SecurityFindings.Count))">
                <DockPanel>
                    <Border DockPanel.Dock="Top" Background="#F8FAFC" BorderBrush="#E2E8F0" BorderThickness="0,0,0,1" Padding="10,8">
                        <StackPanel>
                            <TextBlock Name="TxtSecRiskHeader" FontSize="12.5" FontWeight="Bold" Foreground="$secColor"/>
                            <TextBlock Name="TxtSecCapabilities" FontSize="11.5" Foreground="#334155" TextWrapping="Wrap" Margin="0,3,0,0"/>
                        </StackPanel>
                    </Border>
                    <DataGrid Name="GridSecurity" AutoGenerateColumns="False" IsReadOnly="True"
                              HeadersVisibility="Column" GridLinesVisibility="Horizontal"
                              HorizontalGridLinesBrush="#E2E8F0" AlternatingRowBackground="#F8FAFC"
                              RowHeight="25" FontFamily="Consolas" FontSize="12" BorderThickness="0">
                        <DataGrid.Columns>
                            <DataGridTextColumn Header="Severity" Binding="{Binding Severity}" Width="85" FontWeight="Bold"/>
                            <DataGridTextColumn Header="Category" Binding="{Binding Category}" Width="125"/>
                            <DataGridTextColumn Header="Line" Binding="{Binding Line}" Width="55"/>
                            <DataGridTextColumn Header="Rule" Binding="{Binding Rule}" Width="155" FontWeight="SemiBold"/>
                            <DataGridTextColumn Header="Detail" Binding="{Binding Detail}" Width="*"/>
                        </DataGrid.Columns>
                    </DataGrid>
                </DockPanel>
            </TabItem>


            <TabItem Header="Text Report">
                <TextBox Name="TxtFullReport" IsReadOnly="True" FontFamily="Consolas" FontSize="12"
                         VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto"
                         BorderThickness="0" Padding="10" Background="#F8FAFC"/>
            </TabItem>
        </TabControl>
    </DockPanel>
</Window>
"@

    $dlg = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $dlgXaml))
    $dlg.Owner = $Window
    if ($null -ne $Script:AppIconSource) { $dlg.Icon = $Script:AppIconSource }

    $gridModules     = $dlg.FindName("GridModules")
    $gridCommands    = $dlg.FindName("GridCommands")
    $gridDiagnostics = $dlg.FindName("GridDiagnostics")
    $txtFullReport   = $dlg.FindName("TxtFullReport")

    $gridSecurity       = $dlg.FindName("GridSecurity")
    $txtSecRiskHeader   = $dlg.FindName("TxtSecRiskHeader")
    $txtSecCapabilities = $dlg.FindName("TxtSecCapabilities")

    $btnInsertReq    = $dlg.FindName("BtnInsertRequires")
    $btnRefreshAna   = $dlg.FindName("BtnRefreshAnalysis")
    $btnCopyReport   = $dlg.FindName("BtnCopyReport")
    $btnCloseAna     = $dlg.FindName("BtnCloseAnalysis")
    $analysisTabs    = $dlg.FindName("AnalysisTabs")

    $gridModules.ItemsSource     = $analysis.Modules
    $gridCommands.ItemsSource    = $analysis.Commands
    $gridDiagnostics.ItemsSource = $analysis.Diagnostics
    $txtFullReport.Text          = $analysis.TextReport
    
    $gridSecurity.ItemsSource = $analysis.SecurityFindings
    $txtSecRiskHeader.Text    = "Overall Risk: $($analysis.SecurityRiskLevel) ($($analysis.SecurityFindings.Count) finding(s))"
    if ($analysis.SecurityCapabilities.Count -gt 0) {
        $txtSecCapabilities.Text = "What this script does: " + ($analysis.SecurityCapabilities -join " | ")
    } else {
        $txtSecCapabilities.Text = "What this script does: No high-risk capabilities detected by static AST/pattern rules."
    }

    # Focus Errors & Variables tab automatically if syntax errors or unused variables exist
    if ($analysis.Errors.Count -gt 0 -or ($analysis.Modules.Count -eq 0 -and $analysis.UnusedVars.Count -gt 0)) {
        $analysisTabs.SelectedIndex = 2
    }

    # Enable #Requires button only if external non-core modules were found
    if ($analysis.RequiresModules.Count -eq 0) {
        $btnInsertReq.IsEnabled = $false
        $btnInsertReq.Opacity   = 0.45
    }

    # Persist non-modal dialog state in $Script:AnalysisContext (local variables go out of scope after $dlg.Show())
    $Script:AnalysisWindow  = $dlg
    $Script:AnalysisContext = @{
        Window   = $dlg
        Editor   = $editor
        Tab      = $currentTab
        Analysis = $analysis
    }

    $gridCommands.Add_MouseDoubleClick({
        $sel = $this.SelectedItem
        $ctx = $Script:AnalysisContext
        if ($null -ne $sel -and $sel.FirstLine -gt 0 -and $null -ne $ctx -and $null -ne $ctx.Editor) {
            $ed = $ctx.Editor
            if ($null -ne $ctx.Tab -and $Tabs.Items.Contains($ctx.Tab)) {
                $Tabs.SelectedItem = $ctx.Tab
            }
            $ln = [Math]::Min([int]$sel.FirstLine, $ed.LineCount)
            $lineObj = $ed.Document.GetLineByNumber($ln)
            $ed.Select($lineObj.Offset, $lineObj.Length)
            $ed.ScrollToLine($ln)
            [void]$Window.Activate()
            [void]$ed.Focus()
        }
    })

    $gridDiagnostics.Add_MouseDoubleClick({
        $sel = $this.SelectedItem
        $ctx = $Script:AnalysisContext
        if ($null -ne $sel -and $sel.Line -gt 0 -and $null -ne $ctx -and $null -ne $ctx.Editor) {
            $ed = $ctx.Editor
            if ($null -ne $ctx.Tab -and $Tabs.Items.Contains($ctx.Tab)) {
                $Tabs.SelectedItem = $ctx.Tab
            }
            $ln = [Math]::Min([int]$sel.Line, $ed.LineCount)
            $lineObj = $ed.Document.GetLineByNumber($ln)
            $ed.Select($lineObj.Offset, $lineObj.Length)
            $ed.ScrollToLine($ln)
            [void]$Window.Activate()
            [void]$ed.Focus()
        }
    })

    $gridSecurity.Add_MouseDoubleClick({
        $sel = $this.SelectedItem
        $ctx = $Script:AnalysisContext
        if ($null -ne $sel -and $sel.Line -gt 0 -and $null -ne $ctx -and $null -ne $ctx.Editor) {
            $ed = $ctx.Editor
            if ($null -ne $ctx.Tab -and $Tabs.Items.Contains($ctx.Tab)) {
                $Tabs.SelectedItem = $ctx.Tab
            }
            $ln = [Math]::Min([int]$sel.Line, $ed.LineCount)
            $lineObj = $ed.Document.GetLineByNumber($ln)
            $ed.Select($lineObj.Offset, $lineObj.Length)
            $ed.ScrollToLine($ln)
            [void]$Window.Activate()
            [void]$ed.Focus()
        }
    })

    # Handle individual "Comment line" button clicks inside GridDiagnostics
    $gridDiagnostics.AddHandler(
        [System.Windows.Controls.Primitives.ButtonBase]::ClickEvent,
        [System.Windows.RoutedEventHandler]{
            param($sender, $e)
            $src = $e.OriginalSource -as [System.Windows.DependencyObject]
            while ($null -ne $src -and -not ($src -is [System.Windows.Controls.Button])) {
                $src = [System.Windows.Media.VisualTreeHelper]::GetParent($src)
            }
            $btn = $src -as [System.Windows.Controls.Button]
            if ($null -eq $btn) { return }

            $item = $btn.Tag
            if ($null -eq $item -or -not $item.CanComment) { return }

            $ctx = $Script:AnalysisContext
            $ed  = if ($null -ne $ctx -and $null -ne $ctx.Editor) {
                $ctx.Editor
            } elseif ($Tabs.SelectedItem -and $Tabs.SelectedItem.Content -is [ICSharpCode.AvalonEdit.TextEditor]) {
                [ICSharpCode.AvalonEdit.TextEditor]$Tabs.SelectedItem.Content
            } else {
                $null
            }
            if ($null -eq $ed) { return }

            if ($null -ne $ctx -and $null -ne $ctx.Tab -and $Tabs.Items.Contains($ctx.Tab)) {
                $Tabs.SelectedItem = $ctx.Tab
            }

            $targetLn = [int]$item.Line
            if ($targetLn -ge 1 -and $targetLn -le $ed.Document.LineCount) {
                $docLine  = $ed.Document.GetLineByNumber($targetLn)
                $lineText = $ed.Document.GetText($docLine.Offset, $docLine.Length)

                # If user inserted/deleted lines above in parallel, locate the closest matching assignment
                if (-not [string]::IsNullOrWhiteSpace($item.VarName) -and $lineText -notmatch ('\$' + [regex]::Escape($item.VarName) + '\b')) {
                    for ($offset = 1; $offset -le $ed.Document.LineCount; $offset++) {
                        $foundMatch = $false
                        foreach ($cand in @($targetLn - $offset, $targetLn + $offset)) {
                            if ($cand -ge 1 -and $cand -le $ed.Document.LineCount) {
                                $candLine = $ed.Document.GetLineByNumber($cand)
                                $candText = $ed.Document.GetText($candLine.Offset, $candLine.Length)
                                if ($candText -match ('^\s*\$' + [regex]::Escape($item.VarName) + '\s*=')) {
                                    $targetLn   = $cand
                                    $docLine    = $candLine
                                    $lineText   = $candText
                                    $foundMatch = $true
                                    break
                                }
                            }
                        }
                        if ($foundMatch) { break }
                    }
                }

                if ($lineText -notmatch '^\s*#') {
                    if ($lineText -match '^(\s*)(.*)$') {
                        $commented = "$($Matches[1])# $($Matches[2])"
                    } else {
                        $commented = "# $lineText"
                    }
                    $ed.Document.Replace($docLine.Offset, $docLine.Length, $commented)
                }

                $updatedLine = $ed.Document.GetLineByNumber($targetLn)
                $ed.Select($updatedLine.Offset, $updatedLine.Length)
                $ed.ScrollToLine($targetLn)

                $item.CanComment  = $false
                $item.ActionLabel = "Commented"
                $btn.IsEnabled    = $false
                $btn.Content      = "Commented"
                $btn.Opacity      = 0.55
                $StatusText.Text  = "Commented out line $targetLn (`$$($item.VarName))."
            }
            $e.Handled = $true
        }
    )

    $btnInsertReq.Add_Click({
        $ctx = $Script:AnalysisContext
        if ($null -eq $ctx -or $null -eq $ctx.Editor -or $null -eq $ctx.Analysis) { return }
        $ed  = $ctx.Editor
        $ana = $ctx.Analysis
        $reqLine = "#Requires -Modules " + ($ana.RequiresModules -join ", ")
        $docText = $ed.Text
        if ($docText -match '(?m)^#Requires\s+-Modules\b.*$') {
            $newDocText = [regex]::Replace($docText, '(?m)^#Requires\s+-Modules\b.*$', $reqLine, 1)
        } elseif ($docText -match '(?m)^(#Requires\s+-Version\b.*(?:\r?\n))') {
            $newDocText = $docText.Insert($Matches[0].Length, "$reqLine`r`n")
        } else {
            $newDocText = "$reqLine`r`n$docText"
        }
        $ed.Document.BeginUpdate()
        $ed.Document.Text = $newDocText
        $ed.Document.EndUpdate()
        $StatusText.Text = "Directive inserted: $reqLine"
        [void]$Window.Activate()
        [void]$ed.Focus()
    })

    $btnRefreshAna.Add_Click({
        Show-ScriptAnalysisDialog
    })

    $btnCopyReport.Add_Click({
        $ctx = $Script:AnalysisContext
        if ($null -ne $ctx -and $null -ne $ctx.Analysis) {
            [System.Windows.Clipboard]::SetText($ctx.Analysis.TextReport)
            $StatusText.Text = "Analysis report copied to clipboard."
        }
    })

    $btnCloseAna.Add_Click({
        if ($null -ne $Script:AnalysisWindow) {
            $Script:AnalysisWindow.Close()
        }
    })

    $dlg.Add_Closed({
        $Script:AnalysisWindow  = $null
        $Script:AnalysisContext = $null
    })

    # Non-modal .Show() so user can scroll, edit, and run in the main window in parallel
    $dlg.Show()
}

$BtnAnalyze.Add_Click({ Show-ScriptAnalysisDialog })

$BtnRunAll.Add_Click({ Invoke-EditorCode -SelectionOnly $false })
$BtnRunSel.Add_Click({ Invoke-EditorCode -SelectionOnly $true })
$BtnClearOut.Add_Click({ Clear-MinIseConsole })

$BtnResetSession.Add_Click({
    $Script:ExecTimer.Stop()
    Restore-ConsoleRedirection
    if ($Script:ActivePowerShell) {
        try { $Script:ActivePowerShell.Stop() } catch {}
        $Script:ActivePowerShell = $null
    }
    $Script:CustomHost.MinUI.ShowLinePrefix        = $false
    $Script:CustomHost.MinUI.CurrentScriptLine     = 0
    $Script:CustomHost.MinUI.CurrentScriptLineText = ""
    $Script:RunStopwatch = $null
    Set-ExecutionUiState -IsRunning $false
    $StatusScriptMetrics.Text = "Script [Idle] : --:-- | CPU    --% | RAM     -- MB | Net      -- KB ( - TCP)"
    $StatusScriptMetrics.Foreground = "#9AE6B4"
    $Script:Runspace.Close()
    $Script:Runspace.Dispose()
    $Script:Runspace = New-PersistentRunspace
    [System.GC]::Collect()
    Write-Console "=== PowerShell 7 session reset ($env:USERPROFILE) ===" "#FFFF00"
})

Set-CommandPaneVisibility -Visible $Script:ShowCmdPane

$openedStartup = $false
if ($FilePath -and $FilePath.Count -gt 0) {
    foreach ($fp in $FilePath) {
        if (-not [string]::IsNullOrWhiteSpace($fp) -and (Test-Path $fp)) {
            Open-ScriptFile -FilePath $fp
            $openedStartup = $true
        }
    }
}

if (-not $openedStartup) {
    $SampleCode = @"
# PowerShell 7 MinISE v$($Script:AppVersion) (Ctrl+Space = Autocomplete, F5 = Run, F8 = Selection)
`$Message = "Ready on PowerShell 7!"
`$PSVersionTable.PSVersion
"@
    Add-EditorTab -Content $SampleCode -MarkModified $false
}

Update-ResourceMetrics
$modeBanner = if ($Script:IsAdmin) { "Admin Mode" } else { "User Mode" }
Write-Console "MinISE v$($Script:AppVersion) ($modeBanner | PS $($PSVersionTable.PSVersion) | $((Get-Location).Path))" "#EEEDF0"

Update-SplashStatus -Message "Ouverture de l'interface..."

$Window.Add_ContentRendered({
    if ($null -ne $Script:SplashWindow) {
        try {
            $Script:SplashWindow.Close()
            $Script:SplashWindow = $null
        } catch {}
    }
    try {
        if ($Window.WindowState -eq [System.Windows.WindowState]::Minimized) {
            $Window.WindowState = [System.Windows.WindowState]::Normal
        }
        $Window.Topmost = $true
        [void]$Window.Activate()
        $hwnd = (New-Object System.Windows.Interop.WindowInteropHelper($Window)).Handle
        [MinIseLauncher]::ForceForeground($hwnd)
        $Window.Topmost = $false
        if ($Tabs.SelectedItem -and $Tabs.SelectedItem.Content -is [ICSharpCode.AvalonEdit.TextEditor]) {
            [void]([ICSharpCode.AvalonEdit.TextEditor]$Tabs.SelectedItem.Content).Focus()
        }
    } catch {}
})

$miSelfPath = $PSCommandPath
$Window.Add_SourceInitialized({
    param($miSender, $miArgs)
    if (-not $miSelfPath) { return }
    $miHwnd = ([System.Windows.Interop.WindowInteropHelper]::new($miSender)).Handle
    $miPwsh = @(
        (Join-Path $env:ProgramFiles "PowerShell\7\pwsh.exe"),
        (Join-Path $env:LOCALAPPDATA "Microsoft\WindowsApps\pwsh.exe"),
        (Get-Process -Id $PID).Path
    ) | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Leaf) } | Select-Object -First 1
    $miCon  = Join-Path $env:SystemRoot "System32\conhost.exe"
    $miIco  = Join-Path (Split-Path -Parent $miSelfPath) "MinISE.ico"
    $miCmd  = '"{0}" --headless "{1}" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{2}" -HideConsole' -f $miCon, $miPwsh, $miSelfPath
    [void][MinIseTaskbar]::StampWindow($miHwnd, "Coworkom.MinISE", $miCmd, $miIco, "MinISE")
})
$Window.Add_Loaded({
    param($miSender, $miArgs)
    $miTitleRefresh = $miSender.Title
    if ($miTitleRefresh) {
        $miSender.Title = $miTitleRefresh + " "
        $miSender.Title = $miTitleRefresh
    }
})
Sync-MinIseUninstallRegistry
# --- v2.28: Pane Layouts, Script Restore Bar, External PS7 & Remote PS7 ---
$WorkRowScript       = $Window.FindName("WorkRowScript")
$WorkRowSplitter     = $Window.FindName("WorkRowSplitter")
$WorkRowConsole      = $Window.FindName("WorkRowConsole")
$WorkColScript       = $Window.FindName("WorkColScript")
$WorkColSplitter     = $Window.FindName("WorkColSplitter")
$WorkColConsole      = $Window.FindName("WorkColConsole")
$WorkSplitter        = $Window.FindName("WorkSplitter")
$ConsoleBorder       = $Window.FindName("ConsoleBorder")
$ScriptRestoreBar    = $Window.FindName("ScriptRestoreBar")
$BtnRestoreScript    = $Window.FindName("BtnRestoreScript")
$BtnLayoutTopBottom  = $Window.FindName("BtnLayoutTopBottom")
$BtnLayoutSideBySide = $Window.FindName("BtnLayoutSideBySide")
$BtnLayoutFullScript = $Window.FindName("BtnLayoutFullScript")
$BtnExtPs7           = $Window.FindName("BtnExtPs7")
$BtnRemotePs7        = $Window.FindName("BtnRemotePs7")

$Script:PaneLayoutMode = 'TopBottom'

function Set-MinIseLayout {
    param([ValidateSet('TopBottom','SideBySide','FullScript')][string]$Mode)
    $Script:PaneLayoutMode = $Mode
    $ScriptRestoreBar.Visibility = [System.Windows.Visibility]::Collapsed
    if ($Mode -eq 'TopBottom') {
        $WorkRowScript.Height   = New-Object System.Windows.GridLength(2, [System.Windows.GridUnitType]::Star)
        $WorkRowSplitter.Height = New-Object System.Windows.GridLength(6)
        $WorkRowConsole.Height  = New-Object System.Windows.GridLength(1, [System.Windows.GridUnitType]::Star)
        $WorkColScript.Width    = New-Object System.Windows.GridLength(1, [System.Windows.GridUnitType]::Star)
        $WorkColSplitter.Width  = New-Object System.Windows.GridLength(0)
        $WorkColConsole.Width   = New-Object System.Windows.GridLength(0)
        [System.Windows.Controls.Grid]::SetRow($Tabs, 0); [System.Windows.Controls.Grid]::SetColumn($Tabs, 0)
        [System.Windows.Controls.Grid]::SetRow($WorkSplitter, 1); [System.Windows.Controls.Grid]::SetColumn($WorkSplitter, 0)
        [System.Windows.Controls.Grid]::SetRow($ConsoleBorder, 2); [System.Windows.Controls.Grid]::SetColumn($ConsoleBorder, 0)
        $WorkSplitter.Width = [double]::NaN; $WorkSplitter.Height = 6
        $WorkSplitter.ResizeDirection = [System.Windows.Controls.GridResizeDirection]::Rows
        $WorkSplitter.Visibility  = [System.Windows.Visibility]::Visible
        $ConsoleBorder.Visibility = [System.Windows.Visibility]::Visible
        $Tabs.Margin          = New-Object System.Windows.Thickness(4,4,4,0)
        $ConsoleBorder.Margin = New-Object System.Windows.Thickness(4,0,4,4)
    } elseif ($Mode -eq 'SideBySide') {
        $WorkRowScript.Height   = New-Object System.Windows.GridLength(1, [System.Windows.GridUnitType]::Star)
        $WorkRowSplitter.Height = New-Object System.Windows.GridLength(0)
        $WorkRowConsole.Height  = New-Object System.Windows.GridLength(0)
        $WorkColScript.Width    = New-Object System.Windows.GridLength(1, [System.Windows.GridUnitType]::Star)
        $WorkColSplitter.Width  = New-Object System.Windows.GridLength(6)
        $WorkColConsole.Width   = New-Object System.Windows.GridLength(1, [System.Windows.GridUnitType]::Star)
        [System.Windows.Controls.Grid]::SetRow($Tabs, 0); [System.Windows.Controls.Grid]::SetColumn($Tabs, 0)
        [System.Windows.Controls.Grid]::SetRow($WorkSplitter, 0); [System.Windows.Controls.Grid]::SetColumn($WorkSplitter, 1)
        [System.Windows.Controls.Grid]::SetRow($ConsoleBorder, 0); [System.Windows.Controls.Grid]::SetColumn($ConsoleBorder, 2)
        $WorkSplitter.Height = [double]::NaN; $WorkSplitter.Width = 6
        $WorkSplitter.ResizeDirection = [System.Windows.Controls.GridResizeDirection]::Columns
        $WorkSplitter.Visibility  = [System.Windows.Visibility]::Visible
        $ConsoleBorder.Visibility = [System.Windows.Visibility]::Visible
        $Tabs.Margin          = New-Object System.Windows.Thickness(4,4,0,4)
        $ConsoleBorder.Margin = New-Object System.Windows.Thickness(0,4,4,4)
    } else {
        $WorkRowScript.Height   = New-Object System.Windows.GridLength(1, [System.Windows.GridUnitType]::Star)
        $WorkRowSplitter.Height = New-Object System.Windows.GridLength(0)
        $WorkRowConsole.Height  = New-Object System.Windows.GridLength(0)
        $WorkColScript.Width    = New-Object System.Windows.GridLength(1, [System.Windows.GridUnitType]::Star)
        $WorkColSplitter.Width  = New-Object System.Windows.GridLength(0)
        $WorkColConsole.Width   = New-Object System.Windows.GridLength(0)
        [System.Windows.Controls.Grid]::SetRow($Tabs, 0); [System.Windows.Controls.Grid]::SetColumn($Tabs, 0)
        $WorkSplitter.Visibility  = [System.Windows.Visibility]::Collapsed
        $ConsoleBorder.Visibility = [System.Windows.Visibility]::Collapsed
        $Tabs.Margin = New-Object System.Windows.Thickness(4)
    }
}

$Tabs.Add_SizeChanged({
    if ($Script:PaneLayoutMode -eq 'TopBottom') {
        $ScriptRestoreBar.Visibility = if ($Tabs.ActualHeight -lt 24) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    } elseif ($Script:PaneLayoutMode -eq 'SideBySide') {
        $ScriptRestoreBar.Visibility = if ($Tabs.ActualWidth -lt 24) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    }
})

$BtnRestoreScript.Add_Click({ Set-MinIseLayout -Mode $Script:PaneLayoutMode })
$BtnLayoutTopBottom.Add_Click({ Set-MinIseLayout -Mode 'TopBottom' })
$BtnLayoutSideBySide.Add_Click({ Set-MinIseLayout -Mode 'SideBySide' })
$BtnLayoutFullScript.Add_Click({ Set-MinIseLayout -Mode 'FullScript' })

$BtnExtPs7.Add_Click({
    $wd = (Get-Location).Path
    try {
        $cur = $Tabs.SelectedItem
        if ($cur -and $cur.Tag -and $cur.Tag.FilePath -and (Test-Path -LiteralPath $cur.Tag.FilePath)) {
            $wd = Split-Path -Path $cur.Tag.FilePath -Parent
        }
    } catch {}
    $pwshExe = (Get-Process -Id $PID).Path
    Start-Process -FilePath $pwshExe -ArgumentList @('-NoExit') -WorkingDirectory $wd
})

$BtnRemotePs7.Add_Click({
    $dlg = New-Object System.Windows.Window
    $dlg.Title = "New Remote PowerShell 7 Session"
    $dlg.Width = 420; $dlg.SizeToContent = 'Height'
    $dlg.WindowStartupLocation = 'CenterOwner'; $dlg.Owner = $Window
    $dlg.ResizeMode = 'NoResize'; $dlg.Background = '#F5F6F7'

    $g = New-Object System.Windows.Controls.Grid
    $g.Margin = New-Object System.Windows.Thickness(14)
    0..3 | ForEach-Object { [void]$g.RowDefinitions.Add((New-Object System.Windows.Controls.RowDefinition -Property @{ Height = 'Auto' })) }
    [void]$g.ColumnDefinitions.Add((New-Object System.Windows.Controls.ColumnDefinition -Property @{ Width = '110' }))
    [void]$g.ColumnDefinitions.Add((New-Object System.Windows.Controls.ColumnDefinition -Property @{ Width = '*' }))

    $lblHost = New-Object System.Windows.Controls.TextBlock -Property @{ Text = 'Computer:'; VerticalAlignment = 'Center'; Margin = '0,0,8,8' }
    $txtHost = New-Object System.Windows.Controls.TextBox -Property @{ Height = 26; Margin = '0,0,0,8'; VerticalContentAlignment = 'Center' }
    [System.Windows.Controls.Grid]::SetRow($lblHost, 0); [System.Windows.Controls.Grid]::SetColumn($lblHost, 0)
    [System.Windows.Controls.Grid]::SetRow($txtHost, 0); [System.Windows.Controls.Grid]::SetColumn($txtHost, 1)

    $lblUser = New-Object System.Windows.Controls.TextBlock -Property @{ Text = 'User name:'; VerticalAlignment = 'Center'; Margin = '0,0,8,8' }
    $txtUser = New-Object System.Windows.Controls.TextBox -Property @{ Height = 26; Margin = '0,0,0,8'; VerticalContentAlignment = 'Center' }
    [System.Windows.Controls.Grid]::SetRow($lblUser, 1); [System.Windows.Controls.Grid]::SetColumn($lblUser, 0)
    [System.Windows.Controls.Grid]::SetRow($txtUser, 1); [System.Windows.Controls.Grid]::SetColumn($txtUser, 1)

    $lblHint = New-Object System.Windows.Controls.TextBlock -Property @{
        Text = 'Leave User name blank to use current credentials. Password will be prompted on connect.'
        TextWrapping = 'Wrap'; Foreground = '#4A5568'; FontSize = 11.5; Margin = '0,2,0,12'
    }
    [System.Windows.Controls.Grid]::SetRow($lblHint, 2); [System.Windows.Controls.Grid]::SetColumnSpan($lblHint, 2)

    $sp = New-Object System.Windows.Controls.StackPanel -Property @{ Orientation = 'Horizontal'; HorizontalAlignment = 'Right' }
    $btnOk = New-Object System.Windows.Controls.Button -Property @{ Content = 'Connect'; Width = 86; Height = 26; Margin = '0,0,8,0'; IsDefault = $true }
    $btnCa = New-Object System.Windows.Controls.Button -Property @{ Content = 'Cancel'; Width = 86; Height = 26; IsCancel = $true }
    [void]$sp.Children.Add($btnOk); [void]$sp.Children.Add($btnCa)
    [System.Windows.Controls.Grid]::SetRow($sp, 3); [System.Windows.Controls.Grid]::SetColumnSpan($sp, 2)

    $btnOk.Add_Click({
        $h = $txtHost.Text.Trim()
        if ([string]::IsNullOrWhiteSpace($h)) { return }
        $u = $txtUser.Text.Trim()
        $hEsc = $h.Replace("'", "''")
        $cmd  = if ([string]::IsNullOrWhiteSpace($u)) {
            "Enter-PSSession -ComputerName '$hEsc'"
        } else {
            $uEsc = $u.Replace("'", "''")
            "Enter-PSSession -ComputerName '$hEsc' -Credential '$uEsc'"
        }
        $pwshExe = (Get-Process -Id $PID).Path
        Start-Process -FilePath $pwshExe -ArgumentList @('-NoExit', '-Command', $cmd)
        $dlg.DialogResult = $true
        $dlg.Close()
    })

    [void]$g.Children.Add($lblHost); [void]$g.Children.Add($txtHost)
    [void]$g.Children.Add($lblUser); [void]$g.Children.Add($txtUser)
    [void]$g.Children.Add($lblHint); [void]$g.Children.Add($sp)
    $dlg.Content = $g
    $dlg.Add_ContentRendered({ [void]$txtHost.Focus() })
    [void]$dlg.ShowDialog()
})
# --- End v2.28 ---
[void]$Window.ShowDialog()

} finally {
    if ($null -ne $Script:SplashWindow) {
        try {
            $Script:SplashWindow.Close()
            $Script:SplashWindow = $null
        } catch {}
    }
    if ($null -ne $Script:ExecTimer) { $Script:ExecTimer.Stop() }
    if ($null -ne $Script:MetricsTimer) { $Script:MetricsTimer.Stop() }
    if ($null -ne $Script:SyntaxTimer) { $Script:SyntaxTimer.Stop() }
    if (Get-Command Restore-ConsoleRedirection -ErrorAction SilentlyContinue) {
        Restore-ConsoleRedirection
    }
    if ($null -ne $Script:Runspace) {
        try {
            $Script:Runspace.Close()
            $Script:Runspace.Dispose()
        } catch {}
    }
}











