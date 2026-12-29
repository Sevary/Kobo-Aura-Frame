# Remote control of the Kobo Aura over Wi-Fi with SSH (key only; port 2222 from .adds/nm/ssh.ini: tap "SSH on" in NickelMenu after each reboot).
#
#   kobo.ps1 run "<command>"                  run a shell command, print its output
#   kobo.ps1 deploy [-Frames]                 copy .adds/<App> (without frames unless -Frames, never log.txt or
#                                             settings.ini, so the settings made on the Kobo stay) and .adds/nm/<App>.ini
#   kobo.ps1 log [-Lines 40]                  tail /mnt/onboard/.adds/<App>/log.txt
#   kobo.ps1 start [log] [MAX_FRAMES]         start the viewer detached (default: with log)
#   kobo.ps1 stop                             ask the viewer to exit (run.sh stop)
#   kobo.ps1 shot [-Out file.png]             screenshot of the framebuffer
#   kobo.ps1 tap X Y [-Rot CW]                tap at screen pixel X,Y (in the given rotation: UR, CW, UD, CCW)
#   kobo.ps1 hold X Y SECONDS [-Rot CW]       touch at X,Y, keep the finger there for SECONDS, then lift
#   kobo.ps1 key power|light [MS]             press the power or light button (held about MS milliseconds)
#   kobo.ps1 ping                             check that the Kobo answers on port 23
#
# -App picks the app for deploy, log, start and stop: landscape (default) or ShanShui.
# The Kobo's address: -Kobo, or $env:KOBO_IP, or the last one found. Its DHCP address changes after every viewer run
# (Nickel restarts Wi-Fi), so if nothing answers on port 2222 the local /24 networks are scanned for it.
# Needs ssh.exe and tar.exe on the PC (Windows 10+) and the key ~/.ssh/kobo_rsa (or -Key).

param(
    [Parameter(Position = 0)][string]$Cmd = 'help',
    [Parameter(Position = 1, ValueFromRemainingArguments = $true)][string[]]$Rest,
    [string]$Kobo = $env:KOBO_IP,
    [switch]$Frames,
    [int]$Lines = 40,
    [string]$Out = '',
    [string]$Rot = 'CW',
    [ValidateSet('landscape', 'ShanShui')][string]$App = 'landscape',
    [int]$Port = 2222,
    [string]$Key = (Join-Path $HOME '.ssh\kobo_rsa')
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$Remote = '/mnt/onboard/.adds'

$IpCache = Join-Path $env:TEMP 'kobo-ip.txt'

function Test-Port([string]$ip, [int]$port, [int]$ms = 1500) {
    $c = New-Object Net.Sockets.TcpClient
    try { $t = $c.ConnectAsync($ip, $port); return ($t.Wait($ms) -and $c.Connected) } catch { return $false } finally { $c.Close() }
}

# Sets $script:Kobo to an address that answers on $Port, scanning the PC's /24 networks if the known one doesn't.
function Find-Kobo {
    if (-not $script:Kobo -and (Test-Path $IpCache)) { $script:Kobo = (Get-Content $IpCache -Raw).Trim() }
    if ($script:Kobo -and (Test-Port $script:Kobo $Port)) { return }
    $nets = Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -notmatch '^(127|169\.254)\.' -and $_.PrefixLength -ge 16 } |
        ForEach-Object { ($_.IPAddress -split '\.')[0..2] -join '.' } | Select-Object -Unique
    foreach ($net in $nets) {
        $jobs = 1..254 | ForEach-Object { $c = New-Object Net.Sockets.TcpClient; [pscustomobject]@{ ip = "$net.$_"; c = $c; t = $c.ConnectAsync("$net.$_", $Port) } }
        Start-Sleep -Seconds 3
        $hit = $jobs | Where-Object { $_.t.Status -eq 'RanToCompletion' -and $_.c.Connected } | Select-Object -First 1
        $jobs | ForEach-Object { $_.c.Close() }
        if ($hit) { $script:Kobo = $hit.ip; Set-Content $IpCache $hit.ip; Write-Host "Kobo found at $($hit.ip)"; return }
    }
    throw "No Kobo found on port $Port. Is Wi-Fi on and 'SSH on' tapped in NickelMenu?"
}
Find-Kobo
$Ssh = @('-i', $Key, '-p', "$Port", '-o', 'BatchMode=yes', '-o', 'StrictHostKeyChecking=accept-new', '-o', 'ConnectTimeout=10', "root@$Kobo")

