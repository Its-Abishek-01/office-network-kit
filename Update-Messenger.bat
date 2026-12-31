@echo off
:: One-click update of Office Messenger on this PC: double-click, then click Yes.
:: Keeps the name, photo, office key and network settings. For a brand-new PC use Setup-This-PC.bat.
:: Full paths, so it also works on PCs whose PATH is missing the PowerShell folder
set "PSEXE=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
"%SystemRoot%\System32\net.exe" session >nul 2>&1
if errorlevel 1 (
    "%PSEXE%" -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)

set "KIT_DIR=%~dp0"
"%PSEXE%" -NoProfile -ExecutionPolicy Bypass -Command "$c = Get-Content -LiteralPath '%~f0' -Raw; Invoke-Expression ($c.Substring($c.IndexOf('#PS' + 'START')))"
if errorlevel 1 (
    echo.
    pause
)
exit /b

#PSSTART
function Ok($m)   { Write-Host "  [OK]   $m" -ForegroundColor Green }
function Fail($m) { Write-Host "  [XX]   $m" -ForegroundColor Red }

$Kit  = $env:KIT_DIR.TrimEnd('\')
$Src  = Join-Path $Kit 'messenger'
$Dst  = "$env:ProgramData\OfficeMessenger"
$Port = 51515
$PS   = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
$Stay = 5       # seconds this window stays open at the end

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

Write-Host ""
Write-Host "=== Update Office Messenger ===" -ForegroundColor Cyan
Write-Host ""

function Get-Ver([string]$File) {
    if (-not (Test-Path -LiteralPath $File)) { return '' }
    $m = [regex]::Match((Get-Content -LiteralPath $File -Raw), "(?m)^\`$AppVersion\s*=\s*'([0-9.]+)'")
    if ($m.Success) { $m.Groups[1].Value } else { 'older than 1.2' }
}

if (-not (Test-Path -LiteralPath "$Dst\messenger-key.txt")) {
    Fail "Office Messenger is not installed on this PC yet."
    Fail "Run Setup-This-PC.bat instead (it installs everything)."
    exit 1
}
if (-not (Test-Path -LiteralPath "$Src\OfficeMessenger.ps1")) { Fail "messenger\OfficeMessenger.ps1 is missing from the kit."; exit 1 }

$from = Get-Ver "$Dst\OfficeMessenger.ps1"
$to   = Get-Ver "$Src\OfficeMessenger.ps1"
Write-Host "  This PC: v$from   ->   kit: v$to"

try {
    # stop the running messenger (every user), replace the program, keep config/key/photos
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -like '*OfficeMessenger.ps1*' } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    Start-Sleep -Milliseconds 700
    Copy-Item -LiteralPath "$Src\OfficeMessenger.ps1" -Destination $Dst -Force -ErrorAction Stop
    if (Test-Path -LiteralPath "$Src\OfficeMessenger.ps1.sig") { Copy-Item -LiteralPath "$Src\OfficeMessenger.ps1.sig" -Destination $Dst -Force -ErrorAction Stop }
    & $PS -NoProfile -ExecutionPolicy Bypass -File "$Dst\OfficeMessenger.ps1" -MakeIcon "$Dst\OfficeMessenger.ico"
    Ok "Program updated (name, photo and office key kept)"

    # firewall rules (re-created only if missing)
    if (-not (Get-NetFirewallRule -DisplayName 'Office Messenger*' -ErrorAction SilentlyContinue)) {
        foreach ($proto in 'TCP', 'UDP') {
            New-NetFirewallRule -DisplayName "Office Messenger ($proto)" -Direction Inbound -Action Allow -Protocol $proto -LocalPort $Port `
                -Program $PS -RemoteAddress LocalSubnet -Profile Private -ErrorAction Stop | Out-Null
        }
        Ok "Firewall rules restored"
    }

    # the messenger is stopped here, so its port is free unless another program has it
    if (Set-PortReserved) { Ok "Port $Port reserved, so no other program can take it" }
    else {
        Write-Host "  [!!]   Port $Port could not be reserved: a program is using it." -ForegroundColor Yellow
        Write-Host "         Restart this PC, then run tools\Repair-This-PC.bat." -ForegroundColor Yellow
        $Stay = 30
    }

    # shortcuts: start with no console window (also fixes PCs set up with v1.0)
    $conhost  = "$env:SystemRoot\System32\conhost.exe"
    $psArgs   = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$Dst\OfficeMessenger.ps1`""
    $headless = ([Environment]::OSVersion.Version.Build -ge 17763) -and (Test-Path $conhost)
    $startup  = Join-Path ([Environment]::GetFolderPath('CommonStartup')) 'Office Messenger.lnk'
    $ws = New-Object -ComObject WScript.Shell
    foreach ($lnk in @(@{ Path = $startup; Extra = '' },
                       @{ Path = (Join-Path ([Environment]::GetFolderPath('CommonDesktopDirectory')) 'Office Messenger.lnk'); Extra = '-Show' },
                       @{ Path = (Join-Path ([Environment]::GetFolderPath('CommonPrograms')) 'Office Messenger.lnk'); Extra = '-Show' })) {
        New-Item -ItemType Directory -Path (Split-Path -Parent $lnk.Path) -Force -ErrorAction Stop | Out-Null
        $s = $ws.CreateShortcut($lnk.Path)
        if ($headless) { $s.TargetPath = $conhost; $s.Arguments = "--headless `"$PS`" $psArgs $($lnk.Extra)".Trim() }
        else           { $s.TargetPath = $PS;      $s.Arguments = "$psArgs $($lnk.Extra)".Trim() }
        $s.WorkingDirectory = $Dst
        $s.IconLocation = "$Dst\OfficeMessenger.ico,0"
        $s.WindowStyle = 7
        $s.Description = 'Office Messenger - send pop-up messages to office PCs'
        $s.Save()
    }

    # start it again as the signed-in user (not as administrator)
    Start-Process "$env:SystemRoot\explorer.exe" -ArgumentList "`"$startup`""
    Ok "Office Messenger restarted"
} catch {
    Fail "Update failed: $($_.Exception.Message)"
    exit 1
}

Write-Host ""
Write-Host "  Done: Office Messenger v$to. This window closes in $Stay seconds." -ForegroundColor Cyan
Start-Sleep -Seconds $Stay
exit 0
