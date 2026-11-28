<#
.SYNOPSIS
  dsh-purge 精简版验收：逐项检查，退出码 = 失败项数量。
.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File verify-purge-lite.ps1
#>
[CmdletBinding()]
param([string]$DshHome = '', [string]$Profile = '')

$ErrorActionPreference = 'Stop'
$fail = 0
function Check([string]$n, [bool]$c, [string]$d = '') {
  if ($c) { Write-Host ("  PASS  " + $n) }
  else { Write-Host ("  FAIL  " + $n + $(if ($d) { "  -> $d" } else { '' })) -ForegroundColor Red; $script:fail++ }
}

if (-not $DshHome) {
  if ($env:DSH_HOME -and (Test-Path (Join-Path $env:DSH_HOME 'profiles'))) { $DshHome = $env:DSH_HOME }
  elseif (Test-Path (Join-Path $env:USERPROFILE '.dsh\profiles')) { $DshHome = Join-Path $env:USERPROFILE '.dsh' }
}
if (-not $DshHome) { Write-Host 'FAIL 找不到 DSH_HOME' -ForegroundColor Red; exit 1 }
$DshHome = (Resolve-Path $DshHome).Path
$dirs = @(Get-ChildItem (Join-Path $DshHome 'profiles') -Directory | Where-Object { Test-Path (Join-Path $_.FullName 'package.json') })
if (-not $Profile) { if ($dirs.Count -eq 1) { $Profile = $dirs[0].Name } else { Write-Host 'FAIL profile 不唯一' -ForegroundColor Red; exit 1 } }
$pd = Join-Path $DshHome "profiles\$Profile"

$pkgPath = Join-Path $pd 'package.json'
$patchPath = Join-Path $pd 'cordis.patch.yml'
$wsPath = Join-Path $pd 'pnpm-workspace.yaml'

Write-Host ''
Write-Host "dsh-purge 精简版验收  ($DshHome / $Profile)"
Write-Host ''

$bytes = [System.IO.File]::ReadAllBytes($pkgPath)
$bom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
$pkg = $null
try { $pkg = ([System.IO.File]::ReadAllText($pkgPath)).TrimStart([char]0xFEFF) | ConvertFrom-Json } catch { }
Check 'package.json 合法 JSON' ($null -ne $pkg)
Check 'package.json 无 BOM' (-not $bom) 'BOM 会导致宿主 JSON.parse 失败'

$dep = ''
if ($pkg.dependencies) { $dep = [string]$pkg.dependencies.'dsh-purge' }
Check 'dependencies.dsh-purge 存在' ([bool]$dep)
Check '依赖是本地 tarball（非 file: 目录链接）' ($dep -match '^file:.+\.tgz$|^https?://') "实际: $dep"

$bundles = @()
if ($pkg.dsh.profile.bundles) { $bundles = @($pkg.dsh.profile.bundles) }
$bc = @($bundles | Where-Object { $_ -eq 'dsh-purge' }).Count
Check 'bundles 含且仅含 1 条 dsh-purge' ($bc -eq 1) "实际 $bc 条"

$pt = ''
if (Test-Path $patchPath) { $pt = [System.IO.File]::ReadAllText($patchPath) }
$ic = 0
$pl = [regex]::Split($pt, '\r?\n')
$i2 = 0
while ($i2 -lt $pl.Count) {
  if ($pl[$i2] -match '^\s*-\s*insert:\s*$') {
    $j2 = $i2 + 1
    while ($j2 -lt $pl.Count -and $pl[$j2] -notmatch '^-\s') { $j2++ }
    $blk2 = ($pl[$i2..($j2 - 1)] -join ([string][char]10))
    if ($blk2 -match '(?m)^\s*-\s*id:\s*dsh-purge') { $ic++ }
    $i2 = $j2; continue
  }
  $i2++
}
Check 'cordis.patch.yml 存在' (Test-Path $patchPath)
Check 'patch 含且仅含 1 个 dsh-purge insert 块（含 redteam 子项去重）' ($ic -eq 1) "实际 $ic 个块"
$sub = ([regex]::Matches($pt, '(?m)^\s*-\s*id:\s*dsh-purge-redteam\s*$')).Count
Check 'redteam 子项不重复' ($sub -eq 1) "实际 $sub 条"
Check '不存在 plugins\dsh-purge 源码副本' (-not (Test-Path (Join-Path $DshHome 'plugins\dsh-purge')))

$nm = Join-Path $pd 'node_modules\dsh-purge\package.json'
Check 'node_modules\dsh-purge 已安装' (Test-Path $nm)
$nmName = ''; $nmVer = ''
if (Test-Path $nm) { $j = ([System.IO.File]::ReadAllText($nm)).TrimStart([char]0xFEFF) | ConvertFrom-Json; $nmName = $j.name; $nmVer = $j.version }
Check '安装包 name = dsh-purge' ($nmName -eq 'dsh-purge') "实际: $nmName"

$ws = ''
if (Test-Path $wsPath) { $ws = [System.IO.File]::ReadAllText($wsPath) }
Check 'allowBuilds 含 dsh-purge' ($ws -match '(?m)^\s*dsh-purge:\s*true\s*$')

# 入口导入
$rt = Join-Path $DshHome 'dsh-runtimes'
$node = $null
if (Test-Path $rt) { $node = (Get-ChildItem $rt -Directory | ForEach-Object { Join-Path $_.FullName 'dependencies\node\bin\node.exe' } | Where-Object { Test-Path $_ } | Select-Object -First 1) }
$entry = Join-Path $pd 'node_modules\dsh-purge\lib\index.js'
if ($node -and (Test-Path $entry)) {
  $url = 'file:///' + ($entry -replace '\\','/')
  Push-Location $pd
  try { $imp = & $node --input-type=module -e "import('$url').then(()=>console.log('OK')).catch(e=>console.log('FAIL '+e.message))" 2>&1 | Out-String } finally { Pop-Location }
  Check '入口模块可导入（无缺失文件）' ($imp -match '^OK') $imp.Trim()
}

$applied = Join-Path $DshHome 'dsh-purge\applied.json'
Write-Host ''
if (Test-Path $applied) { $a = ([System.IO.File]::ReadAllText($applied)).TrimStart([char]0xFEFF) | ConvertFrom-Json; Write-Host ("  应用状态: version=$($a.version) at=$($a.at)") }
else { Write-Host '  应用状态: 未应用（还没有点「清洗 → 应用」）' }

Write-Host ''
if ($script:fail -eq 0) {
  Write-Host ("结果: PASS  ($nmName@$nmVer)" ) -ForegroundColor Green
  exit 0
} else {
  Write-Host ("结果: FAIL  $($script:fail) 项不通过") -ForegroundColor Red
  exit $script:fail
}