# Runs one command line in a root shell; returns @{ Text; Exit }.
function Invoke-Kobo([string]$command, [int]$timeoutMs = 20000) {
    $out = & ssh.exe @Ssh $command 2>&1
    @{ Text = (($out | ForEach-Object { "$_" }) -join "`n").TrimEnd(); Exit = $LASTEXITCODE }
}

# Streams a local file into the stdin of a command on the Kobo (binary safe, through cmd.exe).
function Send-File([string]$file, [string]$receiver) {
    $q = ($Ssh | ForEach-Object { '"' + $_ + '"' }) -join ' '
    cmd.exe /c "ssh.exe $q `"$receiver`" < `"$file`""
    if ($LASTEXITCODE) { throw "transfer failed ($LASTEXITCODE)" }
}

# Saves the stdout of a command on the Kobo to a local file.
function Get-FromKobo([string]$sourceCmd, [string]$dest) {
    $q = ($Ssh | ForEach-Object { '"' + $_ + '"' }) -join ' '
    cmd.exe /c "ssh.exe $q `"$sourceCmd`" > `"$dest`""
    if ($LASTEXITCODE) { throw "download failed ($LASTEXITCODE)" }
}

function Format-Event([int]$type, [int]$code, [int]$value) {
    # 32-bit ARM input_event: sec, usec (8 zero bytes), type, code, value; as printf octal escapes.
    $bytes = @(0, 0, 0, 0, 0, 0, 0, 0) + [BitConverter]::GetBytes([uint16]$type) + [BitConverter]::GetBytes([uint16]$code) + [BitConverter]::GetBytes([int32]$value)
    ($bytes | ForEach-Object { '\{0}' -f [Convert]::ToString($_, 8).PadLeft(3, '0') }) -join ''
}

function Send-Events([string]$device, $events) {
    $fmt = ($events | ForEach-Object { Format-Event $_[0] $_[1] $_[2] }) -join ''
    [void](Invoke-Kobo "printf '$fmt' > $device")
}

