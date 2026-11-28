<#
.SYNOPSIS
  dsh-purge 精简版安装器（离线优先，幂等）。只做三处接线，不碰 app.asar。
.DESCRIPTION
  1) 备份 profile 三件套
  2) 清掉复杂版残留（file: 依赖、plugins 源码副本、重复 bundle、重复 insert）
  3) 用本地 offline tgz 安装（无网络依赖）
  4) 入口导入自检，抓残缺包
  5) 写 bundles / insert / allowBuilds
.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File install-purge-lite.ps1 -Check
  powershell -NoProfile -ExecutionPolicy Bypass -File install-purge-lite.ps1
#>
[CmdletBinding()]
param(
  [string]$DshHome = '',
  [string]$Profile = '',
  [string]$Tarball = '',
  [string]$Log = '',
  [switch]$Check
)

$ErrorActionPreference = 'Stop'
$script:logPath = $Log
function Say([string]$m, [string]$c = 'Gray') { Write-Host $m -ForegroundColor $c; if ($script:logPath) { Add-Content -Path $script:logPath -Value $m -Encoding UTF8 } }
function Ok([string]$m)   { Say ("[+] " + $m) 'Green' }
function Info([string]$m) { Say ("[*] " + $m) 'Cyan' }
function Warn([string]$m) { Say ("[!] " + $m) 'Yellow' }
function Fail([string]$m) { Say ("[-] " + $m) 'Red'; exit 1 }

$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$workRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $script:logPath) { $script:logPath = Join-Path $workRoot ("logs\install-purge-lite-$stamp.log") }
New-Item -ItemType Directory -Path (Split-Path $script:logPath -Parent) -Force | Out-Null
Say "===== dsh-purge lite install $stamp =====" 'White'

# 1. 定位
if (-not $DshHome) {
  if ($env:DSH_HOME -and (Test-Path (Join-Path $env:DSH_HOME 'profiles'))) { $DshHome = $env:DSH_HOME }
  elseif (Test-Path (Join-Path $env:USERPROFILE '.dsh\profiles')) { $DshHome = Join-Path $env:USERPROFILE '.dsh' }
  else { Fail '找不到 DSH_HOME' }
}
$DshHome = (Resolve-Path $DshHome).Path
$profilesDir = Join-Path $DshHome 'profiles'
if (-not $Profile) {
  $c = @(Get-ChildItem $profilesDir -Directory | Where-Object { Test-Path (Join-Path $_.FullName 'package.json') })
  if ($c.Count -ne 1) { Fail 'profile 不唯一，请 -Profile 指定' }
  $Profile = $c[0].Name
}
$profileDir = Join-Path $profilesDir $Profile
$pkgPath = Join-Path $profileDir 'package.json'
$patchPath = Join-Path $profileDir 'cordis.patch.yml'
$wsPath = Join-Path $profileDir 'pnpm-workspace.yaml'
if (-not (Test-Path $pkgPath)) { Fail "profile 不存在: $profileDir" }
Info "DSH_HOME=$DshHome"
Info "profile=$Profile"

$rtRoots = @()
if (Test-Path (Join-Path $DshHome 'dsh-runtimes')) { $rtRoots += (Get-ChildItem (Join-Path $DshHome 'dsh-runtimes') -Directory).FullName }
$rtRoots += (Join-Path $env:LOCALAPPDATA 'Programs\DeepSeek Harness\resources\runtime\primary-runtime')
function FirstEx([string[]]$a) { foreach ($x in $a) { if ($x -and (Test-Path $x)) { return $x } } return $null }
$node = FirstEx (@($rtRoots | ForEach-Object { Join-Path $_ 'dependencies\node\bin\node.exe' }))
$pnpm = FirstEx (@($rtRoots | ForEach-Object { Join-Path $_ 'dependencies\pnpm\bin\pnpm.cjs' }))
if (-not $node) { $node = (Get-Command node -ErrorAction SilentlyContinue).Source }
if (-not $node -or -not $pnpm) { Fail "找不到 node/pnpm（node=$node pnpm=$pnpm）" }
Info "node=$node"
Info "pnpm=$pnpm"

