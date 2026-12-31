# Office Messenger - pop-up messages between office PCs on the local network.
# Runs hidden in the system tray. Click the tray icon (or the desktop shortcut)
# to send a message. Messages are signed with the office key, so only PCs that
# have Office Messenger installed can send or receive them.
param(
    [string]$ConfigDir = "$env:ProgramData\OfficeMessenger",
    [int]$Port = 51515,
    [string]$Bind = 'Any',      # 'Any', 'Loopback', or (testing) a 127.x address
    [switch]$Show,              # open the Send window on start (desktop shortcut)
    [string]$MakeIcon,          # installer: write the app icon to this .ico path and exit
    [string]$SendTo,            # command line: send -Message to this IP and exit
    [string]$Message,
    [switch]$Urgent,
    [string]$ToPc,              # command line: recipient PC name -> sends encrypted (needs v1.2+ on that PC)
    [string]$PcName,            # testing: pretend to be this PC
    [string]$Preview,           # testing: render the windows to PNG files in this folder and exit
    [string]$ApplyUpdate,       # updater (run by "Update now"): install the signed update in this folder
    [string]$ApplyKey,          # "Join office" (run as administrator if needed): install the office key found in this folder
    [string]$TestOffer,         # testing: act as if "Add a PC" was clicked, with this code
    [string]$TestJoin,          # testing: once PCs of another office are seen, join it with this code
    [switch]$ForceAway,         # testing: always report Away
    [switch]$TestAudio          # testing: calls send a tone instead of the microphone and play nothing
)

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()
[System.Windows.Forms.Application]::SetUnhandledExceptionMode('CatchException')   # must come before any window/control is created

$AppName       = 'Office Messenger'
$AppVersion    = '1.5.3'
# Updates are only installed if signed with the publisher's private key (kept off-line by the publisher).
# Forks: create your own key with dev\New-SigningKey.ps1 and paste its public key here.
$UpdatePublicKey = '<RSAKeyValue><Modulus>p/TNM8XvlgbB0WK6avoDf/PaD6loxzbQ3CE6lS52BNcsFZ3CDheClhC+GsTIVNvBfaw5hedhb70ilda1Ax6QxaqrPgD2S7WL3mcuKcWz+8mYPl16FIdfbEEajszEcKegiZF08ey7JHM58DoOOVu2+8yqcmQXgK/FPXiomBdGIyybuhqIE2f2F4FATDAK8P7TDd5LDSRL2NOBuTc+zriJH2pl8pYzvHIzqxtCaLjGxYaWN3w4Mq8Vb6UwmzsYlAZl/jMuugKdzoa6ggHHKZrl4dkKNTwCy72O2P+4pMe0icwS6+kkdDLj1UtVia1vh7rNT/Sry/jZ4LAMWK2m0n8R/QGova5w0cswDoB1L7mDvdGxWLsVexOMWghW7FP8VPLsw/99irAUaAdDf5GAKezWGviBDUz7YyswX2bQdgr3u8xtinHv8zfLRmHvZ/bh3CYrXw7hCzDs7M/ssdbO+OqkFyg3jT4GX1O6HHswPwi+zyv5Z4AlDsQp/PVC1Vhv6kDZ</Modulus><Exponent>AQAB</Exponent></RSAKeyValue>'
$AwayMinutes   = 5       # idle this long (or locked) = Away
$ProjectUrl    = 'https://github.com/Its-Abishek-01/office-network-kit'
$OnlineSeconds = 150     # a PC counts as online if heard from within this time
$AvatarColors  = '#2563EB', '#7C3AED', '#DB2777', '#EA580C', '#059669', '#0891B2', '#CA8A04', '#4F46E5'

# ---------------------------------------------------------------- icon

function New-MessengerBitmap([int]$s) {
    $bmp = New-Object System.Drawing.Bitmap($s, $s)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'
    $g.Clear([System.Drawing.Color]::Transparent)
    $g.FillEllipse((New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(37, 99, 235))), 0, 0, $s - 1, $s - 1)
    $w = [System.Drawing.Brushes]::White
    $g.FillEllipse($w, [int]($s * 0.18), [int]($s * 0.22), [int]($s * 0.64), [int]($s * 0.44))
    $tail = [System.Drawing.Point[]]@(
        (New-Object System.Drawing.Point([int]($s * 0.32), [int]($s * 0.56))),
        (New-Object System.Drawing.Point([int]($s * 0.26), [int]($s * 0.80))),
        (New-Object System.Drawing.Point([int]($s * 0.50), [int]($s * 0.62))))
    $g.FillPolygon($w, $tail)
    $g.Dispose()
    $bmp
}

if ($MakeIcon) {
    # .ico file holding one 64x64 PNG image
    $ms = New-Object IO.MemoryStream
    (New-MessengerBitmap 64).Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
    $png = $ms.ToArray()
    $bw = New-Object IO.BinaryWriter([IO.File]::Create($MakeIcon))
    $bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]1)
    $bw.Write([byte]64); $bw.Write([byte]64); $bw.Write([byte]0); $bw.Write([byte]0)
    $bw.Write([uint16]1); $bw.Write([uint16]32); $bw.Write([uint32]$png.Length); $bw.Write([uint32]22)
    $bw.Write($png)
    $bw.Close()
    return
}

$TrayIcon = [System.Drawing.Icon]::FromHandle((New-MessengerBitmap 32).GetHicon())
$WinIcon  = [System.Windows.Interop.Imaging]::CreateBitmapSourceFromHIcon($TrayIcon.Handle, [System.Windows.Int32Rect]::Empty,
                [System.Windows.Media.Imaging.BitmapSizeOptions]::FromEmptyOptions())

# ---------------------------------------------------------------- config

$CfgFile = Join-Path $ConfigDir 'config.json'
$KeyFile = Join-Path $ConfigDir 'messenger-key.txt'
$LogDir  = Join-Path $env:APPDATA 'OfficeMessenger'
New-Item -ItemType Directory -Path $LogDir -Force | Out-Null
# history, profile photo and other people's photos (per Windows user; test copies keep theirs in their own folder)
$DataDir   = if ($ConfigDir -eq "$env:ProgramData\OfficeMessenger") { $LogDir } else { $ConfigDir }
$LogFile   = Join-Path $DataDir 'history.txt'
$HistoryHours = 24       # older history is deleted
$PhotoFile = Join-Path $DataDir 'my-photo.jpg'
$PhotoDir  = Join-Path $DataDir 'photos'
New-Item -ItemType Directory -Path $PhotoDir -Force -ErrorAction SilentlyContinue | Out-Null

if (-not (Test-Path -LiteralPath $KeyFile)) {
    [void][System.Windows.MessageBox]::Show("$AppName is not installed correctly (office key missing).`nRun Setup-This-PC.bat again.", $AppName, 'OK', 'Error')
    return
}
$OfficeKey = [Convert]::FromBase64String((Get-Content -LiteralPath $KeyFile -Raw).Trim())
$Hmac = [Security.Cryptography.HMACSHA256]::new($OfficeKey)

# v1.2 keys, derived from the same office key (no new key to distribute)
function Get-SubKey([string]$Label) { [Security.Cryptography.HMACSHA256]::new($OfficeKey).ComputeHash([Text.Encoding]::UTF8.GetBytes($Label)) }
$EncKey = Get-SubKey 'office-messenger/v2/encrypt'
$Hmac2  = [Security.Cryptography.HMACSHA256]::new((Get-SubKey 'office-messenger/v2/sign'))
$CallKey = Get-SubKey 'office-messenger/v2/call'   # v1.4 voice calls: per-call audio keys come from this

$MyPc   = if ($PcName) { $PcName } else { $env:COMPUTERNAME }
$MyName = $env:USERNAME
$UpdateCheck = $true
$ThemeSetting = 'Auto'   # 'Auto' (follow Windows), 'Light' or 'Dark'
if (Test-Path -LiteralPath $CfgFile) {
    try {
        $cfg = Get-Content -LiteralPath $CfgFile -Raw | ConvertFrom-Json
        if ($cfg.Name) { $MyName = $cfg.Name }
        if ($cfg.Theme -in 'Auto', 'Light', 'Dark') { $ThemeSetting = $cfg.Theme }
        if ($cfg.PSObject.Properties['UpdateCheck'] -and $cfg.UpdateCheck -eq $false) { $UpdateCheck = $false }
        if ($cfg.PSObject.Properties['AwayMinutes'] -and [int]$cfg.AwayMinutes -gt 0) { $AwayMinutes = [int]$cfg.AwayMinutes }
    } catch {}
}

function Get-PhotoHash([byte[]]$Bytes) {
    -join ([Security.Cryptography.SHA256]::Create().ComputeHash($Bytes)[0..7] | ForEach-Object { $_.ToString('x2') })
}
$script:MyPhotoHash = ''
if (Test-Path -LiteralPath $PhotoFile) { try { $script:MyPhotoHash = Get-PhotoHash ([IO.File]::ReadAllBytes($PhotoFile)) } catch {} }
$script:IsAway = [bool]$ForceAway

$HistoryFormat = 'yyyy-MM-dd hh:mm tt'
function Write-History([string]$Line) {
    try { Add-Content -LiteralPath $LogFile -Value ("[{0}] {1}" -f (Get-Date -Format $HistoryFormat), $Line) -Encoding UTF8 } catch {}
}

# Delete history entries older than $HistoryHours. Lines of a multi-line message go with their entry;
# lines whose time can't be read are kept (never delete what we can't date).
function Remove-OldHistory {
    if (-not (Test-Path -LiteralPath $LogFile)) { return }
    try {
        $cut = (Get-Date).AddHours(-$HistoryHours)
        $lines = [IO.File]::ReadAllLines($LogFile, [Text.Encoding]::UTF8)
        $keep = New-Object System.Collections.Generic.List[string]
        $keeping = $true
        foreach ($l in $lines) {
            $m = [regex]::Match($l, '^\[([^\]]+)\] ')
            $t = [datetime]::MinValue
            if ($m.Success -and [datetime]::TryParseExact($m.Groups[1].Value, $HistoryFormat, [Globalization.CultureInfo]::CurrentCulture, 'None', [ref]$t)) { $keeping = $t -ge $cut }
            elseif ($m.Success) { $keeping = $true }
            if ($keeping) { $keep.Add($l) }
        }
        if ($keep.Count -lt $lines.Count) { [IO.File]::WriteAllLines($LogFile, $keep, (New-Object Text.UTF8Encoding($true))) }
    } catch {}
}

# ---------------------------------------------------------------- protocol
#
# Two packet formats, one JSON line each:
#   v1  (all versions)  {type,id,pc,name,ts,text,urgent,sig}       text in clear, HMAC 'sig'
#   v2  (v1.2+)         {v:2,type,id,pc,name,ts,to,urgent,ver,iv,enc,sig2}
#                       text encrypted with AES-256-CBC, then HMAC 'sig2' over everything (encrypt-then-MAC);
#                       'to' = recipient PC name, so a message can never land on the wrong PC.
# v1.2+ PCs put "caps=2;ver=x.y.z" in the text of their (v1) hello packets. Older PCs ignore that text,
# so they keep working; v1.2+ PCs send v2 to PCs that announced caps=2 and v1 to everyone else.
# Older PCs answer 'NO' to v2 packets (no 'sig' field), so they never show an encrypted message as gibberish.
# v1.3+ also announces "pic=<photo fingerprint>;away=0|1" and answers v2 'getpic' / 'getupdate' requests.
# v1.4+ announces "call=1" and takes voice calls: v2 'call' (ring), 'callno' (declined), 'callend' (caller gave up),
# 'callgo' (answered: that TCP connection then carries the encrypted audio). Only sent to PCs that announced call=1.

function Get-CapsText { "caps=2;ver=$AppVersion;pic=$($script:MyPhotoHash);away=$(if ($script:IsAway) { 1 } else { 0 });call=1" }

function Get-SigText($p) { '{0}|{1}|{2}|{3}|{4}|{5}|{6}' -f $p.type, $p.id, $p.pc, $p.name, $p.ts, $p.text, $p.urgent }
function Get-Sig([string]$s) { [Convert]::ToBase64String($Hmac.ComputeHash([Text.Encoding]::UTF8.GetBytes($s))) }
function Get-SigText2($p) { '2|{0}|{1}|{2}|{3}|{4}|{5}|{6}|{7}|{8}|{9}' -f $p.type, $p.id, $p.pc, $p.name, $p.ts, $p.to, $p.urgent, $p.ver, $p.iv, $p.enc }
function Get-Sig2([string]$s) { [Convert]::ToBase64String($Hmac2.ComputeHash([Text.Encoding]::UTF8.GetBytes($s))) }

function Test-SameString([string]$a, [string]$b) {   # constant-time compare
    if ($a.Length -ne $b.Length) { return $false }
    $d = 0; for ($i = 0; $i -lt $a.Length; $i++) { $d = $d -bor ([int]$a[$i] -bxor [int]$b[$i]) }
    $d -eq 0
}

function Protect-Text([string]$Text) {
    $aes = [Security.Cryptography.Aes]::Create(); $aes.Key = $EncKey; $aes.GenerateIV()
    $b = [Text.Encoding]::UTF8.GetBytes($Text)
    $c = $aes.CreateEncryptor().TransformFinalBlock($b, 0, $b.Length)
    @{ iv = [Convert]::ToBase64String($aes.IV); enc = [Convert]::ToBase64String($c) }
}
function Unprotect-Text([string]$Iv, [string]$Enc) {
    $aes = [Security.Cryptography.Aes]::Create(); $aes.Key = $EncKey; $aes.IV = [Convert]::FromBase64String($Iv)
    $c = [Convert]::FromBase64String($Enc)
    [Text.Encoding]::UTF8.GetString($aes.CreateDecryptor().TransformFinalBlock($c, 0, $c.Length))
}

# v1 packet (understood by every version)
function New-Packet([string]$Type, [string]$Text = '', [bool]$IsUrgent = $false) {
    $p = [ordered]@{
        type = $Type; id = [guid]::NewGuid().ToString('N'); pc = $MyPc; name = $MyName
        ts = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds(); text = $Text; urgent = $IsUrgent
    }
    $p.sig = Get-Sig (Get-SigText $p)
    $p | ConvertTo-Json -Compress
}

# v2 packet: encrypted text, addressed to one PC (only for PCs running v1.2+)
function New-Packet2([string]$Type, [string]$To, [string]$Text, [bool]$IsUrgent = $false) {
    $e = Protect-Text $Text
    $p = [ordered]@{
        v = 2; type = $Type; id = [guid]::NewGuid().ToString('N'); pc = $MyPc; name = $MyName
        ts = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds(); to = $To; urgent = $IsUrgent; ver = $AppVersion
        iv = $e.iv; enc = $e.enc
    }
    $p.sig2 = Get-Sig2 (Get-SigText2 $p)
    $p | ConvertTo-Json -Compress
}

# Returns the packet (v2: with .text decrypted) if it is genuine and recent, else $null
function Read-Packet([string]$Json) {
    if (-not $Json) { return $null }
    try { $p = $Json | ConvertFrom-Json } catch { return $null }
    if (-not $p -or -not $p.type) { return $null }
    if ($p.PSObject.Properties['v'] -and $p.v -eq 2) {
        if (-not $p.sig2 -or -not (Test-SameString (Get-Sig2 (Get-SigText2 $p)) $p.sig2)) { return $null }
        try { $text = Unprotect-Text $p.iv $p.enc } catch { return $null }
        $p | Add-Member -NotePropertyName text -NotePropertyValue $text -Force
    } else {
        if (-not $p.sig -or -not (Test-SameString (Get-Sig (Get-SigText $p)) $p.sig)) { return $null }
        $p | Add-Member -NotePropertyName v -NotePropertyValue 1 -Force
    }
    $age = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() - [int64]$p.ts
    if ([Math]::Abs($age) -gt 900) { return $null }
    $p
}

# "caps=2;ver=1.3.0;pic=ab12..;away=1;call=1" -> @{ Caps = 2; Ver = '1.3.0'; Pic = 'ab12..'; Away = $true; Call = $true }
# anything else (older versions) -> Caps 1
function Read-Caps([string]$Text) {
    $r = @{ Caps = 1; Ver = ''; Pic = ''; Away = $false; Call = $false }
    foreach ($part in "$Text".Split(';')) {
        $kv = $part.Split('=', 2)
        if ($kv.Count -ne 2) { continue }
        switch ($kv[0]) {
            'caps' { $n = 0; if ([int]::TryParse($kv[1], [ref]$n)) { $r.Caps = $n } }
            'ver'  { $r.Ver = $kv[1] }
            'pic'  { if ($kv[1] -match '^[0-9a-f]{16}$') { $r.Pic = $kv[1] } }
            'away' { $r.Away = $kv[1] -eq '1' }
            'call' { $r.Call = $kv[1] -eq '1' }
        }
    }
    $r
}

function ConvertTo-Version([string]$s) {
    $parts = @(($s.TrimStart('v', 'V') -split '[^0-9]+') | Where-Object { $_ -ne '' } | Select-Object -First 3)
    while ($parts.Count -lt 3) { $parts += '0' }
    try { [version]($parts -join '.') } catch { [version]'0.0.0' }
}

# Sends one packet over TCP. Returns the other PC's answer: 'OK', 'NO', 'WRONG' (not the intended PC) or $null (no answer)
function Send-OfficePacket([string]$Ip, [string]$Json, [int]$ReadTimeout = 4000) {
    $c = if ($Bind -in 'Any', 'Loopback') { New-Object Net.Sockets.TcpClient }
         else { New-Object Net.Sockets.TcpClient((New-Object Net.IPEndPoint([Net.IPAddress]::Parse($Bind), 0))) }   # testing: send from our own test address
    try {
        if (-not $c.ConnectAsync($Ip, $Port).Wait(2500)) { return $null }
        $s = $c.GetStream(); $s.ReadTimeout = $ReadTimeout; $s.WriteTimeout = 4000
        $w = New-Object IO.StreamWriter($s, (New-Object Text.UTF8Encoding($false))); $w.AutoFlush = $true
        $w.WriteLine($Json)
        $r = New-Object IO.StreamReader($s, [Text.Encoding]::UTF8)
        return $r.ReadLine()
    } catch { return $null } finally { $c.Close() }
}

# Like Send-OfficePacket, but returns all lines of the answer (for photo / update requests)
function Send-OfficeRequest([string]$Ip, [string]$Json, [int]$Timeout = 8000) {
    $c = if ($Bind -in 'Any', 'Loopback') { New-Object Net.Sockets.TcpClient }
         else { New-Object Net.Sockets.TcpClient((New-Object Net.IPEndPoint([Net.IPAddress]::Parse($Bind), 0))) }
    try {
        if (-not $c.ConnectAsync($Ip, $Port).Wait(2500)) { return @() }
        $s = $c.GetStream(); $s.ReadTimeout = $Timeout; $s.WriteTimeout = 4000
        $w = New-Object IO.StreamWriter($s, (New-Object Text.UTF8Encoding($false))); $w.AutoFlush = $true
        $w.WriteLine($Json)
        $r = New-Object IO.StreamReader($s, [Text.Encoding]::UTF8)
        $lines = New-Object System.Collections.Generic.List[string]
        while ($null -ne ($l = $r.ReadLine())) { $lines.Add($l); if ($lines.Count -ge 4) { break } }
        return , $lines.ToArray()
    } catch { return @() } finally { $c.Close() }
}

# ---------------------------------------------------------------- joining an office
# A PC with a different office key can't read anyone's messages. "Add a PC" (on a PC that is in the office) shows a
# 6-digit code; "Join office" (on the new PC) types it, and the office key is sent over the network:
#   new PC -> joinreq (its ECDH public key) ; office PC -> joinoffer (its public key)
#   new PC -> joinproof (HMAC proving it knows the code) ; office PC -> joinkey (the office key, AES-encrypted + HMAC)
# Both keys come from the ECDH secret AND the code (stretched with PBKDF2), so someone listening can't read the key,
# and someone guessing the code gets 3 tries before the code stops working. The code is valid for 2 minutes, once.

$script:JoinOffer = $null   # on the office PC: @{ Code; Until; Tries; Win }
$script:JoinDone = $null    # on the office PC: who just joined
$script:ForeignAnswered = @{}
$script:Foreign = @{}       # PCs running Office Messenger with a DIFFERENT office key: pc -> Ip, Name, Seen

