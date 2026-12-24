# 理财收益日历：Windows 端本地服务。只监听本机，做两件事：读写 data 文件夹里的账本；向招行和中债的公开网页查产品、净值和收益率。
$ErrorActionPreference = 'Stop'
$CMB = 'https://mobile.cmbchina.com/IEntrustFinance'
$BOND = 'https://yield.chinabond.com.cn/cbweb-pbc-web/pbc/historyQuery'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
[Net.ServicePointManager]::Expect100Continue = $false
$app = $PSScriptRoot
$dir = Join-Path (Split-Path -Parent $app) 'data'
$utf8 = New-Object Text.UTF8Encoding($false)
$latin = [Text.Encoding]::GetEncoding(28591)
$okName = '^(products|navs|meta|market)__[A-Za-z0-9_.\-]{1,60}$'

function Stop-Here($m) { Write-Host ''; Write-Host "  $m"; Write-Host ''; Read-Host '  按回车键关闭' | Out-Null; exit 1 }
try { [void][IO.Directory]::CreateDirectory($dir); $t = Join-Path $dir 'test.tmp'; [IO.File]::WriteAllText($t, 'x'); [IO.File]::Delete($t) }
catch { Stop-Here "没有权限在这个文件夹里保存账本：$dir" }

$srv = $null; $port = 0
foreach ($p in 8377..8396) {
  try { $s = New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback, $p); $s.ExclusiveAddressUse = $true; $s.Start(); $srv = $s; $port = $p; break } catch { }
}
if (-not $srv) { Stop-Here '启动失败：8377 到 8396 端口都被占用。' }
Write-Host ''
Write-Host "  理财收益日历已启动：http://127.0.0.1:$port"
Write-Host '  使用时请不要关闭这个窗口，关掉就是退出。'
Write-Host ''
try { Start-Process "http://127.0.0.1:$port/" } catch { Write-Host '  浏览器没有自动打开，请手动打开上面的网址。' }

function Send-Reply($stream, [int]$code, [string]$type, [byte[]]$body) {
  $h = "HTTP/1.1 $code X`r`nContent-Type: $type; charset=utf-8`r`nContent-Length: $($body.Length)`r`nCache-Control: no-store`r`nX-Content-Type-Options: nosniff`r`nConnection: close`r`n`r`n"
  $b = $latin.GetBytes($h); $stream.Write($b, 0, $b.Length); if ($body.Length) { $stream.Write($body, 0, $body.Length) }; $stream.Flush()
}
function Send-Text($stream, [int]$code, [string]$text) { Send-Reply $stream $code 'text/plain' $utf8.GetBytes($text) }

function Get-Web([string]$url, [string]$json) {
  $r = [Net.HttpWebRequest][Net.WebRequest]::Create($url); $r.UserAgent = 'Mozilla/5.0'; $r.Timeout = 25000; $r.ReadWriteTimeout = 25000
  $r.AutomaticDecompression = [Net.DecompressionMethods]'GZip, Deflate'
  if ($json) {
    $r.Method = 'POST'; $r.ContentType = 'application/json; charset=UTF-8'; $r.Accept = 'application/json'; $r.Headers.Add('X-Requested-With', 'XMLHttpRequest')
    $b = $latin.GetBytes($json); $r.ContentLength = $b.Length; $o = $r.GetRequestStream(); $o.Write($b, 0, $b.Length); $o.Close()
  }
  $q = $r.GetResponse(); $m = New-Object IO.MemoryStream; $q.GetResponseStream().CopyTo($m); $q.Close()
  return , $m.ToArray()
}

