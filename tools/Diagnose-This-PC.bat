@echo off
:: Office Messenger does not work on this PC? Double-click this (no admin needed).
:: It finds out why, starts the messenger if it can, and saves a report in the kit's "reports" folder.
:: Changes no settings. The office key is never written to the report.
:: Full paths, so it also works on PCs whose PATH is missing the PowerShell folder
set "PSEXE=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
set "KIT_DIR=%~dp0.."
set "REPORT_DIR=%KIT_DIR%\reports"
if not exist "%REPORT_DIR%" mkdir "%REPORT_DIR%" >nul 2>&1
set "REPORT=%REPORT_DIR%\%COMPUTERNAME%.txt"
:: written by cmd first, so there is a report even if PowerShell itself is blocked on this PC
(echo Office Messenger report - %COMPUTERNAME% - %DATE% %TIME%) > "%REPORT%" 2>nul
if not exist "%REPORT%" set "REPORT=%USERPROFILE%\Desktop\Office-Messenger-report.txt"
"%PSEXE%" -NoProfile -ExecutionPolicy Bypass -Command "$c = Get-Content -LiteralPath '%~f0' -Raw; Invoke-Expression ($c.Substring($c.IndexOf('#PS' + 'START')))"
if errorlevel 1 (
    echo   PowerShell could not run on this PC - error %ERRORLEVEL%. It is probably blocked by antivirus or a policy.
    (echo PowerShell could not run the checks. Exit code %ERRORLEVEL%) >> "%REPORT%"
)
echo.
echo   Report saved: %REPORT%
echo.
pause
exit /b

#PSSTART
$Port = 51515
$Dst  = "$env:ProgramData\OfficeMessenger"
$Lnk  = Join-Path ([Environment]::GetFolderPath('CommonDesktopDirectory')) 'Office Messenger.lnk'
$Links = [ordered]@{
    'Startup'    = Join-Path ([Environment]::GetFolderPath('CommonStartup')) 'Office Messenger.lnk'
    'Desktop'    = $Lnk
    'Start menu' = Join-Path ([Environment]::GetFolderPath('CommonPrograms')) 'Office Messenger.lnk'
}
$ExtraArgs = ''
$Kit  = Join-Path $env:KIT_DIR 'messenger'
$App  = "$Dst\OfficeMessenger.ps1"
$PS   = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"

function Say([string]$Text, [string]$Color = 'Gray') {
    Write-Host "  $Text" -ForegroundColor $Color
    Add-Content -LiteralPath $env:REPORT -Value $Text -Encoding UTF8 -ErrorAction SilentlyContinue
}
function Head([string]$Text) { Say ''; Say "--- $Text ---" 'Cyan' }
function Try-Say([scriptblock]$Block) { try { & $Block } catch { Say "(could not check: $($_.Exception.Message))" 'DarkGray' } }

function Get-Ver([string]$File) {
    if (-not (Test-Path -LiteralPath $File)) { return 'missing' }
    $m = [regex]::Match((Get-Content -LiteralPath $File -Raw), "(?m)^\`$AppVersion\s*=\s*'([0-9.]+)'")
    if ($m.Success) { "v$($m.Groups[1].Value)" } else { 'unknown version' }
}
function Get-KeyPrint([string]$File) {   # a fingerprint of the key, not the key
    if (-not (Test-Path -LiteralPath $File)) { return 'missing' }
    $h = [Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes((Get-Content -LiteralPath $File -Raw).Trim()))
    [BitConverter]::ToString($h).Replace('-', '').Substring(0, 12)
}
# 'ok', 'missing' or 'EMPTY' - antivirus programs can delete a shortcut or leave an empty file behind
function Get-LinkState([string]$File) {
    if (-not (Test-Path -LiteralPath $File)) { return 'missing' }
    if ((Get-Item -LiteralPath $File).Length -eq 0) { return 'EMPTY' }
    try { if (-not (New-Object -ComObject WScript.Shell).CreateShortcut($File).TargetPath) { return 'EMPTY' } } catch {}
    'ok'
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
function Get-Listener { Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1 }
function Wait-Listener([int]$Seconds, $Process) {
    $until = (Get-Date).AddSeconds($Seconds)
    while ((Get-Date) -lt $until) {
        if (Get-Listener) { return $true }
        if ($Process -and $Process.HasExited) { return $false }
        Start-Sleep -Milliseconds 400
    }
    $false
}
# text of any message box the messenger is showing (read from Windows directly, so hidden ones are found too)
function Get-DialogText([int]$Id) {
    try {
        Add-Type -ErrorAction Stop -TypeDefinition @"
using System; using System.Collections.Generic; using System.Runtime.InteropServices; using System.Text;
public static class OmDialog {
    delegate bool Proc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] static extern bool EnumWindows(Proc p, IntPtr l);
    [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr h, Proc p, IntPtr l);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint id);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
    static string Cls(IntPtr h) { var s = new StringBuilder(64); GetClassName(h, s, 64); return s.ToString(); }
    public static string[] Read(uint pid) {
        var r = new List<string>();
        EnumWindows((h, l) => { uint p; GetWindowThreadProcessId(h, out p);
            if (p == pid && Cls(h) == "#32770") EnumChildWindows(h, (c, m) => { if (Cls(c) == "Static") { var s = new StringBuilder(2048); GetWindowText(c, s, 2048); if (s.Length > 0) r.Add(s.ToString()); } return true; }, IntPtr.Zero);
            return true; }, IntPtr.Zero);
        return r.ToArray();
    }
}
"@
        [OmDialog]::Read($Id)
    } catch {}
}
function Start-Direct {
    $script:ErrFile = Join-Path $env:TEMP "OfficeMessenger-start-$PID.txt"
    $p = Start-Process $PS -ArgumentList "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$App`" $ExtraArgs" -WindowStyle Hidden `
        -RedirectStandardError $script:ErrFile -PassThru -ErrorAction Stop
    [void]$p.Handle   # without this the exit code is not available later
    $p
}

