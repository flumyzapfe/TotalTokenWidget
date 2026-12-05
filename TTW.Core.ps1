# TTW (TotalTokenWidget) - counting engine (no UI). Dot-sourced by TTW.ps1.
# Works on Windows PowerShell 5.1. Keep this file plain ASCII.
#
# LM Studio writes one log line for every request it finishes (chat window AND local API server):
#     slot release ... stop processing: n_tokens = N      (N = prompt + generated tokens)
# Logs: %USERPROFILE%\.lmstudio\server-logs\YYYY-MM\YYYY-MM-DD.N.log
#
# Running total: state.json remembers how far into each log it has read plus tokens and
# requests per day, so deleting or rotating logs never lowers the total.

$script:TTWReleaseRegex = New-Object System.Text.RegularExpressions.Regex('stop processing: n_tokens\s*=\s*(\d+)')
$script:TTWDateInName   = New-Object System.Text.RegularExpressions.Regex('(\d{4}-\d{2}-\d{2})')
$script:TTWReadOnly     = $false

function Write-TTWLog {
    param([string]$Message)
    try {
        $p = Join-Path $script:TTWRoot 'ttw.log'
        if ((Test-Path -LiteralPath $p) -and ((Get-Item -LiteralPath $p).Length -gt 524288)) {
            Move-Item -LiteralPath $p -Destination (Join-Path $script:TTWRoot 'ttw.old.log') -Force
        }
        Add-Content -LiteralPath $p -Value ('[{0}] {1}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $Message) -Encoding UTF8
    } catch { }
}

function ConvertTo-TTWHashtable {
    param($InputObject)
    if ($null -eq $InputObject) { return $null }
    if ($InputObject -is [System.Management.Automation.PSCustomObject]) {
        $h = @{}
        foreach ($p in $InputObject.PSObject.Properties) { $h[$p.Name] = ConvertTo-TTWHashtable $p.Value }
        return $h
    }
    if ($InputObject -is [hashtable]) { return $InputObject }
    if (($InputObject -is [System.Collections.IList]) -and -not ($InputObject -is [string])) {
        $a = New-Object System.Collections.ArrayList
        foreach ($i in $InputObject) { [void]$a.Add((ConvertTo-TTWHashtable $i)) }
        return ,$a
    }
    return $InputObject
}

# ---------------------------------------------------------------- config

function Get-TTWDefaultConfig {
    return @{
        refreshSeconds  = 5
        rotation        = 0
        topmost         = $false
        accentColor     = '#FF2A1A'
        textColor       = '#FFFFFF'
        dimColor        = '#9A3F37'
        showLive        = $true
        shine           = $true
        pixelShift      = $true
        startingTotal   = 0
        lmStudio        = @{ logFolder = '' }
    }
}

function Merge-TTWConfig {
    param([hashtable]$Base, [hashtable]$Over)
    foreach ($k in @($Over.Keys)) {
        if ($Base.ContainsKey($k) -and ($Base[$k] -is [hashtable]) -and ($Over[$k] -is [hashtable])) {
            Merge-TTWConfig -Base $Base[$k] -Over $Over[$k] | Out-Null
        } else {
            $Base[$k] = $Over[$k]
        }
    }
    return $Base
}

function Read-TTWConfig {
    $cfg = Get-TTWDefaultConfig
    $script:TTWConfigError = $null
    $p = Join-Path $script:TTWRoot 'config.json'
    if (Test-Path -LiteralPath $p) {
        try {
            $raw = Get-Content -LiteralPath $p -Raw -Encoding UTF8
            $user = ConvertTo-TTWHashtable (ConvertFrom-Json -InputObject $raw)
            if ($user -is [hashtable]) { $cfg = Merge-TTWConfig -Base $cfg -Over $user }
        } catch {
            $script:TTWConfigError = 'config.json has a mistake - using defaults'
            Write-TTWLog ('config.json parse error: ' + $_.Exception.Message)
        }
    }
    return $cfg
}

# ---------------------------------------------------------------- state

function New-TTWState {
    return @{
        version = 2
        lms     = @{ files = @{}; days = @{}; reqs = @{} }
        ui      = @{}
    }
}

function Repair-TTWState {
    param($State)
    if (-not ($State -is [hashtable])) { return (New-TTWState) }
    # v1 did not count requests: recount everything from the logs (they are still on disk)
    if ([int]$State.version -lt 2) {
        $ui = $State.ui
        $State = New-TTWState
        if ($ui -is [hashtable]) { foreach ($k in 'left', 'top', 'width', 'height', 'topmost', 'fill') { if ($ui.ContainsKey($k)) { $State.ui[$k] = $ui[$k] } } }
        return $State
    }
    if (-not ($State.lms -is [hashtable])) { $State.lms = @{} }
    foreach ($k in 'files', 'days', 'reqs') { if (-not ($State.lms[$k] -is [hashtable])) { $State.lms[$k] = @{} } }
    if (-not ($State.ui -is [hashtable])) { $State.ui = @{} }
    return $State
}

function Read-TTWState {
    $p = Join-Path $script:TTWRoot 'state.json'
    $s = $null
    if (Test-Path -LiteralPath $p) {
        try {
            $s = ConvertTo-TTWHashtable (ConvertFrom-Json -InputObject (Get-Content -LiteralPath $p -Raw -Encoding UTF8))
        } catch {
            Write-TTWLog ('state.json unreadable, keeping a copy and starting fresh: ' + $_.Exception.Message)
            try { Copy-Item -LiteralPath $p -Destination (Join-Path $script:TTWRoot ('state.broken-{0}.json' -f (Get-Date).ToString('yyyyMMdd-HHmmss'))) -Force } catch { }
            $s = $null
        }
    }
    return (Repair-TTWState $s)
}

function Save-TTWState {
    param([hashtable]$State)
    if ($script:TTWReadOnly) { return }
    $p = Join-Path $script:TTWRoot 'state.json'
    $tmp = $p + '.tmp'
    $json = ConvertTo-Json -InputObject $State -Depth 10 -Compress
    [System.IO.File]::WriteAllText($tmp, $json, (New-Object System.Text.UTF8Encoding($false)))
    Move-Item -LiteralPath $tmp -Destination $p -Force
}

function Add-TTWDay {
    param([hashtable]$Days, [string]$Day, [int64]$Amount)
    if ($Days.ContainsKey($Day)) { $Days[$Day] = [int64]$Days[$Day] + $Amount } else { $Days[$Day] = $Amount }
}

function Get-TTWDaySum {
    param([hashtable]$Days)
    $t = [int64]0
    foreach ($v in $Days.Values) { $t += [int64]$v }
    return $t
}

function Get-TTWDayValue {
    param([hashtable]$Days, [string]$Day)
    if ($Days.ContainsKey($Day)) { return [int64]$Days[$Day] }
    return [int64]0
}

# Read whole new lines appended to a file since $Offset. Never consumes a half-written line.
function Read-TTWNewLines {
    param([string]$Path, [int64]$Offset, [int]$MaxBytes = 33554432)
    $result = @{ Text = $null; Offset = $Offset; More = $false }
    $fs = $null
    try {
        $share = [System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete
        $fs = New-Object System.IO.FileStream($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, $share)
        $len = $fs.Length
        if ($len -lt $Offset) { $Offset = 0; $result.Offset = 0 }   # file was replaced; start again
        $avail = $len - $Offset
        if ($avail -le 0) { return $result }
        $count = [int][Math]::Min([int64]$avail, [int64]$MaxBytes)
        [void]$fs.Seek($Offset, [System.IO.SeekOrigin]::Begin)
        $buf = New-Object byte[] $count
        $read = 0
        while ($read -lt $count) {
            $n = $fs.Read($buf, $read, $count - $read)
            if ($n -le 0) { break }
            $read += $n
        }
        if ($read -le 0) { return $result }
        $nl = [Array]::LastIndexOf($buf, [byte]10, $read - 1)
        if ($nl -lt 0) {
            if ($read -ge $MaxBytes) { $nl = $read - 1 } else { return $result }
        }
        $result.Text = [System.Text.Encoding]::UTF8.GetString($buf, 0, $nl + 1)
        $result.Offset = $Offset + $nl + 1
        $result.More = ($result.Offset -lt $len)
    } catch {
        Write-TTWLog ('read failed ' + $Path + ': ' + $_.Exception.Message)
    } finally {
        if ($fs) { $fs.Dispose() }
    }
    return $result
}

# ---------------------------------------------------------------- LM Studio

function Get-TTWLmsFolder {
    param([hashtable]$Cfg)
    $f = [string]$Cfg.lmStudio.logFolder
    if ($f) { return [Environment]::ExpandEnvironmentVariables($f) }
    return (Join-Path $env:USERPROFILE '.lmstudio\server-logs')
}

function Update-TTWLmStudio {
    param([hashtable]$State, [hashtable]$Cfg, $Status)
    $folder = Get-TTWLmsFolder $Cfg
    if (-not (Test-Path -LiteralPath $folder)) { $Status.Add('LM Studio log folder not found'); return $false }
    $changed = $false
    $files = @(Get-ChildItem -LiteralPath $folder -Recurse -File -Filter '*.log' -ErrorAction SilentlyContinue)
    foreach ($f in $files) {
        $key = $f.FullName.ToLowerInvariant()
        $entry = $State.lms.files[$key]
        if (-not ($entry -is [hashtable])) { $entry = @{ offset = 0 }; $State.lms.files[$key] = $entry }
        $off = [int64]$entry.offset
        if ($f.Length -eq $off) { continue }
        $m = $script:TTWDateInName.Match($f.Name)
        if ($m.Success) { $day = $m.Groups[1].Value } else { $day = $f.LastWriteTime.ToString('yyyy-MM-dd') }
        $rounds = 0
        do {
            $r = Read-TTWNewLines -Path $f.FullName -Offset $off
            if ($null -eq $r.Text) { break }
            $sum = [int64]0
            $reqs = [int64]0
            foreach ($mm in $script:TTWReleaseRegex.Matches($r.Text)) { $sum += [int64]$mm.Groups[1].Value; $reqs++ }
            if ($sum -gt 0) { Add-TTWDay -Days $State.lms.days -Day $day -Amount $sum }
            if ($reqs -gt 0) { Add-TTWDay -Days $State.lms.reqs -Day $day -Amount $reqs }
            $off = [int64]$r.Offset
            $entry.offset = $off
            $changed = $true
            $rounds++
        } while ($r.More -and $rounds -lt 4)
    }
    return $changed
}

# ---------------------------------------------------------------- all together

function Update-TTWAll {
    param([hashtable]$State, [hashtable]$Cfg)
    $status = New-Object 'System.Collections.Generic.List[string]'
    if ($script:TTWConfigError) { $status.Add($script:TTWConfigError) }
    $changed = $false
    try { if (Update-TTWLmStudio -State $State -Cfg $Cfg -Status $status) { $changed = $true } }
    catch { $status.Add('LM Studio: read error'); Write-TTWLog ('LM Studio error: ' + $_.Exception.Message) }
    return @{ Changed = $changed; Status = $status }
}

# Trophy tiers (all-time tokens)
$script:TTWTiers = @(
    @{ Name = 'BRONZE';   Min = [int64]0;          Hi = '#FFE6CC'; Mid = '#D8915A'; Low = '#6E3A14' },
    @{ Name = 'SILVER';   Min = [int64]1000000;    Hi = '#FFFFFF'; Mid = '#E3E7EC'; Low = '#8D939B' },
    @{ Name = 'GOLD';     Min = [int64]10000000;   Hi = '#FFF7D6'; Mid = '#F2C14E'; Low = '#8A5A00' },
    @{ Name = 'PLATINUM'; Min = [int64]50000000;   Hi = '#FFFFFF'; Mid = '#DCE7F4'; Low = '#7D91A8' },
    @{ Name = 'DIAMOND';  Min = [int64]250000000;  Hi = '#F2FFFF'; Mid = '#8BEFFF'; Low = '#22789A' },
    @{ Name = 'RUBY';     Min = [int64]1000000000; Hi = '#FFE3DE'; Mid = '#FF4A3A'; Low = '#7A0A00' },
    @{ Name = 'LEGEND';   Min = [int64]5000000000; Hi = '#FFF0FF'; Mid = '#D98BFF'; Low = '#5A1A7A' }
)

function Get-TTWTier {
    param([int64]$Total)
    $i = 0
    for ($j = 0; $j -lt $script:TTWTiers.Count; $j++) { if ($Total -ge $script:TTWTiers[$j].Min) { $i = $j } }
    return $i
}

function Get-TTWTotals {
    param([hashtable]$State, [hashtable]$Cfg)
    $today = (Get-Date).ToString('yyyy-MM-dd')
    $start = [int64]0
    try { $start = [int64]$Cfg.startingTotal } catch { }
    $best = [int64]0; $bestDay = ''
    foreach ($k in $State.lms.days.Keys) {
        $v = [int64]$State.lms.days[$k]
        if ($v -gt $best) { $best = $v; $bestDay = [string]$k }
    }
    return @{
        Total       = (Get-TTWDaySum $State.lms.days) + $start
        Today       = (Get-TTWDayValue $State.lms.days $today)
        Requests    = (Get-TTWDaySum $State.lms.reqs)
        BestDay     = $best
        BestDayDate = $bestDay
    }
}
