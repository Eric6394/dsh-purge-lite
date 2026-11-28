# dsh-purge-lite

DeepSeek Harness（桌面端 0.2.2-rc.5）上 **dsh-purge 的精简安装**：本地 tarball + 三处接线。
不带客户端面板、不带提示词注入，装完是一个“安静”的插件；需要「清洗」时再手动开。

> 上游插件：**ZXEB/dsh-purge v1.1.77**（MIT）。本仓库只放安装/验收脚本、复现手册和那一份离线包，不改上游代码。

## 结构

```
scripts/
  install-purge-lite.ps1   安装 + 接线（幂等，-Check 可干跑）
  verify-purge-lite.ps1    验收，13 项 PASS/FAIL，退出码=失败数
  restart-clean.ps1        彻底重启桌面端（杀掉安装根下全部进程再拉起，发现新端口并探活）
dist/
  dsh-purge-1.1.77.tgz     上游 release 资产，dshTarget=0.2.2-rc.5
  SHA256SUMS.txt           上游发布的校验值
MANUAL.zh-CN.md            复现手册：现场勘查、目标状态、分步、故障、回滚
```

## 快速开始

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install-purge-lite.ps1 -Check   # 只体检
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install-purge-lite.ps1          # 安装
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\verify-purge-lite.ps1          # 验收
```

装完默认是**不启用**状态：`cordis.patch.yml` 里 `enabled: false`，安装包 manifest 里没有 `dsh.client`，
所以没有面板、没有注入。要用「清洗」时把 `enabled` 改回 `true`、把 `client` 加回 manifest，重启后点「应用」。

## 校验

```powershell
Get-FileHash .\dist\dsh-purge-1.1.77.tgz -Algorithm SHA256
# EA48DCC7AE2D58A2B6E830309458E554F58AD984E6F502D2A713E1A49FA66A80
```

本机安装前的扫描记录：Kaspersky 对 tgz 126 个对象、对解包源 133 个对象，**0 威胁 / 0 可疑**；
包内无 `.exe`/`.dll`，`package.json` 无 `postinstall`。

## 回滚

1. 安装器每次都会在 profile 下留 `.lite-backup-<时间戳>\`（package.json / cordis.patch.yml / pnpm-workspace.yaml）；
   覆盖回去 + 重启即可。
2. 或手工：删依赖、删 bundle、删 insert、删 `node_modules\dsh-purge`。

## 注意

- 只面向**本机已安装的官方 Harness**，不涉及任何外部目标。
- 仓库内**不含任何 token、口令、cookie、私钥**；`~/.dsh` 下的会话与凭证不在此仓库。
- 上游为 MIT，二次分发请保留其 LICENSE/NOTICE（见 `dist/` 内包体）。
