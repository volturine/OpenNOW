# Compares what OpenNOW and GeForce NOW cost on this PC. No administrator rights needed.
# Writes OpenNOW-usage-report.zip to the desktop; nothing is sent anywhere.
& {
$ErrorActionPreference = 'SilentlyContinue'
$seconds = [int]$env:OPENNOW_USAGE_SECONDS
$cores = [Environment]::ProcessorCount
$work = Join-Path $env:TEMP ("opennow-usage-" + [Guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory $work

if (-not ('OpenNowUsage' -as [type])) { Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class OpenNowUsage {
    [StructLayout(LayoutKind.Sequential)] public struct Rect { public int L, T, R, B; }
    [DllImport("kernel32.dll")] static extern IntPtr OpenThread(uint access, bool inherit, uint id);
    [DllImport("kernel32.dll")] static extern bool QueryThreadCycleTime(IntPtr thread, out ulong cycles);
    [DllImport("kernel32.dll")] static extern bool QueryProcessCycleTime(IntPtr process, out ulong cycles);
    [DllImport("kernel32.dll")] static extern IntPtr OpenProcess(uint access, bool inherit, uint id);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr handle);
    [DllImport("kernel32.dll")] static extern IntPtr LocalFree(IntPtr value);
    [DllImport("kernel32.dll")] static extern int GetThreadDescription(IntPtr thread, out IntPtr text);
    [DllImport("ntdll.dll")] static extern int NtQueryInformationThread(IntPtr thread, int kind, out IntPtr value, int size, IntPtr unused);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr window, out uint process);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr window);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr window, out Rect rect);
    // Times from the scheduler tick miss short timer wake-ups; cycle counts do not.
    public static double ThreadCycles(int id) {
        IntPtr thread = OpenThread(0x0800, false, (uint)id); ulong cycles = 0;
        if (thread == IntPtr.Zero) return -1;
        try { return QueryThreadCycleTime(thread, out cycles) ? (double)cycles : -1; } finally { CloseHandle(thread); }
    }
    public static double ProcessCycles(int id) {
        IntPtr process = OpenProcess(0x1000, false, (uint)id); ulong cycles = 0;
        if (process == IntPtr.Zero) return -1;
        try { return QueryProcessCycleTime(process, out cycles) ? (double)cycles : -1; } finally { CloseHandle(process); }
    }
    public static string ThreadName(int id) {
        IntPtr thread = OpenThread(0x0800, false, (uint)id), text;
        if (thread == IntPtr.Zero) return "";
        try {
            if (GetThreadDescription(thread, out text) < 0 || text == IntPtr.Zero) return "";
            string name = Marshal.PtrToStringUni(text); LocalFree(text); return name;
        } catch { return ""; } finally { CloseHandle(thread); }
    }
    public static long ThreadStart(int id) {
        IntPtr thread = OpenThread(0x0040, false, (uint)id), value;
        if (thread == IntPtr.Zero) return 0;
        try { return NtQueryInformationThread(thread, 9, out value, IntPtr.Size, IntPtr.Zero) == 0 ? value.ToInt64() : 0; }
        finally { CloseHandle(thread); }
    }
}
'@ }

function Get-Targets {
    Get-Process | Where-Object { $_.ProcessName -match '^(opennow|geforcenow|gfn|nvcontainer|nvidia app|dwm$)' }
}

$names = @{}
function Get-ThreadLabel($process, $id) {
    $key = "$($process.Id)/$id"
    if ($names[$key]) { return $names[$key] }
    $label = [OpenNowUsage]::ThreadName($id)
    if (-not $label) {
        $start = [OpenNowUsage]::ThreadStart($id)
        foreach ($module in $process.Modules) {
            $base = $module.BaseAddress.ToInt64()
            if ($start -ge $base -and $start -lt $base + $module.ModuleMemorySize) { $label = "[$($module.ModuleName)]"; break }
        }
    }
    if ($label) { $names[$key] = $label } else { $label = '[unknown]' }
    $label
}

