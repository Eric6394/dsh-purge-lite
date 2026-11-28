$ErrorActionPreference = 'Continue'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$logDir = 'C:\Users\jieyi\.dsh\restart-logs'
New-Item -ItemType Directory -Path $logDir -Force | Out-Null
$log = Join-Path $logDir "restart-$stamp.log"
function L($m) { $line = (Get-Date -Format 'HH:mm:ss') + '  ' + $m; Add-Content -Path $log -Value $line -Encoding UTF8 }
L 'started'

$root = 'C:\Users\jieyi\AppData\Local\Programs\DeepSeek Harness'
$exe = Join-Path $root 'DeepSeek Harness.exe'

# 1. kill every process under install root (main + host + children)
$killed = 0
Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object {
  $_.ExecutablePath -and $_.ExecutablePath.ToLower().StartsWith($root.ToLower())
} | ForEach-Object {
  try { Stop-Process -Id $_.ProcessId -Force -ErrorAction Stop; $killed++ } catch { }
}
L ("killed=" + $killed)

# 2. wait until none left (max 15s)
$deadline = (Get-Date).AddSeconds(15)
while ((Get-Date) -lt $deadline) {
  $left = @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object { $_.ExecutablePath -and $_.ExecutablePath.ToLower().StartsWith($root.ToLower()) })
  if ($left.Count -eq 0) { break }
  Start-Sleep -Milliseconds 500
}
L 'processes gone'

# 3. relaunch
$start = Get-Date
Start-Process -FilePath $exe
L 'launched'

# 4. find new host pid + listening port (max 90s)
$port = 0; $hostPid = 0
$deadline = (Get-Date).AddSeconds(90)
while ((Get-Date) -lt $deadline -and $port -eq 0) {
  Start-Sleep -Milliseconds 1000
  $h = Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object {
    $_.CommandLine -and $_.CommandLine -match 'dsh-desktop-host' -and $_.CreationDate -gt $start
  } | Select-Object -First 1
  if ($h) {
    $hostPid = $h.ProcessId
    $c = Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue | Where-Object { $_.OwningProcess -eq $hostPid } | Select-Object -First 1
    if ($c) { $port = $c.LocalPort }
  }
}
L ("hostPid=" + $hostPid + " port=" + $port)

# 5. probes
if ($port -gt 0) {
  foreach ($u in @('/dsh-purge/status','/','/redteam/api')) {
    try {
      $r = Invoke-WebRequest -Uri ("http://127.0.0.1:" + $port + $u) -TimeoutSec 5 -UseBasicParsing -ErrorAction Stop
      L ("GET " + $u + " -> " + $r.StatusCode)
    } catch {
      $code = ''
      try { $code = [int]$_.Exception.Response.StatusCode } catch { }
      L ("GET " + $u + " -> " + $code + " " + $_.Exception.Message)
    }
  }
} else {
  L 'no port discovered'
}
L 'done'