function New-JoinEcdh {
    $e = New-Object Security.Cryptography.ECDiffieHellmanCng(256)
    $e.KeyDerivationFunction = [Security.Cryptography.ECDiffieHellmanKeyDerivationFunction]::Hash
    $e.HashAlgorithm = [Security.Cryptography.CngAlgorithm]::Sha256
    $e
}
function Get-JoinSecret($Ecdh, [byte[]]$OtherPub) {
    $o = [Security.Cryptography.ECDiffieHellmanCngPublicKey]::FromByteArray($OtherPub, [Security.Cryptography.CngKeyBlobFormat]::EccPublicBlob)
    $Ecdh.DeriveKeyMaterial($o)
}
function Get-JoinKeys([string]$Code, [byte[]]$Secret, [byte[]]$PubA, [byte[]]$PubB) {
    $salt = [Security.Cryptography.SHA256]::Create().ComputeHash([byte[]]($Secret + $PubA + $PubB))
    $kc = (New-Object Security.Cryptography.Rfc2898DeriveBytes($Code, $salt, 60000)).GetBytes(32)
    $f = { param([string]$Label) [Convert]::ToBase64String([Security.Cryptography.HMACSHA256]::new($kc).ComputeHash([Text.Encoding]::UTF8.GetBytes($Label))) }
    @{ Proof = & $f 'client-proof'; Enc = [Convert]::FromBase64String((& $f 'enc')); Mac = [Convert]::FromBase64String((& $f 'mac')) }
}
function Get-JoinMac([byte[]]$MacKey, [string]$Iv, [string]$Enc) {
    [Convert]::ToBase64String([Security.Cryptography.HMACSHA256]::new($MacKey).ComputeHash([Text.Encoding]::UTF8.GetBytes("$Iv|$Enc")))
}
function New-JoinCode {
    $b = New-Object byte[] 4; [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($b)
    '{0:000000}' -f ([BitConverter]::ToUInt32($b, 0) % 1000000)
}

# New PC: asks one office PC for the key. Returns @{ State = 'ok' (Key) | 'wrong' | 'closed' | 'none' }
function Request-JoinKey([string]$Ip, [string]$Code) {
    $c = if ($Bind -in 'Any', 'Loopback') { New-Object Net.Sockets.TcpClient }
         else { New-Object Net.Sockets.TcpClient((New-Object Net.IPEndPoint([Net.IPAddress]::Parse($Bind), 0))) }
    try {
        if (-not $c.ConnectAsync($Ip, $Port).Wait(2500)) { return @{ State = 'none' } }
        $st = $c.GetStream(); $st.ReadTimeout = 8000; $st.WriteTimeout = 4000
        $w = New-Object IO.StreamWriter($st, (New-Object Text.UTF8Encoding($false))); $w.AutoFlush = $true
        $r = New-Object IO.StreamReader($st, [Text.Encoding]::UTF8)
        $e = New-JoinEcdh; $pubA = $e.PublicKey.ToByteArray()
        $w.WriteLine((@{ type = 'joinreq'; pc = $MyPc; name = $MyName; pub = [Convert]::ToBase64String($pubA) } | ConvertTo-Json -Compress))
        $o = ($r.ReadLine() | ConvertFrom-Json)
        if (-not $o -or $o.type -ne 'joinoffer') { return @{ State = $(if ($o -and $o.type -eq 'joinno') { 'closed' } else { 'none' }) } }
        $pubB = [Convert]::FromBase64String($o.pub)
        $k = Get-JoinKeys $Code (Get-JoinSecret $e $pubB) $pubA $pubB
        $w.WriteLine((@{ type = 'joinproof'; proof = $k.Proof } | ConvertTo-Json -Compress))
        $a = ($r.ReadLine() | ConvertFrom-Json)
        if (-not $a) { return @{ State = 'none' } }
        if ($a.type -eq 'joinno') { return @{ State = $(if ($a.why -eq 'code') { 'wrong' } else { 'closed' }) } }
        if ($a.type -ne 'joinkey' -or -not (Test-SameString (Get-JoinMac $k.Mac $a.iv $a.enc) $a.mac)) { return @{ State = 'none' } }
        $aes = [Security.Cryptography.Aes]::Create(); $aes.Key = $k.Enc; $aes.IV = [Convert]::FromBase64String($a.iv)
        $enc = [Convert]::FromBase64String($a.enc)
        $key = [Text.Encoding]::UTF8.GetString($aes.CreateDecryptor().TransformFinalBlock($enc, 0, $enc.Length))
        if ([Convert]::FromBase64String($key).Length -lt 32) { return @{ State = 'none' } }
        @{ State = 'ok'; Key = $key }
    } catch { @{ State = 'none' } } finally { $c.Close() }
}

# Office PC: answers a joinreq arriving on a TCP connection (only while "Add a PC" is showing its code)
function Invoke-JoinOffer($Req, $Reader, $Writer) {
    $o = $script:JoinOffer
    if (-not $o -or (Get-Date) -gt $o.Until -or $o.Tries -ge 3) { $Writer.WriteLine('{"type":"joinno","why":"closed"}'); return }
    $pubA = [Convert]::FromBase64String($Req.pub)
    if ($pubA.Length -ne 72) { $Writer.WriteLine('NO'); return }
    $e = New-JoinEcdh; $pubB = $e.PublicKey.ToByteArray()
    $secret = Get-JoinSecret $e $pubA
    $Writer.WriteLine((@{ type = 'joinoffer'; pub = [Convert]::ToBase64String($pubB) } | ConvertTo-Json -Compress))
    $pr = ($Reader.ReadLine() | ConvertFrom-Json)
    $k = Get-JoinKeys $o.Code $secret $pubA $pubB
    if (-not $pr -or $pr.type -ne 'joinproof' -or -not $pr.proof -or -not (Test-SameString $k.Proof ([string]$pr.proof))) {
        $o.Tries++
        $Writer.WriteLine('{"type":"joinno","why":"code"}')
        Write-History "Someone tried a wrong Add-a-PC code (from $($Req.pc))"
        return
    }
    $aes = [Security.Cryptography.Aes]::Create(); $aes.Key = $k.Enc; $aes.GenerateIV()
    $plain = [Text.Encoding]::UTF8.GetBytes([Convert]::ToBase64String($OfficeKey))
    $enc = [Convert]::ToBase64String($aes.CreateEncryptor().TransformFinalBlock($plain, 0, $plain.Length))
    $iv = [Convert]::ToBase64String($aes.IV)
    $Writer.WriteLine((@{ type = 'joinkey'; iv = $iv; enc = $enc; mac = (Get-JoinMac $k.Mac $iv $enc) } | ConvertTo-Json -Compress))
    $script:JoinOffer = $null
    $script:JoinDone = "$($Req.name) ($($Req.pc))"
    Write-History "Added $($Req.name) ($($Req.pc)) to this office"
}

# PCs we hear (UDP hello) whose signature doesn't match our key: probably the same kind of messenger with another office key
function Note-Foreign([string]$Json, [string]$Ip) {
    try { $p = $Json | ConvertFrom-Json } catch { return }
    if (-not $p -or $p.type -notin 'hello', 'hello?' -or -not $p.pc -or $p.pc -eq $MyPc -or -not $p.ts) { return }
    if ([Math]::Abs([DateTimeOffset]::UtcNow.ToUnixTimeSeconds() - [int64]$p.ts) -gt 900) { return }   # wrong clock, not wrong key
    $script:Foreign[[string]$p.pc] = @{ Ip = $Ip; Name = [string]$p.name; Seen = Get-Date }
    # they are looking for PCs: answer, so they find us too (and can offer to join). At most once per 5 seconds per PC.
    if ($p.type -eq 'hello?' -and (-not $script:ForeignAnswered[$Ip] -or ((Get-Date) - $script:ForeignAnswered[$Ip]).TotalSeconds -gt 5)) {
        $script:ForeignAnswered[$Ip] = Get-Date
        Send-Udp (New-Packet 'hello' (Get-CapsText)) @($Ip)
    }
}
function Get-ForeignCount {
    $now = Get-Date
    @($script:Foreign.Keys | Where-Object { ($now - $script:Foreign[$_].Seen).TotalSeconds -le $OnlineSeconds }).Count
}

# ---------------------------------------------------------------- signed updates
# A release ships OfficeMessenger.ps1 plus OfficeMessenger.ps1.sig: an RSA-SHA256 signature over the
# exact file bytes, made with the publisher's private key. An update is installed only if the signature
# matches $UpdatePublicKey AND the file is a newer version - wherever it was downloaded from.

function Get-ScriptVersion([byte[]]$Bytes) {
    $m = [regex]::Match([Text.Encoding]::UTF8.GetString($Bytes), "(?m)^\`$AppVersion\s*=\s*'([0-9.]+)'")
    if ($m.Success) { $m.Groups[1].Value } else { '' }
}

function Test-UpdateSignature([byte[]]$Bytes, [string]$SigBase64) {
    try {
        $rsa = New-Object Security.Cryptography.RSACryptoServiceProvider
        $rsa.PersistKeyInCsp = $false
        $rsa.FromXmlString($UpdatePublicKey)
        $rsa.VerifyData($Bytes, [Convert]::FromBase64String($SigBase64.Trim()),
            [Security.Cryptography.HashAlgorithmName]::SHA256, [Security.Cryptography.RSASignaturePadding]::Pkcs1)
    } catch { $false }
}

# $true when the bytes are a genuine, newer version of this program
function Test-Update([byte[]]$Bytes, [string]$SigBase64) {
    if (-not $Bytes -or -not $SigBase64) { return $false }
    if (-not (Test-UpdateSignature $Bytes $SigBase64)) { return $false }
    (ConvertTo-Version (Get-ScriptVersion $Bytes)) -gt (ConvertTo-Version $AppVersion)
}

if ($ApplyUpdate) {
    # Runs as administrator (started by "Update now"), using THIS - the installed, trusted - copy of the program.
    $target = $PSCommandPath
    $msg = try {
        $bytes = [IO.File]::ReadAllBytes((Join-Path $ApplyUpdate 'OfficeMessenger.ps1'))
        $sig   = [IO.File]::ReadAllText((Join-Path $ApplyUpdate 'OfficeMessenger.ps1.sig'))
        if (-not (Test-UpdateSignature $bytes $sig)) { throw 'The downloaded update is not signed by the publisher, so it was NOT installed.' }
        $newVer = Get-ScriptVersion $bytes
        if ((ConvertTo-Version $newVer) -le (ConvertTo-Version $AppVersion)) { throw "v$newVer is not newer than v$AppVersion." }
        # stop every running copy of this program, replace it, start it again
        Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
            Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -like "*$target*" -and $_.CommandLine -notlike '*-ApplyUpdate*' } |
            ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
        Start-Sleep -Milliseconds 700
        [IO.File]::WriteAllBytes($target, $bytes)
        [IO.File]::WriteAllText("$target.sig", $sig.Trim())
        # keep other programs off the port, like Setup-This-PC.bat does (needs administrator; without it nothing changes)
        if ($Bind -eq 'Any') {
            foreach ($proto in 'tcp', 'udp') {
                try { & "$env:SystemRoot\System32\netsh.exe" int ipv4 add excludedportrange protocol=$proto startport=$Port numberofports=1 store=persistent | Out-Null } catch {}
            }
        }
        "OK:$newVer"
    } catch { "ERROR:$($_.Exception.Message)" }
    try { Remove-Item -LiteralPath $ApplyUpdate -Recurse -Force -ErrorAction SilentlyContinue } catch {}

    $startup = Join-Path ([Environment]::GetFolderPath('CommonStartup')) 'Office Messenger.lnk'
    $default = $ConfigDir -eq "$env:ProgramData\OfficeMessenger" -and $Bind -eq 'Any'
    if ($default -and (Test-Path -LiteralPath $startup)) {
        Start-Process "$env:SystemRoot\explorer.exe" -ArgumentList "`"$startup`""     # starts as the signed-in user
    } else {
        $a = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$target`""
        if (-not $default) { $a += " -ConfigDir `"$ConfigDir`" -Port $Port -Bind $Bind$(if ($PcName) { " -PcName $PcName" })" }
        Start-Process "$PSHOME\powershell.exe" -ArgumentList $a -WindowStyle Hidden
    }
    if ($msg -like 'OK:*') { [void][System.Windows.MessageBox]::Show("Office Messenger was updated to v$($msg.Substring(3)).", $AppName, 'OK', 'Information') }
    else { [void][System.Windows.MessageBox]::Show("The update was not installed.`n`n$($msg.Substring(6))`n`nOffice Messenger keeps running the current version.", $AppName, 'OK', 'Warning') }
    return
}

if ($ApplyKey) {
    # Runs as administrator when needed (started by "Join office"): installs the office key and restarts the messenger.
    $target = $PSCommandPath
    $default = $ConfigDir -eq "$env:ProgramData\OfficeMessenger" -and $Bind -eq 'Any'
    $msg = try {
        $new = (Get-Content -LiteralPath (Join-Path $ApplyKey 'messenger-key.txt') -Raw).Trim()
        if ([Convert]::FromBase64String($new).Length -lt 32) { throw 'The key is not valid.' }
        $pattern = if ($default) { "*$target*" } else { "*$target*-ConfigDir `"$ConfigDir`"*" }
        Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
            Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -like $pattern -and $_.CommandLine -notlike '*-ApplyKey*' -and $_.CommandLine -notlike '*-ApplyUpdate*' } |
            ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
        Start-Sleep -Milliseconds 700
        if (Test-Path -LiteralPath $KeyFile) { Copy-Item -LiteralPath $KeyFile -Destination "$KeyFile.bak-$(Get-Date -Format 'yyyyMMdd-HHmmss')" -Force }
        [IO.File]::WriteAllText($KeyFile, $new)
        'OK'
    } catch { "ERROR:$($_.Exception.Message)" }
    try { Remove-Item -LiteralPath $ApplyKey -Recurse -Force -ErrorAction SilentlyContinue } catch {}

    $startup = Join-Path ([Environment]::GetFolderPath('CommonStartup')) 'Office Messenger.lnk'
    if ($default -and (Test-Path -LiteralPath $startup)) {
        Start-Process "$env:SystemRoot\explorer.exe" -ArgumentList "`"$startup`""
    } else {
        $a = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$target`""
        if (-not $default) { $a += " -ConfigDir `"$ConfigDir`" -Port $Port -Bind $Bind$(if ($PcName) { " -PcName $PcName" })" }
        Start-Process "$PSHOME\powershell.exe" -ArgumentList $a -WindowStyle Hidden
    }
    if ($Bind -eq 'Any') {   # (test copies stay quiet)
        if ($msg -eq 'OK') { [void][System.Windows.MessageBox]::Show("This PC has joined the office.`nOffice Messenger restarted - the other PCs will show up in a few seconds.", $AppName, 'OK', 'Information') }
        else { [void][System.Windows.MessageBox]::Show("The office key was not installed.`n`n$($msg.Substring(6))`n`nOffice Messenger keeps running as before.", $AppName, 'OK', 'Warning') }
    }
    return
}

if ($SendTo) {
    $json = if ($ToPc) { New-Packet2 'msg' $ToPc $Message $Urgent.IsPresent } else { New-Packet 'msg' $Message $Urgent.IsPresent }
    $ans = Send-OfficePacket $SendTo $json
    $how = if ($ToPc) { "encrypted, to $ToPc" } else { 'not encrypted' }
    switch ($ans) {
        'OK'    { "Delivered to $SendTo ($how)" }
        'WRONG' { "NOT delivered: $SendTo is not $ToPc" }
        'NO'    { "NOT delivered: $SendTo rejected it$(if ($ToPc) { ' (older version? send without -ToPc)' })" }
        default { "NOT delivered to $SendTo (no answer)" }
    }
    return
}

# ---------------------------------------------------------------- UI helpers

$Styles = @'
<Style TargetType="TextBox">
  <Setter Property="Foreground" Value="#0F172A"/>
  <Setter Property="CaretBrush" Value="#0F172A"/>
</Style>
<Style TargetType="ScrollBar">
  <Style.Triggers>
    <Trigger Property="Orientation" Value="Vertical">
      <Setter Property="Width" Value="10"/>
      <Setter Property="MinWidth" Value="10"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ScrollBar">
            <Track x:Name="PART_Track" IsDirectionReversed="True" Margin="2,2">
              <Track.Thumb>
                <Thumb>
                  <Thumb.Template>
                    <ControlTemplate TargetType="Thumb">
                      <Border x:Name="t" CornerRadius="3" Background="#CBD5E1"/>
                      <ControlTemplate.Triggers>
                        <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="t" Property="Background" Value="#94A3B8"/></Trigger>
                      </ControlTemplate.Triggers>
                    </ControlTemplate>
                  </Thumb.Template>
                </Thumb>
              </Track.Thumb>
            </Track>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Trigger>
  </Style.Triggers>
</Style>
<Style x:Key="Chip" TargetType="Button">
  <Setter Property="Foreground" Value="#0F172A"/>
  <Setter Property="Background" Value="#FFFFFF"/>
  <Setter Property="BorderBrush" Value="#CBD5E1"/>
  <Setter Property="FontSize" Value="14"/>
  <Setter Property="FontWeight" Value="SemiBold"/>
  <Setter Property="Padding" Value="16,9"/>
  <Setter Property="Margin" Value="0,0,8,10"/>
  <Setter Property="Cursor" Value="Hand"/>
  <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
  <Setter Property="Template">
    <Setter.Value>
      <ControlTemplate TargetType="Button">
        <Border x:Name="b" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                BorderThickness="1" CornerRadius="20" Padding="{TemplateBinding Padding}">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="#2563EB"/><Setter TargetName="b" Property="Opacity" Value="0.9"/></Trigger>
          <Trigger Property="IsPressed" Value="True"><Setter TargetName="b" Property="Opacity" Value="0.7"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="b" Property="Opacity" Value="0.45"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate>
    </Setter.Value>
  </Setter>
</Style>
<Style x:Key="PrimaryChip" TargetType="Button" BasedOn="{StaticResource Chip}">
  <Setter Property="Background" Value="#2563EB"/>
  <Setter Property="BorderBrush" Value="#2563EB"/>
  <Setter Property="Foreground" Value="White"/>
</Style>
<Style x:Key="SmallChip" TargetType="Button" BasedOn="{StaticResource Chip}">
  <Setter Property="Background" Value="#EFF6FF"/>
  <Setter Property="BorderBrush" Value="#BFDBFE"/>
  <Setter Property="Foreground" Value="#1D4ED8"/>
  <Setter Property="FontSize" Value="12.5"/>
  <Setter Property="Padding" Value="11,5"/>
</Style>
<Style x:Key="IconBtn" TargetType="Button">
  <Setter Property="Foreground" Value="#64748B"/>
  <Setter Property="FontFamily" Value="Segoe MDL2 Assets"/>
  <Setter Property="FontSize" Value="11"/>
  <Setter Property="Cursor" Value="Hand"/>
  <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
  <Setter Property="Template">
    <Setter.Value>
      <ControlTemplate TargetType="Button">
        <Border x:Name="b" Width="32" Height="32" CornerRadius="16" Background="Transparent">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#F1F5F9"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate>
    </Setter.Value>
  </Setter>
</Style>
<Style x:Key="RoundSend" TargetType="Button">
  <Setter Property="Cursor" Value="Hand"/>
  <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
  <Setter Property="Template">
    <Setter.Value>
      <ControlTemplate TargetType="Button">
        <Border x:Name="b" Width="38" Height="38" CornerRadius="19" Background="#2563EB">
          <TextBlock Text="&#xE724;" FontFamily="Segoe MDL2 Assets" FontSize="15" Foreground="White" HorizontalAlignment="Center" VerticalAlignment="Center" Margin="2,0,0,0"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#1E40AF"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate>
    </Setter.Value>
  </Setter>
</Style>
<Style x:Key="HeaderBtn" TargetType="Button">
  <Setter Property="Foreground" Value="White"/>
  <Setter Property="FontSize" Value="13"/>
  <Setter Property="FontWeight" Value="SemiBold"/>
  <Setter Property="Cursor" Value="Hand"/>
  <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
  <Setter Property="Template">
    <Setter.Value>
      <ControlTemplate TargetType="Button">
        <Border x:Name="b" CornerRadius="18" Background="#26FFFFFF" Padding="14,8">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#40FFFFFF"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate>
    </Setter.Value>
  </Setter>
</Style>
<Style x:Key="LinkBtn" TargetType="Button">
  <Setter Property="Foreground" Value="#1D4ED8"/>
  <Setter Property="FontSize" Value="13"/>
  <Setter Property="FontWeight" Value="SemiBold"/>
  <Setter Property="Cursor" Value="Hand"/>
  <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
  <Setter Property="Template">
    <Setter.Value>
      <ControlTemplate TargetType="Button">
        <Border x:Name="b" Background="Transparent" Padding="6,2"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Opacity" Value="0.75"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate>
    </Setter.Value>
  </Setter>
</Style>
<Style x:Key="UrgentToggle" TargetType="CheckBox">
  <Setter Property="Cursor" Value="Hand"/>
  <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
  <Setter Property="Template">
    <Setter.Value>
      <ControlTemplate TargetType="CheckBox">
        <Border x:Name="b" CornerRadius="19" BorderThickness="1" BorderBrush="#CBD5E1" Background="#FFFFFF" Padding="14,8">
          <StackPanel Orientation="Horizontal">
            <TextBlock x:Name="i" Text="&#xE7BA;" FontFamily="Segoe MDL2 Assets" FontSize="13" Foreground="#64748B" VerticalAlignment="Center"/>
            <TextBlock x:Name="t" Text="Urgent" FontSize="13.5" FontWeight="SemiBold" Foreground="#64748B" Margin="8,0,0,0" VerticalAlignment="Center"/>
          </StackPanel>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="#DC2626"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="b" Property="Background" Value="#DC2626"/>
            <Setter TargetName="b" Property="BorderBrush" Value="#DC2626"/>
            <Setter TargetName="t" Property="Foreground" Value="White"/>
            <Setter TargetName="i" Property="Foreground" Value="White"/>
          </Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate>
    </Setter.Value>
  </Setter>
</Style>
<Style TargetType="ListBoxItem">
  <Setter Property="Padding" Value="10,0"/>
  <Setter Property="Margin" Value="0,0,0,4"/>
  <Setter Property="Cursor" Value="Hand"/>
  <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
  <Setter Property="Template">
    <Setter.Value>
      <ControlTemplate TargetType="ListBoxItem">
        <Border x:Name="bd" CornerRadius="10" Background="Transparent" BorderThickness="1" BorderBrush="Transparent" Padding="{TemplateBinding Padding}">
          <ContentPresenter/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Background" Value="#F8FAFC"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="bd" Property="Background" Value="#EFF6FF"/><Setter TargetName="bd" Property="BorderBrush" Value="#BFDBFE"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate>
    </Setter.Value>
  </Setter>
</Style>
'@

$Ns = 'xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"'

# ---- dark mode: each light colour is swapped for its dark partner (in one pass, so swapped colours don't swap back).
# Colours not listed (blue, red, avatar colours, white text on coloured buttons) look the same in both.
$DarkColors = @{
    '#FFFFFF' = '#1E293B'; '#F1F5F9' = '#0F172A'; '#F8FAFC' = '#0F172A'    # cards, window, input boxes
    '#0F172A' = '#F1F5F9'; '#64748B' = '#94A3B8'; '#94A3B8' = '#64748B'    # text, grey text, hints
    '#E2E8F0' = '#334155'; '#CBD5E1' = '#475569'                           # borders
    '#EFF6FF' = '#172554'; '#BFDBFE' = '#1E40AF'; '#1D4ED8' = '#93C5FD'    # selected rows, quick messages, links
    '#DCFCE7' = '#14532D'; '#15803D' = '#4ADE80'; '#16A34A' = '#22C55E'    # green: online, delivered, reply
    '#FEE2E2' = '#450A0A'; '#B91C1C' = '#FCA5A5'; '#B45309' = '#FBBF24'    # red text, away
}
$DarkRegex = [regex](($DarkColors.Keys | ForEach-Object { [regex]::Escape($_) + '\b' }) -join '|')
$script:Dark = $false

function Update-Theme {
    $script:Dark = switch ($script:ThemeSetting) {
        'Dark'  { $true }
        'Light' { $false }
        default { try { (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme -ErrorAction Stop).AppsUseLightTheme -eq 0 } catch { $false } }
    }
}
function ConvertTo-Theme([string]$s) { if ($script:Dark) { $DarkRegex.Replace($s, { param($m) $DarkColors[$m.Value] }) } else { $s } }

Add-Type 'using System; using System.Runtime.InteropServices; public static class OmDwm { [DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr h, int a, ref int v, int s); }'
# dark title bar for windows that have one (Windows 10 2004+ uses attribute 20, older builds 19)
function Set-TitleBarTheme($Win) {
    if (-not $script:Dark) { return }
    $Win.Add_SourceInitialized({
        $h = (New-Object System.Windows.Interop.WindowInteropHelper($this)).Handle; $on = 1
        try { if ([OmDwm]::DwmSetWindowAttribute($h, 20, [ref]$on, 4) -ne 0) { [void][OmDwm]::DwmSetWindowAttribute($h, 19, [ref]$on, 4) } } catch {}
    })
}

function New-Xaml([string]$Xaml) { [System.Windows.Markup.XamlReader]::Parse((ConvertTo-Theme $Xaml.Replace('{{NS}}', $Ns).Replace('{{STYLES}}', $Styles))) }
function New-Brush([string]$Hex) { (New-Object System.Windows.Media.BrushConverter).ConvertFromString((ConvertTo-Theme $Hex)) }
function Get-Names($Win, [string[]]$Names) { $h = @{ Win = $Win }; foreach ($n in $Names) { $h[$n] = $Win.FindName($n) }; $h }

function Get-Initials([string]$Name) {
    $w = @(($Name -replace '[^\p{L}\p{N}]', ' ').Split(' ', [StringSplitOptions]::RemoveEmptyEntries))
    if (-not $w.Count) { return '?' }
    if ($w.Count -eq 1) { return $w[0].Substring(0, [Math]::Min(2, $w[0].Length)).ToUpper() }
    ("$($w[0][0])$($w[1][0])").ToUpper()
}
function Get-AvatarColor([string]$Name) {
    $sum = 0; foreach ($ch in $Name.ToCharArray()) { $sum += [int]$ch }
    $AvatarColors[$sum % $AvatarColors.Count]
}

# ---- profile photos: 128x128 JPEG (about 5-10 KB), shared by fingerprint, cached in $PhotoDir

function ConvertTo-PhotoJpeg([string]$Path) {
    $bi = New-Object System.Windows.Media.Imaging.BitmapImage
    $bi.BeginInit(); $bi.CacheOption = 'OnLoad'; $bi.DecodePixelWidth = 512; $bi.UriSource = New-Object Uri($Path); $bi.EndInit()
    $side = [Math]::Min($bi.PixelWidth, $bi.PixelHeight)
    $rect = New-Object System.Windows.Int32Rect([int](($bi.PixelWidth - $side) / 2), [int](($bi.PixelHeight - $side) / 2), $side, $side)
    $crop = New-Object System.Windows.Media.Imaging.CroppedBitmap($bi, $rect)
    $scale = 128.0 / $side
    $small = New-Object System.Windows.Media.Imaging.TransformedBitmap($crop, (New-Object System.Windows.Media.ScaleTransform($scale, $scale)))
    $enc = New-Object System.Windows.Media.Imaging.JpegBitmapEncoder; $enc.QualityLevel = 85
    $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($small))
    $ms = New-Object IO.MemoryStream; $enc.Save($ms); $ms.ToArray()
}

