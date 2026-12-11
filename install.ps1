<#
Installs the Claude Code status line from this folder into ~/.claude:
  1. copies statusline.ps1 to <ClaudeDir>\statusline.ps1 (a different existing copy is backed up first)
  2. sets "statusLine" in <ClaudeDir>\settings.json; every other setting and the file's formatting
     stay as they are, and the old file is backed up when it changes
Re-run after `git pull` to update. Running it twice changes nothing the second time.

  powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 [-RefreshInterval 5] [-ClaudeDir <path>]
#>
[CmdletBinding()]
param(
    [string]$ClaudeDir = (Join-Path $HOME '.claude'),
    [ValidateRange(1, 3600)][int]$RefreshInterval = 5
)
$ErrorActionPreference = 'Stop'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$utf8 = New-Object System.Text.UTF8Encoding $false

$src = Join-Path $PSScriptRoot 'statusline.ps1'
$dst = Join-Path $ClaudeDir 'statusline.ps1'
$settingsPath = Join-Path $ClaudeDir 'settings.json'
New-Item -ItemType Directory -Force $ClaudeDir | Out-Null

# 1. Script ------------------------------------------------------------------------------
if ((Test-Path $dst) -and (Get-FileHash $src).Hash -eq (Get-FileHash $dst).Hash) {
    Write-Host "statusline.ps1   already up to date"
} else {
    if (Test-Path $dst) {
        Copy-Item $dst "$dst.bak-$stamp"
        Write-Host "statusline.ps1   backed up old copy to $dst.bak-$stamp"
    }
    Copy-Item $src $dst -Force
    Write-Host "statusline.ps1   installed to $dst"
}

# 2. settings.json -----------------------------------------------------------------------
# Index just past the JSON value that starts at $i (object, array, string or literal).
function Skip-JsonValue([string]$t, [int]$i) {
    $n = $t.Length
    if ($t[$i] -eq '"') {
        $i++
        while ($i -lt $n -and $t[$i] -ne '"') { if ($t[$i] -eq '\') { $i++ }; $i++ }
        return $i + 1
    }
    if ($t[$i] -eq '{' -or $t[$i] -eq '[') {
        $depth = 0
        while ($i -lt $n) {
            $c = $t[$i]
            if ($c -eq '"') { $i = Skip-JsonValue $t $i; continue }
            if ($c -eq '{' -or $c -eq '[') { $depth++ }
            elseif ($c -eq '}' -or $c -eq ']') { $depth--; if ($depth -eq 0) { return $i + 1 } }
            $i++
        }
        throw 'settings.json: unbalanced brackets'
    }
    while ($i -lt $n -and ',}]'.IndexOf($t[$i]) -lt 0 -and -not [char]::IsWhiteSpace($t[$i])) { $i++ }
    return $i
}

# @(start, end) of the value of the top-level key $key, or $null when the key is absent.
function Find-TopLevelValue([string]$t, [string]$key) {
    $n = $t.Length; $depth = 0; $i = 0
    while ($i -lt $n) {
        $c = $t[$i]
        if ($c -eq '"') {
            $end = Skip-JsonValue $t $i
            $str = $t.Substring($i + 1, $end - $i - 2)
            $i = $end
            if ($depth -eq 1 -and $str -eq $key) {
                $k = $i; while ($k -lt $n -and [char]::IsWhiteSpace($t[$k])) { $k++ }
                if ($k -lt $n -and $t[$k] -eq ':') {     # a key, not a value that happens to match
                    $k++; while ($k -lt $n -and [char]::IsWhiteSpace($t[$k])) { $k++ }
                    return @($k, (Skip-JsonValue $t $k))
                }
            }
            continue
        }
        if ($c -eq '{' -or $c -eq '[') { $depth++ } elseif ($c -eq '}' -or $c -eq ']') { $depth-- }
        $i++
    }
    return $null
}

function ConvertTo-JsonString([string]$s) { '"' + ($s -replace '\\', '\\' -replace '"', '\"') + '"' }

$scriptPath = $dst -replace '\\', '/'
if ($scriptPath -match '\s') { $scriptPath = '"' + $scriptPath + '"' }
$command = "powershell -NoProfile -ExecutionPolicy Bypass -File $scriptPath"

$old = if (Test-Path $settingsPath) { [IO.File]::ReadAllText($settingsPath) } else { '' }
$oldObj = $null
if ($old.Trim()) {
    try { $oldObj = $old | ConvertFrom-Json } catch { throw "settings.json is not valid JSON, left untouched: $settingsPath" }
}

$span = if ($oldObj) { Find-TopLevelValue $old 'statusLine' } else { $null }
# Indent of the top-level keys, read with our own statusLine block left out so a rerun matches
$probe = if ($span) { $old.Substring(0, $span[0]) + 'null' + $old.Substring($span[1]) } else { $old }
$nl = if ($old -match "`r`n") { "`r`n" } else { "`n" }
$unit = if ($probe -match '(?m)^([ \t]+)"') { $Matches[1] } else { '  ' }
$block = "{$nl$unit$unit`"type`": `"command`",$nl" +
         "$unit$unit`"command`": $(ConvertTo-JsonString $command),$nl" +
         "$unit$unit`"refreshInterval`": $RefreshInterval$nl$unit}"

if (-not $oldObj) {
    $new = "{$nl$unit`"statusLine`": $block$nl}$nl"
} else {
    if ($span) {
        $new = $old.Substring(0, $span[0]) + $block + $old.Substring($span[1])
    } else {
        $open = $old.IndexOf('{')
        $rest = $old.Substring($open + 1)
        $sep = if ($rest.Trim().StartsWith('}')) { '' } else { ',' }        # empty object: no comma
        $new = $old.Substring(0, $open + 1) + "$nl$unit`"statusLine`": $block$sep" + $rest
    }
}

# Check the result before writing: valid JSON, our statusLine, and no other top-level key lost
try { $newObj = $new | ConvertFrom-Json } catch { throw 'internal error: the edited settings.json would not be valid JSON; nothing written' }
if ($newObj.statusLine.command -ne $command -or $newObj.statusLine.refreshInterval -ne $RefreshInterval) {
    throw 'internal error: statusLine did not come out as expected; nothing written'
}
if ($oldObj) {
    $before = @($oldObj.PSObject.Properties.Name | Where-Object { $_ -ne 'statusLine' })
    $after = @($newObj.PSObject.Properties.Name | Where-Object { $_ -ne 'statusLine' })
    if (($before -join "`n") -ne ($after -join "`n")) { throw 'internal error: other settings would change; nothing written' }
}

if ($new -eq $old) {
    Write-Host "settings.json    already up to date"
} else {
    if (Test-Path $settingsPath) {
        Copy-Item $settingsPath "$settingsPath.bak-$stamp"
        Write-Host "settings.json    backed up old copy to $settingsPath.bak-$stamp"
    }
    [IO.File]::WriteAllText($settingsPath, $new, $utf8)
    Write-Host "settings.json    statusLine set (refresh every $RefreshInterval s)"
}
Write-Host "Done. Claude Code picks up the change by itself; restart it if the status line does not change."
