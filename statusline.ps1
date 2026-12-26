[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false
# Read stdin as UTF-8 bytes: [Console]::In decodes with the OEM code page (CP949 on Korean Windows),
# which garbles Korean text such as session_name and can swallow a closing quote, breaking the JSON
$raw = (New-Object System.IO.StreamReader([Console]::OpenStandardInput(), (New-Object System.Text.UTF8Encoding $false))).ReadToEnd()
try { $j = $raw | ConvertFrom-Json } catch { exit 0 }

# Korean labels built from code points so the file stays ASCII (PowerShell 5.1 reads BOM-less files as ANSI)
function Get-Str([int[]]$cps) { -join ($cps | ForEach-Object { [char]$_ }) }
# Keep this file pure ASCII, comments included: read as CP949, the UTF-8 bytes of a Korean comment
# can swallow the line break, turning the next line into part of the comment.
$L_folder  = Get-Str 0xD3F4,0xB354                 # "folder"
$L_model   = Get-Str 0xBAA8,0xB378                 # "model"
$L_ctx     = Get-Str 0xCEE8,0xD14D,0xC2A4,0xD2B8   # "context"
$L_branch  = Get-Str 0xBE0C,0xB79C,0xCE58          # "branch"
$L_compact = Get-Str 0xC555,0xCD95                 # "compaction"
$L_times   = Get-Str 0xD68C                        # counter suffix ("times")

$statDir = Join-Path $env:LOCALAPPDATA 'claude-statusline'

# Short token count: 987, 112k, 1M
function Format-Tokens([double]$n) {
    if ($n -ge 1e6) { return ('{0:0.#}M' -f ($n / 1e6)) }
    if ($n -ge 1e3) { return ('{0:0}k' -f ($n / 1e3)) }
    return ('{0:0}' -f $n)
}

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
$WARN = "$e[38;2;254;100;11m"      # orange    #FE640B: CPU/memory over 50%
$HOT  = "$e[38;2;242;139;130m"     # light red #F28B82: CPU/memory over 70%, context from 70%
$BAR_FULL = [string][char]0x28FF   # braille full (8 dots)
$BAR_EMPTY = [string][char]0x28C0  # braille bottom two dots
$BAR_WIDTH = 15
$cw = $j.context_window

# Per-session state kept between drawings in session\<session_id>.txt:
# "<auto-compact window low> <window high> <transcript bytes scanned> <compactions>"
$state = [double[]](0, 0, 0, 0)
$stateFile = $null
$sid = ([string]$j.session_id) -replace '[^\w-]', ''
if ($sid) {
    $stateFile = Join-Path $statDir "session\$sid.txt"
    if (Test-Path -LiteralPath $stateFile) {
        $v = @((Get-Content -LiteralPath $stateFile -Raw) -split '\s+' | Where-Object { $_ } | ForEach-Object { [double]$_ })
        if ($v.Count -ge 4) { $state = [double[]]$v[0..3] }
    }
}
$stateWas = $state -join ' '

if ($null -ne $cw -and $null -ne $cw.used_percentage) {
    $p = [math]::Max(0, [math]::Min(100, [double]$cw.used_percentage))
    $filled = [int][math]::Round($p / 100 * $BAR_WIDTH)
    # From 70% (of the auto-compact window) the filled cells, the percentage and the token count turn light red
    $cc = if ($p -ge 70) { $HOT } else { $ORANGE }
    $bar = "$cc$($BAR_FULL * $filled)$R$e[2m$ORANGE$($BAR_EMPTY * ($BAR_WIDTH - $filled))$R"
    $seg = "$bar $cc{0:N0}%$R" -f $p

    # Tokens in context / auto-compact window. Since Claude Code 2.1.336 used_percentage is
    # total_input_tokens as a share of the auto-compact window (context_window_size when auto-compact
    # is off), and the window itself is not in the input: work it out from the two, narrowing it over
    # the session's drawings. A new window (/autocompact, or raised after a summary) starts it again.
    $tok = [double]$cw.total_input_tokens
    if ($tok -le 0 -and $cw.current_usage) {
        $u = $cw.current_usage
        $tok = [double]$u.input_tokens + [double]$u.cache_creation_input_tokens + [double]$u.cache_read_input_tokens
    }
    $P = [double]$cw.used_percentage
    if ($tok -gt 0 -and $P -ge 1 -and $P -le 95) {
        # The percentage is rounded to a whole number: the window is within these bounds
        $lo = $tok * 100 / ($P + 0.5)
        $hi = $tok * 100 / ($P - 0.5)
        if ([double]$cw.context_window_size -gt 0) { $hi = [math]::Min($hi, [double]$cw.context_window_size) }
        if ($state[1] -gt 0 -and [math]::Max($lo, $state[0]) -le [math]::Min($hi, $state[1])) {
            $lo = [math]::Max($lo, $state[0]); $hi = [math]::Min($hi, $state[1])
        }
        $state[0] = [math]::Floor($lo); $state[1] = [math]::Ceiling($hi)
    }
    if ($tok -gt 0) {
        $seg += " $cc$(Format-Tokens $tok)$R"
        if ($state[1] -gt 0) {
            # Show the roundest size within the bounds (auto is 400k on 1M models; settings are round numbers)
            $lo = $state[0]; $hi = $state[1]; $mid = [math]::Sqrt($lo * $hi); $win = $mid
            foreach ($step in 100000, 50000, 10000, 1000) {
                $a = [math]::Ceiling($lo / $step) * $step; $b = [math]::Floor($hi / $step) * $step
                if ($a -le $b) { $win = [math]::Min($b, [math]::Max($a, [math]::Round($mid / $step) * $step)); break }
            }
            $seg += "$DIM/$R$ORANGE$(Format-Tokens $win)$R"
        }
    }
    $parts += $seg
}

# Compactions in this session: compact_boundary entries in the transcript. Only the bytes added
# since the last drawing are read, in chunks; the last 64 bytes of each read are read again next
# time, so an entry still being written is not missed or counted twice.
$tp = [string]$j.transcript_path
if ($stateFile -and $tp -and (Test-Path -LiteralPath $tp)) {
    try {
        $fs = [IO.File]::Open($tp, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]'ReadWrite, Delete')
        try {
            $off = [long]$state[2]; $count = [int]$state[3]
            if ($fs.Length -lt $off) { $off = 0; $count = 0 }   # transcript was rewritten: count again
            $CHUNK = 8MB; $buf = $null
            for ($i = 0; $i -lt 16 -and $fs.Length - $off -gt 64; $i++) {
                $want = [int][math]::Min($CHUNK, $fs.Length - $off)
                if ($null -eq $buf -or $buf.Length -lt $want) { $buf = New-Object byte[] $want }
                [void]$fs.Seek($off, [IO.SeekOrigin]::Begin)
                $got = 0
                while ($got -lt $want) {   # (not $r: PowerShell names ignore case, and $R is the color reset)
                    $nRead = $fs.Read($buf, $got, $want - $got); if ($nRead -le 0) { break }; $got += $nRead
                }
                $cut = $got - 64
                if ($cut -le 0) { break }
                $s = [Text.Encoding]::ASCII.GetString($buf, 0, $got)   # one char per byte: match index = byte offset
                foreach ($m in [regex]::Matches($s, '"subtype":"compact_boundary"')) { if ($m.Index -lt $cut) { $count++ } }
                $off += $cut
            }
            $state[2] = $off; $state[3] = $count
        } finally { $fs.Dispose() }
        $parts += "$DIM$L_compact$R $ORANGE$($state[3])$L_times$R"
    } catch { }
}