function New-PhotoBrush([byte[]]$Bytes) {
    $bi = New-Object System.Windows.Media.Imaging.BitmapImage
    $bi.BeginInit(); $bi.CacheOption = 'OnLoad'; $bi.StreamSource = New-Object IO.MemoryStream(, $Bytes); $bi.EndInit(); $bi.Freeze()
    $b = New-Object System.Windows.Media.ImageBrush($bi); $b.Stretch = 'UniformToFill'; $b
}

# Brush for a photo fingerprint, or $null if we don't have that photo (yet)
function Get-PhotoBrush([string]$Hash) {
    if (-not $Hash) { return $null }
    if ($Hash -eq $script:MyPhotoHash -and (Test-Path -LiteralPath $PhotoFile)) { $f = $PhotoFile } else { $f = Join-Path $PhotoDir "$Hash.jpg" }
    if (-not (Test-Path -LiteralPath $f)) { return $null }
    try { New-PhotoBrush ([IO.File]::ReadAllBytes($f)) } catch { $null }
}

# Fill an avatar circle with the photo, or the coloured initials when there is none
function Test-PhotoCached([string]$Hash) {
    if (-not $Hash) { return $false }
    ($Hash -eq $script:MyPhotoHash) -or (Test-Path -LiteralPath (Join-Path $PhotoDir "$Hash.jpg"))
}

function Set-Avatar($Ellipse, $Initials, [string]$Name, [string]$Hash) {
    $brush = Get-PhotoBrush $Hash
    if ($brush) { $Ellipse.Fill = $brush; $Initials.Visibility = 'Collapsed' }
    else { $Ellipse.Fill = New-Brush (Get-AvatarColor $Name); $Initials.Text = Get-Initials $Name; $Initials.Visibility = 'Visible' }
}

# Lets the window repaint while we are busy (e.g. "Sending...")
function Update-Ui { [System.Windows.Threading.Dispatcher]::CurrentDispatcher.Invoke([action] {}, [System.Windows.Threading.DispatcherPriority]::Render) }

function Start-FadeIn($Win, $Slide) {
    $d = [System.Windows.Duration]::new([TimeSpan]::FromMilliseconds(260))
    $fade = New-Object System.Windows.Media.Animation.DoubleAnimation -Property @{ From = 0; To = 1; Duration = $d }
    $move = New-Object System.Windows.Media.Animation.DoubleAnimation -Property @{ From = -26; To = 0; Duration = $d
        EasingFunction = (New-Object System.Windows.Media.Animation.CubicEase -Property @{ EasingMode = 'EaseOut' }) }
    $Win.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $fade)
    $Slide.BeginAnimation([System.Windows.Media.TranslateTransform]::YProperty, $move)
}

# ---------------------------------------------------------------- pop-up for incoming messages

$PopupXaml = @'
<Window {{NS}} Title="Office Messenger" Width="480" SizeToContent="Height"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent" ResizeMode="NoResize"
        Topmost="True" ShowInTaskbar="True" ShowActivated="True" FontFamily="Segoe UI" UseLayoutRounding="True">
  <Window.Resources>{{STYLES}}</Window.Resources>
  <Border x:Name="Card" Margin="20" CornerRadius="16" Background="#FFFFFF" BorderBrush="#E2E8F0" BorderThickness="1">
    <Border.RenderTransform><TranslateTransform x:Name="Slide"/></Border.RenderTransform>
    <Border.Effect><DropShadowEffect BlurRadius="30" ShadowDepth="6" Direction="270" Opacity="0.25" Color="Black"/></Border.Effect>
    <Grid x:Name="Inner">
    <StackPanel>
      <Border x:Name="Accent" Height="6" Background="#2563EB"/>
      <Grid Margin="22,18,14,0">
        <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
        <Grid Width="48" Height="48" VerticalAlignment="Center">
          <Ellipse x:Name="AvatarBg" Fill="#2563EB"/>
          <TextBlock x:Name="Initials" Foreground="White" FontSize="17" FontWeight="SemiBold" HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Grid>
        <StackPanel Grid.Column="1" Margin="14,0,8,0" VerticalAlignment="Center">
          <StackPanel Orientation="Horizontal">
            <TextBlock x:Name="Title" FontSize="17" FontWeight="SemiBold" Foreground="#0F172A" TextTrimming="CharacterEllipsis" MaxWidth="240"/>
            <Border x:Name="Badge" Margin="10,0,0,0" CornerRadius="10" Padding="9,2,9,3" VerticalAlignment="Center" Visibility="Collapsed">
              <TextBlock x:Name="BadgeText" FontSize="11" FontWeight="Bold"/>
            </Border>
          </StackPanel>
          <TextBlock x:Name="Meta" FontSize="12.5" Foreground="#64748B" Margin="0,3,0,0"/>
        </StackPanel>
        <Button x:Name="CloseBtn" Grid.Column="2" Style="{StaticResource IconBtn}" Content="&#xE711;" VerticalAlignment="Top" ToolTip="Close"/>
      </Grid>
      <ScrollViewer Margin="22,16,22,0" MaxHeight="240" VerticalScrollBarVisibility="Auto">
        <TextBlock x:Name="Body" TextWrapping="Wrap" FontSize="18" Foreground="#0F172A" LineHeight="27"/>
      </ScrollViewer>
      <WrapPanel x:Name="Quick" Margin="22,20,14,0">
        <Button x:Name="Q1" Style="{StaticResource PrimaryChip}" Content="Coming now"/>
        <Button x:Name="Q2" Style="{StaticResource Chip}" Content="Give me 5 min"/>
        <Button x:Name="Q3" Style="{StaticResource Chip}" Content="OK, seen"/>
      </WrapPanel>
      <Border x:Name="ReplyBox" Margin="22,2,22,0" CornerRadius="24" BorderBrush="#E2E8F0" BorderThickness="1" Background="#F8FAFC" Padding="16,4,4,4">
        <Grid>
          <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
          <TextBlock x:Name="ReplyHint" Text="Type your own reply..." Foreground="#94A3B8" FontSize="14" VerticalAlignment="Center" IsHitTestVisible="False"/>
          <TextBox x:Name="ReplyText" FontSize="14" Background="Transparent" BorderThickness="0" VerticalContentAlignment="Center" MaxLength="300"/>
          <Button x:Name="ReplySend" Grid.Column="1" Style="{StaticResource RoundSend}" ToolTip="Send reply" Margin="8,0,0,0"/>
        </Grid>
      </Border>
      <Button x:Name="OkBtn" Style="{StaticResource PrimaryChip}" Content="OK" HorizontalAlignment="Right" MinWidth="96" Margin="0,20,22,0" Visibility="Collapsed"/>
      <Border Height="20"/>
    </StackPanel>
    </Grid>
  </Border>
</Window>
'@

$script:PopupCount = 0
$OnReplyClick = {
    $t = $this.Tag
    $text = if ($t.Box) { $t.Box.Text.Trim() } else { $t.Text }
    if (-not $text) { return }
    $t.Win.IsEnabled = $false; Update-Ui
    # answer in the format the message came in: encrypted to v1.2+ PCs, plain v1 to older ones
    $json = if ($t.V -eq 2) { New-Packet2 'reply' $t.Pc $text } else { New-Packet 'reply' $text }
    if ((Send-OfficePacket $t.Ip $json) -eq 'OK') {
        Write-History "Replied to $($t.To): $text"
        $t.Win.Close()
    } else {
        $t.Win.IsEnabled = $true
        [void][System.Windows.MessageBox]::Show("Could not deliver your reply to $($t.To) - their PC may be off.", $AppName, 'OK', 'Warning')
    }
}

function Show-Message($p, [string]$FromIp, [string]$SaveAs) {
    $isReply  = $p.type -eq 'reply'
    $isUrgent = [bool]$p.urgent -and -not $isReply
    if (-not $SaveAs) {
        Write-History ("{0} {1} ({2}): {3}" -f $(if ($isReply) { 'Reply from' } elseif ($isUrgent) { 'URGENT from' } else { 'From' }), $p.name, $p.pc, $p.text)
    }

    Update-Theme
    $win = New-Xaml $PopupXaml
    $n = Get-Names $win 'Card', 'Inner', 'Slide', 'Accent', 'AvatarBg', 'Initials', 'Title', 'Badge', 'BadgeText', 'Meta', 'CloseBtn',
                        'Body', 'Quick', 'Q1', 'Q2', 'Q3', 'ReplyBox', 'ReplyHint', 'ReplyText', 'ReplySend', 'OkBtn'
    $win.Icon = $WinIcon
    # keep the coloured top strip inside the card's rounded corners
    $n.Inner.Add_SizeChanged({ $this.Clip = New-Object System.Windows.Media.RectangleGeometry((New-Object System.Windows.Rect(0, 0, $this.ActualWidth, $this.ActualHeight)), 15, 15) })
    Set-Avatar $n.AvatarBg $n.Initials $p.name $(if ($Peers -and $Peers[$p.pc]) { $Peers[$p.pc].Pic })
    $n.Title.Text     = $p.name
    $n.Meta.Text      = "$($p.pc)   $([char]0x00B7)   $(Get-Date -Format 'h:mm tt')   $([char]0x00B7)   $(if ($p.v -eq 2) { 'Encrypted' } else { 'Not encrypted (older version)' })"
    $n.Body.Text      = $p.text

    if ($isUrgent) {
        $n.Accent.Background = New-Brush '#DC2626'
        $n.Badge.Visibility = 'Visible'; $n.Badge.Background = New-Brush '#FEE2E2'
        $n.BadgeText.Text = 'URGENT'; $n.BadgeText.Foreground = New-Brush '#B91C1C'
        foreach ($b in $n.Q1) { $b.Background = New-Brush '#DC2626'; $b.BorderBrush = New-Brush '#DC2626' }
    } elseif ($isReply) {
        $n.Accent.Background = New-Brush '#16A34A'
        $n.Badge.Visibility = 'Visible'; $n.Badge.Background = New-Brush '#DCFCE7'
        $n.BadgeText.Text = 'REPLY'; $n.BadgeText.Foreground = New-Brush '#15803D'
        # answer a reply with the reply box (no chat window); older PCs show replies with OK only
        $n.Quick.Visibility = 'Collapsed'; $n.OkBtn.Visibility = 'Visible'
        $n.ReplyBox.Margin = '22,20,22,0'; $n.ReplyHint.Text = "Reply to $($p.name)..."
    }

    foreach ($b in $n.Q1, $n.Q2, $n.Q3) {
        $b.Tag = @{ Win = $win; Ip = $FromIp; To = $p.name; Pc = $p.pc; V = $p.v; Text = [string]$b.Content }
        $b.Add_Click($OnReplyClick)
    }
    $n.ReplySend.Tag = @{ Win = $win; Ip = $FromIp; To = $p.name; Pc = $p.pc; V = $p.v; Box = $n.ReplyText }
    $n.ReplySend.Add_Click($OnReplyClick)
    $n.ReplyText.Tag = $n
    $n.ReplyText.Add_TextChanged({ $this.Tag.ReplyHint.Visibility = if ($this.Text) { 'Collapsed' } else { 'Visible' } })
    $n.ReplyText.Add_KeyDown({ if ($_.Key -eq 'Return') { $_.Handled = $true; $this.Tag.ReplySend.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Button]::ClickEvent, $this.Tag.ReplySend))) } })
    $n.CloseBtn.Add_Click({ [System.Windows.Window]::GetWindow($this).Close() })
    $n.OkBtn.Add_Click({ [System.Windows.Window]::GetWindow($this).Close() })
    $n.Card.Add_MouseLeftButtonDown({ try { [System.Windows.Window]::GetWindow($this).DragMove() } catch {} })

    # Top-centre of the screen; several pop-ups are stacked slightly offset
    $wa = [System.Windows.SystemParameters]::WorkArea
    $off = ($script:PopupCount % 6) * 28; $script:PopupCount++
    $win.WindowStartupLocation = 'Manual'
    $win.Left = $wa.Left + ($wa.Width - $win.Width) / 2 + $off
    $win.Top  = $wa.Top + [Math]::Max(40, $wa.Height * 0.16) + $off

    if ($SaveAs) { Save-WindowPng $win $SaveAs; return }

    $win.Show()
    $win.Activate() | Out-Null
    Start-FadeIn $win $n.Slide
    if ($isUrgent) { [System.Media.SystemSounds]::Hand.Play() } else { [System.Media.SystemSounds]::Exclamation.Play() }
}

# ---------------------------------------------------------------- Send window

$SendXaml = @'
<Window {{NS}} Title="Office Messenger" Width="540" Height="760" MinWidth="460" MinHeight="620"
        WindowStartupLocation="CenterScreen" Background="#F1F5F9" FontFamily="Segoe UI" UseLayoutRounding="True">
  <Window.Resources>{{STYLES}}</Window.Resources>
  <Grid>
    <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>

    <Border Padding="22,18">
      <Border.Background>
        <LinearGradientBrush StartPoint="0,0" EndPoint="1,1"><GradientStop Color="#2563EB" Offset="0"/><GradientStop Color="#4F46E5" Offset="1"/></LinearGradientBrush>
      </Border.Background>
      <Grid>
        <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
        <Grid x:Name="MeBox" Width="48" Height="48" Cursor="Hand" Background="Transparent" ToolTip="My profile: change your name and photo">
          <Ellipse x:Name="MeAv" Fill="#33FFFFFF" Stroke="#B3FFFFFF" StrokeThickness="2"/>
          <TextBlock x:Name="MeInitials" Foreground="White" FontSize="16" FontWeight="SemiBold" HorizontalAlignment="Center" VerticalAlignment="Center"/>
          <Border Width="20" Height="20" CornerRadius="10" Background="White" HorizontalAlignment="Right" VerticalAlignment="Bottom" Margin="0,0,-3,-3">
            <TextBlock Text="&#xE70F;" FontFamily="Segoe MDL2 Assets" FontSize="10" Foreground="#2563EB" HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Border>
        </Grid>
        <StackPanel Grid.Column="1" Margin="14,0,0,0" VerticalAlignment="Center">
          <TextBlock Text="Office Messenger" Foreground="White" FontSize="19" FontWeight="SemiBold"/>
          <TextBlock x:Name="MeName" Foreground="#DBEAFE" FontSize="12.5" Margin="0,2,0,0" TextTrimming="CharacterEllipsis"/>
        </StackPanel>
        <StackPanel Grid.Column="2" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="ThemeBtn" Style="{StaticResource HeaderBtn}" Margin="0,0,8,0">
            <TextBlock x:Name="ThemeIcon" FontFamily="Segoe MDL2 Assets" FontSize="13" VerticalAlignment="Center"/>
          </Button>
          <Button x:Name="UpdateBtn" Style="{StaticResource HeaderBtn}" Margin="0,0,8,0" Visibility="Collapsed" ToolTip="Install the new version">
            <StackPanel Orientation="Horizontal">
              <TextBlock Text="&#xE896;" FontFamily="Segoe MDL2 Assets" FontSize="12" VerticalAlignment="Center"/>
              <TextBlock Text="Update" Margin="8,0,0,0" VerticalAlignment="Center"/>
            </StackPanel>
          </Button>
          <Button x:Name="RefreshBtn" Style="{StaticResource HeaderBtn}" ToolTip="Look for people online">
            <StackPanel Orientation="Horizontal">
              <TextBlock Text="&#xE72C;" FontFamily="Segoe MDL2 Assets" FontSize="12" VerticalAlignment="Center"/>
              <TextBlock Text="Refresh" Margin="8,0,0,0" VerticalAlignment="Center"/>
            </StackPanel>
          </Button>
        </StackPanel>
      </Grid>
    </Border>

    <Border Grid.Row="1" Margin="16,16,16,8" Background="#FFFFFF" CornerRadius="14" BorderBrush="#E2E8F0" BorderThickness="1" Padding="14,14,8,8">
      <Grid>
        <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition/></Grid.RowDefinitions>
        <Grid Margin="2,0,6,10">
          <StackPanel Orientation="Horizontal">
            <TextBlock Text="Send to" FontSize="15" FontWeight="SemiBold" Foreground="#0F172A" VerticalAlignment="Center"/>
            <Border CornerRadius="10" Background="#DCFCE7" Padding="8,2,8,3" Margin="10,0,0,0" VerticalAlignment="Center">
              <StackPanel Orientation="Horizontal">
                <Ellipse Width="7" Height="7" Fill="#22C55E" VerticalAlignment="Center"/>
                <TextBlock x:Name="OnlineCount" Text="0 online" FontSize="11.5" FontWeight="SemiBold" Foreground="#15803D" Margin="6,0,0,0"/>
              </StackPanel>
            </Border>
          </StackPanel>
          <Button x:Name="SelectAll" Style="{StaticResource LinkBtn}" Content="Select all" HorizontalAlignment="Right" VerticalAlignment="Center"/>
        </Grid>
        <Border Grid.Row="1" CornerRadius="10" Background="#F8FAFC" BorderBrush="#E2E8F0" BorderThickness="1" Padding="12,0" Margin="0,0,6,10">
          <Grid>
            <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition/></Grid.ColumnDefinitions>
            <TextBlock Text="&#xE721;" FontFamily="Segoe MDL2 Assets" FontSize="13" Foreground="#94A3B8" VerticalAlignment="Center"/>
            <TextBlock x:Name="SearchHint" Grid.Column="1" Text="Search people" Margin="10,0,0,0" Foreground="#94A3B8" FontSize="13.5" VerticalAlignment="Center" IsHitTestVisible="False"/>
            <TextBox x:Name="Search" Grid.Column="1" Margin="8,0,0,0" FontSize="13.5" Background="Transparent" BorderThickness="0" Padding="0,9" VerticalContentAlignment="Center"/>
          </Grid>
        </Border>
        <ListBox x:Name="People" Grid.Row="2" SelectionMode="Multiple" BorderThickness="0" Background="Transparent"
                 ScrollViewer.HorizontalScrollBarVisibility="Disabled"/>
        <StackPanel x:Name="EmptyBox" Grid.Row="2" HorizontalAlignment="Center" VerticalAlignment="Center" Margin="20">
          <TextBlock x:Name="Empty" TextAlignment="Center" TextWrapping="Wrap" Foreground="#94A3B8" FontSize="13.5" LineHeight="21"/>
          <Button x:Name="JoinBtn" Style="{StaticResource PrimaryChip}" Content="Join office" HorizontalAlignment="Center" Margin="0,14,0,0" MinWidth="130" Visibility="Collapsed"/>
        </StackPanel>
      </Grid>
    </Border>

    <Border Grid.Row="2" Margin="16,8,16,16" Background="#FFFFFF" CornerRadius="14" BorderBrush="#E2E8F0" BorderThickness="1" Padding="14">
      <StackPanel>
        <WrapPanel x:Name="QuickPanel"/>
        <Border CornerRadius="12" BorderBrush="#E2E8F0" BorderThickness="1" Background="#F8FAFC" Padding="12,8" Margin="0,2,0,0">
          <Grid>
            <TextBlock x:Name="MsgHint" Text="Type your message...  (Ctrl + Enter to send)" Foreground="#94A3B8" FontSize="14" Margin="2,1,0,0" IsHitTestVisible="False"/>
            <TextBox x:Name="Msg" Height="64" FontSize="14.5" Background="Transparent" BorderThickness="0" TextWrapping="Wrap"
                     AcceptsReturn="True" MaxLength="500" VerticalScrollBarVisibility="Auto"/>
          </Grid>
        </Border>
        <Grid Margin="0,12,0,0">
          <CheckBox x:Name="Urgent" Style="{StaticResource UrgentToggle}" HorizontalAlignment="Left" ToolTip="Red pop-up with an alert sound"/>
          <Button x:Name="SendBtn" Style="{StaticResource PrimaryChip}" HorizontalAlignment="Right" Margin="0" MinWidth="130" Padding="20,10">
            <StackPanel Orientation="Horizontal">
              <TextBlock x:Name="SendText" Text="Send" FontSize="14.5" VerticalAlignment="Center"/>
              <TextBlock Text="&#xE724;" FontFamily="Segoe MDL2 Assets" FontSize="13" Margin="10,1,0,0" VerticalAlignment="Center"/>
            </StackPanel>
          </Button>
        </Grid>
        <TextBlock x:Name="Status" TextWrapping="Wrap" FontSize="13" Margin="2,10,0,0" Visibility="Collapsed"/>
      </StackPanel>
    </Border>
  </Grid>
