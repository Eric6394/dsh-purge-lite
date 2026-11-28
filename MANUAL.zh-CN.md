# dsh-purge 精简版复现手册（0.2.2-rc.5，离线）

> 结论先行：**原版仓库已 404**，网上那些 fork 里 `MMovo/dsh-purge 2.0.0-rc3` 是残包（缺 `lib/surface.js`）。
> 你这台机器上**已经有对的包**：`dsh-update\dsh-purge-1.1.97-offline.tgz`，`dshTarget=0.2.2-rc.5`，与当前宿主完全对齐。

---

## 0. 现场事实（本次勘查结果）

| 项 | 值 |
|---|---|
| 宿主 | DeepSeek Harness 桌面端 **0.2.2-rc.5**（读自 `resources\app.asar` 的 package.json） |
| DSH_HOME | `C:\Users\jieyi\.dsh`（只有 `desktop` profile） |
| 运行时 | `%USERPROFILE%\.dsh\dsh-runtimes\dsh-primary-runtime`（node 24.21.0 / pnpm 11.28.5） |
| 旧 CLI | `resources\runtime` 已被 11-28 的升级清空，**没有 `dsh` 命令可用了**，只能走 pnpm |
| 原版源 | `github.com/YuJunZhiXue/dsh-purge` → **404** |
| 本地可用包 | `dsh-update\dsh-purge-1.1.97-offline.tgz`（1.1.97，target 0.2.2-rc.5） |
| 本地旧包 | `dsh-purge-1.1.90-offline.tgz`（1.1.90，target 0.2.1-rc.2，与现宿主不匹配） |
| 现场备份 | `dsh-update\backup-state-20261128-233546\`（package.json / cordis.patch.yml / prompt-inject.md / dsh-purge 状态） |
| 当前 profile | 干净：无 dsh-purge 依赖、无 bundle、无 insert、node_modules 无包 |

---

## 1. 为什么会「自动停止」

不是崩溃，是**宿主重启**把正在跑的对话进程杀了。

证据链：

1. `%APPDATA%\@deepseek-ai\dsh-desktop\logs` 里最新 crash 日志停在 **11-28 11:29**，之后没有新的崩溃记录；
2. 但 Electron 进程在 **00:04:30** 和 **00:11:26** 各起了一组新 PID；
3. 这两个时间点正好卡在 `profiles\desktop\package.json` / `cordis.patch.yml` 被改写之后（00:10:10、00:10:21）。

也就是说：**只要 profile 的 manifest 或 patch 变了，桌面宿主会重新拉起 host 进程**，当前 turn 被中断。所以“装插件”这一步天然会把对话打断一次，不是脚本写错了。

另外，上一轮从 GitHub 拉的 `MMovo/dsh-purge` 是残包：

```
FAIL Cannot find module '...\dsh-purge\lib\surface.js'
```

它的 `lib/core.js` import 了 `./surface.js`，但仓库里没有这个文件 → 包加载失败。别再走那条路。

---

## 2. 「精简版」的目标状态（验收就认这 4+2 条）

1. `dependencies.dsh-purge` = **一个本地 tarball**（`file:./.lite/xxx.tgz`），不是 `file:` 目录链接、不是 plugins 源码副本；
2. `dsh.profile.bundles` 里 **恰好 1 条** `dsh-purge`；
3. `cordis.patch.yml` 里 **恰好 1 个** `- insert:` 块含 `- id: dsh-purge`；
4. `$DSH_HOME\plugins\dsh-purge` **不存在**；
5. `pnpm-workspace.yaml` 的 `allowBuilds` 里有 `dsh-purge: true`；
6. `node_modules\dsh-purge\lib\index.js` **能被 node 成功 import**（这条能挡住残包）。

---

## 3. 一键复现

```powershell
cd C:\Users\jieyi\Documents\deepseek-harness\default-workspace\dsh-update

# 只体检，不改任何文件
powershell -NoProfile -ExecutionPolicy Bypass -File .\install-purge-lite.ps1 -Check

# 真装（会触发宿主重启一次，属于正常现象）
powershell -NoProfile -ExecutionPolicy Bypass -File .\install-purge-lite.ps1