function Invoke-Request($stream, [string]$method, [string]$url, $h, [byte[]]$body) {
  if ($h['host'] -ne "127.0.0.1:$port" -and $h['host'] -ne "localhost:$port") { return Send-Text $stream 403 '拒绝访问' }
  $path, $qs = $url -split '\?', 2; $q = @{}
  foreach ($x in ("$qs" -split '&')) { $k, $v = $x -split '=', 2; if ($k) { $q[$k] = "$v" } }
  if ($method -ceq 'GET' -and $path -ceq '/') { return Send-Reply $stream 200 'text/html' ([IO.File]::ReadAllBytes((Join-Path $app 'index.html'))) }
  if (-not $path.StartsWith('/api/')) { return Send-Text $stream 404 '没有这个页面' }
  if ($h['x-ledger'] -ne '1') { return Send-Text $stream 403 '拒绝访问' }
  if ($method -ceq 'GET' -and $path -ceq '/api/all') {
    $o = New-Object Collections.ArrayList
    foreach ($f in [IO.Directory]::GetFiles($dir, '*.json')) {
      $n = [IO.Path]::GetFileNameWithoutExtension($f); if ($n -cnotmatch $okName) { continue }
      $t = [IO.File]::ReadAllText($f, $utf8).Trim(); if ($t.StartsWith('{') -and $t.EndsWith('}')) { [void]$o.Add('"' + $n + '":' + $t) }
    }
    return Send-Reply $stream 200 'application/json' $utf8.GetBytes('{' + ($o -join ',') + '}')
  }
  if ($path -ceq '/api/doc') {
    $n = "$($q['name'])"; if ($n -cnotmatch $okName) { return Send-Text $stream 400 '名称不对' }
    $f = Join-Path $dir "$n.json"
    if ($method -ceq 'DELETE') { [IO.File]::Delete($f); return Send-Text $stream 200 'ok' }
    if ($method -ceq 'PUT') {
      if ($body.Length -lt 2 -or $body[0] -ne 123 -or $body[$body.Length - 1] -ne 125) { return Send-Text $stream 400 '内容不对' }
      try { [IO.File]::WriteAllBytes("$f.tmp", $body); Move-Item -LiteralPath "$f.tmp" -Destination $f -Force }
      catch { return Send-Text $stream 500 '账本没有写进硬盘，请检查剩余空间和文件夹权限' }
      return Send-Text $stream 200 'ok'
    }
  }
  if ($method -ceq 'POST' -and ($path -ceq '/api/nav' -or $path -ceq '/api/info')) {
    $code = "$($q['code'])"; $typ = "$($q['typ'])"; if (-not $typ) { $typ = 'Z' }
    if ($code -cnotmatch '^[A-Z0-9]{4,12}$' -or $typ -cnotmatch '^[AZ]$') { return Send-Text $stream 400 '代码格式不对' }
    try {
      if ($path -ceq '/api/nav') { $x = Get-Web "$CMB/product-statistics/net-value-chart" ('{"prdCode":"' + $code + '","saCode":"D07","datTyp":"' + $typ + '"}') }
      else { $x = Get-Web "$CMB/sa-finance-detail/prd-info" ('{"prdCode":"' + $code + '","saCode":"D07"}') }
    } catch { return Send-Text $stream 502 '连不上招行，请检查网络' }
    return Send-Reply $stream 200 'application/json' $x
  }
  if ($method -ceq 'POST' -and $path -ceq '/api/curves') {
    $a = "$($q['a'])"; $b = "$($q['b'])"
    if ($a -cnotmatch '^\d{4}-\d\d-\d\d$' -or $b -cnotmatch '^\d{4}-\d\d-\d\d$') { return Send-Text $stream 400 '日期不对' }
    try { $x = Get-Web ($BOND + "?startDate=$a&endDate=$b&gjqx=0&qxId=ycqx&locale=cn_ZH") '' } catch { return Send-Text $stream 502 '连不上中债网站' }
    return Send-Reply $stream 200 'application/octet-stream' $x
  }
  Send-Text $stream 404 '没有这个接口'
}

$clients = New-Object Collections.ArrayList; $buf = New-Object byte[] 65536
while ($true) {
  $busy = $false
  while ($srv.Pending()) {
    $c = $srv.AcceptTcpClient(); $c.NoDelay = $true; $c.SendTimeout = 10000
    [void]$clients.Add([pscustomobject]@{ c = $c; s = $c.GetStream(); m = (New-Object IO.MemoryStream); t = [DateTime]::UtcNow }); $busy = $true
  }
  foreach ($k in @($clients)) {
    $done = $false
    try {
      $new = $false
      while ($k.s.DataAvailable) { $n = $k.s.Read($buf, 0, $buf.Length); if ($n -le 0) { break }; $k.m.Write($buf, 0, $n); $new = $true }
      if ($new) {
        $busy = $true; $k.t = [DateTime]::UtcNow; $all = $k.m.ToArray(); $txt = $latin.GetString($all, 0, [Math]::Min($all.Length, 65536)); $i = $txt.IndexOf("`r`n`r`n")
        if ($i -ge 0) {
          $l = $txt.Substring(0, $i) -split "`r`n"; $first = $l[0] -split ' '; $h = @{}
          foreach ($x in ($l | Select-Object -Skip 1)) { $a = $x.IndexOf(':'); if ($a -gt 0) { $h[$x.Substring(0, $a).ToLowerInvariant()] = $x.Substring($a + 1).Trim() } }
          $len = 0; [void][int]::TryParse("$($h['content-length'])", [ref]$len)
          if ($len -lt 0 -or $len -gt 2000000) { $done = $true }
          elseif ($all.Length -ge $i + 4 + $len) {
            $body = New-Object byte[] $len; [Array]::Copy($all, $i + 4, $body, 0, $len)
            Invoke-Request $k.s $first[0] $first[1] $h $body; $done = $true
          }
        } elseif ($all.Length -gt 65536) { $done = $true }
      } elseif (([DateTime]::UtcNow - $k.t).TotalSeconds -gt 20) { $done = $true }
    } catch { $done = $true }
    if ($done) { try { $k.c.Close() } catch { }; $clients.Remove($k) }
  }
  if (-not $busy) { Start-Sleep -Milliseconds 25 }
}