if ($stateFile -and ($state -join ' ') -ne $stateWas) {
    try {
        $sessDir = Split-Path $stateFile
        if (-not (Test-Path -LiteralPath $stateFile)) {
            New-Item -ItemType Directory -Force $sessDir | Out-Null
            # New session: drop state files of sessions untouched for 30 days
            Get-ChildItem -LiteralPath $sessDir -Filter *.txt | Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-30) } |
                Remove-Item -ErrorAction SilentlyContinue
        }
        Set-Content -LiteralPath $stateFile -Encoding ASCII -Value ($state -join ' ')
    } catch { }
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

# Usage for the Herdr tab bar widget, in ~/.claude/usage-capture.txt:
# "<epoch> <5h %> <5h reset> <7d %> <7d reset>", "-" when absent. Written only after a new response in
# this session, so the timed redraws of an idle session do not overwrite newer values from another one.
try {
    $rl = $j.rate_limits
    if ($sid -and $rl -and ($null -ne $rl.five_hour.used_percentage -or $null -ne $rl.seven_day.used_percentage)) {
        $vals = (@($rl.five_hour.used_percentage, $rl.five_hour.resets_at, $rl.seven_day.used_percentage, $rl.seven_day.resets_at) |
            ForEach-Object { if ($null -eq $_) { '-' } else { [string][long][math]::Round([double]$_) } }) -join ' '
        $sig = "$vals $($j.cost.total_api_duration_ms)"
        $sigFile = Join-Path $statDir "session\$sid.usage.txt"
        $sigWas = if (Test-Path -LiteralPath $sigFile) { [IO.File]::ReadAllText($sigFile) } else { '' }
        if ($sig -ne $sigWas) {
            New-Item -ItemType Directory -Force (Split-Path $sigFile) | Out-Null
            $epoch = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
            [IO.File]::WriteAllText((Join-Path $HOME '.claude\usage-capture.txt'), "$epoch $vals`n")
            [IO.File]::WriteAllText($sigFile, $sig)
        }
    }
} catch { }