</Window>
'@

$PersonXaml = @'
<Grid {{NS}} Height="56">
  <Grid.ColumnDefinitions><ColumnDefinition Width="36"/><ColumnDefinition Width="50"/><ColumnDefinition/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
  <Border Width="22" Height="22" CornerRadius="11" BorderThickness="2" HorizontalAlignment="Left" VerticalAlignment="Center">
    <Border.Style>
      <Style TargetType="Border">
        <Setter Property="BorderBrush" Value="#CBD5E1"/><Setter Property="Background" Value="#FFFFFF"/>
        <Style.Triggers>
          <DataTrigger Binding="{Binding IsSelected, RelativeSource={RelativeSource AncestorType=ListBoxItem}}" Value="True">
            <Setter Property="BorderBrush" Value="#2563EB"/><Setter Property="Background" Value="#2563EB"/>
          </DataTrigger>
        </Style.Triggers>
      </Style>
    </Border.Style>
    <TextBlock Text="&#xE73E;" FontFamily="Segoe MDL2 Assets" FontSize="11" Foreground="White" HorizontalAlignment="Center" VerticalAlignment="Center"/>
  </Border>
  <Grid Grid.Column="1" Width="38" Height="38" HorizontalAlignment="Left">
    <Ellipse x:Name="Av"/>
    <TextBlock x:Name="Ini" Foreground="White" FontSize="14" FontWeight="SemiBold" HorizontalAlignment="Center" VerticalAlignment="Center"/>
  </Grid>
  <StackPanel Grid.Column="2" VerticalAlignment="Center">
    <TextBlock x:Name="Nm" FontSize="14.5" FontWeight="SemiBold" Foreground="#0F172A" TextTrimming="CharacterEllipsis"/>
    <TextBlock x:Name="Pc" FontSize="12" Foreground="#64748B" Margin="0,1,0,0"/>
  </StackPanel>
  <StackPanel Grid.Column="3" Orientation="Horizontal" VerticalAlignment="Center" Margin="0,0,10,0">
    <Button x:Name="CallBtn" Style="{DynamicResource IconBtn}" Content="&#xE717;" FontSize="14" Foreground="#059669" ToolTip="Call" Margin="0,0,10,0" Visibility="Collapsed"/>
    <Ellipse x:Name="Dot" Width="8" Height="8" Fill="#22C55E" VerticalAlignment="Center"/>
    <TextBlock x:Name="State" Text="Online" FontSize="12" Foreground="#16A34A" Margin="6,0,0,0" VerticalAlignment="Center"/>
  </StackPanel>
</Grid>
'@

$QuickMessages = 'Come to my desk', 'Call me', 'Meeting now', 'Check your email'

$script:SW = $null
$script:RefreshAt = $null

# Can we actually reach each PC's message port? A PC can announce itself (UDP) while its firewall blocks messages (TCP).
$script:Reach = @{}            # pc name -> $true / $false (missing = not checked yet)
$script:Probes = @{}           # pc name -> a connection test in progress (never blocks the window)
$script:LastReachCheck = [datetime]::MinValue
function Update-Reach {
    $now = Get-Date
    foreach ($pc in @($script:Probes.Keys)) {
        $pr = $script:Probes[$pc]
        if ($pr.Task.IsCompleted -or ($now - $pr.Started).TotalMilliseconds -ge 2500) {
            $script:Reach[$pc] = ($pr.Task.Status -eq 'RanToCompletion') -and $pr.Client.Connected
            try { $pr.Client.Close() } catch {}
            $script:Probes.Remove($pc)
        }
    }
    if ($script:SW -and ($now - $script:LastReachCheck).TotalSeconds -ge 10) {
        $script:LastReachCheck = $now
        foreach ($pe in @($Peers.Values)) {
            if (($now - $pe.Seen).TotalSeconds -ge $OnlineSeconds -or $script:Probes.ContainsKey($pe.Pc)) { continue }
            try { $c = New-Object Net.Sockets.TcpClient; $script:Probes[$pe.Pc] = @{ Client = $c; Task = $c.ConnectAsync($pe.Ip, $Port); Started = $now } } catch {}
        }
    }
}
function Test-CantReceive([string]$Pc) { $script:Reach.ContainsKey($Pc) -and -not $script:Reach[$Pc] }

function Get-MeText {
    $s = "Signed in as $MyName  ($MyPc)   $([char]0x00B7)   v$AppVersion"
    if ($script:NewerVersion) { $s += "   $([char]0x00B7)   v$($script:NewerVersion) available" }
    $s
}

function New-PersonRow($pe) {
    $row = New-Xaml $PersonXaml
    Set-Avatar $row.FindName('Av') $row.FindName('Ini') $pe.Name $pe.Pic
    if ($pe.Away) {
        $row.FindName('Dot').Fill = New-Brush '#F59E0B'
        $row.FindName('State').Text = 'Away'; $row.FindName('State').Foreground = New-Brush '#B45309'
    }
    if (Test-CantReceive $pe.Pc) {
        $row.FindName('Dot').Fill = New-Brush '#94A3B8'
        $row.FindName('State').Text = "Can't receive"; $row.FindName('State').Foreground = New-Brush '#B91C1C'
        $row.ToolTip = "Office Messenger is open on $($pe.Name)'s PC, but messages can't get through (usually its firewall). Ask them to run Setup-This-PC.bat."
    }
    if ($pe.Call -and -not (Test-CantReceive $pe.Pc)) {
        $cb = $row.FindName('CallBtn'); $cb.Visibility = 'Visible'; $cb.ToolTip = "Call $($pe.Name)"; $cb.Tag = $pe.Pc
        $cb.Add_Click({ Start-Call $Peers[[string]$this.Tag] })
    }
    $row.FindName('Nm').Text  = $pe.Name
    $row.FindName('Pc').Text  = if ($pe.Caps -ge 2) { "$($pe.Pc)   $([char]0x00B7)   v$($pe.Ver)" } else { "$($pe.Pc)   $([char]0x00B7)   older version (not encrypted)" }
    $row
}

function Set-Status([string]$Text, [string]$Kind = 'muted') {
    $ui = $script:SW; if (-not $ui) { return }
    $ui.Status.Visibility = if ($Text) { 'Visible' } else { 'Collapsed' }
    $ui.Status.Text = $Text
    $ui.Status.Foreground = New-Brush $(switch ($Kind) { 'ok' { '#15803D' } 'error' { '#B91C1C' } default { '#64748B' } })
}

function Update-SendButton {
    $ui = $script:SW; if (-not $ui) { return }
    $c = $ui.Selected.Count
    $ui.SendText.Text = if ($c -gt 1) { "Send to $c" } else { 'Send' }
    $visible = $ui.People.Items.Count
    $ui.SelectAll.Content = if ($visible -and $ui.People.SelectedItems.Count -eq $visible) { 'Clear' } else { 'Select all' }
}

function Update-PeopleList {
    $ui = $script:SW; if (-not $ui) { return }
    $now = Get-Date
    $online = @($Peers.Values | Where-Object { ($now - $_.Seen).TotalSeconds -lt $OnlineSeconds } | Sort-Object Name)
    $filter = $ui.Search.Text.Trim()
    $shown = @($online | Where-Object { -not $filter -or $_.Name.IndexOf($filter, [StringComparison]::OrdinalIgnoreCase) -ge 0 -or $_.Pc.IndexOf($filter, [StringComparison]::OrdinalIgnoreCase) -ge 0 })

    # forget selections of people who went offline
    $onlinePcs = @($online | ForEach-Object { $_.Pc })
    foreach ($s in @($ui.Selected)) { if ($onlinePcs -notcontains $s) { [void]$ui.Selected.Remove($s) } }

    $sig = ($shown | ForEach-Object { "$($_.Pc)=$($_.Name)=$($_.Caps)=$($_.Ver)=$($_.Away)=$($_.Call)=$($_.Pic)=$(Test-PhotoCached $_.Pic)=$(Test-CantReceive $_.Pc)" }) -join '|'
    if ($sig -ne $ui.LastSig) {
        $ui.Rebuilding = $true
        $ui.People.Items.Clear()
        foreach ($pe in $shown) {
            $item = New-Object System.Windows.Controls.ListBoxItem
            $item.Content = New-PersonRow $pe
            $item.Tag = $pe.Pc
            [void]$ui.People.Items.Add($item)
            if ($ui.Selected.Contains($pe.Pc)) { $item.IsSelected = $true }
        }
        $ui.Rebuilding = $false
        $ui.LastSig = $sig
    }
    $ui.OnlineCount.Text = "$($online.Count) online"
    $ui.Empty.Visibility = if ($shown.Count) { 'Collapsed' } else { 'Visible' }
    $foreignN = Get-ForeignCount
    $ui.Empty.Text = if ($online.Count) { 'No one matches your search.' }
                     elseif ($foreignN) { "Found $foreignN PC$(if ($foreignN -ne 1) { 's' }) running Office Messenger, but this PC isn't part of that office yet.`n`nOn a PC that is, right-click the Office Messenger tray icon and choose 'Add a PC to this office'. Then click Join office here and type the code." }
                     else { "No one online yet.`nOffice Messenger needs to be running on the other PCs." }
    $ui.JoinBtn.Visibility = if (-not $online.Count -and $foreignN) { 'Visible' } else { 'Collapsed' }
    Update-SendButton
}

function Find-People {
    Update-Broadcasts
    Send-HelloQuery $true
    $script:RefreshAt = (Get-Date).AddMilliseconds(1500)
    Set-Status 'Looking for people online...'
}

$AddPcXaml = @'
<Window {{NS}} Title="Add a PC - Office Messenger" Width="400" SizeToContent="Height" ResizeMode="NoResize"
        WindowStartupLocation="CenterScreen" Background="#FFFFFF" FontFamily="Segoe UI" Topmost="True" UseLayoutRounding="True">
  <Window.Resources>{{STYLES}}</Window.Resources>
  <StackPanel Margin="26,24,26,14">
    <TextBlock Text="Add a PC to this office" FontSize="19" FontWeight="SemiBold" Foreground="#0F172A"/>
    <TextBlock Text="On the new PC, open Office Messenger, click Join office and type this code:" FontSize="13" Foreground="#64748B" Margin="0,6,0,18" TextWrapping="Wrap"/>
    <Border CornerRadius="12" Background="#EFF6FF" Padding="0,16">
      <TextBlock x:Name="CodeText" FontSize="40" FontWeight="Bold" Foreground="#1D4ED8" HorizontalAlignment="Center" FontFamily="Consolas"/>
    </Border>
    <TextBlock x:Name="Info" FontSize="12.5" Foreground="#94A3B8" Margin="0,12,0,0" TextWrapping="Wrap"/>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,18,0,0">
      <Button x:Name="CloseBtn" Style="{StaticResource PrimaryChip}" Content="Close" IsCancel="True" IsDefault="True" MinWidth="90" Margin="0,0,0,10"/>
    </StackPanel>
  </StackPanel>
</Window>
'@

$JoinXaml = @'
<Window {{NS}} Title="Join office - Office Messenger" Width="400" SizeToContent="Height" ResizeMode="NoResize"
        WindowStartupLocation="CenterScreen" Background="#FFFFFF" FontFamily="Segoe UI" Topmost="True" UseLayoutRounding="True">
  <Window.Resources>{{STYLES}}</Window.Resources>
  <StackPanel Margin="26,24,26,14">
    <TextBlock Text="Join your office" FontSize="19" FontWeight="SemiBold" Foreground="#0F172A"/>
    <TextBlock Text="On a PC that is already connected, right-click the Office Messenger tray icon and choose 'Add a PC to this office'. Type the 6-digit code it shows:" FontSize="13" Foreground="#64748B" Margin="0,6,0,16" TextWrapping="Wrap"/>
    <Border CornerRadius="10" BorderBrush="#CBD5E1" BorderThickness="1" Background="#F8FAFC" Padding="12,0">
      <TextBox x:Name="CodeBox" BorderThickness="0" Background="Transparent" FontSize="26" FontFamily="Consolas" Padding="0,8" MaxLength="7" HorizontalContentAlignment="Center"/>
    </Border>
    <TextBlock x:Name="JoinStatus" TextWrapping="Wrap" FontSize="13" Margin="2,10,0,0" Visibility="Collapsed"/>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,18,0,0">
      <Button x:Name="CancelBtn" Style="{StaticResource Chip}" Content="Cancel" IsCancel="True" MinWidth="90"/>
      <Button x:Name="JoinGo" Style="{StaticResource PrimaryChip}" Content="Join" IsDefault="True" MinWidth="90" Margin="0,0,0,10"/>
    </StackPanel>
  </StackPanel>
</Window>
'@

# "Add a PC to this office": shows a code that lets one new PC take over this office's key (2 minutes, once)
function Show-AddPcDialog([string]$Code) {
    if ($script:JoinOffer -and $script:JoinOffer.Win) { $script:JoinOffer.Win.Activate() | Out-Null; return }
    Update-Theme
    $win = New-Xaml $AddPcXaml
    Set-TitleBarTheme $win
    $ui = Get-Names $win 'CodeText', 'Info', 'CloseBtn'
    $win.Icon = $WinIcon
    if (-not $Code) { $Code = New-JoinCode }
    $ui.CodeText.Text = $Code.Substring(0, 3) + ' ' + $Code.Substring(3)
    $ui.Info.Text = 'The code works once and expires in 2 minutes. Only someone who can see this screen can use it.'
    $script:JoinOffer = @{ Code = $Code; Until = (Get-Date).AddMinutes(2); Tries = 0; Win = $win; Ui = $ui }
    $win.Add_Closed({ $script:JoinOffer = $null })
    $win.Show()
    $win.Activate() | Out-Null
}

# called from the main timer: closes the code window when it expired, failed, or was used
function Update-JoinOffer {
    if ($script:JoinDone) {
        $who = $script:JoinDone; $script:JoinDone = $null
        $o = $script:JoinOffer
        if ($o -and $o.Win) { $o.Win.Close() }
        $script:Tray.ShowBalloonTip(8000, $AppName, "$who has joined the office.", 'Info')
        return
    }
    $o = $script:JoinOffer
    if (-not $o) { return }
    if ((Get-Date) -gt $o.Until) { if ($o.Win) { $o.Win.Close() }; $script:JoinOffer = $null }
    elseif ($o.Tries -ge 3 -and $o.Win) {
        $o.Ui.CodeText.Text = '- - -'; $o.Ui.Info.Text = 'Someone typed the wrong code 3 times, so this code was cancelled. Close this window and try again.'
        $script:JoinOffer = $null
    }
}

