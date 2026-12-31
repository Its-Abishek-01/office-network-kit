@echo off
:: Office Messenger does not open on this PC any more? Double-click this.
:: It puts back missing or empty shortcuts (Startup, Desktop, Start menu) and firewall rules, reserves the messenger's
:: network port so no other program can take it, then starts the messenger. Asks for administrator permission only if something has to be repaired. Keeps name, photo and office key.
:: Full paths, so it also works on PCs whose PATH is missing the PowerShell folder
set "PSEXE=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
set "SELF_BAT=%~f0"
set "OM_MODE=check"
if /i "%~1"=="/fix" set "OM_MODE=fix"
"%PSEXE%" -NoProfile -ExecutionPolicy Bypass -Command "$c = Get-Content -LiteralPath $env:SELF_BAT -Raw; Invoke-Expression ($c.Substring($c.IndexOf('#PS' + 'START')))"
if "%OM_MODE%"=="fix" exit /b
echo.
pause
exit /b

#PSSTART
$Port = 51515
$Dst  = "$env:ProgramData\OfficeMessenger"
$Links = [ordered]@{
    'Startup'    = Join-Path ([Environment]::GetFolderPath('CommonStartup')) 'Office Messenger.lnk'
    'Desktop'    = Join-Path ([Environment]::GetFolderPath('CommonDesktopDirectory')) 'Office Messenger.lnk'
    'Start menu' = Join-Path ([Environment]::GetFolderPath('CommonPrograms')) 'Office Messenger.lnk'
}
$ExtraArgs = ''
$App     = "$Dst\OfficeMessenger.ps1"
$PS      = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
$PsArgs  = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$App`" $ExtraArgs".Trim()

function Ok($m)   { Write-Host "  [OK]   $m" -ForegroundColor Green }
function Warn($m) { Write-Host "  [!!]   $m" -ForegroundColor Yellow }
function Fail($m) { Write-Host "  [XX]   $m" -ForegroundColor Red }

# good = the shortcut exists, is not empty and starts Office Messenger
function Test-Link([string]$File) {
    if (-not (Test-Path -LiteralPath $File) -or (Get-Item -LiteralPath $File).Length -eq 0) { return $false }
    try { $s = (New-Object -ComObject WScript.Shell).CreateShortcut($File); [bool]$s.TargetPath -and $s.Arguments -like '*OfficeMessenger.ps1*' } catch { $false }
}
function Get-BadLinks { @($Links.Keys | Where-Object { -not (Test-Link $Links[$_]) }) }

function Test-Firewall {
    $good = @(Get-NetFirewallRule -DisplayName 'Office Messenger*' -ErrorAction SilentlyContinue |
              Where-Object { "$($_.Enabled)" -eq 'True' -and "$($_.Action)" -eq 'Allow' } | ForEach-Object { $_.DisplayName })
    $good -contains 'Office Messenger (TCP)' -and $good -contains 'Office Messenger (UDP)'
}
# The port is in the range Windows hands out to any program that goes online, and then the messenger can't start.
# Reserving it keeps other programs off it; the messenger can still open it. Only works while nothing is using the port.
$Netsh = "$env:SystemRoot\System32\netsh.exe"
function Test-PortReserved {
    foreach ($proto in 'tcp', 'udp') {
        $hit = & $Netsh int ipv4 show excludedportrange protocol=$proto |
               Where-Object { $_ -match '^\s*(\d+)\s+(\d+)\s+\*' -and [int]$Matches[1] -le $Port -and [int]$Matches[2] -ge $Port }
        if (-not $hit) { return $false }
    }
    $true
}
function Set-PortReserved {
    foreach ($try in 1..5) {
        if (Test-PortReserved) { return $true }
        if ($try -gt 1) { Start-Sleep -Seconds 1 }
        foreach ($proto in 'tcp', 'udp') {
            & $Netsh int ipv4 add excludedportrange protocol=$proto startport=$Port numberofports=1 store=persistent | Out-Null
        }
    }
    Test-PortReserved
}
# '' when the port is free (or the messenger has it), otherwise what is using it
function Get-PortUser {
    $why = ''
    try {
        $u = New-Object Net.Sockets.UdpClient; $u.Client.Bind((New-Object Net.IPEndPoint([Net.IPAddress]::Any, $Port)))
        $t = New-Object Net.Sockets.TcpListener([Net.IPAddress]::Any, $Port); $t.Start(); $t.Stop()
    } catch { $x = $_.Exception; while ($x.InnerException) { $x = $x.InnerException }; $why = "$($x.SocketErrorCode)" } finally { $u.Close() }
    if (-not $why) { return '' }
    $ids = @(Get-NetTCPConnection -LocalPort $Port -ErrorAction SilentlyContinue) + @(Get-NetUDPEndpoint -LocalPort $Port -ErrorAction SilentlyContinue) |
           ForEach-Object { $_.OwningProcess } | Where-Object { $_ -gt 0 } | Select-Object -Unique
    $names = foreach ($id in $ids) {
        $p = Get-Process -Id $id -ErrorAction SilentlyContinue
        if (-not $p) { continue }
        if ($p.ProcessName -eq 'powershell') {
            $cl = (Get-CimInstance Win32_Process -Filter "ProcessId=$id" -ErrorAction SilentlyContinue).CommandLine
            if ($cl -like '*OfficeMessenger.ps1*' -and $p.SessionId -eq (Get-Process -Id $PID).SessionId) { continue }
            if ($p.SessionId -ne (Get-Process -Id $PID).SessionId) { 'another Windows user who is signed in on this PC'; continue }
        }
        $d = try { "$($p.Description)".Trim() } catch { '' }
        if ($d) { "$d ($($p.ProcessName))" } else { $p.ProcessName }
    }
    if ($names) { return (@($names) -join ', ') }
    if ($ids) { return '' }
    if ($why -eq 'AccessDenied') { 'Windows itself' } else { 'an unknown program' }
}
function Test-Running { [bool](Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue) }
function Wait-Running([int]$Seconds) {
    $until = (Get-Date).AddSeconds($Seconds)
    while ((Get-Date) -lt $until) { if (Test-Running) { return $true }; Start-Sleep -Milliseconds 400 }
    $false
}

Write-Host ''
Write-Host '=== Repair Office Messenger ===' -ForegroundColor Cyan
Write-Host ''

# ================================================================ the repair itself (runs as administrator)
if ($env:OM_MODE -eq 'fix') {
    # same shortcuts as Setup-This-PC.bat: conhost --headless starts it without a console window (Windows 10 1809 or later)
    $conhost  = "$env:SystemRoot\System32\conhost.exe"
    $headless = ([Environment]::OSVersion.Version.Build -ge 17763) -and (Test-Path $conhost)
    $ws = New-Object -ComObject WScript.Shell
    foreach ($k in Get-BadLinks) {
        $path  = $Links[$k]
        $extra = if ($k -eq 'Startup') { '' } else { '-Show' }
        try {
            New-Item -ItemType Directory -Path (Split-Path -Parent $path) -Force -ErrorAction Stop | Out-Null
            if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Force -ErrorAction Stop }
            $s = $ws.CreateShortcut($path)
            if ($headless) { $s.TargetPath = $conhost; $s.Arguments = "--headless `"$PS`" $PsArgs $extra".Trim() }
            else           { $s.TargetPath = $PS;      $s.Arguments = "$PsArgs $extra".Trim() }
            $s.WorkingDirectory = $Dst
            $s.IconLocation = "$Dst\OfficeMessenger.ico,0"
            $s.WindowStyle = 7
            $s.Description = 'Office Messenger - send pop-up messages to office PCs'
            $s.Save()
            Ok "$k shortcut created"
        } catch { Fail "$k shortcut: $($_.Exception.Message)" }
    }
    if (-not (Test-Firewall)) {
        try {
            Get-NetFirewallRule -DisplayName 'Office Messenger*' -ErrorAction SilentlyContinue | Remove-NetFirewallRule
            foreach ($proto in 'TCP', 'UDP') {
                New-NetFirewallRule -DisplayName "Office Messenger ($proto)" -Direction Inbound -Action Allow -Protocol $proto -LocalPort $Port `
                    -Program $PS -RemoteAddress LocalSubnet -Profile Private -ErrorAction Stop | Out-Null
            }
            Ok 'Firewall rules created (office network only)'
        } catch { Fail "Firewall rules: $($_.Exception.Message)" }
    }
    if (-not (Test-PortReserved)) {
        # only possible while the port is free, so stop the messenger (it is started again afterwards)
        Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
            Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -like "*$App*" } |
            ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
        Start-Sleep -Milliseconds 700
        if (Set-PortReserved) { Ok "Port $Port reserved" } else { Fail "Port $Port could not be reserved" }
    }
    exit 0
}

# ================================================================ check, ask for permission if needed, start
if (-not (Test-Path -LiteralPath $App) -or -not (Test-Path -LiteralPath "$Dst\messenger-key.txt")) {
    Fail 'Office Messenger is not installed on this PC (program or office key missing). Run Setup-This-PC.bat.'
    exit 1
}
$errs = $null
[void][Management.Automation.Language.Parser]::ParseFile($App, [ref]$null, [ref]$errs)
if ($errs.Count) { Fail 'The program file is damaged. Run Update-Messenger.bat to replace it.'; exit 1 }

$bad = @(Get-BadLinks)
$fw  = Test-Firewall
$res = Test-PortReserved
if (-not $bad.Count -and $fw -and $res) { Ok 'Shortcuts, firewall rules and network port are fine' }
else {
    if ($bad.Count) { Warn "Missing or broken shortcuts: $($bad -join ', ')" }
    if (-not $fw)   { Warn 'Firewall rules are missing or turned off' }
    if (-not $res)  { Warn "Port $Port is not reserved for the messenger yet, so another program could take it" }
    Write-Host '  Windows asks for permission now - click Yes.'
    $allowed = $true
    try { Start-Process -FilePath $env:SELF_BAT -ArgumentList '/fix' -Verb RunAs -Wait -ErrorAction Stop } catch { $allowed = $false }
    if (-not $allowed) { Fail 'Permission was not given, so nothing was repaired. Run this again and click Yes.' }
    else {
        if ($bad.Count) { Write-Host '  Checking that the shortcuts stay...'; Start-Sleep -Seconds 8 }   # an antivirus can delete them seconds later
        $still = @(Get-BadLinks)
        $fixed = @($bad | Where-Object { $still -notcontains $_ })
        if ($fixed.Count) { Ok "Shortcuts repaired: $($fixed -join ', ')" }
        if ($still.Count) {
            $av = @(try { Get-CimInstance -Namespace root/SecurityCenter2 -ClassName AntiVirusProduct -ErrorAction Stop |
                          Where-Object { $_.productState -band 0x1000 } | ForEach-Object { $_.displayName } } catch {})
            Fail "Shortcuts are still blocked or removed: $($still -join ', ')"
            Fail "Usually an antivirus does this. Turned on here: $(if ($av.Count) { $av -join ', ' } else { 'none reported' })"
            Fail "Look in its blocked / quarantine list, allow $Dst, then run this again."
        }
        if (-not $fw) { if (Test-Firewall) { Ok 'Firewall rules repaired' } else { Fail 'Firewall rules could not be repaired. Run Setup-This-PC.bat.' } }
        if (-not $res) {
            if (Test-PortReserved) { Ok "Port $Port is reserved now, so no other program can take it" }
            else {
                $who = Get-PortUser
                Fail "Port $Port could not be reserved$(if ($who) { ": it is used by $who" })."
                Fail 'Restart this PC, then run this again before opening other programs.'
            }
        }
    }
}

if (Test-Running) { Ok 'Office Messenger is running' }
else {
    # this part is not elevated, so the messenger runs as the signed-in user
    $viaLink = Test-Link $Links['Desktop']
    if ($viaLink) { Start-Process "$env:SystemRoot\explorer.exe" -ArgumentList "`"$($Links['Desktop'])`"" }
    if (-not ($viaLink -and (Wait-Running 15))) { Start-Process $PS -ArgumentList $PsArgs -WindowStyle Hidden }
    if (Wait-Running 20) { Ok 'Office Messenger started - look for the blue chat icon near the clock' }
    elseif ($who = Get-PortUser) {
        Fail "Office Messenger can't open yet: its network port $Port is used by $who."
        Fail 'Close that program (or sign that user out), or restart this PC. The messenger opens by itself as soon as the port is free.'
        exit 1
    }
    else { Fail 'Office Messenger does not start. Run tools\Diagnose-This-PC.bat to see why.'; exit 1 }
}
if (-not (Test-Link $Links['Startup'])) { Warn 'It will NOT open by itself after a restart until the Startup shortcut is allowed.' }
exit 0