# Second line with the weekly usage and its reset time.
# Absent until the first response of a session, when Claude Code starts sending rate_limits.
$weekLine = ''
try {
    $wk = $j.rate_limits.seven_day
    if ($wk -and $null -ne $wk.used_percentage) {
        $p = [math]::Max(0, [math]::Min(100, [double]$wk.used_percentage))
        $resetAt = $null
        if ($wk.resets_at) {
            $resetAt = [DateTimeOffset]::FromUnixTimeSeconds([long]$wk.resets_at).ToLocalTime()
            if ($resetAt -le [DateTimeOffset]::Now) { $p = 0; $resetAt = $null }   # window already reset
        }
        $pct = [int][math]::Round($p)
        $c = if ($pct -gt 70) { $HOT } elseif ($pct -gt 50) { $WARN } else { $ORANGE }
        $f = [int][math]::Round($p / 100 * $BAR_WIDTH)
        $L_week = Get-Str 0xC8FC,0xAC04                 # "weekly"
        $L_reset = Get-Str 0xCD08,0xAE30,0xD654         # "reset"
        $weekLine = "$DIM$L_week$R $c$($BAR_FULL * $f)$R$e[2m$ORANGE$($BAR_EMPTY * ($BAR_WIDTH - $f))$R $c$pct%$R"
        if ($resetAt) {
            $days = Get-Str 0xC77C,0xC6D4,0xD654,0xC218,0xBAA9,0xAE08,0xD1A0   # Sunday to Saturday
            $when = "$($resetAt.Month)/$($resetAt.Day)($($days[[int]$resetAt.DayOfWeek])) $($resetAt.ToString('HH:mm'))"
            $weekLine += " $DIM|$R $DIM$L_reset$R $ORANGE$when$R"
        }
    }
} catch { $weekLine = '' }

$out = $parts -join " $DIM|$R "
if ($weekLine) { $out += "`n$weekLine" }
[Console]::Out.Write($out)