$info = @("cores: $cores", "started: $(Get-Date -Format o)")
$info += Get-CimInstance Win32_OperatingSystem | ForEach-Object { "windows: $($_.Caption) $($_.Version), memory $([math]::Round($_.TotalVisibleMemorySize/1MB)) GB" }
$info += Get-CimInstance Win32_Processor | ForEach-Object { "cpu: $($_.Name)" }
$info += Get-CimInstance Win32_VideoController | ForEach-Object { "gpu: $($_.Name), driver $($_.DriverVersion), $($_.CurrentHorizontalResolution)x$($_.CurrentVerticalResolution) @ $($_.CurrentRefreshRate) Hz" }

if (-not $seconds) {
    Write-Host ''
    Write-Host 'Measuring. Please do this now:' -ForegroundColor Green
    Write-Host '  1. Open OpenNOW and leave it on the library for 1 minute.'
    Write-Host '  2. Start a game and play for 2 minutes. End the session and close OpenNOW.'
    Write-Host '  3. Do the same two steps in the official GeForce NOW app, with the same game.'
    Write-Host '  4. Come back here and press Enter.'
    Write-Host ''
}

# The pasted command can leave its own Enter key behind.
if (-not $seconds) { while ([Console]::KeyAvailable) { $null = [Console]::ReadKey($true) } }
$clock = [Diagnostics.Stopwatch]::StartNew()
$processRows = New-Object Collections.ArrayList
$threadRows = New-Object Collections.ArrayList
$switchRows = New-Object Collections.ArrayList
$cpuBefore = @{}
$cyclesPerPercent = 1e4 * (Get-CimInstance Win32_Processor | Select-Object -First 1).MaxClockSpeed
$last = $clock.Elapsed.TotalSeconds
$round = 0
while ($true) {
    if ($seconds) { if ($clock.Elapsed.TotalSeconds -ge $seconds) { break } }
    elseif ([Console]::KeyAvailable -and [Console]::ReadKey($true).Key -eq 'Enter') { break }
    Start-Sleep -Seconds 5
    $now = $clock.Elapsed.TotalSeconds
    $gap = $now - $last
    $last = $now
    $round++
    $foreground = [uint32]0
    $null = [OpenNowUsage]::GetWindowThreadProcessId([OpenNowUsage]::GetForegroundWindow(), [ref]$foreground)
    $engines = @{}
    Get-CimInstance Win32_PerfFormattedData_GPUPerformanceCounters_GPUEngine | Where-Object { $_.UtilizationPercentage -gt 0 } | ForEach-Object {
        if ($_.Name -match '^pid_(\d+)_.*engtype_(.*)$') { $engines["$($Matches[1])/$($Matches[2])"] += [int]$_.UtilizationPercentage }
    }
    $videoMemory = @{}
    Get-CimInstance Win32_PerfFormattedData_GPUPerformanceCounters_GPUProcessMemory | ForEach-Object {
        if ($_.Name -match '^pid_(\d+)_') { $videoMemory[$Matches[1]] += [double]$_.DedicatedUsage + [double]$_.SharedUsage }
    }
    $cpuNow = @{}
    foreach ($process in Get-Targets) {
        $total = [OpenNowUsage]::ProcessCycles($process.Id)
        if ($total -lt 0) { continue }
        $key = "$($process.Id)"
        $cpuNow[$key] = $total
        $rect = New-Object OpenNowUsage+Rect
        $window = $process.MainWindowHandle
        if ($window -ne 0) { $null = [OpenNowUsage]::GetWindowRect($window, [ref]$rect) }
        $gpu = $engines.Keys | Where-Object { $_ -like "$key/*" } | Sort-Object | ForEach-Object { "$($_.Split('/',2)[1])=$($engines[$_])%" }
        if ($cpuBefore.ContainsKey($key)) {
            $null = $processRows.Add([pscustomobject]@{
                second = [math]::Round($now, 1); id = $process.Id; process = $process.ProcessName
                cpu_percent_of_pc = [math]::Round(($total - $cpuBefore[$key]) / $gap / $cyclesPerPercent / $cores, 2)
                cpu_percent_of_core = [math]::Round(($total - $cpuBefore[$key]) / $gap / $cyclesPerPercent, 1)
                memory_mb = [math]::Round($process.WorkingSet64 / 1MB); private_mb = [math]::Round($process.PrivateMemorySize64 / 1MB)
                gpu_memory_mb = [math]::Round($videoMemory[$key] / 1MB); gpu = ($gpu -join ' ')
                active = ($process.Id -eq $foreground); minimized = [OpenNowUsage]::IsIconic($window)
                window = "$($rect.R - $rect.L)x$($rect.B - $rect.T)"; threads = $process.Threads.Count
            })
        }
        if ($process.ProcessName -ne 'dwm') {
            foreach ($thread in $process.Threads) {
                $time = [OpenNowUsage]::ThreadCycles($thread.Id)
                if ($time -lt 0) { continue }
                $threadKey = "$key/$($thread.Id)"
                $cpuNow[$threadKey] = $time
                $used = $time - [double]$cpuBefore[$threadKey]
                if ($cpuBefore.ContainsKey($key) -and $used -gt 0) {
                    $null = $threadRows.Add([pscustomobject]@{
                        second = [math]::Round($now, 1); id = $process.Id; process = $process.ProcessName; thread = $thread.Id
                        name = Get-ThreadLabel $process $thread.Id; cpu_percent_of_core = [math]::Round($used / $gap / $cyclesPerPercent, 2)
                    })
                }
            }
            if ($round % 4 -le 1 -and $process.ProcessName -match '^(opennow|geforcenow)') {
                Get-CimInstance Win32_PerfRawData_PerfProc_Thread -Filter "IDProcess=$key" | ForEach-Object {
                    $null = $switchRows.Add([pscustomobject]@{
                        stamp = $_.Timestamp_Sys100NS; id = $key; process = $process.ProcessName; thread = $_.IDThread
                        name = Get-ThreadLabel $process $_.IDThread; switches = $_.ContextSwitchesPersec
                    })
                }
            }
        }
    }
    $cpuBefore = $cpuNow
}