# "Join office": types the code, gets the office key from a PC of that office, installs it and restarts
function Install-OfficeKey([string]$Key) {
    $dir = Join-Path $env:TEMP ("OfficeMessengerKey-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $dir 'messenger-key.txt'), $Key)
    $a = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$PSCommandPath`" -ApplyKey `"$dir`""
    if ($ConfigDir -ne "$env:ProgramData\OfficeMessenger" -or $Bind -ne 'Any') { $a += " -ConfigDir `"$ConfigDir`" -Port $Port -Bind $Bind$(if ($PcName) { " -PcName $PcName" })" }
    $canWrite = try { $fs = [IO.File]::Open($KeyFile, 'Open', 'ReadWrite', 'ReadWrite'); $fs.Close(); $true } catch { $false }
    try {
        if ($canWrite) { Start-Process "$PSHOME\powershell.exe" -ArgumentList $a -WindowStyle Hidden }
        else { Start-Process "$PSHOME\powershell.exe" -ArgumentList $a -Verb RunAs -WindowStyle Hidden }
        $true
    } catch { Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue; $false }
}

function Show-JoinDialog {
    if ($script:JoinOpen) { return }
    Update-Theme
    $win = New-Xaml $JoinXaml
    Set-TitleBarTheme $win
    $ui = Get-Names $win 'CodeBox', 'JoinStatus', 'JoinGo'
    $win.Icon = $WinIcon
    $win.Tag = $ui
    $script:JoinOpen = $true
    $win.Add_Closed({ $script:JoinOpen = $false })
    $ui.JoinGo.Add_Click({
        $w = [System.Windows.Window]::GetWindow($this); $ui = $w.Tag
        $code = ($ui.CodeBox.Text -replace '\s', '')
        $say = { param($t, $c) $ui.JoinStatus.Text = $t; $ui.JoinStatus.Foreground = New-Brush $c; $ui.JoinStatus.Visibility = 'Visible' }
        if ($code -notmatch '^[0-9]{6}$') { & $say 'Type the 6 digits shown on the other PC.' '#B45309'; return }
        $ui.JoinGo.IsEnabled = $false; & $say 'Joining...' '#64748B'; Update-Ui
        $targets = @($script:Foreign.Values | Where-Object { ((Get-Date) - $_.Seen).TotalMinutes -le 10 } | ForEach-Object { $_.Ip } | Select-Object -Unique)
        $res = @{ State = 'none' }
        foreach ($ip in $targets) {
            $res = Request-JoinKey $ip $code
            if ($res.State -in 'ok', 'wrong') { break }
        }
        switch ($res.State) {
            'ok' {
                if (Install-OfficeKey $res.Key) { & $say 'Joined. Office Messenger is restarting...' '#15803D'; Write-History 'Joined an office (new office key installed)' }
                else { & $say 'Windows permission was not given, so nothing was changed. Try again and click Yes.' '#B45309'; $ui.JoinGo.IsEnabled = $true }
            }
            'wrong' { & $say 'That code is not right. Check the 6 digits on the other PC.' '#B91C1C'; $ui.JoinGo.IsEnabled = $true }
            'closed' { & $say 'The other PC is not showing a code right now. Choose Add a PC to this office there first.' '#B45309'; $ui.JoinGo.IsEnabled = $true }
            default { & $say $(if ($targets.Count) { 'Could not reach the other PC. Try again.' } else { 'No PCs of another office found yet. Wait a few seconds and try again.' }) '#B45309'; $ui.JoinGo.IsEnabled = $true }
        }
    })
    $win.Show(); $win.Activate() | Out-Null
    $ui.CodeBox.Focus() | Out-Null
}

function Invoke-Send {
    $ui = $script:SW; if (-not $ui) { return }
    $text = $ui.Msg.Text.Trim()
    $targets = @($ui.Selected | ForEach-Object { $Peers[$_] } | Where-Object { $_ })
    if (-not $targets.Count) { Set-Status 'Pick at least one person.' 'error'; return }
    if (-not $text) { Set-Status 'Type a message first.' 'error'; $ui.Msg.Focus() | Out-Null; return }

    $ui.SendBtn.IsEnabled = $false
    Set-Status ('Sending to {0}...' -f ($targets.Name -join ', ')); Update-Ui
    $ok = @(); $plain = @(); $bad = @(); $moved = @()
    $away = @($targets | Where-Object { $_.Away } | ForEach-Object { $_.Name })
    $urgent = [bool]$ui.Urgent.IsChecked
    foreach ($t in $targets) {
        # encrypted + addressed for v1.2+ PCs; the old format for PCs that haven't been updated yet
        $json = if ($t.Caps -ge 2) { New-Packet2 'msg' $t.Pc $text $urgent } else { New-Packet 'msg' $text $urgent }
        $ans = Send-OfficePacket $t.Ip $json
        # no answer: the other PC may just be busy (it answers from a timer) - same packet again, longer wait; its duplicate check prevents a second pop-up
        if ($null -eq $ans) { $ans = Send-OfficePacket $t.Ip $json 12000 }
        switch ($ans) {
            'OK'    { $ok += $t.Name; if ($t.Caps -lt 2) { $plain += $t.Name } }
            'WRONG' { $moved += $t.Name }      # another PC now has that IP (e.g. after a router restart)
            default { $bad += $t.Name }
        }
    }
    if ($moved.Count) { Find-People; $script:RefreshAt = $null }   # re-learn the addresses
    if ($ok.Count) { Write-History ("Sent to {0}: {1}" -f ($ok -join ', '), $text) }
    $lines = @()
    if ($ok.Count)    { $lines += "$([char]0x2713)  Delivered to " + ($ok -join ', ') }
    if ($plain.Count) { $lines += "      (not encrypted for $($plain -join ', '): older version on that PC)" }
    $awayOk = @($away | Where-Object { $ok -contains $_ })
    if ($awayOk.Count) { $lines += "      ($($awayOk -join ', ') $(if ($awayOk.Count -gt 1) { 'are' } else { 'is' }) away - the message waits on their screen)" }
    if ($moved.Count) { $lines += "$([char]0x2715)  Not delivered - address changed, refreshing; send again in a moment: " + ($moved -join ', ') }
    if ($bad.Count)   { $lines += "$([char]0x2715)  Not delivered (PC off?): " + ($bad -join ', ') }
    $blocked = @($targets | Where-Object { $bad -contains $_.Name -and (Test-CantReceive $_.Pc) } | ForEach-Object { $_.Name })
    if ($blocked.Count) { $lines += "      (Messenger is open on $($blocked -join ', '), but its firewall blocks messages - run Setup-This-PC.bat there)" }
    $bad += $moved
    Set-Status ($lines -join "`n") $(if ($bad.Count) { 'error' } else { 'ok' })
    if (-not $bad.Count) { $ui.Msg.Clear(); $ui.Urgent.IsChecked = $false }
    $ui.SendBtn.IsEnabled = $true
}

function New-SendWindow {
    Update-Theme
    $win = New-Xaml $SendXaml
    Set-TitleBarTheme $win
    $ui = Get-Names $win 'MeBox', 'MeAv', 'MeInitials', 'MeName', 'ThemeBtn', 'ThemeIcon', 'UpdateBtn', 'RefreshBtn', 'OnlineCount', 'SelectAll', 'Search', 'SearchHint',
                         'People', 'Empty', 'JoinBtn', 'QuickPanel', 'Msg', 'MsgHint', 'Urgent', 'SendBtn', 'SendText', 'Status'
    $ui.Selected = New-Object 'System.Collections.Generic.HashSet[string]'
    $ui.Rebuilding = $false
    $ui.LastSig = $null
    $win.Icon = $WinIcon
    Set-Avatar $ui.MeAv $ui.MeInitials $MyName $script:MyPhotoHash
    $ui.MeName.Text = Get-MeText
    $ui.UpdateBtn.Visibility = if ($script:NewerVersion) { 'Visible' } else { 'Collapsed' }
    $ui.MeBox.Add_MouseLeftButtonUp({ Show-ProfileDialog })
    $ui.ThemeIcon.Text = if ($script:Dark) { [char]0xE706 } else { [char]0xE708 }   # sun / moon
    $ui.ThemeBtn.ToolTip = if ($script:Dark) { 'Switch to light mode' } else { 'Switch to dark mode' }
    $ui.ThemeBtn.Add_Click({ Switch-Theme })
    $ui.UpdateBtn.Add_Click({ Start-SelfUpdate })

    foreach ($q in $QuickMessages) {
        $b = New-Object System.Windows.Controls.Button
        $b.Style = $win.FindResource('SmallChip'); $b.Content = $q
        $b.Add_Click({ $m = $script:SW.Msg; $m.Text = [string]$this.Content; $m.Focus() | Out-Null; $m.CaretIndex = $m.Text.Length })
        [void]$ui.QuickPanel.Children.Add($b)
    }

    $ui.People.Add_SelectionChanged({
        $ui = $script:SW; if (-not $ui -or $ui.Rebuilding) { return }
        foreach ($i in $_.AddedItems)   { [void]$ui.Selected.Add($i.Tag) }
        foreach ($i in $_.RemovedItems) { [void]$ui.Selected.Remove($i.Tag) }
        Update-SendButton
    })
    $ui.SelectAll.Add_Click({
        $l = $script:SW.People
        if ($l.Items.Count -and $l.SelectedItems.Count -eq $l.Items.Count) { $l.UnselectAll() } else { $l.SelectAll() }
    })
    $ui.Search.Add_TextChanged({ $script:SW.SearchHint.Visibility = if ($this.Text) { 'Collapsed' } else { 'Visible' }; Update-PeopleList })
    $ui.Msg.Add_TextChanged({ $script:SW.MsgHint.Visibility = if ($this.Text) { 'Collapsed' } else { 'Visible' } })
    $ui.Msg.Add_PreviewKeyDown({
        if ($_.Key -eq 'Return' -and ([System.Windows.Input.Keyboard]::Modifiers -band [System.Windows.Input.ModifierKeys]::Control)) { $_.Handled = $true; Invoke-Send }
    })
    $ui.SendBtn.Add_Click({ Invoke-Send })
    $ui.JoinBtn.Add_Click({ Show-JoinDialog })
    $ui.RefreshBtn.Add_Click({ Find-People; Start-UpdateCheck })   # also ask GitHub for a newer version
    $win.Add_Closed({ $script:SW = $null })
    $script:SW = $ui
    $ui
}

function Show-SendWindow {
    if ($script:SW) {
        $w = $script:SW.Win
        if ($w.WindowState -eq 'Minimized') { $w.WindowState = 'Normal' }
        $w.Activate() | Out-Null; return
    }
    $ui = New-SendWindow
    $ui.Win.Show()
    $ui.Win.Topmost = $true; $ui.Win.Activate() | Out-Null; $ui.Win.Topmost = $false
    $ui.Msg.Focus() | Out-Null
    Update-PeopleList
    Find-People
}

# One click: dark <-> light, remembered in config.json. An open Send window is re-opened in the new colours,
# keeping what was typed and who was picked; pop-ups already on screen keep their colours.
function Switch-Theme {
    $script:ThemeSetting = if ($script:Dark) { 'Light' } else { 'Dark' }
    try { Save-Config @{ Theme = $script:ThemeSetting } } catch {}   # if it can't be saved it still applies until restart
    Update-Theme
    $old = $script:SW; if (-not $old) { return }
    $w = $old.Win
    $keep = @{ Text = $old.Msg.Text; Urgent = $old.Urgent.IsChecked; Search = $old.Search.Text; Selected = @($old.Selected)
               Bounds = $w.RestoreBounds; Max = $w.WindowState -eq 'Maximized' }
    $w.Close()
    $ui = New-SendWindow
    foreach ($pc in $keep.Selected) { [void]$ui.Selected.Add($pc) }
    $ui.Search.Text = $keep.Search; $ui.Msg.Text = $keep.Text; $ui.Urgent.IsChecked = $keep.Urgent
    if (-not $keep.Bounds.IsEmpty) {
        $ui.Win.WindowStartupLocation = 'Manual'
        $ui.Win.Left = $keep.Bounds.Left; $ui.Win.Top = $keep.Bounds.Top; $ui.Win.Width = $keep.Bounds.Width; $ui.Win.Height = $keep.Bounds.Height
    }
    $ui.Win.Show()
    if ($keep.Max) { $ui.Win.WindowState = 'Maximized' }
    $ui.Win.Activate() | Out-Null
    Update-PeopleList
    $ui.Msg.Focus() | Out-Null; $ui.Msg.CaretIndex = $ui.Msg.Text.Length
}

function Save-Config([hashtable]$Changes) {
    $h = [ordered]@{}
    if (Test-Path -LiteralPath $CfgFile) { try { (Get-Content -LiteralPath $CfgFile -Raw | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $h[$_.Name] = $_.Value } } catch {} }
    foreach ($k in $Changes.Keys) { $h[$k] = $Changes[$k] }
    [pscustomobject]$h | ConvertTo-Json | Set-Content -LiteralPath $CfgFile -Encoding UTF8 -ErrorAction Stop
}

$ProfileXaml = @'
<Window {{NS}} Title="My profile - Office Messenger" Width="440" SizeToContent="Height" ResizeMode="NoResize"
        WindowStartupLocation="CenterScreen" Background="#FFFFFF" FontFamily="Segoe UI" Topmost="True" UseLayoutRounding="True">
  <Window.Resources>{{STYLES}}</Window.Resources>
  <StackPanel Margin="26,24,26,14">
    <TextBlock Text="My profile" FontSize="19" FontWeight="SemiBold" Foreground="#0F172A"/>
    <TextBlock Text="This is how others see you in their list and on your messages." FontSize="12.5" Foreground="#64748B" Margin="0,4,0,20" TextWrapping="Wrap"/>
    <Grid>
      <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition/></Grid.ColumnDefinitions>
      <Grid Width="96" Height="96">
        <Ellipse x:Name="Pic" Stroke="#E2E8F0" StrokeThickness="1"/>
        <TextBlock x:Name="PicInitials" Foreground="White" FontSize="32" FontWeight="SemiBold" HorizontalAlignment="Center" VerticalAlignment="Center"/>
      </Grid>
      <StackPanel Grid.Column="1" Margin="22,0,0,0" VerticalAlignment="Center">
        <Button x:Name="ChooseBtn" Style="{StaticResource PrimaryChip}" HorizontalAlignment="Left" Margin="0,0,0,8">
          <StackPanel Orientation="Horizontal">
            <TextBlock Text="&#xE722;" FontFamily="Segoe MDL2 Assets" FontSize="13" VerticalAlignment="Center"/>
            <TextBlock Text="Choose photo" Margin="8,0,0,0" VerticalAlignment="Center"/>
          </StackPanel>
        </Button>
        <Button x:Name="RemoveBtn" Style="{StaticResource LinkBtn}" Content="Remove photo" HorizontalAlignment="Left"/>
      </StackPanel>
    </Grid>
    <TextBlock Text="Name" FontSize="13" FontWeight="SemiBold" Foreground="#0F172A" Margin="0,24,0,6"/>
    <Border CornerRadius="10" BorderBrush="#CBD5E1" BorderThickness="1" Background="#F8FAFC" Padding="12,0">
      <TextBox x:Name="NameBox" BorderThickness="0" Background="Transparent" FontSize="14.5" Padding="0,10" MaxLength="40"/>
    </Border>
    <TextBlock Text="For example: Priya - Accounts" FontSize="12" Foreground="#94A3B8" Margin="2,6,0,0"/>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,22,0,0">
      <Button x:Name="CancelBtn" Style="{StaticResource Chip}" Content="Cancel" IsCancel="True" MinWidth="90"/>
      <Button x:Name="SaveBtn" Style="{StaticResource PrimaryChip}" Content="Save" IsDefault="True" MinWidth="90" Margin="0,0,0,10"/>
    </StackPanel>
  </StackPanel>
</Window>
'@

# Refresh the preview circle in the profile window
function Update-ProfilePreview($ui) {
    if ($ui.State.Photo) { $ui.Pic.Fill = New-PhotoBrush $ui.State.Photo; $ui.PicInitials.Visibility = 'Collapsed' }
    else {
        $n = $ui.NameBox.Text.Trim(); if (-not $n) { $n = $MyName }
        $ui.Pic.Fill = New-Brush (Get-AvatarColor $n); $ui.PicInitials.Text = Get-Initials $n; $ui.PicInitials.Visibility = 'Visible'
    }
    $ui.RemoveBtn.Visibility = if ($ui.State.Photo) { 'Visible' } else { 'Collapsed' }
}

function Show-ProfileDialog([string]$SaveAs, [byte[]]$SamplePhoto) {
    if ($script:ProfileOpen) { return }
    Update-Theme
    $win = New-Xaml $ProfileXaml
    Set-TitleBarTheme $win
    $ui = Get-Names $win 'Pic', 'PicInitials', 'ChooseBtn', 'RemoveBtn', 'NameBox', 'SaveBtn'
    $ui.State = @{ Photo = $null; Changed = $false }
    if ($SamplePhoto) { $ui.State.Photo = $SamplePhoto }
    elseif (Test-Path -LiteralPath $PhotoFile) { try { $ui.State.Photo = [IO.File]::ReadAllBytes($PhotoFile) } catch {} }
    $win.Icon = $WinIcon
    $win.Tag = $ui
    $ui.NameBox.Text = $MyName
    Update-ProfilePreview $ui

    $ui.ChooseBtn.Add_Click({
        $ui = [System.Windows.Window]::GetWindow($this).Tag
        $dlg = New-Object Microsoft.Win32.OpenFileDialog
        $dlg.Title = 'Choose your photo'
        $dlg.Filter = 'Pictures|*.jpg;*.jpeg;*.png;*.bmp;*.gif|All files|*.*'
        if (-not $dlg.ShowDialog($ui.Win)) { return }
        try { $ui.State.Photo = ConvertTo-PhotoJpeg $dlg.FileName; $ui.State.Changed = $true; Update-ProfilePreview $ui }
        catch { [void][System.Windows.MessageBox]::Show("That file couldn't be opened as a picture.", $AppName, 'OK', 'Warning') }
    })
    $ui.RemoveBtn.Add_Click({ $ui = [System.Windows.Window]::GetWindow($this).Tag; $ui.State.Photo = $null; $ui.State.Changed = $true; Update-ProfilePreview $ui })
    $ui.NameBox.Add_TextChanged({ $ui = [System.Windows.Window]::GetWindow($this).Tag; if ($ui -and -not $ui.State.Photo) { Update-ProfilePreview $ui } })
    $ui.SaveBtn.Add_Click({ [System.Windows.Window]::GetWindow($this).DialogResult = $true })
    $win.Add_ContentRendered({ $this.Tag.NameBox.Focus() | Out-Null; $this.Tag.NameBox.SelectAll() })

    if ($SaveAs) { Save-WindowPng $win $SaveAs; return }
    $script:ProfileOpen = $true
    try { $saved = $win.ShowDialog() } finally { $script:ProfileOpen = $false }
    if (-not $saved) { return }

    $new = $ui.NameBox.Text.Trim()
    if ($new -and $new -ne $MyName) {
        $script:MyName = $new
        try { Save-Config @{ Name = $new } }
        catch { [void][System.Windows.MessageBox]::Show("Name changed until restart, but could not be saved: $($_.Exception.Message)", $AppName) }
    }
    if ($ui.State.Changed) {
        try {
            if ($ui.State.Photo) { [IO.File]::WriteAllBytes($PhotoFile, $ui.State.Photo); $script:MyPhotoHash = Get-PhotoHash $ui.State.Photo }
            else { if ([IO.File]::Exists($PhotoFile)) { [IO.File]::Delete($PhotoFile) }; $script:MyPhotoHash = '' }
        } catch { [void][System.Windows.MessageBox]::Show("The photo could not be saved: $($_.Exception.Message)", $AppName) }
    }
    Set-TrayText
    if ($script:SW) { Set-Avatar $script:SW.MeAv $script:SW.MeInitials $MyName $script:MyPhotoHash; $script:SW.MeName.Text = Get-MeText }
    Send-Udp (New-Packet 'hello' (Get-CapsText)) $script:Broadcasts    # others pick up the new name / photo
}

# ---------------------------------------------------------------- voice calls (v1.4+)
#
# One call at a time, between PCs that announced "call=1":
#   caller --v2 'call' (text = call id)--> callee        answers OK (rings) or BUSY
#   callee --v2 'callno'--> caller                         declined
#   caller --v2 'callend'--> callee                        caller gave up (missed call)
#   callee opens a TCP connection to the caller and sends v2 'callgo'; the caller answers OK
#   and that connection then carries the audio both ways (see OmCall below).
# Audio keys are made from the office key and the call id, so every call has its own keys.

$CallTimeout = 35        # seconds of ringing before "No answer" / "Missed call"
$RingFile = "$env:SystemRoot\Media\Ring06.wav"

# Compiled the first time a call starts, so starting the messenger stays fast.
$CallEngineCs = @'
using System;
using System.Collections.Generic;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Threading;

// One voice call over an already-connected TCP socket: 16 kHz mono 16-bit PCM in 20 ms frames.
// Each frame: [2-byte length][16-byte IV][AES-256-CBC ciphertext][16-byte HMAC-SHA256 tag over direction, sequence, IV, ciphertext].
// Uses only winmm (built into Windows). TestTone: send a generated tone instead of the microphone and play nothing (tests).
public sealed class OmCall : IDisposable {
    const int Rate = 16000, FrameBytes = 640, InBufs = 6, OutBufs = 4;
    const int WAVE_MAPPER = -1, CALLBACK_EVENT = 0x50000, WHDR_DONE = 1;

    [StructLayout(LayoutKind.Sequential)] struct WAVEFORMATEX { public ushort wFormatTag, nChannels; public uint nSamplesPerSec, nAvgBytesPerSec; public ushort nBlockAlign, wBitsPerSample, cbSize; }
    [StructLayout(LayoutKind.Sequential)] struct WAVEHDR { public IntPtr lpData; public uint dwBufferLength, dwBytesRecorded; public IntPtr dwUser; public uint dwFlags, dwLoops; public IntPtr lpNext, reserved; }
    [DllImport("winmm.dll")] static extern int waveInGetNumDevs();
    [DllImport("winmm.dll")] static extern int waveInOpen(out IntPtr h, int dev, ref WAVEFORMATEX f, IntPtr cb, IntPtr inst, int flags);
    [DllImport("winmm.dll")] static extern int waveInPrepareHeader(IntPtr h, IntPtr hdr, int size);
    [DllImport("winmm.dll")] static extern int waveInUnprepareHeader(IntPtr h, IntPtr hdr, int size);
    [DllImport("winmm.dll")] static extern int waveInAddBuffer(IntPtr h, IntPtr hdr, int size);
    [DllImport("winmm.dll")] static extern int waveInStart(IntPtr h);
    [DllImport("winmm.dll")] static extern int waveInReset(IntPtr h);
    [DllImport("winmm.dll")] static extern int waveInClose(IntPtr h);
    [DllImport("winmm.dll")] static extern int waveOutOpen(out IntPtr h, int dev, ref WAVEFORMATEX f, IntPtr cb, IntPtr inst, int flags);
    [DllImport("winmm.dll")] static extern int waveOutPrepareHeader(IntPtr h, IntPtr hdr, int size);
    [DllImport("winmm.dll")] static extern int waveOutUnprepareHeader(IntPtr h, IntPtr hdr, int size);
    [DllImport("winmm.dll")] static extern int waveOutWrite(IntPtr h, IntPtr hdr, int size);
    [DllImport("winmm.dll")] static extern int waveOutReset(IntPtr h);
    [DllImport("winmm.dll")] static extern int waveOutClose(IntPtr h);

    static readonly int HdrSize = Marshal.SizeOf(typeof(WAVEHDR));
    static readonly int FlagsOffset = (int)Marshal.OffsetOf(typeof(WAVEHDR), "dwFlags");
    static readonly int RecordedOffset = (int)Marshal.OffsetOf(typeof(WAVEHDR), "dwBytesRecorded");

    readonly TcpClient tcp; readonly NetworkStream ns;
    readonly byte[] encKey, macKey; readonly byte sendDir, recvDir;
    readonly bool testTone;
    readonly object sendLock = new object();
    readonly Queue<byte[]> playQ = new Queue<byte[]>();
    readonly AutoResetEvent inEvt = new AutoResetEvent(false), outEvt = new AutoResetEvent(false);
    IntPtr hIn = IntPtr.Zero, hOut = IntPtr.Zero;
    IntPtr[] inHdr = new IntPtr[InBufs], outHdr = new IntPtr[OutBufs];
    Thread tCap, tRecv, tPlay;
    long sendSeq, recvSeq;
    int stopped;

    public volatile bool Muted;
    public volatile bool Ended;
    public volatile string EndReason = "";
    public volatile bool NoMicrophone, NoSpeaker;
    public volatile int MicPeak;            // highest level heard from the microphone (0-32767), to spot a blocked microphone
    public long FramesSent, FramesReceived, BadFrames;
    public bool ToneOk;                     // test mode: received frames carried the other side's tone
    public int ToneLevel = 8000;            // test mode: loudness of the generated tone (0 = silence)

    public OmCall(TcpClient client, byte[] encKey, byte[] macKey, bool isCaller, bool testTone) {
        tcp = client; tcp.NoDelay = true;
        ns = tcp.GetStream(); ns.ReadTimeout = 10000; ns.WriteTimeout = 5000;   // no audio for 10 s = connection lost
        this.encKey = encKey; this.macKey = macKey; this.testTone = testTone;
        sendDir = (byte)(isCaller ? 1 : 2); recvDir = (byte)(isCaller ? 2 : 1);
    }

    static WAVEFORMATEX Format() {
        WAVEFORMATEX f = new WAVEFORMATEX();
        f.wFormatTag = 1; f.nChannels = 1; f.nSamplesPerSec = Rate; f.wBitsPerSample = 16;
        f.nBlockAlign = 2; f.nAvgBytesPerSec = Rate * 2; f.cbSize = 0;
        return f;
    }

    static IntPtr NewHeader(int bytes) {
        IntPtr h = Marshal.AllocHGlobal(HdrSize);
        WAVEHDR w = new WAVEHDR(); w.lpData = Marshal.AllocHGlobal(bytes); w.dwBufferLength = (uint)bytes;
        Marshal.StructureToPtr(w, h, false);
        return h;
    }
    static void FreeHeader(IntPtr h) {
        if (h == IntPtr.Zero) return;
        WAVEHDR w = (WAVEHDR)Marshal.PtrToStructure(h, typeof(WAVEHDR));
        Marshal.FreeHGlobal(w.lpData); Marshal.FreeHGlobal(h);
    }
    static bool IsDone(IntPtr h) { return (Marshal.ReadInt32(h, FlagsOffset) & WHDR_DONE) != 0; }

    public void Start() {
        WAVEFORMATEX f = Format();
        if (!testTone) {
            if (waveInGetNumDevs() == 0 || waveInOpen(out hIn, WAVE_MAPPER, ref f, inEvt.SafeWaitHandle.DangerousGetHandle(), IntPtr.Zero, CALLBACK_EVENT) != 0) { hIn = IntPtr.Zero; NoMicrophone = true; }
            else {
                for (int i = 0; i < InBufs; i++) { inHdr[i] = NewHeader(FrameBytes); waveInPrepareHeader(hIn, inHdr[i], HdrSize); waveInAddBuffer(hIn, inHdr[i], HdrSize); }
                waveInStart(hIn);
            }
            if (waveOutOpen(out hOut, WAVE_MAPPER, ref f, outEvt.SafeWaitHandle.DangerousGetHandle(), IntPtr.Zero, CALLBACK_EVENT) != 0) { hOut = IntPtr.Zero; NoSpeaker = true; }
            else for (int i = 0; i < OutBufs; i++) { outHdr[i] = NewHeader(FrameBytes); waveOutPrepareHeader(hOut, outHdr[i], HdrSize); Marshal.WriteInt32(outHdr[i], FlagsOffset, Marshal.ReadInt32(outHdr[i], FlagsOffset) | WHDR_DONE); }
        }
        tCap = new Thread(CaptureLoop); tCap.IsBackground = true; tCap.Start();
        tRecv = new Thread(ReceiveLoop); tRecv.IsBackground = true; tRecv.Start();
        tPlay = new Thread(PlayLoop); tPlay.IsBackground = true; tPlay.Start();
    }

    // ---- sending: microphone (or test tone, or silence) -> encrypted frames
    void CaptureLoop() {
        byte[] silence = new byte[FrameBytes];
        double phase = 0;
        DateTime next = DateTime.UtcNow;
        int idx = 0;
        try {
            while (!Ended) {
                byte[] pcm;
                if (hIn != IntPtr.Zero) {
                    if (!IsDone(inHdr[idx])) { inEvt.WaitOne(50); continue; }
                    int got = Marshal.ReadInt32(inHdr[idx], RecordedOffset);
                    WAVEHDR w = (WAVEHDR)Marshal.PtrToStructure(inHdr[idx], typeof(WAVEHDR));
                    pcm = new byte[FrameBytes];
                    Marshal.Copy(w.lpData, pcm, 0, Math.Min(got, FrameBytes));
                    Marshal.WriteInt32(inHdr[idx], FlagsOffset, Marshal.ReadInt32(inHdr[idx], FlagsOffset) & ~WHDR_DONE);
                    waveInAddBuffer(hIn, inHdr[idx], HdrSize);
                    idx = (idx + 1) % InBufs;
                    for (int i = 0; i < FrameBytes; i += 2) { int v = Math.Abs((int)BitConverter.ToInt16(pcm, i)); if (v > MicPeak) MicPeak = Math.Min(v, 32767); }
                } else {
                    // no microphone (or test): keep 50 frames a second flowing so the other side knows we are still here
                    next = next.AddMilliseconds(20);
                    int wait = (int)(next - DateTime.UtcNow).TotalMilliseconds;
                    if (wait > 0) Thread.Sleep(wait);
                    if (testTone) {
                        pcm = new byte[FrameBytes];
                        double hz = sendDir == 1 ? 440 : 660;
                        for (int i = 0; i < FrameBytes / 2; i++) { short v = (short)(Math.Sin(phase) * ToneLevel); phase += 2 * Math.PI * hz / Rate; pcm[2 * i] = (byte)v; pcm[2 * i + 1] = (byte)(v >> 8); }
                    } else pcm = silence;
                }
                SendFrame(Muted ? silence : pcm);
            }
        } catch (Exception) { Finish("Call ended"); }
    }

    void SendFrame(byte[] pcm) {
        byte[] iv = new byte[16];
        using (RandomNumberGenerator rng = RandomNumberGenerator.Create()) rng.GetBytes(iv);
        byte[] ct;
        using (RijndaelManaged aes = new RijndaelManaged()) {
            aes.BlockSize = 128; aes.Key = encKey; aes.IV = iv; aes.Mode = CipherMode.CBC; aes.Padding = PaddingMode.PKCS7;
            using (ICryptoTransform t = aes.CreateEncryptor()) ct = t.TransformFinalBlock(pcm, 0, pcm.Length);
        }
        byte[] tag = Tag(sendDir, sendSeq++, iv, ct);
        int len = 16 + ct.Length + 16;
        byte[] buf = new byte[2 + len];
        buf[0] = (byte)(len >> 8); buf[1] = (byte)len;
        Buffer.BlockCopy(iv, 0, buf, 2, 16); Buffer.BlockCopy(ct, 0, buf, 18, ct.Length); Buffer.BlockCopy(tag, 0, buf, 18 + ct.Length, 16);
        lock (sendLock) ns.Write(buf, 0, buf.Length);
        Interlocked.Increment(ref FramesSent);
    }

    byte[] Tag(byte dir, long seq, byte[] iv, byte[] ct) {
        using (HMACSHA256 h = new HMACSHA256(macKey)) {
            byte[] head = new byte[9]; head[0] = dir; Buffer.BlockCopy(BitConverter.GetBytes(seq), 0, head, 1, 8);
            h.TransformBlock(head, 0, 9, null, 0); h.TransformBlock(iv, 0, 16, null, 0); h.TransformFinalBlock(ct, 0, ct.Length);
            byte[] t = new byte[16]; Buffer.BlockCopy(h.Hash, 0, t, 0, 16); return t;
        }
    }

    // ---- receiving: encrypted frames -> play queue
    void ReadExactly(byte[] b, int n) {
        int off = 0;
        while (off < n) { int r = ns.Read(b, off, n - off); if (r <= 0) throw new System.IO.EndOfStreamException(); off += r; }
    }

    void ReceiveLoop() {
        byte[] lenB = new byte[2];
        try {
            while (!Ended) {
                ReadExactly(lenB, 2);
                int len = (lenB[0] << 8) | lenB[1];
                if (len < 48 || len > 4096) { Finish("Connection problem"); return; }
                byte[] f = new byte[len]; ReadExactly(f, len);
                byte[] iv = new byte[16], ct = new byte[len - 32], tag = new byte[16];
                Buffer.BlockCopy(f, 0, iv, 0, 16); Buffer.BlockCopy(f, 16, ct, 0, ct.Length); Buffer.BlockCopy(f, len - 16, tag, 0, 16);
                byte[] want = Tag(recvDir, recvSeq++, iv, ct);
                int diff = 0; for (int i = 0; i < 16; i++) diff |= want[i] ^ tag[i];
                if (diff != 0) { Interlocked.Increment(ref BadFrames); Finish("Connection problem (audio check failed)"); return; }
                byte[] pcm;
                using (RijndaelManaged aes = new RijndaelManaged()) {
                    aes.BlockSize = 128; aes.Key = encKey; aes.IV = iv; aes.Mode = CipherMode.CBC; aes.Padding = PaddingMode.PKCS7;
                    using (ICryptoTransform t = aes.CreateDecryptor()) pcm = t.TransformFinalBlock(ct, 0, ct.Length);
                }
                Interlocked.Increment(ref FramesReceived);
                if (testTone) { CheckTone(pcm); continue; }
                lock (playQ) {
                    playQ.Enqueue(pcm);
                    while (playQ.Count > 10) playQ.Dequeue();   // more than 200 ms behind: catch up
                }
                outEvt.Set();
            }
        } catch (Exception e) { Finish(e is System.IO.EndOfStreamException ? "Call ended" : "Connection lost"); }
    }

    void CheckTone(byte[] pcm) {
        // the other side's tone: steady, loud enough, not silence
        int peak = 0; for (int i = 0; i < pcm.Length; i += 2) peak = Math.Max(peak, Math.Abs((int)BitConverter.ToInt16(pcm, i)));
        if (peak > 6000 && peak < 9000) ToneOk = true;     // both sides use the default level in tests
    }

    // ---- playing: keep up to 4 frames (80 ms) queued in the sound card; start once 3 frames have arrived
    void PlayLoop() {
        byte[] silence = new byte[FrameBytes];
        bool started = false;
        int idx = 0;
        try {
            while (!Ended) {
                if (hOut == IntPtr.Zero) { Thread.Sleep(100); continue; }
                if (!IsDone(outHdr[idx])) { outEvt.WaitOne(20); continue; }
                byte[] pcm = null;
                lock (playQ) {
                    if (!started && playQ.Count >= 3) started = true;
                    if (started && playQ.Count > 0) pcm = playQ.Dequeue();
                    if (started && playQ.Count == 0 && pcm == null) started = false;   // ran dry: buffer up again
                }
                if (pcm == null) { if (!started) { outEvt.WaitOne(20); continue; } pcm = silence; }
                WAVEHDR w = (WAVEHDR)Marshal.PtrToStructure(outHdr[idx], typeof(WAVEHDR));
                Marshal.Copy(pcm, 0, w.lpData, Math.Min(pcm.Length, FrameBytes));
                Marshal.WriteInt32(outHdr[idx], FlagsOffset, Marshal.ReadInt32(outHdr[idx], FlagsOffset) & ~WHDR_DONE);
                waveOutWrite(hOut, outHdr[idx], HdrSize);
                idx = (idx + 1) % OutBufs;
            }
        } catch (Exception) { }
    }

    void Finish(string reason) {
        if (Ended) return;
        EndReason = reason; Ended = true;
        try { tcp.Close(); } catch { }
        inEvt.Set(); outEvt.Set();
    }

    // Hang up: stop everything and free the sound devices (safe to call more than once)
    public void Stop() {
        if (Interlocked.Exchange(ref stopped, 1) == 1) return;
        Finish(EndReason == "" ? "Call ended" : EndReason);
        foreach (Thread t in new Thread[] { tCap, tRecv, tPlay }) if (t != null) t.Join(1500);
        if (hIn != IntPtr.Zero) { waveInReset(hIn); foreach (IntPtr h in inHdr) if (h != IntPtr.Zero) waveInUnprepareHeader(hIn, h, HdrSize); waveInClose(hIn); hIn = IntPtr.Zero; }
        if (hOut != IntPtr.Zero) { waveOutReset(hOut); foreach (IntPtr h in outHdr) if (h != IntPtr.Zero) waveOutUnprepareHeader(hOut, h, HdrSize); waveOutClose(hOut); hOut = IntPtr.Zero; }
        foreach (IntPtr h in inHdr) FreeHeader(h);
        foreach (IntPtr h in outHdr) FreeHeader(h);
        inHdr = new IntPtr[InBufs]; outHdr = new IntPtr[OutBufs];
    }

    public void Dispose() { Stop(); }
}
'@

function Initialize-CallEngine {
    if ('OmCall' -as [type]) { return $true }
    try { Add-Type -TypeDefinition $CallEngineCs -ErrorAction Stop; $true }
    catch {
        Write-History "Error: calls unavailable: $($_.Exception.Message)"
        [void][System.Windows.MessageBox]::Show("Calls can't start on this PC.`n`n$($_.Exception.Message)", $AppName, 'OK', 'Warning')
        $false
    }
}

function Get-CallKeys([string]$Id) {
    $h = [Security.Cryptography.HMACSHA256]::new($CallKey)
    @{ Enc = $h.ComputeHash([Text.Encoding]::UTF8.GetBytes("enc/$Id")); Mac = $h.ComputeHash([Text.Encoding]::UTF8.GetBytes("mac/$Id")) }
}

$CallXaml = @'
<Window {{NS}} Title="Office Messenger - Call" Width="400" SizeToContent="Height"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent" ResizeMode="NoResize"
        Topmost="True" ShowInTaskbar="True" ShowActivated="True" FontFamily="Segoe UI" UseLayoutRounding="True">
  <Window.Resources>{{STYLES}}</Window.Resources>
  <Border x:Name="Card" Margin="20" CornerRadius="16" Background="#FFFFFF" BorderBrush="#E2E8F0" BorderThickness="1">
    <Border.RenderTransform><TranslateTransform x:Name="Slide"/></Border.RenderTransform>
    <Border.Effect><DropShadowEffect BlurRadius="30" ShadowDepth="6" Direction="270" Opacity="0.25" Color="Black"/></Border.Effect>
    <StackPanel Margin="24,24,24,14">
      <Grid Width="76" Height="76" HorizontalAlignment="Center">
        <Ellipse x:Name="Av"/>
        <TextBlock x:Name="Ini" Foreground="White" FontSize="25" FontWeight="SemiBold" HorizontalAlignment="Center" VerticalAlignment="Center"/>
      </Grid>
      <TextBlock x:Name="Nm" FontSize="19" FontWeight="SemiBold" Foreground="#0F172A" HorizontalAlignment="Center" TextTrimming="CharacterEllipsis" Margin="0,12,0,0"/>
      <TextBlock x:Name="St" FontSize="13.5" Foreground="#64748B" HorizontalAlignment="Center" Margin="0,4,0,0"/>
      <TextBlock x:Name="Hint" FontSize="12.5" Foreground="#B45309" TextAlignment="Center" TextWrapping="Wrap" Margin="0,10,0,0" Visibility="Collapsed"/>
      <WrapPanel HorizontalAlignment="Center" Margin="0,20,0,0">
        <Button x:Name="AnswerBtn" Style="{StaticResource PrimaryChip}" Background="#059669" BorderBrush="#059669" MinWidth="120">
          <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE717;" FontFamily="Segoe MDL2 Assets" FontSize="13" VerticalAlignment="Center"/><TextBlock Text="Answer" Margin="8,0,0,0"/></StackPanel>
        </Button>
        <Button x:Name="MuteBtn" Style="{StaticResource Chip}" MinWidth="110">
          <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE720;" FontFamily="Segoe MDL2 Assets" FontSize="13" VerticalAlignment="Center"/><TextBlock x:Name="MuteText" Text="Mute" Margin="8,0,0,0"/></StackPanel>
        </Button>
        <Button x:Name="EndBtn" Style="{StaticResource PrimaryChip}" Background="#DC2626" BorderBrush="#DC2626" MinWidth="120">
          <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE778;" FontFamily="Segoe MDL2 Assets" FontSize="13" VerticalAlignment="Center"/><TextBlock x:Name="EndText" Text="End call" Margin="8,0,0,0"/></StackPanel>
        </Button>
        <Button x:Name="CallBackBtn" Style="{StaticResource PrimaryChip}" MinWidth="110">
          <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE717;" FontFamily="Segoe MDL2 Assets" FontSize="13" VerticalAlignment="Center"/><TextBlock Text="Call back" Margin="8,0,0,0"/></StackPanel>
        </Button>
        <Button x:Name="CloseBtn" Style="{StaticResource Chip}" Content="Close" MinWidth="90"/>
      </WrapPanel>
    </StackPanel>
  </Border>
</Window>
'@

$script:Call = $null   # the current (or just finished) call: State outgoing | incoming | active | ended

function Test-InCall { $script:Call -and $script:Call.State -in 'outgoing', 'incoming', 'active' }

function Show-CallWindow([string]$Status, [string]$SaveAs) {
    $c = $script:Call
    Update-Theme
    $win = New-Xaml $CallXaml
    $ui = Get-Names $win 'Card', 'Slide', 'Av', 'Ini', 'Nm', 'St', 'Hint', 'AnswerBtn', 'MuteBtn', 'MuteText', 'EndBtn', 'EndText', 'CallBackBtn', 'CloseBtn'
    $win.Icon = $WinIcon
    Set-Avatar $ui.Av $ui.Ini $c.Name $(if ($Peers[$c.Pc]) { $Peers[$c.Pc].Pic })
    $ui.Nm.Text = $c.Name
    $ui.AnswerBtn.Add_Click({ Approve-Call })
    $ui.MuteBtn.Add_Click({ Switch-Mute })
    $ui.EndBtn.Add_Click({ Stop-Call })
    $ui.CallBackBtn.Add_Click({ $pc = $script:Call.Pc; Close-CallWindow; Start-Call $Peers[$pc] })
    $ui.CloseBtn.Add_Click({ Close-CallWindow })
    $ui.Card.Add_MouseLeftButtonDown({ try { [System.Windows.Window]::GetWindow($this).DragMove() } catch {} })
    $wa = [System.Windows.SystemParameters]::WorkArea
    $win.WindowStartupLocation = 'Manual'
    $win.Left = $wa.Left + ($wa.Width - $win.Width) / 2
    $win.Top  = $wa.Top + [Math]::Max(40, $wa.Height * 0.12)
    $c.Ui = $ui
    Set-CallUi $Status
    if ($SaveAs) { Save-WindowPng $win $SaveAs; $c.Ui = $null; return }
    $win.Add_Closing({ if ((Test-InCall) -and $script:Call.Ui -and $script:Call.Ui.Win -eq $this) { Stop-Call } })
    $win.Add_Closed({ if ($script:Call -and $script:Call.Ui -and $script:Call.Ui.Win -eq $this) { $script:Call.Ui = $null } })
    $win.Show()
    $win.Activate() | Out-Null
    Start-FadeIn $win $ui.Slide
}

# Buttons and texts for the current state
function Set-CallUi([string]$Status) {
    $c = $script:Call; if (-not $c -or -not $c.Ui) { return }
    $ui = $c.Ui
    $vis = @{ AnswerBtn = 'Collapsed'; MuteBtn = 'Collapsed'; EndBtn = 'Collapsed'; CallBackBtn = 'Collapsed'; CloseBtn = 'Collapsed' }
    switch ($c.State) {
        'outgoing' { $vis.EndBtn = 'Visible'; $ui.EndText.Text = 'Cancel' }
        'incoming' { $vis.AnswerBtn = 'Visible'; $vis.EndBtn = 'Visible'; $ui.EndText.Text = 'Decline' }
        'active'   { $vis.MuteBtn = 'Visible'; $vis.EndBtn = 'Visible'; $ui.EndText.Text = 'End call' }
        'ended'    { $vis.CloseBtn = 'Visible'; if ($c.CallBack -and $Peers[$c.Pc] -and $Peers[$c.Pc].Call) { $vis.CallBackBtn = 'Visible' } }
    }
    foreach ($k in $vis.Keys) { $ui[$k].Visibility = $vis[$k] }
    if ($Status) { $ui.St.Text = $Status }
}

function Set-CallHint([string]$Text) {
    $c = $script:Call; if (-not $c -or -not $c.Ui) { return }
    $c.Ui.Hint.Text = $Text; $c.Ui.Hint.Visibility = if ($Text) { 'Visible' } else { 'Collapsed' }
}

function Close-CallWindow {
    $c = $script:Call; if (-not $c) { return }
    if ($c.Ui) { $w = $c.Ui.Win; $c.Ui = $null; try { $w.Close() } catch {} }
    if (-not (Test-InCall)) { $script:Call = $null }
}

function Start-Ring {
    if ($TestAudio) { return }
    try { $script:Ringer = New-Object System.Media.SoundPlayer($RingFile); $script:Ringer.PlayLooping() } catch { $script:Ringer = $null; [System.Media.SystemSounds]::Asterisk.Play() }
}
function Stop-Ring { if ($script:Ringer) { try { $script:Ringer.Stop() } catch {}; $script:Ringer = $null } }

function Format-Duration([TimeSpan]$t) { '{0}:{1:00}' -f [int][Math]::Floor($t.TotalMinutes), $t.Seconds }

# Finish the call: stop audio and ringing, write history, show the result
function Complete-Call([string]$Status, [string]$History, [switch]$CallBack, [switch]$Stay) {
    $c = $script:Call; if (-not $c -or $c.State -eq 'ended') { return }
    Stop-Ring
    if ($c.Engine) {
        $c.Engine.Stop()
        if ($TestAudio) { $History += "  [test: sent $($c.Engine.FramesSent), received $($c.Engine.FramesReceived), tone $(if ($c.Engine.ToneOk) { 'ok' } else { 'MISSING' })]" }
    }
    $c.State = 'ended'; $c.CallBack = [bool]$CallBack
    if ($History) { Write-History $History }
    Set-CallHint ''
    Set-CallUi $Status
    $c.CloseAt = if ($Stay) { $null } else { (Get-Date).AddSeconds(4) }
    if (-not $c.Ui) { $script:Call = $null }
}

function New-CallState([string]$Pc, [string]$Name, [string]$Ip, [string]$Id, [string]$Role, [string]$State) {
    Close-CallWindow
    $script:Call = @{ Pc = $Pc; Name = $Name; Ip = $Ip; Id = $Id; Role = $Role; State = $State; Since = Get-Date
                      Engine = $null; Answered = $null; Ui = $null; CloseAt = $null; CallBack = $false; MicChecked = $false }
}

# Call button: ring that person
function Start-Call($pe) {
    if (-not $pe) { return }
    if (Test-InCall) { [void][System.Windows.MessageBox]::Show('You are already in a call.', $AppName, 'OK', 'Information'); return }
    if (-not $pe.Call) { [void][System.Windows.MessageBox]::Show("$($pe.Name) can't take calls yet (their PC needs the new version of Office Messenger).", $AppName, 'OK', 'Information'); return }
    if (-not (Initialize-CallEngine)) { return }
    $bytes = New-Object byte[] 16; [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    $id = -join ($bytes | ForEach-Object { $_.ToString('x2') })
    New-CallState $pe.Pc $pe.Name $pe.Ip $id 'caller' 'outgoing'
    Show-CallWindow 'Calling...'; Update-Ui
    switch (Send-OfficePacket $pe.Ip (New-Packet2 'call' $pe.Pc $id)) {
        'OK'    { Set-CallUi 'Ringing...' }
        'BUSY'  { Complete-Call "$($pe.Name) is in another call" "Called $($pe.Name) - busy in another call" -CallBack -Stay }
        'WRONG' { Complete-Call 'Address changed - try again in a moment' '' -CallBack -Stay; Find-People }
        default { Complete-Call "Couldn't reach their PC" "Called $($pe.Name) - couldn't reach their PC" -CallBack -Stay }
    }
}

# Answer button
function Approve-Call {
    $c = $script:Call; if (-not $c -or $c.State -ne 'incoming') { return }
    Stop-Ring
    if (-not (Initialize-CallEngine)) { Stop-Call; return }
    Set-CallUi 'Connecting...'; Update-Ui
    $client = if ($Bind -in 'Any', 'Loopback') { New-Object Net.Sockets.TcpClient }
              else { New-Object Net.Sockets.TcpClient((New-Object Net.IPEndPoint([Net.IPAddress]::Parse($Bind), 0))) }
    try {
        if (-not $client.ConnectAsync($c.Ip, $Port).Wait(2500)) { throw 'no connection' }
        $s = $client.GetStream(); $s.ReadTimeout = 4000; $s.WriteTimeout = 4000
        $line = [Text.Encoding]::UTF8.GetBytes((New-Packet2 'callgo' $c.Pc $c.Id) + "`n")
        $s.Write($line, 0, $line.Length)
        # read the answer byte by byte: the caller's audio follows right after it on the same connection
        $ans = New-Object Text.StringBuilder
        while ($true) { $b = $s.ReadByte(); if ($b -lt 0 -or $b -eq 10 -or $ans.Length -gt 10) { break }; if ($b -ne 13) { [void]$ans.Append([char]$b) } }
        if ($ans.ToString() -ne 'OK') { throw 'refused' }
        Start-CallAudio $client
    } catch {
        $client.Close()
        Complete-Call "Couldn't connect - they may have hung up" "Missed call from $($c.Name) (couldn't connect)" -CallBack -Stay
    }
}

function Start-CallAudio($Client) {
    $c = $script:Call
    $k = Get-CallKeys $c.Id
    $c.Engine = New-Object OmCall($Client, $k.Enc, $k.Mac, ($c.Role -eq 'caller'), [bool]$TestAudio)
    $c.Engine.Start()
    $c.State = 'active'; $c.Answered = Get-Date
    Set-CallUi '0:00'
    if ($c.Engine.NoMicrophone) { Set-CallHint "No microphone found - $($c.Name) can't hear you. You can still listen." }
    elseif ($c.Engine.NoSpeaker) { Set-CallHint 'No speaker or headphones found - you will not hear the other person.' }
}

# Decline / Cancel / End call button (also closing the call window)
function Stop-Call {
    $c = $script:Call; if (-not $c) { return }
    switch ($c.State) {
        'incoming' { Stop-Ring; [void](Send-OfficePacket $c.Ip (New-Packet2 'callno' $c.Pc $c.Id)); Complete-Call 'Declined' "Declined a call from $($c.Name)"; $c.CloseAt = Get-Date }
        'outgoing' { [void](Send-OfficePacket $c.Ip (New-Packet2 'callend' $c.Pc $c.Id)); Complete-Call 'Cancelled' "Called $($c.Name) - cancelled"; $c.CloseAt = Get-Date }
        'active'   { Complete-Call "Call ended  $([char]0x00B7)  $(Format-Duration ((Get-Date) - $c.Answered))" "Call with $($c.Name) ($(Format-Duration ((Get-Date) - $c.Answered)))" }
    }
}

function Switch-Mute {
    $c = $script:Call; if (-not $c -or -not $c.Engine) { return }
    $c.Engine.Muted = -not $c.Engine.Muted
    $c.Ui.MuteText.Text = if ($c.Engine.Muted) { 'Unmute' } else { 'Mute' }
    $c.Ui.MuteBtn.Background = New-Brush $(if ($c.Engine.Muted) { '#FEE2E2' } else { '#FFFFFF' })
}

# Call packets from the network (always v2). Returns $true if the connection now carries the call's audio.
function Receive-CallPacket($p, [string]$Ip, $W, $Client) {
    if ($p.v -ne 2 -or -not $SeenIds.Add($p.id)) { $W.WriteLine('NO'); return $false }
    $c = $script:Call
    $same = $c -and $c.Pc -eq $p.pc -and $c.Id -eq $p.text
    switch ($p.type) {
        'call' {
            if ($p.text -notmatch '^[0-9a-f]{32}$') { $W.WriteLine('NO'); return $false }
            if (Test-InCall) { $W.WriteLine('BUSY'); Write-History "Missed call from $($p.name) (you were in another call)"; return $false }
            $W.WriteLine('OK')
            Set-Peer $p $Ip
            New-CallState $p.pc $p.name $Ip $p.text 'callee' 'incoming'
            Show-CallWindow 'is calling you...'
            Start-Ring
        }
        'callgo' {
            if ($same -and $c.State -eq 'outgoing') { $W.WriteLine('OK'); Start-CallAudio $Client; return $true }
            $W.WriteLine('NO')
        }
        'callno' {
            $W.WriteLine('OK')
            if ($same -and $c.State -eq 'outgoing') { Complete-Call "$($c.Name) declined" "Called $($c.Name) - declined" -CallBack -Stay }
        }
        'callend' {
            $W.WriteLine('OK')
            if ($same -and $c.State -eq 'incoming') { Complete-Call 'Missed call' "Missed call from $($c.Name)" -CallBack -Stay }
        }
        default { $W.WriteLine('NO') }
    }
    $false
}

# Every tick: ringing timeouts, call timer, microphone hints, hang-ups from the other side
function Update-Call {
    $c = $script:Call; if (-not $c) { return }
    $now = Get-Date
    switch ($c.State) {
        'incoming' { if (($now - $c.Since).TotalSeconds -ge $CallTimeout + 5) { Complete-Call 'Missed call' "Missed call from $($c.Name)" -CallBack -Stay } }
        'outgoing' {
            if (($now - $c.Since).TotalSeconds -ge $CallTimeout) {
                [void](Send-OfficePacket $c.Ip (New-Packet2 'callend' $c.Pc $c.Id))
                Complete-Call 'No answer' "Called $($c.Name) - no answer" -CallBack -Stay
            }
        }
        'active' {
            $len = Format-Duration ($now - $c.Answered)
            if ($c.Engine.Ended) {
                $why = if ($c.Engine.EndReason -and $c.Engine.EndReason -ne 'Call ended') { $c.Engine.EndReason } else { 'Call ended' }
                Complete-Call "$why  $([char]0x00B7)  $len" "Call with $($c.Name) ($len)$(if ($why -ne 'Call ended') { " - $why" })"
                return
            }
            if ($c.Ui) { $c.Ui.St.Text = "$len$(if ($c.Engine.Muted) { "   $([char]0x00B7)   muted" })" }
            if (-not $c.MicChecked -and ($now - $c.Answered).TotalSeconds -ge 5) {
                $c.MicChecked = $true
                if (-not $c.Engine.NoMicrophone -and -not $TestAudio -and $c.Engine.MicPeak -le 2) {
                    Set-CallHint "Your microphone sends no sound. Check it is plugged in and allowed: Settings > Privacy > Microphone > 'Let desktop apps access your microphone'."
                }
            }
        }
        'ended' { if ($c.CloseAt -and $now -ge $c.CloseAt) { Close-CallWindow } }
    }
}

# ---------------------------------------------------------------- preview (testing only)

function Save-WindowPng($Win, [string]$Path) {
    $Win.ShowActivated = $false; $Win.ShowInTaskbar = $false; $Win.Topmost = $false
    $Win.Left = -20000; $Win.Top = -20000
    $Win.Show(); $Win.UpdateLayout()
    $el = $Win.Content; $m = $el.Margin
    $w = [int][Math]::Ceiling($el.ActualWidth + $m.Left + $m.Right); $h = [int][Math]::Ceiling($el.ActualHeight + $m.Top + $m.Bottom)
    $rtb = New-Object System.Windows.Media.Imaging.RenderTargetBitmap($w, $h, 96, 96, [System.Windows.Media.PixelFormats]::Pbgra32)
    $bg = New-Object System.Windows.Media.DrawingVisual
    $back = if ($Win.Background -is [System.Windows.Media.SolidColorBrush] -and $Win.Background.Color.A -eq 255) { $Win.Background } else { New-Brush '#CBD5E1' }
    $dc = $bg.RenderOpen(); $dc.DrawRectangle($back, $null, (New-Object System.Windows.Rect(0, 0, $w, $h))); $dc.Close()
    $rtb.Render($bg)
    $rtb.Render($el)
    $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($rtb))
    $fs = [IO.File]::Create($Path); $enc.Save($fs); $fs.Close()
    $Win.Close()
}

# ---------------------------------------------------------------- network

$Peers   = @{}   # pc name -> Pc, Name, Ip, Seen, Caps (1 = older version, 2 = v1.2+), Ver, Pic (photo fingerprint), Away, Call (v1.4+)
$SeenIds = New-Object 'System.Collections.Generic.HashSet[string]'
$script:Broadcasts = @()
$script:BroadcastsAt = [DateTime]::MinValue

if ($Preview) {
    New-Item -ItemType Directory -Path $Preview -Force | Out-Null
    # sample data only - fictional names
    $MyPc = 'ADMIN-01'; $MyName = 'Office Admin'
    $fake ={ param($name, $text, $type = 'msg', $urgent = $false) [pscustomobject]@{ v = 2; type = $type; name = $name; pc = 'SALES-01'; text = $text; urgent = $urgent } }
    # sample "photos": simple drawn portraits, so no real person appears in the screenshots
    function New-SamplePhoto([string]$From, [string]$To) {
        $dv = New-Object System.Windows.Media.DrawingVisual; $dc = $dv.RenderOpen()
        $g = New-Object System.Windows.Media.LinearGradientBrush(([System.Windows.Media.ColorConverter]::ConvertFromString($From)), ([System.Windows.Media.ColorConverter]::ConvertFromString($To)), 45)
        $dc.DrawRectangle($g, $null, (New-Object System.Windows.Rect(0, 0, 128, 128)))
        $skin = New-Brush '#F1C9A5'; $shirt = New-Brush '#FFFFFF'
        $dc.DrawEllipse($shirt, $null, (New-Object System.Windows.Point(64, 132)), 44, 34)
        $dc.DrawEllipse($skin, $null, (New-Object System.Windows.Point(64, 56)), 24, 27)
        $dc.DrawEllipse((New-Brush '#3F2A1D'), $null, (New-Object System.Windows.Point(64, 38)), 25, 14)
        $dc.Close()
        $rtb = New-Object System.Windows.Media.Imaging.RenderTargetBitmap(128, 128, 96, 96, [System.Windows.Media.PixelFormats]::Pbgra32); $rtb.Render($dv)
        $enc = New-Object System.Windows.Media.Imaging.JpegBitmapEncoder; $enc.QualityLevel = 85; $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($rtb))
        $ms = New-Object IO.MemoryStream; $enc.Save($ms); $ms.ToArray()
    }
    $samples = @{}
    foreach ($s in @(@('Arjun - Sales', '#38BDF8', '#2563EB'), @('Meera - HR', '#F9A8D4', '#DB2777'), @('Divya - Design', '#FDE68A', '#EA580C'))) {
        $bytes = New-SamplePhoto $s[1] $s[2]; $h = Get-PhotoHash $bytes
        [IO.File]::WriteAllBytes((Join-Path $PhotoDir "$h.jpg"), $bytes); $samples[$s[0]] = $h
    }
    $i = 0
    foreach ($nm in 'Anita - Accounts', 'Arjun - Sales', 'Ravi - Support', 'Karthik - Developer', 'Meera - HR', 'Divya - Design') {
        $i++
        $Peers["PC-0$i"] = [pscustomobject]@{ Pc = "PC-0$i"; Name = $nm; Ip = '127.0.0.1'; Seen = Get-Date; Caps = $(if ($i -eq 4) { 1 } else { 2 })
                                              Ver = $AppVersion; Pic = $samples[$nm]; Away = ($i -eq 1); Call = ($i -ne 4) }
    }
    $Peers['SALES-01'] = $Peers['PC-02']   # the pop-up samples come from "SALES-01"
    Show-Message (& $fake 'Arjun - Sales' 'Please come to my desk, need to discuss the client report.') '127.0.0.1' (Join-Path $Preview 'popup-message.png')
    $Peers['SALES-01'] = $Peers['PC-05']
    Show-Message (& $fake 'Meera - HR' 'Meeting now in the conference room!' 'msg' $true) '127.0.0.1' (Join-Path $Preview 'popup-urgent.png')
    $Peers['SALES-01'] = $Peers['PC-03']
    Show-Message (& $fake 'Ravi - Support' 'Coming now' 'reply') '127.0.0.1' (Join-Path $Preview 'popup-reply.png')
    $Peers.Remove('SALES-01')
    $ui = New-SendWindow
    [void]$ui.Selected.Add('PC-01'); [void]$ui.Selected.Add('PC-02')
    Update-PeopleList
    $ui.Msg.Text = 'Please come to my desk'
    Set-Status "$([char]0x2713)  Delivered to Anita - Accounts, Arjun - Sales`n      (Anita - Accounts is away - the message waits on their screen)" 'ok'
    Save-WindowPng $ui.Win (Join-Path $Preview 'send-window.png')
    New-CallState 'PC-05' 'Meera - HR' '127.0.0.1' '' 'callee' 'incoming'
    Show-CallWindow 'is calling you...' (Join-Path $Preview 'call-incoming.png')
    New-CallState 'PC-02' 'Arjun - Sales' '127.0.0.1' '' 'caller' 'active'
    Show-CallWindow '2:41' (Join-Path $Preview 'call-active.png')
    $script:Call = $null
    Show-ProfileDialog (Join-Path $Preview 'profile.png') (New-SamplePhoto '#C4B5FD' '#7C3AED')
    return
}

# ---------------------------------------------------------------- single instance

$instance = if ($Bind -in 'Any', 'Loopback') { "$Port" } else { "$Port-$Bind" }   # testing: one copy per bind address
$isFirst = $false
$mutex = New-Object Threading.Mutex($true, "Local\OfficeMessenger-$instance", [ref]$isFirst)
$showEvent = New-Object Threading.EventWaitHandle($false, [Threading.EventResetMode]::AutoReset, "Local\OfficeMessenger-Show-$instance")
if (-not $isFirst) { [void]$showEvent.Set(); return }   # already running: just open its Send window

$bindAddr = switch ($Bind) { 'Any' { [Net.IPAddress]::Any } 'Loopback' { [Net.IPAddress]::Loopback } default { [Net.IPAddress]::Parse($Bind) } }

# The port is in the range Windows hands out to any program that goes online, so another program can be using it for a
# while (setup reserves it, but older installs didn't). Then wait for it, and say who has it, instead of giving up.
function Open-Ports {
    try {
        $script:Udp = New-Object Net.Sockets.UdpClient      # first, so no PC can connect before both are open
        $script:Udp.Client.Bind((New-Object Net.IPEndPoint($bindAddr, $Port)))
        $script:Tcp = New-Object Net.Sockets.TcpListener($bindAddr, $Port)
        $script:Tcp.Start()
        return $true
    } catch {
        $x = $_.Exception; while ($x.InnerException) { $x = $x.InnerException }
        $script:PortError = "$($x.SocketErrorCode)"
    }
    try { $script:Udp.Close() } catch {}
    $false
}

# the program that has the port: 'user' = the messenger of another signed-in Windows user, 'windows' = blocked by Windows, '' = unknown
function Get-PortUser {
    $mySession = (Get-Process -Id $PID).SessionId
    $ids = @(Get-NetTCPConnection -LocalPort $Port -ErrorAction SilentlyContinue) + @(Get-NetUDPEndpoint -LocalPort $Port -ErrorAction SilentlyContinue) |
           ForEach-Object { $_.OwningProcess } | Where-Object { $_ -gt 0 -and $_ -ne $PID } | Select-Object -Unique
    foreach ($id in $ids) {
        $p = Get-Process -Id $id -ErrorAction SilentlyContinue
        if (-not $p) { continue }
        if ($p.ProcessName -eq 'powershell' -and $p.SessionId -ne $mySession) { return 'user' }
        $d = try { "$($p.Description)".Trim() } catch { '' }
        return $(if ($d) { "$d ($($p.ProcessName))" } else { $p.ProcessName })
    }
    if ($script:PortError -eq 'AccessDenied') { 'windows' } else { '' }
}

function Get-WaitText {
    $who = Get-PortUser
    $why, $do = switch ($who) {
        'user'    { 'Another Windows user is signed in on this PC and has it open.'; 'Sign that user out, or restart this PC.'; break }
        'windows' { "Windows has blocked its network port ($Port)."; 'Restart this PC.'; break }
        ''        { "Another program is using its network port ($Port)."; 'Restart this PC.'; break }
        default   { "$who is using its network port ($Port)."; 'Close that program, or restart this PC.' }
    }
    $text = "$AppName can't open yet.`n`n$why`n$do`n`nIt opens by itself as soon as the port is free."
    if ($who -ne 'user') { $text += "`nTo stop this from happening again, run tools\Repair-This-PC.bat from the kit." }
    $text
}

function Show-WaitNote {
    if ($script:WaitNote -and -not $script:WaitNote.IsDisposed) { $script:WaitNote.Close() }
    $f = New-Object System.Windows.Forms.Form
    $f.Text = $AppName; $f.Icon = $TrayIcon; $f.TopMost = $true; $f.StartPosition = 'CenterScreen'
    $f.FormBorderStyle = 'FixedDialog'; $f.MaximizeBox = $false; $f.MinimizeBox = $false
    $f.Font = New-Object System.Drawing.Font('Segoe UI', 10)
    $f.AutoSize = $true; $f.AutoSizeMode = 'GrowAndShrink'; $f.Padding = New-Object System.Windows.Forms.Padding(16)
    $box = New-Object System.Windows.Forms.FlowLayoutPanel
    $box.FlowDirection = 'TopDown'; $box.AutoSize = $true; $box.AutoSizeMode = 'GrowAndShrink'; $box.WrapContents = $false; $box.Dock = 'Fill'
    $l = New-Object System.Windows.Forms.Label
    $l.AutoSize = $true; $l.MaximumSize = New-Object System.Drawing.Size(460, 0); $l.Text = Get-WaitText
    $ok = New-Object System.Windows.Forms.Button
    $ok.Text = 'OK'; $ok.AutoSize = $true; $ok.Anchor = 'Right'; $ok.Margin = New-Object System.Windows.Forms.Padding(3, 14, 3, 3)
    $ok.Add_Click({ $script:WaitNote.Close() })
    $box.Controls.Add($l); $box.Controls.Add($ok); $f.Controls.Add($box); $f.AcceptButton = $ok
    $script:WaitNote = $f
    $f.Show(); $f.Activate()
}

if (-not (Open-Ports)) {
    $script:StopWaiting = $false
    $waitTray = New-Object System.Windows.Forms.NotifyIcon
    $waitTray.Icon = $TrayIcon
    $waitTray.Text = "$AppName - waiting for its network port"
    $waitTray.ContextMenuStrip = New-Object System.Windows.Forms.ContextMenuStrip
    [void]$waitTray.ContextMenuStrip.Items.Add('Why is it waiting?', $null, { Show-WaitNote })
    [void]$waitTray.ContextMenuStrip.Items.Add('Exit', $null, { $script:StopWaiting = $true })
    $waitTray.Visible = $true
    $noteAt  = (Get-Date).AddSeconds($(if ($Show) { 3 } else { 20 }))     # often it is free again within seconds
    $nextTry = (Get-Date).AddSeconds(1)
    $opened  = $false
    while (-not $opened -and -not $script:StopWaiting) {
        [System.Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 100
        if ($showEvent.WaitOne(0)) { $Show = $true; $noteAt = Get-Date }  # the shortcut was clicked: say why nothing opens
        if ($noteAt -and (Get-Date) -ge $noteAt) { $noteAt = $null; Show-WaitNote }
        if ((Get-Date) -ge $nextTry) { $opened = Open-Ports; $nextTry = (Get-Date).AddSeconds(2) }
    }
    if ($script:WaitNote -and -not $script:WaitNote.IsDisposed) { $script:WaitNote.Close() }
    $waitTray.Visible = $false; $waitTray.Dispose()
    if (-not $opened) { $mutex.ReleaseMutex(); return }
}
$Udp.EnableBroadcast = $true
try { [void]$Udp.Client.IOControl(-1744830452, [byte[]](0, 0, 0, 0), $null) } catch {}   # ignore ICMP 'port unreachable' resets

function Update-Broadcasts {
    $script:BroadcastsAt = Get-Date
    if ($Bind -eq 'Loopback') { $script:Broadcasts = @('127.0.0.1'); return }
    if ($Bind -ne 'Any') { $script:Broadcasts = @('127.0.0.1', '127.0.0.2', '127.0.0.3'); return }   # testing on one PC
    $list = foreach ($a in (Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue)) {
        if ($a.IPAddress -like '127.*' -or $a.IPAddress -like '169.254.*' -or $a.PrefixLength -ge 32) { continue }
        $b = [Net.IPAddress]::Parse($a.IPAddress).GetAddressBytes()
        for ($i = 0; $i -lt 4; $i++) {
            $bits = [Math]::Max(0, [Math]::Min(8, $a.PrefixLength - 8 * $i))
            $mask = (0xFF -shl (8 - $bits)) -band 0xFF
            $b[$i] = $b[$i] -bor ((-bnot $mask) -band 0xFF)
        }
        $b -join '.'
    }
    $script:Broadcasts = @($list | Select-Object -Unique)
}

# Some routers drop broadcasts between Wi-Fi and cable, so a PC could see nobody. As a fallback we also
# send the same hello straight to every address of our own network (normal one-to-one packets always pass).
$script:LastSweep = [DateTime]::MinValue
function Get-SweepTargets {
    if ($Bind -ne 'Any') { return @() }
    $mine = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | ForEach-Object { $_.IPAddress })
    $out = foreach ($a in (Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue)) {
        if ($a.IPAddress -like '127.*' -or $a.IPAddress -like '169.254.*' -or $a.PrefixLength -ge 32) { continue }
        $b = [Net.IPAddress]::Parse($a.IPAddress).GetAddressBytes()
        $len = [Math]::Max(24, [Math]::Min(30, $a.PrefixLength))   # big networks: only our own /24
        $addr = [long]$b[0] * 16777216 + [long]$b[1] * 65536 + [long]$b[2] * 256 + [long]$b[3]
        $size = [long][Math]::Pow(2, 32 - $len)
        $net = $addr - ($addr % $size); $last = $net + $size - 1
        for ($n = $net + 1; $n -lt $last; $n++) {
            $ip = '{0}.{1}.{2}.{3}' -f [Math]::Floor($n / 16777216), ([Math]::Floor($n / 65536) % 256), ([Math]::Floor($n / 256) % 256), ($n % 256)
            if ($mine -notcontains $ip) { $ip }
        }
    }
    @($out | Select-Object -Unique)
}

# Ask who is online: broadcast, plus the one-to-one sweep (only when asked to, or nobody is known yet)
function Send-HelloQuery([bool]$Sweep) {
    Send-Udp (New-Packet 'hello?' (Get-CapsText)) $script:Broadcasts
    if ($Sweep) {
        $script:LastSweep = Get-Date
        Send-Udp (New-Packet 'hello?' (Get-CapsText)) (Get-SweepTargets)
    }
}

function Send-Udp([string]$Json, [string[]]$To) {
    $bytes = [Text.Encoding]::UTF8.GetBytes($Json)
    foreach ($t in $To) { try { [void]$Udp.Send($bytes, $bytes.Length, $t, $Port) } catch {} }
}

function Set-Peer($p, [string]$Ip) {
    if ($p.pc -eq $MyPc) { return }
    $old = $Peers[$p.pc]
    $pic = if ($old) { $old.Pic } else { '' }; $away = if ($old) { $old.Away } else { $false }; $call = if ($old) { $old.Call } else { $false }
    if ($p.type -in 'hello', 'hello?', 'bye') { $c = Read-Caps $p.text; $caps = $c.Caps; $ver = $c.Ver; $pic = $c.Pic; $away = $c.Away; $call = $c.Call }   # announcement
    elseif ($p.v -eq 2) { $caps = 2; $ver = $p.ver }
    elseif ($old -and $old.Caps -ge 2) { $caps = $old.Caps; $ver = $old.Ver }   # v1.2+ PC that hadn't heard our hello yet
    else { $caps = 1; $ver = '' }                                                # older version
    $Peers[$p.pc] = [pscustomobject]@{ Pc = $p.pc; Name = $p.name; Ip = $Ip; Seen = Get-Date; Caps = $caps; Ver = $ver; Pic = $pic; Away = $away; Call = $call }
    if ($ver) { Set-NewerVersion $ver " on $($p.name)'s PC ($($p.pc))" }
}

# Handles everything that has arrived: presence (UDP) and messages (TCP)
function Invoke-Poll {
    while ($Udp.Available -gt 0) {
        $ep = New-Object Net.IPEndPoint([Net.IPAddress]::Any, 0)
        try { $bytes = $Udp.Receive([ref]$ep) } catch { break }
        $text = [Text.Encoding]::UTF8.GetString($bytes)
        $p = Read-Packet $text
        if (-not $p) { Note-Foreign $text $ep.Address.ToString(); continue }
        if ($p.pc -eq $MyPc) { continue }
        $ip = $ep.Address.ToString()
        if ($p.type -eq 'bye') { $Peers.Remove($p.pc); continue }
        Set-Peer $p $ip
        if ($p.type -eq 'hello?') { Send-Udp (New-Packet 'hello' (Get-CapsText)) @($ip) }
    }
    while ($Tcp.Pending()) {
        $client = $Tcp.AcceptTcpClient()
        $keepOpen = $false
        try {
            $ip = $client.Client.RemoteEndPoint.Address.ToString()
            $s = $client.GetStream(); $s.ReadTimeout = 3000; $s.WriteTimeout = 3000
            $r = New-Object IO.StreamReader($s, [Text.Encoding]::UTF8)
            $w = New-Object IO.StreamWriter($s, (New-Object Text.UTF8Encoding($false))); $w.AutoFlush = $true
            $line = $r.ReadLine()
            $jr = try { $line | ConvertFrom-Json } catch { $null }
            if ($jr -and $jr.type -eq 'joinreq') { Invoke-JoinOffer $jr $r $w; continue }
            $p = Read-Packet $line
            if (-not $p) { $w.WriteLine('NO'); continue }
            if ($p.v -eq 2 -and $p.to -ne $MyPc) { $w.WriteLine('WRONG'); continue }   # meant for another PC
            if ($p.type -in 'call', 'callgo', 'callno', 'callend') { $keepOpen = @(Receive-CallPacket $p $ip $w $client)[-1] -eq $true; continue }
            if ($p.type -eq 'getpic') {                                                 # someone wants our photo
                if ($script:MyPhotoHash -and (Test-Path -LiteralPath $PhotoFile)) { $w.WriteLine('OK'); $w.WriteLine([Convert]::ToBase64String([IO.File]::ReadAllBytes($PhotoFile))) }
                else { $w.WriteLine('NO') }
                continue
            }
            if ($p.type -eq 'getupdate') {                                              # a PC on an older version wants ours
                $sigFile = "$PSCommandPath.sig"
                if (Test-Path -LiteralPath $sigFile) {
                    $w.WriteLine('OK'); $w.WriteLine([Convert]::ToBase64String([IO.File]::ReadAllBytes($PSCommandPath))); $w.WriteLine(([IO.File]::ReadAllText($sigFile)).Trim())
                } else { $w.WriteLine('NO') }
                continue
            }
            $w.WriteLine('OK')
            if ($p.type -eq 'ping') { $w.WriteLine("VER $AppVersion"); continue }      # status check tool
            if (-not $SeenIds.Add($p.id)) { continue }   # duplicate
            if ($p.type -in 'msg', 'reply') { Set-Peer $p $ip; Show-Message $p $ip }
        } catch {} finally { if (-not $keepOpen) { $client.Close() } }
    }
}

# ---------------------------------------------------------------- tray icon

function Set-TrayText { $t = "$AppName - $MyName"; $script:Tray.Text = $t.Substring(0, [Math]::Min(63, $t.Length)) }

function Stop-Messenger {
    if (Test-InCall) { Stop-Call }
    Send-Udp (New-Packet 'bye') $script:Broadcasts
    $script:Tray.Visible = $false
    $script:Tray.Dispose()
    try { $Tcp.Stop(); $Udp.Close() } catch {}
    $script:App.Shutdown()
}

# ---------------------------------------------------------------- update notice
# Learns about newer versions from other PCs' announcements (works offline) and, once a day,
# from the project's latest GitHub release. Turn the GitHub check off with "UpdateCheck": false in config.json.

$script:NewerVersion = $null
$script:UpdateTask = $null
$script:NextUpdateCheck = (Get-Date).AddMinutes(2)

function Set-NewerVersion([string]$Ver, [string]$Where) {
    if (-not $Ver) { return }
    $v = ConvertTo-Version $Ver
    if ($v -le (ConvertTo-Version $AppVersion)) { return }
    if ($script:NewerVersion -and (ConvertTo-Version $script:NewerVersion) -ge $v) { return }
    $script:NewerVersion = "$($v.Major).$($v.Minor).$($v.Build)"
    $script:MiUpdate.Text = "Update now to v$($script:NewerVersion)"
    $script:MiUpdate.Visible = $true
    if ($script:SW) { $script:SW.MeName.Text = Get-MeText; $script:SW.UpdateBtn.Visibility = 'Visible' }
    $script:Tray.ShowBalloonTip(10000, $AppName, "A newer version (v$($script:NewerVersion)) is available$Where.`nOpen Office Messenger and click Update.", 'Info')
}

# ---- "Update now": fetch the signed new version (from an office PC that has it, else GitHub), then install it

function Get-UpdateFromPeer {
    $mine = ConvertTo-Version $AppVersion
    $peers = @($Peers.Values | Where-Object { $_.Caps -ge 2 -and $_.Ver -and (ConvertTo-Version $_.Ver) -gt $mine } |
               Sort-Object { ConvertTo-Version $_.Ver } -Descending)
    foreach ($pe in $peers) {
        $a = Send-OfficeRequest $pe.Ip (New-Packet2 'getupdate' $pe.Pc '') 10000
        if ($a.Count -ge 3 -and $a[0] -eq 'OK') {
            try { $bytes = [Convert]::FromBase64String($a[1]) } catch { continue }
            if (Test-Update $bytes $a[2]) { return @{ Bytes = $bytes; Sig = $a[2]; From = "$($pe.Name)'s PC" } }
        }
    }
    $null
}

function Get-UpdateFromGitHub {
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $wc = New-Object Net.WebClient; $wc.Headers.Add('User-Agent', "OfficeMessenger/$AppVersion")
        $api = 'https://api.github.com/repos/' + ($ProjectUrl -replace '^https://github\.com/', '') + '/releases/latest'
        $rel = $wc.DownloadString($api) | ConvertFrom-Json
        $asset = @($rel.assets) | Where-Object { $_.name -like '*.zip' } | Select-Object -First 1
        if (-not $asset) { return $null }
        $wc2 = New-Object Net.WebClient; $wc2.Headers.Add('User-Agent', "OfficeMessenger/$AppVersion")
        $zipBytes = $wc2.DownloadData($asset.browser_download_url)
        Add-Type -AssemblyName System.IO.Compression
        $zip = New-Object IO.Compression.ZipArchive((New-Object IO.MemoryStream(, $zipBytes)), [IO.Compression.ZipArchiveMode]::Read)
        $read = { param($suffix) $e = $zip.Entries | Where-Object { $_.FullName -like "*$suffix" } | Select-Object -First 1
                  if ($e) { $ms = New-Object IO.MemoryStream; $st = $e.Open(); $st.CopyTo($ms); $st.Close(); , $ms.ToArray() } }
        $bytes = & $read 'messenger/OfficeMessenger.ps1'
        $sigB  = & $read 'messenger/OfficeMessenger.ps1.sig'
        $zip.Dispose()
        if (-not $bytes -or -not $sigB) { return $null }
        $sig = [Text.Encoding]::ASCII.GetString($sigB).Trim()
        if (Test-Update $bytes $sig) { return @{ Bytes = $bytes; Sig = $sig; From = 'GitHub' } }
    } catch {}
    $null
}

