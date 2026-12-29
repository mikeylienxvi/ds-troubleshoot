# Alat diagnosa Desktop Service Transmedic. Hanya membaca: tidak mengubah setting, database, atau antrian printer.
param([ValidateSet('menu', 'cek', 'pantau')][string]$Mode = 'menu', [int]$Menit = 30, [int]$Port = 0)
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $here 'DsCore.ps1')
$out = Join-Path $here 'hasil'
if (-not (Test-Path $out)) { New-Item -ItemType Directory $out | Out-Null }
$script:LogFile = $null

function Say([string]$Text, [string]$Color = 'Gray') {
    Write-Host $Text -ForegroundColor $Color
    if ($script:LogFile) { Add-Content -Path $script:LogFile -Value $Text -Encoding UTF8 }
}
function Ok($t) { Say "[OK]      $t" 'Green' }
function Warn($t) { Say "[PERIKSA] $t" 'Yellow' }
function Bad($t) { Say "[MASALAH] $t" 'Red' }

function Measure-Tcp([string]$HostName, [int]$TcpPort, [int]$TimeoutMs = 3000) {
    $c = New-Object Net.Sockets.TcpClient
    $w = [Diagnostics.Stopwatch]::StartNew()
    try {
        $a = $c.BeginConnect($HostName, $TcpPort, $null, $null)
        if (-not $a.AsyncWaitHandle.WaitOne($TimeoutMs)) { return -1 }
        $c.EndConnect($a)
        return [int]$w.ElapsedMilliseconds
    } catch { return -1 } finally { $c.Close() }
}

function Get-DsProcess { @(Get-Process -Name DesktopService -ErrorAction SilentlyContinue) }

function Get-DsConnections($Procs) {
    if ($Procs.Count -eq 0) { return @() }
    @(ConvertFrom-Netstat (netstat -ano -p TCP) @($Procs | ForEach-Object { $_.Id }))
}

function Get-DsPort($Conns) {
    if ($Port -gt 0) { return $Port }
    $l = @($Conns | Where-Object { $_.RemotePort -eq 0 } | Select-Object -ExpandProperty LocalPort -Unique)
    if ($l.Count -gt 0) { return $l[0] }
    return 0
}