# 2. 选包（本地 offline tgz）
function Get-PkgMeta([string]$tgz) {
  $tmp = Join-Path $env:TEMP ("purge-meta-" + [guid]::NewGuid().ToString('N'))
  New-Item -ItemType Directory -Path $tmp | Out-Null
  try {
    & tar -xzf $tgz -C $tmp 2>$null
    $pj = Get-ChildItem $tmp -Recurse -Filter 'package.json' | Select-Object -First 1
    if (-not $pj) { return $null }
    return (Get-Content $pj.FullName -Raw -Encoding UTF8 | ConvertFrom-Json)
  } finally { Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue }
}
if (-not $Tarball) {
  $cands = @(Get-ChildItem $workRoot -Filter 'dsh-purge-*-offline.tgz' -File -ErrorAction SilentlyContinue)
  if (-not $cands) { Fail "在 $workRoot 找不到 dsh-purge-*-offline.tgz，请用 -Tarball 指定" }
  $best = $null; $bestVer = [version]'0.0.0'
  foreach ($f in $cands) {
    $m = Get-PkgMeta $f.FullName
    if ($m -and $m.name -eq 'dsh-purge') {
      $v = [version]($m.version -replace '[^0-9.].*$','')
      if ($v -gt $bestVer) { $bestVer = $v; $best = $f }
    }
  }
  if (-not $best) { Fail '候选 tgz 里没有 dsh-purge 包' }
  $Tarball = $best.FullName
}
$meta = Get-PkgMeta $Tarball
if (-not $meta -or $meta.name -ne 'dsh-purge') { Fail "不是 dsh-purge 包: $Tarball" }
Info "包 = $($meta.name)@$($meta.version)  dshTarget=$($meta.dshTarget)"
if ($meta.dshTarget -and $meta.dshTarget -ne '0.2.2-rc.5') { Warn "dshTarget 与当前宿主 0.2.2-rc.5 不一致（仅提示）" }
if ($Check) { Ok '检查通过（未改动任何文件）'; exit 0 }

# 3. 备份
$backup = Join-Path $profileDir ".lite-backup-$stamp"
New-Item -ItemType Directory -Path $backup -Force | Out-Null
foreach ($f in @($pkgPath, $patchPath, $wsPath)) { if (Test-Path $f) { Copy-Item $f (Join-Path $backup (Split-Path $f -Leaf)) -Force } }
Ok "已备份到 $backup"

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
function ReadJson([string]$p) { $t = [System.IO.File]::ReadAllText($p); return ($t.TrimStart([char]0xFEFF) | ConvertFrom-Json) }
function WriteJson([string]$p, $o) { [System.IO.File]::WriteAllText($p, ($o | ConvertTo-Json -Depth 32), $utf8NoBom) }
$NL = [string][char]10

# 4. 清复杂版残留
$pkg = ReadJson $pkgPath
if (-not $pkg.dependencies) { $pkg | Add-Member -NotePropertyName dependencies -NotePropertyValue ([pscustomobject]@{}) -Force }
if (-not $pkg.dsh) { $pkg | Add-Member -NotePropertyName dsh -NotePropertyValue ([pscustomobject]@{}) -Force }
if (-not $pkg.dsh.profile) { $pkg.dsh | Add-Member -NotePropertyName profile -NotePropertyValue ([pscustomobject]@{}) -Force }
if (-not $pkg.dsh.profile.bundles) { $pkg.dsh.profile | Add-Member -NotePropertyName bundles -NotePropertyValue @() -Force }

$removed = @()
foreach ($k in @($pkg.dependencies.PSObject.Properties.Name)) {
  if ($k -eq 'dsh-purge') { $pkg.dependencies.PSObject.Properties.Remove($k); $removed += "dependencies.$k" }
}
$b = @($pkg.dsh.profile.bundles) | Where-Object { $_ }
$b2 = @($b | Where-Object { $_ -ne 'dsh-purge' })
if ($b2.Count -ne $b.Count) { $removed += 'bundles 旧条目' }
$pkg.dsh.profile.bundles = @($b2)
WriteJson $pkgPath $pkg

if (Test-Path (Join-Path $DshHome 'plugins\dsh-purge')) { Remove-Item (Join-Path $DshHome 'plugins\dsh-purge') -Recurse -Force; $removed += 'plugins\dsh-purge' }
if (Test-Path (Join-Path $profileDir 'node_modules\dsh-purge')) { Remove-Item (Join-Path $profileDir 'node_modules\dsh-purge') -Recurse -Force; $removed += 'node_modules\dsh-purge' }

if (Test-Path $patchPath) {
  $raw = [System.IO.File]::ReadAllText($patchPath)
  $nl = $NL
  if ($raw -match ([string][char]13 + [string][char]10)) { $nl = [string][char]13 + [string][char]10 }
  $lines = [regex]::Split($raw, '\r?\n')
  $keep = New-Object System.Collections.Generic.List[string]
  $i = 0
  while ($i -lt $lines.Count) {
    if ($lines[$i] -match '^\s*-\s*insert:\s*$') {
      $j = $i + 1
      while ($j -lt $lines.Count -and $lines[$j] -notmatch '^-\s') { $j++ }
      $blk = ($lines[$i..($j - 1)] -join $NL)
      if ($blk -match '(?m)^\s*-\s*id:\s*dsh-purge') { $removed += 'patch 旧 insert 块（含 dsh-purge* 子项）'; $i = $j; continue }
      for ($k = $i; $k -lt $j; $k++) { $keep.Add($lines[$k]) }
      $i = $j; continue
    }
    $keep.Add($lines[$i]); $i++
  }
  $nr = ($keep -join $nl)
  if ($raw.EndsWith($nl) -and -not $nr.EndsWith($nl)) { $nr += $nl }
  if ($nr -ne $raw) { [System.IO.File]::WriteAllText($patchPath, $nr, $utf8NoBom) }
}
if ($removed.Count) { Ok ("已清理: " + ($removed -join ', ')) } else { Ok '无复杂版残留' }