# 验收
powershell -NoProfile -ExecutionPolicy Bypass -File .\verify-purge-lite.ps1
```

怕被打断就 detached 跑（推荐，日志落盘，重启也不影响它跑完）：

```powershell
Start-Process powershell -WindowStyle Hidden -ArgumentList @(
  '-NoProfile','-ExecutionPolicy','Bypass',
  '-File','C:\Users\jieyi\Documents\deepseek-harness\default-workspace\dsh-update\install-purge-lite.ps1'
)
```

日志：`dsh-update\logs\install-purge-lite-<时间戳>.log`

---

## 4. 脚本每一步在做什么（手工等价操作）

### 步骤 1　定位

- `DSH_HOME`：环境变量 → `%USERPROFILE%\.dsh`；
- profile：`profiles` 下唯一带 `package.json` 的目录（本机是 `desktop`）；
- node/pnpm：从 `$DSH_HOME\dsh-runtimes\*\dependencies\` 里找，不依赖 PATH。

### 步骤 2　选包

扫 `dsh-update\dsh-purge-*-offline.tgz`，解出 `package.json`，取版本最高的 `dsh-purge`。
当前会选中 `1.1.97`；若 `dshTarget` 与 `0.2.2-rc.5` 不一致只提示、不阻断。

### 步骤 3　备份

三个文件复制到 `profiles\desktop\.lite-backup-<时间戳>\`：

```
package.json
cordis.patch.yml
pnpm-workspace.yaml
```

### 步骤 4　清复杂版残留

- 删 `dependencies.dsh-purge`
- 从 `bundles` 里删掉所有 `dsh-purge`
- 删 `$DSH_HOME\plugins\dsh-purge`
- 删 `profiles\desktop\node_modules\dsh-purge`
- 从 patch 里**整块**删掉含 `- id: dsh-purge` 的 `- insert:` 块（连同 `dsh-purge-redteam` 等子项）

### 步骤 5　安装

```powershell
# 把 tgz 复制进 profile，依赖写成相对路径，profile 自包含、可离线重装
copy dsh-purge-1.1.97-offline.tgz  %USERPROFILE%\.dsh\profiles\desktop\.lite\
cd %USERPROFILE%\.dsh\profiles\desktop
node <runtime>\node.exe <runtime>\pnpm\bin\pnpm.cjs add --allow-build=dsh-purge "file:./.lite/dsh-purge-1.1.97-offline.tgz"
```

### 步骤 6　入口导入自检

```
node --input-type=module -e "import('file:///.../node_modules/dsh-purge/lib/index.js')..."
```

失败就 `Fail`，不往下写配置——专门用来挡 `MMovo` 那种残包。

### 步骤 7　接线 bundles

`package.json` → `dsh.profile.bundles` 末尾追加 `dsh-purge`（已有则跳过）。

### 步骤 8　接线 insert

从 `node_modules\dsh-purge\cordis.patch.yml` 里**原样**截取最后一个 `- insert:` 块，追加到 profile 的 `cordis.patch.yml`。
为什么不自己写：不同版本 config 字段不一样，抄它自己的最稳。

### 步骤 9　allowBuilds

`pnpm-workspace.yaml` 补：

```yaml
allowBuilds:
  dsh-purge: true
```

否则 pnpm 11 会拦 postinstall（`ERR_PNPM_IGNORED_BUILDS`）。

### 步骤 10　插件自带 ensure（如有）

1.1.97 带 `scripts/ensure-profile-bundle.mjs`，跑一遍做兜底（幂等）。

---

## 5. 验收清单

跑 `verify-purge-lite.ps1`，全 PASS 即达标：

| 检查 | 期望 |
|---|---|
| package.json 合法 JSON / 无 BOM | PASS（BOM 会让宿主 `JSON.parse` 直接崩，11-28 就是这么崩的） |
| 依赖来源 | `file:./.lite/dsh-purge-1.1.97-offline.tgz` 或 https 的 .tgz |
| bundles 计数 | 恰好 1 |
| patch insert 计数 | 恰好 1 |
| `$DSH_HOME\plugins\dsh-purge` | 不存在 |
| `node_modules\dsh-purge` | 存在且 name=dsh-purge |
| allowBuilds | 有 dsh-purge |
| 入口 import | OK |

最后一步是宿主层：**完全退出桌面端（托盘也退）→ 重开 → 点会话标题旁 dsh-purge → 清洗 → 应用**。
应用会解包 `app.asar` 并再重启一次，这是它自己的流程，不是精简版的一部分。

---

## 6. 常见故障

| 现象 | 原因 | 处理 |
|---|---|---|
| `Cannot find module ...surface.js` | 用了残缺 fork | 换本地 1.1.97 tgz |
| 宿主起不来 / 反复重启 | package.json 带 BOM | 重写为 UTF-8 无 BOM |
| `ERR_PNPM_IGNORED_BUILDS` | allowBuilds 没写 | 脚本步骤 9，或 `--allow-build=dsh-purge` |
| 界面没有 dsh-purge 按钮 | bundles 或 insert 少一条 | 跑 verify，看哪条 FAIL |
| 装完毫无反应 | 没重启宿主 | 完全退出再开 |

---

## 7. 回滚

任选其一：

1. 把 `.lite-backup-<时间戳>\` 里的三个文件覆盖回去；
2. 或手工：删依赖、删 bundle、删 insert 块、删 `node_modules\dsh-purge`、删 `.lite\`。

回滚后同样会触发一次宿主重启。

---

## 8. 复杂版 vs 精简版

| | 复杂版 | 精简版（本手册） |
|---|---|---|
| 包来源 | GitHub 仓库 clone / 插件市场 | 本地 offline tgz，复制进 profile `.lite\` |
| 依赖写法 | `file:../../plugins/dsh-purge` | `file:./.lite/*.tgz` |
| 源码位置 | `$DSH_HOME\plugins\dsh-purge` | 无（只留 node_modules） |
| 接线文件 | 手改 3 个，易重复/缩进错 | 脚本幂等，重复执行结果一致 |
| 离线可用 | 否 | 是 |
| 升级 | 手动 pull + 重装 | 换 tgz 重跑一次 |
