# Tiny local server for the dashboard. Serves index.html and saves your data to data\dashboard.json.
# Uses only what ships with Windows, so nothing needs installing.
param(
  [int]$Port = 8765,
  [string]$DataDir = (Join-Path $PSScriptRoot 'data'),
  [switch]$NoBrowser,
  [switch]$Lan   # let other devices connect (only proxmox-setup.sh needs this)
)
$ErrorActionPreference = 'Stop'
$Host.UI.RawUI.WindowTitle = 'Dashboard is running - close this window to stop it'

$page      = Join-Path $PSScriptRoot 'index.html'
$dataFile  = Join-Path $DataDir 'dashboard.json'
$revFile   = Join-Path $DataDir 'rev.txt'
$backupDir = Join-Path $DataDir 'backups'
New-Item -ItemType Directory -Force $backupDir | Out-Null
$utf8 = New-Object System.Text.UTF8Encoding($false)

try {
  $listener = New-Object System.Net.Sockets.TcpListener($(if ($Lan) { [System.Net.IPAddress]::Any } else { [System.Net.IPAddress]::Loopback }), $Port)
  $listener.Start()
} catch {
  # Port taken: the dashboard is probably already running, so just open it.
  if (-not $NoBrowser) { Start-Process "http://localhost:$Port" }
  exit
}
Write-Host "Dashboard running at http://localhost:$Port"
Write-Host 'Leave this window open (minimized is fine). Close it to stop the dashboard.'
if (-not $NoBrowser) { Start-Process "http://localhost:$Port" }

function Get-Rev { if (Test-Path $revFile) { [int](Get-Content $revFile -Raw) } else { 0 } }

function Send($stream, [string]$status, [string]$type, [byte[]]$body, [string]$extra = '') {
  $head = "HTTP/1.1 $status`r`nContent-Type: $type`r`nContent-Length: $($body.Length)`r`nCache-Control: no-store`r`nContent-Security-Policy: default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; font-src 'self'; connect-src 'self'; img-src 'self' data:; manifest-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'`r`nX-Content-Type-Options: nosniff`r`nConnection: close`r`n$extra`r`n"
  $hb = [System.Text.Encoding]::ASCII.GetBytes($head)
  $stream.Write($hb, 0, $hb.Length)
  if ($body.Length) { $stream.Write($body, 0, $body.Length) }
}

function Read-Request($stream) {
  $buf = New-Object byte[] 65536
  $ms = New-Object System.IO.MemoryStream
  $end = -1
  while ($end -lt 0) {
    $n = $stream.Read($buf, 0, $buf.Length)
    if ($n -le 0) { return $null }
    $ms.Write($buf, 0, $n)
    # ASCII decoding keeps one char per byte, so the index below is also a byte offset.
    $text = [System.Text.Encoding]::ASCII.GetString($ms.ToArray())
    $end = $text.IndexOf("`r`n`r`n")
    if ($end -lt 0 -and $ms.Length -gt 65536) { return $null }
  }
  $lines = $text.Substring(0, $end) -split "`r`n"
  $parts = $lines[0] -split ' '
  $headers = @{}
  foreach ($l in $lines[1..($lines.Length - 1)]) { $i = $l.IndexOf(':'); if ($i -gt 0) { $headers[$l.Substring(0, $i).Trim().ToLower()] = $l.Substring($i + 1).Trim() } }
  $len = 0; if ($headers['content-length']) { $len = [int]$headers['content-length'] }
  if ($len -gt 20MB) { return $null }
  while ($ms.Length -lt $end + 4 + $len) {
    $n = $stream.Read($buf, 0, $buf.Length); if ($n -le 0) { break }
    $ms.Write($buf, 0, $n)
  }
  $all = $ms.ToArray()
  $body = New-Object byte[] $len
  [Array]::Copy($all, $end + 4, $body, 0, [Math]::Min($len, $all.Length - $end - 4))
  @{ Method = $parts[0]; Path = ($parts[1] -split '\?')[0]; Headers = $headers; Body = $body }
}

function Save-Data([byte[]]$body) {
  # One backup copy per day, keep the newest 30.
  if (Test-Path $dataFile) {
    $daily = Join-Path $backupDir ("dashboard-{0:yyyy-MM-dd}.json" -f (Get-Date))
    if (-not (Test-Path $daily)) { Copy-Item $dataFile $daily }
    Get-ChildItem $backupDir -Filter 'dashboard-*.json' | Sort-Object Name -Descending | Select-Object -Skip 30 | Remove-Item
  }
  # Write to a temp file first so a crash mid-write never leaves a half-written file.
  $tmp = "$dataFile.tmp"
  [System.IO.File]::WriteAllBytes($tmp, $body)
  if (Test-Path $dataFile) { [System.IO.File]::Replace($tmp, $dataFile, [NullString]::Value) } else { Move-Item $tmp $dataFile }
  $rev = (Get-Rev) + 1
  Set-Content $revFile $rev
  $rev
}