# 5. 安装（把 tgz 复制进 profile，依赖写成相对路径）
$liteDir = Join-Path $profileDir '.lite'
New-Item -ItemType Directory -Path $liteDir -Force | Out-Null
$tgzName = "dsh-purge-$($meta.version)-offline.tgz"
Copy-Item $Tarball (Join-Path $liteDir $tgzName) -Force
Push-Location $profileDir
try {
  $out = & $node $pnpm add --allow-build=dsh-purge ("file:./.lite/" + $tgzName) 2>&1 | Out-String
  Say $out.Trim()
} finally { Pop-Location }
$plugDir = Join-Path $profileDir 'node_modules\dsh-purge'
if (-not (Test-Path (Join-Path $plugDir 'package.json'))) { Fail '安装失败：node_modules/dsh-purge 不存在' }
$inst = ReadJson (Join-Path $plugDir 'package.json')
Ok "已安装 $($inst.name)@$($inst.version)"

# 6. 入口导入自检
$entry = Join-Path $plugDir 'lib\index.js'
if (Test-Path $entry) {
  $url = 'file:///' + ($entry -replace '\\','/')
  Push-Location $profileDir
  try {
    $r = & $node --input-type=module -e "import('$url').then(()=>console.log('OK')).catch(e=>console.log('FAIL '+e.message))" 2>&1 | Out-String
  } finally { Pop-Location }
  if ($r -match '^OK') { Ok '入口导入自检通过' } else { Fail ("入口导入失败: " + $r.Trim()) }
}

# 7. 接线 bundles
$pkg = ReadJson $pkgPath
$bundles = @($pkg.dsh.profile.bundles) | Where-Object { $_ }
if ($bundles -notcontains $inst.name) { $bundles += $inst.name; Ok "bundles += $($inst.name)" } else { Ok 'bundles 已含' }
$pkg.dsh.profile.bundles = @($bundles)
WriteJson $pkgPath $pkg

# 8. 接线 insert（抄插件自带的 insert 块）
$patch = if (Test-Path $patchPath) { [System.IO.File]::ReadAllText($patchPath) } else { '' }
if ($patch -match ("(?m)^\s*-\s*id:\s*" + [regex]::Escape($inst.name) + "\s*$")) {
  Ok 'patch 已含 insert'
} else {
  $pp = Join-Path $plugDir 'cordis.patch.yml'
  if (-not (Test-Path $pp)) { Fail '插件缺 cordis.patch.yml' }
  $pl = [regex]::Split([System.IO.File]::ReadAllText($pp), '\r?\n')
  $idx = -1
  for ($i = 0; $i -lt $pl.Count; $i++) { if ($pl[$i] -match '^-\s*insert:\s*$') { $idx = $i; break } }
  if ($idx -lt 0) { Fail '插件 patch 里没有 insert 块' }
  $blk = @($pl[$idx..($pl.Count - 1)])
  while ($blk.Count -gt 1 -and $blk[$blk.Count - 1].Trim() -eq '') { $blk = @($blk[0..($blk.Count - 2)]) }
  if ($blk.Count -eq 1 -and $blk[0].Trim() -eq '') { $blk = @() }
  if ($patch -and -not $patch.EndsWith($NL)) { $patch += $NL }
  $patch += $NL + ($blk -join $NL) + $NL
  [System.IO.File]::WriteAllText($patchPath, $patch, $utf8NoBom)
  Ok "patch += insert ($($inst.name))"
}

# 9. allowBuilds
$ws = 'packages:' + $NL + '  - .' + $NL
if (Test-Path $wsPath) { $ws = [System.IO.File]::ReadAllText($wsPath) }
if ($ws -notmatch '(?m)^\s*dsh-purge:\s*true\s*$') {
  if ($ws -match '(?m)^allowBuilds:\s*$') { $ws = [regex]::Replace($ws, '(?m)^(allowBuilds:\s*)$', ('$1' + $NL + '  dsh-purge: true')) }
  else { if (-not $ws.EndsWith($NL)) { $ws += $NL }; $ws += $NL + 'allowBuilds:' + $NL + '  dsh-purge: true' + $NL }
  [System.IO.File]::WriteAllText($wsPath, $ws, $utf8NoBom)
  Ok 'allowBuilds += dsh-purge'
} else { Ok 'allowBuilds 已存在' }

# 10. 插件自带 ensure（若有）
$ensure = Join-Path $plugDir 'scripts\ensure-profile-bundle.mjs'
if (Test-Path $ensure) {
  Push-Location $profileDir
  $env:INIT_CWD = $profileDir
  try { & $node $ensure 2>&1 | ForEach-Object { Say ("    " + $_) } } finally { Pop-Location }
}

Say ''
Ok '精简版接线完成'
Write-Host '  下一步：完全退出桌面端（含托盘）重启 -> 点 dsh-purge -> 清洗 -> 应用'
Write-Host ("  日志: " + $script:logPath)