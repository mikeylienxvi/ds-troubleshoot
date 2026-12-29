# Fungsi murni (tanpa akses Windows) supaya bisa diuji otomatis.

function ConvertFrom-DsIni([string[]]$Lines) {
    # Setting.ini memakai "kunci=nilai~". Password (d) dan user (c) sengaja tidak pernah dibaca.
    $r = @{ DbHost = $null; DbPort = 0; ServiceUrl = $null; Printers = @{} }
    $section = ''
    foreach ($line in $Lines) {
        $t = $line.Trim()
        if ($t -match '^\[(.+)\]$') { $section = $matches[1].ToLower(); continue }
        if ($t -notmatch '^([^=]+)=(.*)$') { continue }
        $k = $matches[1].Trim(); $v = $matches[2].Trim().TrimEnd('~').Trim()
        if ($section -eq 'koneksi') {
            if ($k -eq 'a') { $r.DbHost = $v }
            elseif ($k -eq 'b') { $n = 0; if ([int]::TryParse($v, [ref]$n)) { $r.DbPort = $n } }
            elseif ($k -eq 'f') { $r.ServiceUrl = $v }
        } elseif ($section -eq 'printer' -and $v) { $r.Printers[$k] = $v }
    }
    return $r
}

function ConvertFrom-Netstat([string[]]$Lines, [int[]]$ProcessIds) {
    foreach ($line in $Lines) {
        if ($line -match '^\s*TCP\s+(\S+):(\d+)\s+(\S+):(\d+)\s+(\S+)\s+(\d+)\s*$') {
            if ($ProcessIds -contains [int]$matches[6]) {
                New-Object PSObject -Property @{
                    LocalPort = [int]$matches[2]; RemoteHost = $matches[3]
                    RemotePort = [int]$matches[4]; State = $matches[5]; ProcessId = [int]$matches[6]
                }
            }
        }
    }
}

function Get-Verdict($Samples) {
    # Sample: CpuPct (persen dari 1 core), SynSent (alamat atau ''), DbMs (-1 = gagal, $null = tidak diukur)
    $s = @($Samples)
    if ($s.Count -eq 0) { return 'TIDAK_ADA_DATA' }
    $syn = @($s | Where-Object { $_.SynSent })
    if ($syn.Count / $s.Count -ge 0.3) { return 'JARINGAN_PUTUS' }
    $db = @($s | Where-Object { $null -ne $_.DbMs })
    $bad = @($db | Where-Object { $_.DbMs -lt 0 -or $_.DbMs -gt 200 })
    if ($db.Count -gt 0 -and $bad.Count / $db.Count -ge 0.3) { return 'JARINGAN_LAMBAT' }
    $cpu = ($s | Measure-Object -Property CpuPct -Average).Average
    if ($cpu -ge 50) { return 'PROSES_BERAT' }
    return 'MENUNGGU'
}

function Get-VerdictText([string]$Code) {
    switch ($Code) {
        'JARINGAN_PUTUS'  { 'DS mencoba menyambung ke alamat yang tidak menjawab. Cek IP/port server, firewall, VPN.' }
        'JARINGAN_LAMBAT' { 'Sambungan ke server database lambat/gagal saat macet. Cek kabel, WiFi, switch, server.' }
        'PROSES_BERAT'    { 'DS sibuk memproses di PC ini (CPU tinggi). Kemungkinan laporan besar / render Crystal Reports.' }
        'MENUNGGU'        { 'DS diam menunggu pihak lain: query database lambat ATAU printer. Cek waktu printer di menu 1 dan query di README.' }
        default           { 'Data tidak cukup.' }
    }
}