$processRows | Export-Csv (Join-Path $work 'processes.csv') -NoTypeInformation -Encoding UTF8
$threadRows | Export-Csv (Join-Path $work 'threads.csv') -NoTypeInformation -Encoding UTF8
$switchRows | Export-Csv (Join-Path $work 'switches.csv') -NoTypeInformation -Encoding UTF8
$root = if ($env:OPENNOW_DATA_DIR) { $env:OPENNOW_DATA_DIR } else { Join-Path $env:APPDATA 'OpenNOW' }
$wanted = 'resolution','fps','codec','fallbackCodec','decoderPreference','colorQuality','enableHdr','maxBitrateMbps','upscaling','frameGeneration','frameGenerationMode',
    'frameGenerationTargetFps','enableCloudGsync','enableL4S','replayBufferEnabled','videoShader','transportMode','nativeVideoBackend','desktopBackground','reducedMotion',
    'autoFullScreen','showStatsOnLaunch','windowWidth','windowHeight','desktopUiScale'
$settings = Get-Content (Join-Path $root 'settings.json') -Raw | ConvertFrom-Json
foreach ($name in $wanted) { if ($settings.PSObject.Properties[$name]) { $info += "setting ${name}: $($settings.$name | ConvertTo-Json -Compress)" } }
$info | Set-Content (Join-Path $work 'pc.txt') -Encoding UTF8
Get-ChildItem (Join-Path $root 'diagnostics') -Filter '*.log' | Where-Object { $_.LastWriteTime -gt (Get-Date).AddDays(-1) } | ForEach-Object {
    Get-Content $_.FullName -Tail 20000 | Set-Content (Join-Path $work $_.Name) -Encoding UTF8
}
$output = if ($env:OPENNOW_USAGE_OUTPUT) { $env:OPENNOW_USAGE_OUTPUT } else { [Environment]::GetFolderPath('Desktop') }
$zip = Join-Path $output 'OpenNOW-usage-report.zip'
Compress-Archive -Path (Join-Path $work '*') -DestinationPath $zip -Force
Remove-Item $work -Recurse -Force
$processRows | Group-Object process | ForEach-Object {
    [pscustomobject]@{ process = $_.Name; 'average % of PC' = [math]::Round(($_.Group | Measure-Object cpu_percent_of_pc -Average).Average, 2)
        'most % of PC' = ($_.Group | Measure-Object cpu_percent_of_pc -Maximum).Maximum; 'most memory MB' = ($_.Group | Measure-Object memory_mb -Maximum).Maximum }
} | Format-Table -AutoSize | Out-Host
if (Test-Path $zip) { Write-Host "Done. Please send this file: $zip" -ForegroundColor Green } else { Write-Host 'The report could not be written.' -ForegroundColor Red }
}