Write-Host ''
Write-Host '=== Office Messenger - what is wrong on this PC? ===' -ForegroundColor Cyan

Head 'PC'
Try-Say {
    $os = Get-CimInstance Win32_OperatingSystem
    Say "$($os.Caption) build $($os.BuildNumber), PowerShell $($PSVersionTable.PSVersion), language mode $($ExecutionContext.SessionState.LanguageMode)"
    Say "Windows user: $env:USERNAME"
}
Try-Say {
    $pol = @(Get-ExecutionPolicy -List | Where-Object { "$($_.Scope)" -in 'MachinePolicy', 'UserPolicy' -and "$($_.ExecutionPolicy)" -ne 'Undefined' })
    if ($pol) { Say "Scripts are controlled by a Windows policy: $(($pol | ForEach-Object { "$($_.Scope)=$($_.ExecutionPolicy)" }) -join ', ')" 'Yellow' }
}

Head 'Installed files'
Try-Say {
    Say "Installed: $(Get-Ver $App)    kit: $(Get-Ver "$Kit\OfficeMessenger.ps1")"
    $k1 = Get-KeyPrint "$Dst\messenger-key.txt"; $k2 = Get-KeyPrint "$Kit\messenger-key.txt"
    if ($k1 -eq $k2 -and $k1 -ne 'missing') { Say "Office key: same as the kit ($k1)" 'Green' } else { Say "Office key: this PC $k1, kit $k2 - NOT the same" 'Red' }
    if (Test-Path -LiteralPath $App) {
        $errs = $null; [void][Management.Automation.Language.Parser]::ParseFile($App, [ref]$null, [ref]$errs)
        if ($errs.Count) { Say "The program file is damaged: $($errs[0].Message)" 'Red' }
    }
    foreach ($k in $Links.Keys) { $st = Get-LinkState $Links[$k]; Say "$k shortcut: $st" $(if ($st -eq 'ok') { 'Gray' } else { 'Red' }) }
}

Head 'Network'
Try-Say {
    $nets = @(Get-NetIPConfiguration | Where-Object { $_.IPv4DefaultGateway -and $_.NetAdapter.Status -eq 'Up' })
    foreach ($n in $nets) {
        $cat = (Get-NetConnectionProfile -InterfaceIndex $n.InterfaceIndex -ErrorAction SilentlyContinue).NetworkCategory
        Say "$($n.InterfaceAlias): $(@($n.IPv4Address)[0].IPAddress)  $cat" $(if ("$cat" -eq 'Public') { 'Red' } else { 'Gray' })
    }
    if ($nets.Count -gt 1) { Say 'Connected by cable AND Wi-Fi at the same time' 'Yellow' }
}
Try-Say {
    $rules = @(Get-NetFirewallRule -DisplayName 'Office Messenger*' -ErrorAction SilentlyContinue)
    if (-not $rules) { Say 'Firewall rules: MISSING' 'Red' }
    foreach ($r in $rules) { Say "Firewall rule: $($r.DisplayName)  enabled=$($r.Enabled)  $($r.Action)  $($r.Profile)" }
}
Try-Say {
    if (Test-PortReserved) { Say "Port $Port`: reserved for the messenger" }
    else { Say "Port $Port`: NOT reserved, so another program can take it. Run tools\Repair-This-PC.bat to reserve it." 'Yellow' }
}

