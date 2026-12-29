. (Join-Path $PSScriptRoot '../DsCore.ps1')
$script:fail = 0
function Eq($name, $got, $want) { if ("$got" -eq "$want") { "ok   $name" } else { "FAIL $name : '$got' != '$want'"; $script:fail++ } }
$i = ConvertFrom-DsIni @('[Printer]','Kwitansi=EPSON LX~','Billing=~','[Koneksi]','a=10.0.0.5~','b=5432~','c=u~','d=RAHASIA~','f=http://x/y~','[Caller]','a=salah~')
Eq 'host' $i.DbHost '10.0.0.5'; Eq 'port' $i.DbPort 5432; Eq 'url' $i.ServiceUrl 'http://x/y'
Eq 'printer' $i.Printers['Kwitansi'] 'EPSON LX'; Eq 'printer kosong dilewati' $i.Printers.Count 1
Eq 'password tidak terbaca' (($i | ConvertTo-Json) -match 'RAHASIA') $false
$n = @(ConvertFrom-Netstat @('  TCP    0.0.0.0:1237   0.0.0.0:0   LISTENING   77','  TCP    10.0.0.2:5001   10.0.0.5:5432   SYN_SENT   77','  TCP    [::]:80   [::]:0   LISTENING   77','  TCP    1.1.1.1:5   2.2.2.2:6   ESTABLISHED   99','Proto Local') @(77))
Eq 'netstat jumlah' $n.Count 3; Eq 'listen' $n[0].LocalPort 1237; Eq 'syn' $n[1].State 'SYN_SENT'; Eq 'remote' $n[1].RemoteHost '10.0.0.5'
function S($c,$s,$d) { [pscustomobject]@{ CpuPct=$c; SynSent=$s; DbMs=$d } }
Eq 'putus' (Get-Verdict @((S 0 'a:1' 1),(S 0 '' 1))) 'JARINGAN_PUTUS'
Eq 'lambat' (Get-Verdict @((S 0 '' -1),(S 0 '' 1))) 'JARINGAN_LAMBAT'
Eq 'berat' (Get-Verdict @((S 95 '' 1),(S 90 '' 1))) 'PROSES_BERAT'
Eq 'menunggu' (Get-Verdict @((S 1 '' 1),(S 0 '' $null))) 'MENUNGGU'
Eq 'kosong' (Get-Verdict @()) 'TIDAK_ADA_DATA'
exit $script:fail