switch ($Cmd) {
    'ping' {
        $r = Invoke-Kobo 'uname -n; cat /sys/class/power_supply/mc13892_bat/capacity /sys/class/power_supply/mc13892_bat/status; pidof nickel run.sh'
        $r.Text
    }
    'run' {
        $r = Invoke-Kobo ($Rest -join ' ') 120000
        $r.Text
        exit $r.Exit
    }
    'deploy' {
        $tar = Join-Path $env:TEMP 'kobo-deploy.tar'
        Push-Location (Join-Path $Root '.adds')
        try {
            $args = @('-cf', $tar)
            if (-not $Frames) { $args += @('--exclude', "$App/frames") }
            $args += @('--exclude', "$App/log.txt", '--exclude', "$App/settings.ini", $App, "nm/$App.ini")
            & "$env:SystemRoot\System32\tar.exe" @args
            if ($LASTEXITCODE) { throw 'tar failed' }
        } finally { Pop-Location }
        Write-Host ("deploying $App, {0:N0} KB" -f ((Get-Item $tar).Length / 1KB))
        Send-File $tar "tar xf - -C $Remote"
        [void](Invoke-Kobo "chmod +x $Remote/$App/*.sh $Remote/$App/bin/* 2>/dev/null; sync")
        Remove-Item $tar
        Write-Host 'done'
    }
    'log' { (Invoke-Kobo "tail -n $Lines $Remote/$App/log.txt").Text }
    'start' {
        $a = if ($Rest) { $Rest -join ' ' } else { 'log' }
        $r = Invoke-Kobo "nohup /bin/sh $Remote/$App/run.sh $a > /dev/null 2>&1 < /dev/null &"
        "started: $App/run.sh $a"
    }
    'stop' { [void](Invoke-Kobo "/bin/sh $Remote/$App/run.sh stop"); 'stop requested' }
    'shot' {
        if (-not $Out) { $Out = Join-Path $Root ('shot-{0}.png' -f (Get-Date -Format 'HHmmss')) }
        $g = (Invoke-Kobo 'cat /sys/class/graphics/fb0/bits_per_pixel /sys/class/graphics/fb0/virtual_size /sys/class/graphics/fb0/stride').Text -split "`n"
        $bpp = [int]$g[0]
        $w, $h = ($g[1] -split ',') | ForEach-Object { [int]$_ }
        $stride = [int]$g[2]
        $raw = Join-Path $env:TEMP 'kobo-fb.raw'
        Get-FromKobo "dd if=/dev/fb0 bs=$stride count=$h 2>/dev/null" $raw
        $data = [IO.File]::ReadAllBytes($raw)
        Add-Type -AssemblyName System.Drawing
        $bmp = New-Object Drawing.Bitmap $w, $h, ([Drawing.Imaging.PixelFormat]::Format24bppRgb)
        $bd = $bmp.LockBits((New-Object Drawing.Rectangle 0, 0, $w, $h), 'WriteOnly', $bmp.PixelFormat)
        $px = New-Object byte[] ($bd.Stride * $h)
        $bytesPer = [int]($bpp / 8)
        for ($y = 0; $y -lt $h; $y++) {
            $si = $y * $stride; $di = $y * $bd.Stride
            for ($x = 0; $x -lt $w; $x++) {
                if ($bytesPer -eq 4) { $b = $data[$si + 4 * $x]; $gg = $data[$si + 4 * $x + 1]; $r = $data[$si + 4 * $x + 2] }
                elseif ($bytesPer -eq 2) { $v = $data[$si + 2 * $x] + 256 * $data[$si + 2 * $x + 1]; $r = (($v -shr 11) * 255) / 31; $gg = ((($v -shr 5) -band 63) * 255) / 63; $b = (($v -band 31) * 255) / 31 }
                else { $b = $data[$si + $x]; $gg = $b; $r = $b }
                $px[$di + 3 * $x] = $b; $px[$di + 3 * $x + 1] = $gg; $px[$di + 3 * $x + 2] = $r
            }
        }
        [Runtime.InteropServices.Marshal]::Copy($px, 0, $bd.Scan0, $px.Length)
        $bmp.UnlockBits($bd)
        $bmp.Save($Out, [Drawing.Imaging.ImageFormat]::Png)
        $bmp.Dispose(); Remove-Item $raw
        "{0} ({1}x{2}, {3} bpp)" -f $Out, $w, $h, $bpp
    }
    { $_ -in 'tap', 'hold' } {
        $fx = [int]$Rest[0]; $fy = [int]$Rest[1]
        $ms = if ($Cmd -eq 'hold') { [int]([double]$Rest[2] * 1000) } else { 100 }
        $W = 758; $H = 1024    # native size, as in config.sh; inverse of input.sh map_touch with swap + mirror x
        switch ($Rot.ToUpper()) {
            'CW' { $rx = $fx; $ry = $fy }
            'UR' { $rx = $fy; $ry = $W - 1 - $fx }
            'CCW' { $rx = $H - 1 - $fx; $ry = $W - 1 - $fy }
            'UD' { $rx = $H - 1 - $fy; $ry = $fx }
            default { throw "unknown rotation $Rot" }
        }
        # ABS_MT_POSITION_X/Y (53/54), ABS_MT_TOUCH_MAJOR (48), SYN; then lift (TOUCH_MAJOR 0), SYN. event1 = elan-touch.
        # Each contact ends with SYN_MT_REPORT (0, 2) as the Aura's driver does. Down and lift are two writes, 100 ms apart
        # for a tap, SECONDS apart for a hold.
        Send-Events '/dev/input/event1' @(@(3, 53, $rx), @(3, 54, $ry), @(3, 48, 10), @(0, 2, 0), @(0, 0, 0))
        Start-Sleep -Milliseconds $ms
        Send-Events '/dev/input/event1' @(@(3, 53, $rx), @(3, 54, $ry), @(3, 48, 0), @(0, 2, 0), @(0, 0, 0))
        "$Cmd at $fx,$fy ($Rot) = raw $rx,$ry, $ms ms"
    }
    'key' {
        $code = switch ($Rest[0]) { 'power' { 116 } 'light' { 90 } default { throw 'key power|light' } }
        if ($Rest.Count -gt 1) {
            # held for about MS (plus the SSH round trip): press, wait, release
            Send-Events '/dev/input/event0' @(@(1, $code, 1), @(0, 0, 0))
            Start-Sleep -Milliseconds ([int]$Rest[1])
            Send-Events '/dev/input/event0' @(@(1, $code, 0), @(0, 0, 0))
        } else {
            Send-Events '/dev/input/event0' @(@(1, $code, 1), @(0, 0, 0), @(1, $code, 0), @(0, 0, 0))
        }
        "key $($Rest[0]) sent"
    }
    default { Get-Content $PSCommandPath -TotalCount 15 | Select-Object -Skip 1 | ForEach-Object { $_ -replace '^# ?', '' } }
}