# $true if this user can replace the program file (test copies); normally only administrators can
function Test-CanReplaceProgram {
    try { $fs = [IO.File]::Open($PSCommandPath, 'Open', 'ReadWrite', 'ReadWrite'); $fs.Close(); $true } catch { $false }
}

function Start-SelfUpdate {
    if (-not $script:NewerVersion) { return }
    $q = "Update Office Messenger from v$AppVersion to v$($script:NewerVersion)?`n`n" +
         "Windows will ask for permission. Your name, photo and messages are kept, and it takes a few seconds."
    if ([System.Windows.MessageBox]::Show($q, $AppName, 'YesNo', 'Question') -ne 'Yes') { return }
    if ($script:SW) { Set-Status 'Downloading the update...'; Update-Ui }
    $u = Get-UpdateFromPeer
    if (-not $u) { $u = Get-UpdateFromGitHub }
    if ($script:SW) { Set-Status '' }
    if (-not $u) {
        [void][System.Windows.MessageBox]::Show("The update couldn't be downloaded right now (no office PC or GitHub had a valid, signed copy).`n`n" +
            "Try again later, or ask your admin to run Update-Messenger.bat from the kit.", $AppName, 'OK', 'Warning')
        return
    }
    $dir = Join-Path $env:TEMP ("OfficeMessengerUpdate-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    [IO.File]::WriteAllBytes((Join-Path $dir 'OfficeMessenger.ps1'), $u.Bytes)
    [IO.File]::WriteAllText((Join-Path $dir 'OfficeMessenger.ps1.sig'), $u.Sig)
    Write-History "Updating to v$(Get-ScriptVersion $u.Bytes) (downloaded from $($u.From))"
    # the installed (current) program checks the signature again and installs it, as administrator
    $a = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$PSCommandPath`" -ApplyUpdate `"$dir`""
    if ($ConfigDir -ne "$env:ProgramData\OfficeMessenger" -or $Bind -ne 'Any') { $a += " -ConfigDir `"$ConfigDir`" -Port $Port -Bind $Bind$(if ($PcName) { " -PcName $PcName" })" }
    try {
        if (Test-CanReplaceProgram) { Start-Process "$PSHOME\powershell.exe" -ArgumentList $a -WindowStyle Hidden }
        else { Start-Process "$PSHOME\powershell.exe" -ArgumentList $a -Verb RunAs -WindowStyle Hidden }
    } catch {
        [void][System.Windows.MessageBox]::Show("The update was cancelled (Windows permission was not given).`nOffice Messenger keeps running the current version.", $AppName, 'OK', 'Information')
    }
}

# ---- photos: fetch the ones we don't have yet, one per tick

$script:PhotoTried = @{}   # fingerprint -> time of last attempt
function Receive-NextPhoto {
    $now = Get-Date
    $pe = $Peers.Values | Where-Object { $_.Pic -and $_.Caps -ge 2 -and -not (Test-PhotoCached $_.Pic) -and
                                         (-not $script:PhotoTried[$_.Pic] -or ($now - $script:PhotoTried[$_.Pic]).TotalMinutes -ge 5) } | Select-Object -First 1
    if (-not $pe) { return }
    $script:PhotoTried[$pe.Pic] = $now
    $a = Send-OfficeRequest $pe.Ip (New-Packet2 'getpic' $pe.Pc '') 4000
    if ($a.Count -ge 2 -and $a[0] -eq 'OK') {
        try {
            $bytes = [Convert]::FromBase64String($a[1])
            if ($bytes.Length -le 150KB -and (Get-PhotoHash $bytes) -eq $pe.Pic) {
                [IO.File]::WriteAllBytes((Join-Path $PhotoDir "$($pe.Pic).jpg"), $bytes)
                if ($script:SW) { Update-PeopleList }
            }
        } catch {}
    }
}

# ---- Away: PC locked, or no mouse/keyboard input for $AwayMinutes

Add-Type @'
using System; using System.Runtime.InteropServices;
public static class OmIdle {
    [StructLayout(LayoutKind.Sequential)] struct LASTINPUTINFO { public uint cbSize; public uint dwTime; }
    [DllImport("user32.dll")] static extern bool GetLastInputInfo(ref LASTINPUTINFO p);
    public static uint Seconds() { var i = new LASTINPUTINFO(); i.cbSize = (uint)Marshal.SizeOf(i); if (!GetLastInputInfo(ref i)) return 0; return ((uint)Environment.TickCount - i.dwTime) / 1000; }
}
'@
$MySession = [Diagnostics.Process]::GetCurrentProcess().SessionId
function Test-Away {
    if ($ForceAway) { return $true }
    $locked = @([Diagnostics.Process]::GetProcessesByName('LogonUI') | Where-Object { $_.SessionId -eq $MySession }).Count -gt 0
    $locked -or ([OmIdle]::Seconds() -ge $AwayMinutes * 60)
}
function Update-Away {
    $a = Test-Away
    if ($a -ne $script:IsAway) {
        $script:IsAway = $a
        Send-Udp (New-Packet 'hello' (Get-CapsText)) $script:Broadcasts   # tell everyone right away
    }
}

function Start-UpdateCheck {
    if (-not $UpdateCheck -or $script:UpdateTask) { return }
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $wc = New-Object Net.WebClient
        $wc.Headers.Add('User-Agent', "OfficeMessenger/$AppVersion")
        $api = 'https://api.github.com/repos/' + ($ProjectUrl -replace '^https://github\.com/', '') + '/releases/latest'
        $script:UpdateTask = $wc.DownloadStringTaskAsync($api)
    } catch {}
}