function Get-DsIniFiles($Procs) {
    $dirs = @('C:\')
    foreach ($p in $Procs) { try { $dirs += Split-Path -Parent $p.MainModule.FileName } catch { } }
    foreach ($d in 'C', 'D', 'E') { $dirs += "${d}:\ds_sendawar" }
    $dirs | Select-Object -Unique | ForEach-Object { Join-Path $_ 'Setting.ini' } |
        Where-Object { Test-Path $_ -ErrorAction SilentlyContinue }
}

function Initialize-Winspool {
    if ('DsSpool' -as [type]) { return }
    Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class DsSpool {
  [DllImport("winspool.drv", CharSet=CharSet.Unicode, SetLastError=true)]
  static extern bool OpenPrinter(string n, out IntPtr h, IntPtr d);
  [DllImport("winspool.drv")] static extern bool ClosePrinter(IntPtr h);
  [DllImport("winspool.drv", CharSet=CharSet.Unicode)]
  static extern int DocumentProperties(IntPtr w, IntPtr h, string n, IntPtr o, IntPtr i, int m);
  public static long Probe(string name) {
    var s = System.Diagnostics.Stopwatch.StartNew(); IntPtr h;
    if (!OpenPrinter(name, out h, IntPtr.Zero)) return -1;
    DocumentProperties(IntPtr.Zero, h, name, IntPtr.Zero, IntPtr.Zero, 0);
    ClosePrinter(h); return s.ElapsedMilliseconds;
  }
}
'@
}

function Invoke-Check {
    $script:LogFile = Join-Path $out ("cek-{0}-{1:yyyyMMdd-HHmmss}.txt" -f $env:COMPUTERNAME, (Get-Date))
    Say "=== CEK DESKTOP SERVICE  $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')  PC: $env:COMPUTERNAME ===" 'Cyan'

    Say "`n-- 1. Aplikasi DS"
    $procs = @(Get-DsProcess); $conns = @(Get-DsConnections $procs)
    if ($procs.Count -eq 0) { Bad 'DesktopService.exe tidak berjalan.' }
    elseif ($procs.Count -gt 1) { Bad "$($procs.Count) DesktopService berjalan bersamaan, bisa berebut port." }
    else { Ok ("DS berjalan, memori {0} MB" -f [int]($procs[0].WorkingSet64 / 1MB)) }
    if ($procs.Count -gt 0) {
        $dsPort = Get-DsPort $conns
        if ($dsPort) { Ok "DS mendengarkan di port $dsPort" } else { Bad 'DS berjalan tapi tidak membuka port.' }
    }

    Say "`n-- 2. Setting dan server"
    $printers = @{}; $hosts = @()
    foreach ($f in @(Get-DsIniFiles $procs)) {
        $ini = ConvertFrom-DsIni (Get-Content $f)
        Say "Berkas: $f  (server $($ini.DbHost):$($ini.DbPort))"
        $hosts += "$($ini.DbHost):$($ini.DbPort)"
        foreach ($k in $ini.Printers.Keys) { $printers[$ini.Printers[$k]] = $true }
        if ($ini.DbHost -and $ini.DbPort) {
            $w = [Diagnostics.Stopwatch]::StartNew()
            try { [void][Net.Dns]::GetHostAddresses($ini.DbHost) } catch { Bad "Nama $($ini.DbHost) tidak bisa ditemukan (DNS)." }
            if ($w.ElapsedMilliseconds -gt 500) { Warn "DNS lambat: $($w.ElapsedMilliseconds) ms" }
            $t = @(1..10 | ForEach-Object { Measure-Tcp $ini.DbHost $ini.DbPort 2000 })
            $good = @($t | Where-Object { $_ -ge 0 })
            if ($good.Count -eq 0) { Bad 'Server database tidak bisa dihubungi.' }
            else {
                $max = ($good | Measure-Object -Maximum).Maximum
                $msg = "Koneksi database: $($good.Count)/10 berhasil, paling lama $max ms"
                if ($good.Count -lt 10 -or $max -gt 200) { Bad $msg } else { Ok $msg }
            }
        }
    }
    if ($hosts.Count -eq 0) { Warn 'Setting.ini tidak ditemukan.' }
    if (@($hosts | Select-Object -Unique).Count -gt 1) { Warn 'Ada beberapa Setting.ini dengan server berbeda. Pastikan DS memakai yang benar.' }

    Say "`n-- 3. Printer"
    $sp = Get-Service Spooler -ErrorAction SilentlyContinue
    if ($sp -and $sp.Status -eq 'Running') { Ok 'Print Spooler berjalan' } else { Bad 'Print Spooler tidak berjalan.' }
    Initialize-Winspool
    $w = [Diagnostics.Stopwatch]::StartNew()
    $installed = @(Get-WmiObject Win32_Printer)
    if ($w.ElapsedMilliseconds -gt 5000) { Bad "Membaca daftar printer butuh $($w.ElapsedMilliseconds) ms" }
    $ports = @{}; Get-WmiObject Win32_TCPIPPrinterPort | ForEach-Object { $ports[$_.Name] = $_ }
    $jobs = @(Get-WmiObject Win32_PrintJob)
    foreach ($n in $printers.Keys) {
        if (-not ($installed | Where-Object { $_.Name -eq $n })) { Bad "Printer di Setting.ini tidak terpasang: $n" }
    }
    foreach ($p in $installed) {
        $tag = $p.Name; if ($p.Default) { $tag += ' (default)' }; if ($printers[$p.Name]) { $tag += ' (dipakai DS)' }
        $ms = [DsSpool]::Probe($p.Name)
        if ($ms -lt 0) { Bad "$tag tidak bisa dibuka" }
        elseif ($ms -gt 1000) { Bad "$tag butuh $ms ms untuk dibuka" }
        else { Ok "$tag terbuka dalam $ms ms" }
        if ($p.WorkOffline) { Warn "$tag berstatus offline" }
        $pp = $ports[$p.PortName]
        if ($pp -and $pp.HostAddress -and (Measure-Tcp $pp.HostAddress $pp.PortNumber 2000) -lt 0) {
            Bad "$tag tidak menjawab di jaringan ($($pp.HostAddress))"
        }
        $q = @($jobs | Where-Object { $_.Name -like "$($p.Name),*" })
        if ($q.Count -gt 0) { Warn "$tag punya $($q.Count) dokumen dalam antrian" }
    }
    Say "`nHasil disimpan: $script:LogFile" 'Cyan'
}

function Start-Probe([int]$DsPort) {
    $r = [Net.WebRequest]::Create("http://127.0.0.1:$DsPort/")
    $r.Proxy = $null; $r.KeepAlive = $false
    @{ Req = $r; Async = $r.BeginGetResponse($null, $null); Watch = [Diagnostics.Stopwatch]::StartNew(); At = Get-Date; Samples = @() }
}

function Complete-Probe($P) {
    # Balasan 404/500 tetap berarti DS menjawab.
    try { $P.Req.EndGetResponse($P.Async).Close(); return $true }
    catch {
        $e = $_.Exception; while ($e.InnerException -and -not ($e -is [Net.WebException])) { $e = $e.InnerException }
        if ($e -is [Net.WebException] -and $e.Response) { $e.Response.Close(); return $true }
        return $false
    }
}

function Invoke-Monitor([int]$Minutes) {
    $stamp = "{0}-{1:yyyyMMdd-HHmmss}" -f $env:COMPUTERNAME, (Get-Date)
    $script:LogFile = Join-Path $out "pantau-$stamp.txt"
    $csv = Join-Path $out "pantau-$stamp.csv"
    Set-Content $csv 'waktu,detik_macet,rata_cpu_persen,db_ms_maks,db_gagal,alamat_tak_menjawab,kesimpulan' -Encoding UTF8
    $procs = @(Get-DsProcess)
    $dbHost = $null; $dbPort = 0
    foreach ($f in @(Get-DsIniFiles $procs)) { $i = ConvertFrom-DsIni (Get-Content $f); if ($i.DbHost -and $i.DbPort) { $dbHost = $i.DbHost; $dbPort = $i.DbPort; break } }
    Say "=== MEMANTAU $Minutes menit. Bekerja dan cetaklah seperti biasa. Ctrl+C untuk berhenti. ===" 'Cyan'
    $end = (Get-Date).AddMinutes($Minutes)
    $probe = $null; $lastCpu = $null; $lastT = $null; $lastPid = 0; $verdicts = @(); $dead = $false; $next = Get-Date
    while ((Get-Date) -lt $end -or $probe) {
        $procs = @(Get-DsProcess)
        if ($procs.Count -eq 0) {
            if (-not $dead) { Bad "$(Get-Date -Format HH:mm:ss) DS tidak berjalan"; $dead = $true }
            if ($probe) { $probe.Req.Abort(); $probe = $null }
            Start-Sleep -Seconds 1; continue
        }
        if ($dead) { Ok "$(Get-Date -Format HH:mm:ss) DS berjalan lagi"; $dead = $false }
        $p = $procs[0]; $now = Get-Date; $cpuNow = $p.TotalProcessorTime.TotalMilliseconds; $pct = 0
        if ($lastPid -eq $p.Id -and $lastT) { $pct = 100 * ($cpuNow - $lastCpu) / [Math]::Max(1, ($now - $lastT).TotalMilliseconds) }
        $lastPid = $p.Id; $lastCpu = $cpuNow; $lastT = $now

        if (-not $probe -and $now -lt $end -and $now -ge $next) {
            $dsPort = Get-DsPort (Get-DsConnections $procs)
            if ($dsPort) { $probe = Start-Probe $dsPort; [void]$probe.Async.AsyncWaitHandle.WaitOne(1000) }
        }
        if ($probe -and -not $probe.Async.IsCompleted) {
            $syn = @(Get-DsConnections $procs | Where-Object { $_.State -eq 'SYN_SENT' } | ForEach-Object { "$($_.RemoteHost):$($_.RemotePort)" }) -join ' '
            $db = $null; if ($dbHost) { $db = Measure-Tcp $dbHost $dbPort 1000 }
            $probe.Samples += New-Object PSObject -Property @{ CpuPct = $pct; SynSent = $syn; DbMs = $db }
        }
        # Macet total: hentikan pengukuran setelah 3 menit, tetap dicatat sebagai kejadian.
        if ($probe -and -not $probe.Async.IsCompleted -and $probe.Watch.Elapsed.TotalSeconds -ge 180) { $probe.Req.Abort(); [void]$probe.Async.AsyncWaitHandle.WaitOne(5000) }
        if ($probe -and $probe.Async.IsCompleted) {
            $sec = [Math]::Round($probe.Watch.Elapsed.TotalSeconds, 1)
            $answered = Complete-Probe $probe
            if ($sec -ge 2) {
                $s = @($probe.Samples); $v = Get-Verdict $s; $verdicts += $v
                $avg = [int]($s | Measure-Object CpuPct -Average).Average
                $max = ($s | Measure-Object DbMs -Maximum).Maximum
                $fail = @($s | Where-Object { $_.DbMs -lt 0 -and $null -ne $_.DbMs }).Count
                $addr = @($s | Where-Object { $_.SynSent } | ForEach-Object { $_.SynSent } | Select-Object -Unique) -join ' '
                Add-Content $csv ("{0:yyyy-MM-dd HH:mm:ss},{1},{2},{3},{4},{5},{6}" -f $probe.At, ([string]$sec).Replace(',', '.'), $avg, $max, $fail, $addr, $v)
                Bad "$($probe.At.ToString('HH:mm:ss')) DS macet $sec detik -> $v"
            } elseif (-not $answered) { Warn "$($now.ToString('HH:mm:ss')) DS menolak sambungan" }
            $probe = $null; $next = (Get-Date).AddSeconds(3)
        }
        Start-Sleep -Milliseconds 500
    }
    Say "`n=== RINGKASAN: $($verdicts.Count) kali macet ===" 'Cyan'
    $verdicts | Group-Object | Sort-Object Count -Descending | ForEach-Object { Say "$($_.Count)x $($_.Name): $(Get-VerdictText $_.Name)" 'Yellow' }
    Say "Rincian: $csv" 'Cyan'
}

switch ($Mode) {
    'cek' { Invoke-Check }
    'pantau' { Invoke-Monitor $Menit }
    default {
        while ($true) {
            Write-Host "`n1. Cek sekarang (sekitar 1 menit)`n2. Pantau saat bekerja ($Menit menit)`n0. Keluar"
            switch (Read-Host 'Pilih') { '1' { Invoke-Check } '2' { Invoke-Monitor $Menit } '0' { exit } }
        }
    }
}
