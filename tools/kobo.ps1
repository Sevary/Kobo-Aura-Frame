# Remote control of the Kobo Aura over Wi-Fi: telnet (shell, as root, no password) plus nc for binary transfers.
#
#   kobo.ps1 run "<command>"                  run a shell command, print its output
#   kobo.ps1 deploy [-Frames]                 copy .adds/landscape (without frames unless -Frames) and .adds/nm/landscape.ini
#   kobo.ps1 log [-Lines 40]                  tail /mnt/onboard/.adds/landscape/log.txt
#   kobo.ps1 start [log] [MAX_FRAMES]         start the viewer detached (default: with log)
#   kobo.ps1 stop                             ask the viewer to exit (run.sh stop)
#   kobo.ps1 shot [-Out file.png]             screenshot of the framebuffer
#   kobo.ps1 tap X Y [-Rot CW]                tap at screen pixel X,Y (in the given rotation: UR, CW, UD, CCW)
#   kobo.ps1 key power|light                  press the power or light button
#   kobo.ps1 ping                             check that the Kobo answers on port 23
#
# The Kobo's address: -Kobo, or $env:KOBO_IP, default 192.0.2.1.
# Needs the Kobo's telnet and nc (BusyBox) and tar.exe on the PC (Windows 10+).

param(
    [Parameter(Position = 0)][string]$Cmd = 'help',
    [Parameter(Position = 1, ValueFromRemainingArguments = $true)][string[]]$Rest,
    [string]$Kobo = $(if ($env:KOBO_IP) { $env:KOBO_IP } else { '192.0.2.1' }),
    [switch]$Frames,
    [int]$Lines = 40,
    [string]$Out = '',
    [string]$Rot = 'CW'
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$Remote = '/mnt/onboard/.adds'
$Latin1 = [Text.Encoding]::GetEncoding(28591)

function Read-Until($stream, [string]$pattern, [int]$timeoutMs) {
    $buf = New-Object byte[] 16384
    $sb = New-Object Text.StringBuilder
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.ElapsedMilliseconds -lt $timeoutMs) {
        if ($stream.DataAvailable) {
            $n = $stream.Read($buf, 0, $buf.Length)
            [void]$sb.Append($Latin1.GetString($buf, 0, $n))
            if ($sb.ToString() -match $pattern) { return $sb.ToString() }
        } else { Start-Sleep -Milliseconds 50 }
    }
    return $sb.ToString()
}

# Runs one command line in a root shell; returns @{ Text; Exit }.
function Invoke-Kobo([string]$command, [int]$timeoutMs = 20000) {
    $client = New-Object Net.Sockets.TcpClient
    $client.Connect($Kobo, 23)
    $s = $client.GetStream()
    try {
        [void](Read-Until $s 'login: ' 5000)
        $b = $Latin1.GetBytes("root`r`n"); $s.Write($b, 0, $b.Length)
        [void](Read-Until $s '# $' 5000)
        $b = $Latin1.GetBytes("$command; echo `"@@END@@`$?`"`r`n"); $s.Write($b, 0, $b.Length)
        $raw = Read-Until $s '@@END@@\d+' $timeoutMs
        $b = $Latin1.GetBytes("exit`r`n"); try { $s.Write($b, 0, $b.Length) } catch {}
    } finally { $client.Close() }
    $exit = if ($raw -match '@@END@@(\d+)') { [int]$Matches[1] } else { -1 }
    $text = $raw -replace '\x1b\[[0-9;]*m', '' -replace '\r', ''
    $lines = $text -split "`n"
    # drop the echoed command line (first line) and the marker line
    $keep = $lines | Select-Object -Skip 1 | Where-Object { $_ -notmatch '@@END@@|^\[root@kobo [^\]]*\]# *$' }
    @{ Text = ($keep -join "`n").TrimEnd(); Exit = $exit }
}

function Send-File([string]$file, [string]$receiver) {
    # Starts "nc -l ... | receiver" on the Kobo, then connects from here and streams the file.
    $port = 9000
    $r = Invoke-Kobo "(nc -l -p $port | $receiver; echo done > /tmp/kobo-rx) > /tmp/kobo-rx.log 2>&1 < /dev/null & rm -f /tmp/kobo-rx; sleep 1"
    $c = New-Object Net.Sockets.TcpClient
    $c.Connect($Kobo, $port)
    $ns = $c.GetStream()
    $fs = [IO.File]::OpenRead($file)
    try { $fs.CopyTo($ns); $ns.Flush() } finally { $fs.Close(); $c.Close() }
    for ($i = 0; $i -lt 30; $i++) {
        $x = Invoke-Kobo 'cat /tmp/kobo-rx 2>/dev/null'
        if ($x.Text -match 'done') { break }
        Start-Sleep -Milliseconds 500
    }
    $log = (Invoke-Kobo 'cat /tmp/kobo-rx.log').Text
    if ($log) { Write-Host $log }
}

