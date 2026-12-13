[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false
# Read stdin as UTF-8 bytes: [Console]::In decodes with the OEM code page (CP949 on Korean Windows),
# which garbles Korean text such as session_name and can swallow a closing quote, breaking the JSON
$raw = (New-Object System.IO.StreamReader([Console]::OpenStandardInput(), (New-Object System.Text.UTF8Encoding $false))).ReadToEnd()
try { $j = $raw | ConvertFrom-Json } catch { exit 0 }

# Korean labels built from code points so the file stays ASCII (PowerShell 5.1 reads BOM-less files as ANSI)
function Get-Str([int[]]$cps) { -join ($cps | ForEach-Object { [char]$_ }) }
$L_folder  = Get-Str 0xD3F4,0xB354                 # 폴더
$L_model   = Get-Str 0xBAA8,0xB378                 # 모델
$L_ctx     = Get-Str 0xCEE8,0xD14D,0xC2A4,0xD2B8   # 컨텍스트
$L_branch  = Get-Str 0xBE0C,0xB79C,0xCE58          # 브랜치

$e = [char]27
# Unified gray palette (truecolor) - readable on light and dark themes
$R = "$e[0m"; $DIM = "$e[38;2;156;160;176m"        # light gray #9CA0B0 (labels, separators)
$BLUE = "$e[38;2;108;111;133m"                     # mid gray   #6C6F85 (folder)
$MAGENTA = "$e[38;2;108;111;133m"                  # mid gray   #6C6F85 (model)
$CYAN = "$e[38;2;108;111;133m"                     # mid gray   #6C6F85 (git branch)
$GREEN = "$e[32m"; $YELLOW = "$e[33m"; $RED = "$e[31m"

$dir = $j.workspace.current_dir
if (-not $dir) { $dir = $j.cwd }

$parts = @()
if ($dir) {
    $folder = Split-Path -Leaf $dir
    if (-not $folder) { $folder = $dir }
    $parts += "$DIM$L_folder$R $BLUE$folder$R"
}
if ($j.model.display_name) {
    $mname = [string]$j.model.display_name
    # Per-model color: Fable = orange, Opus = light orange, Sonnet/others = gray
    $mcolor = if ($mname -match 'Fable') { "$e[38;2;254;100;11m" }        # orange       #FE640B
              elseif ($mname -match 'Opus') { "$e[38;2;245;169;127m" }    # light orange #F5A97F
              else { $MAGENTA }                                           # gray         #6C6F85
    $mseg = "$DIM$L_model$R $mcolor$mname$R"
    # Effort level from the status line input, in purple: the higher the effort, the deeper the shade
    $effort = [string]$j.effort.level
    if ($effort) {
        $ecolor = switch ($effort) {
            'low'    { "$e[38;2;212;187;248m" }   # palest purple #D4BBF8
            'medium' { "$e[38;2;187;148;242m" }   # light purple  #BB94F2
            'high'   { "$e[38;2;162;108;234m" }   # purple        #A26CEA
            'xhigh'  { "$e[38;2;136;57;239m" }    # deep purple   #8839EF
            'max'    { "$e[38;2;107;33;200m" }    # deepest       #6B21C8
            default  { $MAGENTA }                 # unknown level: gray
        }
        $mseg += " $DIM($R$ecolor$effort$R$DIM)$R"
    }
    $parts += $mseg
}

# Context usage segment: gray braille gauge bar + percentage
$ORANGE = "$e[38;2;124;127;147m"   # gray #7C7F93 (gauge)
$BAR_FULL = [string][char]0x28FF   # braille full (8 dots)
$BAR_EMPTY = [string][char]0x28C0  # braille bottom two dots
$BAR_WIDTH = 15
$cw = $j.context_window
if ($null -ne $cw -and $null -ne $cw.used_percentage) {
    $p = [math]::Max(0, [math]::Min(100, [double]$cw.used_percentage))
    $filled = [int][math]::Round($p / 100 * $BAR_WIDTH)
    $bar = "$ORANGE$($BAR_FULL * $filled)$R$e[2m$ORANGE$($BAR_EMPTY * ($BAR_WIDTH - $filled))$R"
    $parts += ("$bar $ORANGE{0:N0}%$R" -f $p)
}

if ($dir -and (Get-Command git -ErrorAction SilentlyContinue)) {
    $branch = (& git -C $dir --no-optional-locks rev-parse --abbrev-ref HEAD 2>$null)
    if ($LASTEXITCODE -eq 0 -and $branch) {
        if ($branch -eq 'HEAD') {
            $branch = (& git -C $dir --no-optional-locks rev-parse --short HEAD 2>$null)
        }
        if ($branch) { $parts += "$DIM$L_branch$R $CYAN$branch$R" }
    }
}

# Machine load segment: CPU and memory of the PC this session runs on, so other PCs viewing it
# through herdr see that machine's load. Windows APIs through a tiny DLL compiled once into
# %LOCALAPPDATA%\claude-statusline (WMI can stall for seconds after the PC has been idle).
$L_mem = Get-Str 0xBA54,0xBAA8,0xB9AC              # Korean for "memory"
$SYS_W = 5                                          # gauge cells
try {
    $statDir = Join-Path $env:LOCALAPPDATA 'claude-statusline'
    $statDll = Join-Path $statDir 'SysStat.dll'
    if (-not ('ClaudeSysStat' -as [type])) {
        if (-not (Test-Path $statDll)) {
            New-Item -ItemType Directory -Force $statDir | Out-Null
            $tmp = Join-Path $statDir "SysStat-$PID.dll"
            Add-Type -OutputAssembly $tmp -OutputType Library -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class ClaudeSysStat {
  [StructLayout(LayoutKind.Sequential)] struct MemStat { public uint Length, Load; public ulong Total, Avail, TotalPage, AvailPage, TotalVirt, AvailVirt, AvailExtVirt; }
  [DllImport("kernel32.dll")] static extern bool GetSystemTimes(out long idle, out long kernel, out long user);
  [DllImport("kernel32.dll")] static extern bool GlobalMemoryStatusEx(ref MemStat m);
  public static long[] Times() { long i, k, u; GetSystemTimes(out i, out k, out u); return new long[] { i, k, u }; }
  public static ulong[] Memory() { MemStat m = new MemStat(); m.Length = (uint)Marshal.SizeOf(typeof(MemStat)); GlobalMemoryStatusEx(ref m); return new ulong[] { m.Total, m.Avail }; }
}
'@
            Move-Item $tmp $statDll -ErrorAction SilentlyContinue   # another status line may have made it first
            if (Test-Path $tmp) { Remove-Item $tmp -ErrorAction SilentlyContinue }
        }
        Add-Type -Path $statDll
    }

    # CPU = busy share of the time since the last drawing (any session), kept in cpu.txt:
    # "<utc ticks> <idle> <kernel incl. idle> <user> <last cpu %>"
    $t = [ClaudeSysStat]::Times()
    $now = [DateTime]::UtcNow.Ticks
    $cpuFile = Join-Path $statDir 'cpu.txt'
    $prev = @()
    if (Test-Path $cpuFile) { $prev = @((Get-Content $cpuFile -Raw) -split '\s+' | Where-Object { $_ } | ForEach-Object { [double]$_ }) }
    $age = if ($prev.Count -ge 5) { ($now - $prev[0]) / 1e7 } else { [double]::MaxValue }
    if ($age -ge 0 -and $age -lt 0.5) {
        $cpu = $prev[4]                                 # drawn a moment ago: reuse
    } else {
        if ($age -lt 0 -or $age -gt 120) {              # nothing recent to compare with: sample 1/4 s now
            $base = $t
            Start-Sleep -Milliseconds 250
            $t = [ClaudeSysStat]::Times(); $now = [DateTime]::UtcNow.Ticks
        } else { $base = $prev[1..3] }
        $total = ($t[1] - $base[1]) + ($t[2] - $base[2])
        $cpu = if ($total -gt 0) { [math]::Max(0, [math]::Min(100, 100 * ($total - ($t[0] - $base[0])) / $total)) } else { 0 }
        Set-Content -Path $cpuFile -Encoding ASCII -Value ("{0} {1} {2} {3} {4:0.0}" -f $now, $t[0], $t[1], $t[2], $cpu)
    }

    $m = [ClaudeSysStat]::Memory()                       # total, available (bytes)
    $memPct = 100 * ($m[0] - $m[1]) / $m[0]
    $WARN = "$e[38;2;254;100;11m"                        # orange    #FE640B: over 50%
    $HOT  = "$e[38;2;242;139;130m"                       # light red #F28B82: over 70%
    # Gauge + percentage; filled cells and the number turn orange over 50% and light red over 70%
    $gauge = {
        param([double]$p)
        $p = [math]::Max(0, [math]::Min(100, $p))
        $pct = [int][math]::Round($p)
        $c = if ($pct -gt 70) { $HOT } elseif ($pct -gt 50) { $WARN } else { $ORANGE }
        $f = [int][math]::Round($p / 100 * $SYS_W)
        "$c$($BAR_FULL * $f)$R$e[2m$ORANGE$($BAR_EMPTY * ($SYS_W - $f))$R $c$pct%$R"
    }
    $memGb = "{0}/{1}G" -f [int][math]::Round(($m[0] - $m[1]) / 1GB), [int][math]::Round($m[0] / 1GB)
    $parts += "${DIM}CPU$R $(& $gauge $cpu)"
    $parts += "$DIM$L_mem$R $(& $gauge $memPct) $DIM$memGb$R"
} catch { }

[Console]::Out.Write(($parts -join " $DIM|$R "))