function Receive-UpdateCheck {
    $t = $script:UpdateTask
    if (-not $t -or -not $t.IsCompleted) { return }
    $script:UpdateTask = $null
    if ($t.Status -eq 'RanToCompletion') { try { Set-NewerVersion ($t.Result | ConvertFrom-Json).tag_name ' on GitHub' } catch {} }
}

$script:Tray = New-Object System.Windows.Forms.NotifyIcon
$script:Tray.Icon = $TrayIcon
Set-TrayText
$menu = New-Object System.Windows.Forms.ContextMenuStrip
$menu.Font = New-Object System.Drawing.Font('Segoe UI', 10)
$miVersion = $menu.Items.Add("$AppName v$AppVersion")
$miVersion.Enabled = $false
$script:MiUpdate = $menu.Items.Add('Update now', $null, { Start-SelfUpdate })
$script:MiUpdate.Font = New-Object System.Drawing.Font('Segoe UI', 10, [System.Drawing.FontStyle]::Bold)
$script:MiUpdate.ForeColor = [System.Drawing.Color]::FromArgb(22, 101, 52)
$script:MiUpdate.Visible = $false
[void]$menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
$miSend = $menu.Items.Add('Send a message', $null, { Show-SendWindow })
$miSend.Font = New-Object System.Drawing.Font('Segoe UI', 10, [System.Drawing.FontStyle]::Bold)
[void]$menu.Items.Add('Message history (last 24 hours)', $null, {
    Remove-OldHistory
    if (Test-Path -LiteralPath $LogFile) { Start-Process notepad.exe -ArgumentList "`"$LogFile`"" }
    else { [void][System.Windows.MessageBox]::Show('No messages yet.', $AppName) }
})
[void]$menu.Items.Add('My profile (name and photo)', $null, { Show-ProfileDialog })
[void]$menu.Items.Add('Add a PC to this office...', $null, { Show-AddPcDialog })
[void]$menu.Items.Add('Join another office...', $null, { Show-JoinDialog })
$script:MiDark = $menu.Items.Add('Dark mode', $null, { Switch-Theme })
$menu.Add_Opening({ Update-Theme; $script:MiDark.Checked = $script:Dark })
[void]$menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
[void]$menu.Items.Add('Exit Office Messenger', $null, { Stop-Messenger })
$script:Tray.ContextMenuStrip = $menu
$script:Tray.Add_MouseClick({ if ($_.Button -eq 'Left') { Show-SendWindow } })
$script:Tray.Visible = $true

# ---------------------------------------------------------------- main loop

$script:App = New-Object System.Windows.Application
$script:App.ShutdownMode = 'OnExplicitShutdown'
$script:App.Add_DispatcherUnhandledException({ $_.Handled = $true; Write-History "Error: $($_.Exception.Message)" })
[System.Windows.Forms.Application]::add_ThreadException({ Write-History "Error: $($_.Exception.Message)" })

$script:LastHello = Get-Date
$script:LastListUpdate = Get-Date
$script:LastAwayCheck = Get-Date
$script:LastHistoryClean = Get-Date
$timer = New-Object System.Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(250)
$timer.Add_Tick({
    try {
        Invoke-Poll
        if ($showEvent.WaitOne(0)) { Show-SendWindow }
        $now = Get-Date
        if ($script:RefreshAt -and $now -ge $script:RefreshAt) { $script:RefreshAt = $null; Update-PeopleList; Set-Status '' }
        if ($script:SW -and ($now - $script:LastListUpdate).TotalSeconds -ge 5) { $script:LastListUpdate = $now; Update-PeopleList }
        Receive-UpdateCheck
        Update-Reach
        Update-Call
        Update-JoinOffer
        if (($now - $script:LastAwayCheck).TotalSeconds -ge 5) { $script:LastAwayCheck = $now; Update-Away; Receive-NextPhoto }
        if (($now - $script:LastHistoryClean).TotalMinutes -ge 10) { $script:LastHistoryClean = $now; Remove-OldHistory }
        if ($now -ge $script:NextUpdateCheck) { $script:NextUpdateCheck = $now.AddHours(6); Start-UpdateCheck }
        if (($now - $script:LastHello).TotalSeconds -ge 60) {
            $script:LastHello = $now
            if (-not $script:Broadcasts.Count -or ($now - $script:BroadcastsAt).TotalMinutes -ge 5) { Update-Broadcasts }
            Send-Udp (New-Packet 'hello' (Get-CapsText)) $script:Broadcasts
            # nobody found (broadcasts may be blocked), or every 5 minutes: also ask each address directly
            if (-not $Peers.Count -or ($now - $script:LastSweep).TotalMinutes -ge 5) { Send-HelloQuery $true }
        }
    } catch { Write-History "Error: $($_.Exception.Message)" }
})

Remove-OldHistory   # also catches up after the PC was off
if ($TestOffer) { $script:JoinOffer = @{ Code = $TestOffer; Until = (Get-Date).AddMinutes(10); Tries = 0; Win = $null; Ui = $null } }
if ($TestJoin) {
    $script:TestJoinAt = (Get-Date).AddSeconds(4)
    $script:TestJoinTimer = New-Object System.Windows.Threading.DispatcherTimer
    $script:TestJoinTimer.Interval = [TimeSpan]::FromSeconds(2)
    $script:TestJoinTimer.Add_Tick({
        if ((Get-Date) -lt $script:TestJoinAt -or -not (Get-ForeignCount)) { return }
        $script:TestJoinTimer.Stop()
        $res = @{ State = 'none' }
        foreach ($ip in @($script:Foreign.Values | ForEach-Object { $_.Ip } | Select-Object -Unique)) { $res = Request-JoinKey $ip $TestJoin; if ($res.State -in 'ok', 'wrong') { break } }
        Write-History "TestJoin: $($res.State)"
        if ($res.State -eq 'ok') { [void](Install-OfficeKey $res.Key) }
    })
    $script:TestJoinTimer.Start()
}
Update-Broadcasts
Send-HelloQuery $true   # announce ourselves and ask who is online
$timer.Start()
if ($Show) { Show-SendWindow }

[void]$script:App.Run()
$mutex.ReleaseMutex()