function Get-FromKobo([string]$sourceCmd, [string]$dest, [int]$count) {
    # "nc -l" on the Kobo sends the output of $sourceCmd to the first connection.
    $port = 9001
    [void](Invoke-Kobo "($sourceCmd | nc -l -p $port) > /dev/null 2>&1 < /dev/null & sleep 1")
    $c = New-Object Net.Sockets.TcpClient
    $c.Connect($Kobo, $port)
    $fs = [IO.File]::Create($dest)
    try { $c.GetStream().CopyTo($fs) } finally { $fs.Close(); $c.Close() }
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
            if (-not $Frames) { $args += @('--exclude', 'landscape/frames') }
            $args += @('landscape', 'nm/landscape.ini')
            & "$env:SystemRoot\System32\tar.exe" @args
            if ($LASTEXITCODE) { throw 'tar failed' }
        } finally { Pop-Location }
        Write-Host ("deploying {0:N0} KB" -f ((Get-Item $tar).Length / 1KB))
        Send-File $tar "tar xf - -C $Remote"
        [void](Invoke-Kobo "chmod +x $Remote/landscape/*.sh $Remote/landscape/bin/* 2>/dev/null; sync")
        Remove-Item $tar
        Write-Host 'done'
    }
    'log' { (Invoke-Kobo "tail -n $Lines $Remote/landscape/log.txt").Text }
    'start' {
        $a = if ($Rest) { $Rest -join ' ' } else { 'log' }
        $r = Invoke-Kobo "nohup /bin/sh $Remote/landscape/run.sh $a > /dev/null 2>&1 < /dev/null &"
        'started: run.sh ' + $a
    }
    'stop' { [void](Invoke-Kobo "/bin/sh $Remote/landscape/run.sh stop"); 'stop requested' }
    'shot' {
        if (-not $Out) { $Out = Join-Path $Root ('shot-{0}.png' -f (Get-Date -Format 'HHmmss')) }
        $g = (Invoke-Kobo 'cat /sys/class/graphics/fb0/bits_per_pixel /sys/class/graphics/fb0/virtual_size /sys/class/graphics/fb0/stride').Text -split "`n"
        $bpp = [int]$g[0]
        $w, $h = ($g[1] -split ',') | ForEach-Object { [int]$_ }
        $stride = [int]$g[2]
        $raw = Join-Path $env:TEMP 'kobo-fb.raw'
        Get-FromKobo "dd if=/dev/fb0 bs=$stride count=$h 2>/dev/null" $raw $h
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
    'tap' {
        $fx = [int]$Rest[0]; $fy = [int]$Rest[1]
        $W = 758; $H = 1024    # native size, as in config.sh; inverse of input.sh map_touch with swap + mirror x
        switch ($Rot.ToUpper()) {
            'CW' { $rx = $fx; $ry = $fy }
            'UR' { $rx = $fy; $ry = $W - 1 - $fx }
            'CCW' { $rx = $H - 1 - $fx; $ry = $W - 1 - $fy }
            'UD' { $rx = $H - 1 - $fy; $ry = $fx }
            default { throw "unknown rotation $Rot" }
        }
        # ABS_MT_POSITION_X/Y (53/54), ABS_MT_TOUCH_MAJOR (48), SYN; then lift (TOUCH_MAJOR 0), SYN. event1 = elan-touch.
        Send-Events '/dev/input/event1' @(
            @(3, 53, $rx), @(3, 54, $ry), @(3, 48, 10), @(0, 0, 0),
            @(3, 48, 0), @(0, 0, 0))
        "tap at $fx,$fy ($Rot) = raw $rx,$ry"
    }
    'key' {
        $code = switch ($Rest[0]) { 'power' { 116 } 'light' { 90 } default { throw 'key power|light' } }
        Send-Events '/dev/input/event0' @(@(1, $code, 1), @(0, 0, 0), @(1, $code, 0), @(0, 0, 0))
        "key $($Rest[0]) sent"
    }
    default { Get-Content $PSCommandPath -TotalCount 14 | Select-Object -Skip 1 | ForEach-Object { $_ -replace '^# ?', '' } }
}