Head 'Security software'
Try-Say {
    foreach ($c in 'AntiVirusProduct', 'FirewallProduct') {
        Get-CimInstance -Namespace root/SecurityCenter2 -ClassName $c -ErrorAction Stop | ForEach-Object { Say "$c`: $($_.displayName) ($(if ($_.productState -band 0x1000) { 'on' } else { 'off' }))" }
    }
}
Try-Say {
    $since = (Get-Date).AddDays(-7); $hits = 0
    foreach ($q in @(@{ L = 'Microsoft-Windows-Windows Defender/Operational'; I = 1116, 1117, 1121, 1122 },
                     @{ L = 'Microsoft-Windows-AppLocker/MSI and Script'; I = 8006, 8007 },
                     @{ L = 'Microsoft-Windows-CodeIntegrity/Operational'; I = 3076, 3077 })) {
        $ev = Get-WinEvent -FilterHashtable @{ LogName = $q.L; Id = $q.I; StartTime = $since } -MaxEvents 200 -ErrorAction SilentlyContinue |
              Where-Object { $_.Message -match 'OfficeMessenger|powershell\.exe|conhost\.exe' } | Select-Object -First 4
        foreach ($e in $ev) {
            $hits++
            Say "BLOCKED $($e.TimeCreated.ToString('yyyy-MM-dd HH:mm')) id $($e.Id): $((($e.Message -replace '\s+', ' ').Trim()) -replace '^(.{400}).*', '$1...')" 'Red'
        }
    }
    if (-not $hits) { Say 'Windows Security has not recorded blocking the messenger in the last 7 days' }
}

Head 'Does it start?'
$badLinks = @($Links.Keys | Where-Object { (Get-LinkState $Links[$_]) -ne 'ok' })
$avHelp = 'Usually an antivirus blocks them: allow C:\ProgramData\OfficeMessenger in it, then run tools\Repair-This-PC.bat.'
if (-not (Test-Path -LiteralPath $App)) {
    Say 'RESULT: Office Messenger is not installed on this PC. Run Setup-This-PC.bat.' 'Red'
} elseif ($l = Get-Listener) {
    $owner = Get-CimInstance Win32_Process -Filter "ProcessId=$($l.OwningProcess)" -ErrorAction SilentlyContinue
    if ($owner.CommandLine -like '*OfficeMessenger.ps1*') { Say "RESULT: the messenger IS running (since $($owner.CreationDate)). If others can't see this PC, it is the network or a firewall." 'Green'
        if (-not (Get-NetUDPEndpoint -LocalPort $Port -ErrorAction SilentlyContinue | Where-Object { $_.OwningProcess -eq $l.OwningProcess })) {
            Say "But it can't find other PCs: port $Port (UDP) is used by $(if ($who = Get-PortUser) { $who } else { 'another program' }). Run Update-Messenger.bat, or restart this PC." 'Red' }
        if ($badLinks) { Say "But it will not start again by itself. Broken shortcuts: $($badLinks -join ', '). $avHelp" 'Red' } }
    else { Say "RESULT: port $Port is used by another program or another Windows user: $($owner.Name) (process $($l.OwningProcess))" 'Red' }
} elseif ($who = Get-PortUser) {
    Say "RESULT: the messenger can't open because its network port $Port is used by $who." 'Red'
    Say 'Close that program (or sign that user out), or restart this PC. Then run tools\Repair-This-PC.bat so it does not happen again.' 'Red'
} else {
    try {
        $p = Start-Direct
        if (Wait-Listener 20 $p) {
            Say 'Started directly: works' 'Green'
            # now the normal way (the shortcut starts it without any window) - that part can be blocked separately
            Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue; $p.WaitForExit(3000) | Out-Null
            $viaLink = $false
            if ('Desktop' -notin $badLinks) { Start-Process "$env:SystemRoot\explorer.exe" -ArgumentList "`"$Lnk`""; $viaLink = Wait-Listener 15 $null }
            if ($viaLink) {
                Say 'RESULT: the messenger works on this PC and is running now.' 'Green'
                if ($badLinks) { Say "But some shortcuts are broken: $($badLinks -join ', '). $avHelp" 'Red' }
            } else {
                [void](Start-Direct)
                $up = Wait-Listener 15 $null
                $why = if ($badLinks) { "its shortcuts are broken: $($badLinks -join ', ')." } else { 'starting it from the shortcut is blocked.' }
                Say "RESULT: the program works, but $why $avHelp $(if ($up) { 'It is running now, until this PC is restarted.' })" 'Red'
            }
        } else {
            # a copy that is already open but stuck (for example on its error message) makes a new one close right away
            $stuck  = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
                        Where-Object { $_.ProcessId -ne $p.Id -and $_.CommandLine -like "*-File*$App*" } | ForEach-Object { $_.ProcessId })
            $dialog = @(foreach ($id in @($p.Id) + $stuck) { Get-DialogText $id }) -join ' '
            $err = "$(Get-Content -LiteralPath $script:ErrFile -Raw -ErrorAction SilentlyContinue)".Trim()
            Say "RESULT: the messenger does not start. $(if ($p.HasExited) { "It closed by itself (exit code $($p.ExitCode))." } else { 'It hangs without opening its port.' })" 'Red'
            if ($p.HasExited -and $stuck) { Say 'Another copy is already open but not working. Click OK on its message (it can be behind other windows), or restart this PC.' 'Red' }
            if ($dialog) { Say "Message on the screen: $dialog" 'Red' }
            if ($err)    { Say "Error: $err" 'Red' }
        }
    } catch { Say "RESULT: Windows refused to start the messenger: $($_.Exception.Message)" 'Red' }
}
exit 0