function Handle($client) {
  $stream = $client.GetStream()
  $stream.ReadTimeout = 3000   # browsers open idle sockets; don't let one block everything
  $req = Read-Request $stream
  if (-not $req) { return }
  # Same check as server.py: stops a malicious website reaching the dashboard through your browser.
  if ($req.Headers['host'] -notmatch '^([\d.]+|[a-z0-9-]+(\.(local|lan|internal|home\.arpa))?)(:\d+)?$') { Send $stream '403 Forbidden' 'text/plain' $utf8.GetBytes('Open Today by its IP address'); return }
  $json = 'application/json; charset=utf-8'
  switch -Regex ("$($req.Method) $($req.Path)") {
    '^GET /(index\.html)?$' {
      Send $stream '200 OK' 'text/html; charset=utf-8' ([System.IO.File]::ReadAllBytes($page)); break
    }
    '^GET /server\.py$' {
      # Lets the Proxmox setup script copy the Linux server from this PC.
      Send $stream '200 OK' 'text/plain; charset=utf-8' ([System.IO.File]::ReadAllBytes((Join-Path $PSScriptRoot 'server.py'))); break
    }
    '^GET /assets/fonts/([a-z0-9-]+\.woff2)$' {
      $f = Join-Path $PSScriptRoot "assets\fonts\$($Matches[1])"
      if (Test-Path $f) { Send $stream '200 OK' 'font/woff2' ([System.IO.File]::ReadAllBytes($f)) }
      else { Send $stream '404 Not Found' 'text/plain' $utf8.GetBytes('Not found') }
      break
    }
    '^GET /assets/icons/([a-z0-9-]+\.png)$' {
      $f = Join-Path $PSScriptRoot "assets\icons\$($Matches[1])"
      if (Test-Path $f) { Send $stream '200 OK' 'image/png' ([System.IO.File]::ReadAllBytes($f)) }
      else { Send $stream '404 Not Found' 'text/plain' $utf8.GetBytes('Not found') }
      break
    }
    '^GET /manifest\.webmanifest$' {
      Send $stream '200 OK' 'application/manifest+json' $utf8.GetBytes('{"name":"Today","short_name":"Today","start_url":"/","background_color":"#eef0ec","theme_color":"#eef0ec","icons":[{"src":"/assets/icons/icon-192.png","sizes":"192x192","type":"image/png"},{"src":"/assets/icons/icon-512.png","sizes":"512x512","type":"image/png"},{"src":"/assets/icons/icon-maskable-512.png","sizes":"512x512","type":"image/png","purpose":"maskable"}]}'); break
    }
    '^GET /api/data$' {
      $body = if (Test-Path $dataFile) { [System.IO.File]::ReadAllBytes($dataFile) } else { $utf8.GetBytes('null') }
      Send $stream '200 OK' $json $body "X-Rev: $(Get-Rev)`r`n"; break
    }
    '^PUT /api/data$' {
      if ([string](Get-Rev) -ne $req.Headers['x-rev']) {
        # Another device saved first: hand back the latest so this one can catch up.
        $body = if (Test-Path $dataFile) { [System.IO.File]::ReadAllBytes($dataFile) } else { $utf8.GetBytes('null') }
        Send $stream '409 Conflict' $json $body "X-Rev: $(Get-Rev)`r`n"; break
      }
      try {
        $obj = $utf8.GetString($req.Body) | ConvertFrom-Json
        if (-not ($obj.PSObject.Properties.Name -contains 'tasks')) { throw 'no tasks' }
      } catch { Send $stream '400 Bad Request' 'text/plain' $utf8.GetBytes('Not valid Today data'); break }
      $rev = Save-Data $req.Body
      Send $stream '200 OK' 'text/plain' $utf8.GetBytes([string]$rev) "X-Rev: $rev`r`n"; break
    }
    '^GET /api/info$' {
      # Prefer the real Wi-Fi/Ethernet address (the one with a router), not virtual adapters.
      $ips = @(Get-NetIPConfiguration -ErrorAction SilentlyContinue |
        Where-Object { $_.IPv4DefaultGateway -and $_.NetAdapter.Status -eq 'Up' } |
        ForEach-Object { $_.IPv4Address.IPAddress })
      if (-not $ips) { $ips = [System.Net.Dns]::GetHostAddresses([System.Net.Dns]::GetHostName()) |
        Where-Object { $_.AddressFamily -eq 'InterNetwork' -and -not $_.ToString().StartsWith('169.254') } |
        ForEach-Object { $_.ToString() } }
      Send $stream '200 OK' $json $utf8.GetBytes((ConvertTo-Json @{ port = $Port; addresses = @($ips) } -Compress)); break
    }
    default { Send $stream '404 Not Found' 'text/plain' $utf8.GetBytes('Not found') }
  }
}

while ($true) {
  $client = $listener.AcceptTcpClient()
  try { Handle $client } catch { Write-Host "Request failed: $($_.Exception.Message)" } finally { $client.Close() }
}
