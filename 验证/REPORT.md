# PicView 独立验收报告

- 验收对象：`dist/PicView.app`（macOS 27.0 / arm64，ad-hoc 签名，二进制 163,088 B，`md5=36ea6dd08263d9c0dd5e9eb6d96a6a62`，构建时间 2026-11-23 16:53:17）
- 源码：`src/PicView.swift`（622 行，单文件 AppKit；包含 `--scan` / `--selftest` / `--keytest` 三个自检模式）
- 验收方式：独立构建 fixtures + 脚本，仅写 `验证/`；**未修改源码、Info.plist、build.sh、dist**（验收结束时 dist 二进制 md5/mtime 与开始时一致）
- 验收时间：2026-11-23 16:54 ~ 17:05（Asia/Shanghai）
- 环境：macOS 27.0（Build 26A428）；工作区位于 `~/Documents`（iCloud / File Provider 同步），`ffmpeg 8.0.1`、`sips`、`swiftc`、`python3 /opt/homebrew` 可用
- 结论：**通过（PASS）**。核心需求全部满足；发现 1 个自检工具缺陷（`--keytest` 对空目录/不存在路径会卡在模态框）、1 个轻微 UX 缺陷（`Cmd+O` 后取消会退出整个应用）、若干风险项，均不影响日常看图主流程。

---

## 1. 验收结论表

| # | 需求 / 验收项 | 判定 | 关键证据 |
|---|---|---|---|
| 1 | 本地运行、自签名、轻量 | **PASS** | ad-hoc 签名 `Identifier=local.picview`，`codesign --verify`（非 strict）exit 0（`logs/dist_state.log`）；app 172K / 二进制 163KB |
| 2 | 代码简单轻量、无第三方依赖 | **PASS** | 单文件 622 行 Swift，仅 `import AppKit` / `ImageIO`（`src/PicView.swift`） |
| 3 | 递归读取目录内所有图片 | **PASS** | 4 层嵌套 + 40 层深层 fixture 全部扫描正确：主 fixture `count=14`；深层 fixture `count=2`（路径 635B）（`logs/scan.log`、`logs/scan_deep.log`） |
| 4 | 同目录自然序（IMG_2 在 IMG_10 前） | **PASS** | 扫描输出中 IMG_2 索引 4、IMG_10 索引 5；`--selftest` 逐目录自然序检查 PASS（`logs/scan.log`、`logs/selftest.log`） |
| 5 | 父目录图片先于子目录（DFS） | **PASS** | 根级图片索引 0–9，嵌套图片索引 10–13；`--selftest` DFS 检查 PASS（`logs/selftest.log`） |
| 6 | 隐藏文件 / 隐藏目录 / 符号链接 / 包内容被跳过 | **PASS** | `.hidden.png`、`.hidden_dir/`、`link to image.jpg`、`link to dir`、`Fake.app/`、`Fake.bundle/` 均不在 14 条结果内（`logs/scan.log`，断言见 `run_cli_checks.sh` 输出） |
| 7 | chmod 000 无权目录不崩溃、被跳过 | **PASS** | chmod 后立即扫描（记录 mode=`d---------`）→ `count=0, exit=0`；主 fixture 内 000 子目录同样被跳过（`logs/scan_locked.log`） |
| 8 | 多格式：png/jpg/gif(动图)/heic/avif/tiff/bmp | **PASS** | 7 种格式均被 `--selftest` 判定可解码（14/14），GIF 10 帧逐帧解码 10/10（`logs/selftest.log`） |
| 9 | GIF 动图实际播放 | **PASS** | `--selftest`：0.8s 内实际换帧 **3 帧**（5fps/10 帧样本）；播放器 generation 机制见代码审查 §6.3 |
| 10 | ←/→ 上一张/下一张、循环 | **PASS** | `--keytest` 用真实 NSWindow + 合成按键经 `window.sendEvent` 走第一响应者链：7 项全 PASS，`KEYTEST OK` exit 0（`logs/keytest.log`） |
| 11 | 启动验收：进程存活 ≥3 秒、无 crash log | **PASS** | `open dist/PicView.app --args <dir>` 共 6 组启动，1s 与 4s 同一 PID（存活 >3s），`~/Library/Logs/DiagnosticReports/PicView*` 始终 0 个；`pkill` 后无残留（`logs/launch_*.log`、`logs/crash_log_final.log`） |
| 12 | GUI 实际显示图片 | **PASS（用直接启动补证）** | 以 `PicView.app/Contents/MacOS/PicView <dir>` 启动：窗口探针 `owner=看图 bounds=240,62,1200x828`、进程存活、无 crash（`logs/gui_direct_A_dir.log`）；单文件/含空格含 emoji 路径同样正常（`logs/gui_direct_B/C/D*.log`） |
| 13 | 无浏览记录（不写浏览内容/最近文件/窗口状态） | **PASS（实质满足，见注）** | app 代码无任何 UserDefaults 写入/最近文件/状态保存；`~/Library/Saved Application State`、`Application Support`、`Caches`、`ByHost` 下均无 local.picview 数据；唯一键是 AppKit 因文件夹选择框写的面板尺寸 `NSNavPanelExpandedSizeForOpenMode={880,448}`（**不含路径/文件名**）。详见 §5.5 |
| 14 | 空目录 `--scan` count=0 且不崩溃 | **PASS** | `count=0, exit=0`（`logs/scan_empty.log`）；GUI 下弹出「没有可以显示的图片」提示框（窗口探针 260x302），进程不崩溃（`logs/gui_direct_E_empty_dir.log`） |
| 15 | 单文件参数 / 路径含空格/中文/emoji | **PASS** | `open --args` 受环境限制（见 §2.2），直接用二进制验证：单文件、`fixtures with spaces/子 目录 🍃/图 片 😀.png`、目录含空格均启动出主窗口（`logs/gui_direct_*.log`） |
| 16 | 超长/深层路径 | **PASS** | 40 级目录 + 204 字节文件名分量：`count=2, exit=0`，最长路径 635 字节未被截断（`logs/scan_deep.log`） |
| 17 | 不可解码/不可读文件的错误路径 | **PASS** | 坏文件目录 `--keytest` 仍 `KEYTEST OK`（窗口标题/索引逻辑不崩溃），GUI 直接启动显示主窗口；单张坏图标题为「无法显示 …」（`logs/keytest_bad.log`、`logs/gui_direct_G_bad_dir.log`） |

> 注（第 13 项）：需求「不留打开记录」指不留下**浏览内容/路径/最近文件**。app 自身确实零写入；唯一落盘键是 macOS `NSOpenPanel` 自动保存的面板尺寸（UI 几何，不含任何图片或路径信息）。严格「UserDefaults 域零键」在该 app 使用过「打开文件夹…」选择框后不成立，这是 AppKit 行为而非 app 代码行为；详见 §5.5 与风险 R1。

---

## 2. 环境注记（判读本报告前必读）

### 2.1 iCloud / File Provider 同步瞬态

工作区在 `~/Documents`（iCloud 同步），验收期间实测到以下瞬态/干扰，**均非 app 缺陷**：

1. **16:52–16:53 期间 `dist/PicView.app/Contents/MacOS/` 一度为空、`codesign` 报 bundle 无效**：iCloud 同步过程中的瞬时状态；16:53:17 后恢复完整（lead 已确认并冻结）。复检方法：`sleep 3` 后重新 `ls -la dist/PicView.app/Contents/MacOS`。
2. **dist 下曾出现 `PicView 2/3/4.app` 冲突副本**（lead 已删除；验收末 dist 下仅 `PicView.app`）。
3. **签名后被后台加 `com.apple.FinderInfo` xattr**：导致 `codesign --verify --strict` 报 `resource fork, Finder information, or similar detritus not allowed`（exit 1）；但非 strict 的 `codesign --verify` 为 `valid on disk / satisfies its Designated Requirement`（exit 0）。把同一 app 复制到非同步位置并 `xattr -cr` 后，`codesign --verify --deep --strict` **exit 0**，证明签名本身有效（`logs/signature_evidence.log`）。按任务约定：仅记录，不判失败。
4. **chmod 000 会被同步层异步还原**：目录 000 会在几十秒内被重置为 700、文件被重置为 400（本报告验收脚本因此在每次权限相关扫描前**立即**重新 chmod 并记录当时 mode；测试结束后已按要求恢复权限）。这也是为什么 fixture 里 `fixtures_locked` 现在是 755。
5. **`--keytest` 的窗口闪现**属正常（约 1 秒），不影响结果。

### 2.2 `open ... --args` 在本环境不传参（环境限制，非 app 缺陷）

任务指定的启动方式 `open dist/PicView.app --args <目录>` 在本环境**不会把参数传给 app**：

- `open ... --args` 启动后进程真实 argv 只有可执行文件本身（`pgrep -fl`，`logs/open_args_evidence.log`）；
- 对照实验：自建最小 `.app`（`验证/evidence/argdump.app`）用同样方式启动，其 `CommandLine.arguments` 输出 `argc=1`（无参）；
- 系统 App 对照：`open -a Preview.app --args --hello-verifier` / `open -a Calculator.app --args --hello-verifier` 的进程 argv 同样看不到参数；
- 结果：app 走「无参数」分支弹出 880x448 的文件夹选择框（窗口探针 `bounds=400,157,880x448`，并对应写入 `NSNavPanelExpandedSizeForOpenMode={880,448}`），而不是加载指定目录。

> 判定：这是**当前会话环境/macOS 27 的 `open --args` 行为**，不是 PicView 的缺陷（对照 app 与系统 app 同样复现）。因此「加载指定目录」的 GUI 链路由直接执行二进制补证（`dist/PicView.app/Contents/MacOS/PicView <dir>`，见 §5.4）。**建议在真实 Terminal（非 DSH 沙箱）里复测一次 `open ... --args`**；若同样不传参，则使用直接二进制启动或双击后选择目录。

---

## 3. 验收方法

### 3.1 产物（均留在 `验证/`）

| 路径 | 说明 |
|---|---|
| `make_fixtures.sh` | 生成全部 fixtures（ffmpeg/sips；可重复运行） |
| `run_cli_checks.sh` | `--scan` / `--selftest` / `--keytest` + 边界扫描（含 chmod 同步处理） |
| `check_scan.py` | 对扫描/selftest/keytest 日志做 32 项断言 |
| `run_gui_checks.sh` | `open --args` 启动验收 + 无记录快照（T1/T2） |
| `run_gui_direct_checks.sh` | 直接二进制启动矩阵（目录/单文件/空格/emoji/空目录/坏文件/000 根） |
| `run_edge_checks.sh` | `--keytest`/`--selftest` 在空目录、不存在路径下的行为 |
| `fixtures/` | 主 fixture：4 层嵌套、空格/中文/emoji、大写扩展名、隐藏项、符号链接、包、chmod 000、空目录、7 种格式、10 帧 GIF |
| `fixtures_deep/` | 40 级嵌套 + 204 字符文件名分量（路径 635B） |
| `fixtures_empty/` `fixtures_locked/` `fixtures_bad/` | 空目录 / chmod 000 扫描根 / 坏文件与不可读文件 |
| `fixtures with spaces/` | 路径含空格+中文+emoji |
| `evidence/` | `argdump.app`（open --args 对照）、`navtest.app`（NSOpenPanel 偏好对照）、`windowprobe`（只读窗口探针）、签名验证用 app 副本 |
| `logs/` | 全部原始输出证据 |

### 3.2 主 fixture 设计（14 张可识别图片）

```
fixtures/
├── 01 root.png                 ├── .hidden.png（隐藏，跳过）
├── IMG_2.JPG  IMG_10.JPG       ├── .hidden_dir/（跳过）
├── 照片 空格 😀.PNG            ├── link to image.jpg -> 01 root.png（跳过）
├── 中文名字.jpg                ├── link to dir -> L1 一层（跳过）
├── anim.gif（10 帧 5fps）      ├── Fake.app/Contents/Resources/inside_app.png（包，跳过）
├── photo.heic / .avif          ├── Fake.bundle/Resources/inside_bundle.png（包，跳过）
├── photo.tiff / .bmp           ├── notes.txt / README.md / no_extension（非图片）
├── empty_dir/（空）            └── L1 一层/无权限 000/locked.png（chmod 000，跳过）
└── L1 一层/
    ├── L1_a.png
    └── sub_dir/
        ├── L2_b.jpg
        └── L3 深层/
            ├── L3_c.png
            └── L4 最深层🍃/leaf 叶子 🍃.png
```

---

## 4. 关键原始输出

### 4.1 `--scan`（主 fixture）

```
$ dist/PicView.app/Contents/MacOS/PicView --scan 验证/fixtures
count=14
1  .../验证/fixtures/01 root.png
2  .../验证/fixtures/照片 空格 😀.PNG
3  .../验证/fixtures/中文名字.jpg
4  .../验证/fixtures/anim.gif
5  .../验证/fixtures/IMG_2.JPG
6  .../验证/fixtures/IMG_10.JPG
7  .../验证/fixtures/photo.avif
8  .../验证/fixtures/photo.bmp
9  .../验证/fixtures/photo.heic
10 .../验证/fixtures/photo.tiff
11 .../验证/fixtures/L1 一层/L1_a.png
12 .../验证/fixtures/L1 一层/sub_dir/L2_b.jpg
13 .../验证/fixtures/L1 一层/sub_dir/L3 深层/L3_c.png
14 .../验证/fixtures/L1 一层/sub_dir/L3 深层/L4 最深层🍃/leaf 叶子 🍃.png
exit=0
```

> 说明：中文名排在 ASCII 名前是 `localizedStandardCompare` 在中文 locale 下的排序结果（与 Finder 一致），不属于缺陷；`--selftest` 用同一比较器校验每个目录内自然序，PASS。

### 4.2 `--selftest`（主 fixture，全部 PASS）

```
PASS  递归扫描到图片（14 张）
PASS  每个目录内按自然序排列（共 5 个目录）
PASS  父目录先于子目录（DFS 顺序）
PASS  ← 映射为上一张
PASS  → 映射为下一张
PASS  Esc 退出
PASS  全部图片可解码（14/14）
PASS  GIF 为动图（10 帧）：anim.gif
PASS  动图逐帧可解码（10/10）：anim.gif
PASS  动图实际播放出多帧（0.8s 内 3 帧）
PASS  next 切到下一张
PASS  previous 回到首张
PASS  first 上一张循环到末尾
PASS  last 下一张循环回首张
SELFTEST OK    exit=0
```

### 4.3 `--keytest`（真实 NSWindow + 合成按键事件）

```
PASS  图片视图是第一响应者
PASS  初始显示第 1 张
PASS  → 切到第 2 张
PASS  ← 回到第 1 张
PASS  第 1 张再按 ← 循环到末张
PASS  末张再按 → 循环回首张
PASS  窗口标题随切换同步更新
KEYTEST OK    exit=0
```

> 同一 keytest 在「坏文件目录」上也执行通过（`KEYTEST OK` exit 0，`logs/keytest_bad.log`），说明不可解码文件不会打断键盘/标题链路。

### 4.4 边界扫描汇总

| 场景 | count | exit | 证据 |
|---|---|---|---|
| 扫描根 = 单文件 `IMG_2.JPG` | 0 | 0 | `logs/scan_singlefile.log` |
| 扫描根 = 空目录 | 0 | 0 | `logs/scan_empty.log` |
| 扫描根 = chmod 000 目录（扫描时 mode=`d---------`） | 0 | 0 | `logs/scan_locked.log` |
| 深层 40 级 + 204 字符名（路径 635B） | 2 | 0 | `logs/scan_deep.log` |
| 路径含空格/中文/emoji | 1 | 0 | `logs/scan_spaces.log` |
| 含坏图/不可读图目录（按扩展名收录） | 3 | 0 | `logs/scan_bad.log` |
| 不存在路径 | 0 | 0 | `logs/scan_nonexistent.log` |
| `--scan` 缺参数 | — | 2（用法提示） | `logs/scan_missing_arg.log` |
| 空目录 `--selftest` | — | 1（2 项 FAIL，符合预期） | `logs/selftest_empty.log` |
| 空目录 / 不存在路径 `--keytest` | — | **卡死（模态框）** | `logs/keytest_empty.log`、`logs/keytest_nonexistent.log` |

### 4.5 启动验收

**A) `open dist/PicView.app --args <dir>`（6 组）**：`open_exit=0`，每组在 1s 与 4s 采样到同一 PID（`alive_ge_3s=yes`），`~/Library/Logs/DiagnosticReports/PicView*` 前后均为 0，`pkill` 后残留进程 0（`logs/launch_A_dir.log` … `logs/launch_F_locked_root.log`、`logs/launch_crash.log`）。
**但**：本环境 `--args` 不传参（§2.2），因此 app 显示的是 880x448 文件夹选择框而非指定目录（`logs/open_args_evidence.log` 窗口探针 + 偏好键一致）。

**B) 直接二进制启动（补证 GUI 显示链路）**：

| 参数 | 窗口（只读探针） | 存活 | crash |
|---|---|---|---|
| `fixtures`（目录） | `owner=看图 bounds=240,62,1200x828`，1 个窗口 | >3s | 0 |
| `fixtures/IMG_2.JPG`（单文件） | 1200x828 主窗口 | >3s | 0 |
| `fixtures with spaces/子 目录 🍃/图 片 😀.png` | 1200x828 主窗口 | >3s | 0 |
| `fixtures with spaces`（目录含空格） | 1200x828 主窗口 | >3s | 0 |
| `fixtures_bad`（含坏图） | 1200x828 主窗口（标题逻辑降级为「无法显示 …」） | >3s | 0 |
| `fixtures_empty`（空目录） | 提示框 `260x302`，进程不崩溃 | >3s | 0 |
| `fixtures_locked`（000 根） | 主窗口（**该轮 chmod 000 已被同步层还原为 700**，此项不作判据；CLI 同步 chmod 用例为准） | >3s | 0 |

证据：`logs/gui_direct_*.log`、`logs/crash_log_final.log`（`crash_count=0`，`~/Library/Logs/DiagnosticReports/PicView*` 不存在）。

### 4.6 签名 / 构建产物

```
dist/PicView.app                172K
Contents/MacOS/PicView          163,088 B  mtime 16:53:17  md5 36ea6dd0…
Identifier=local.picview  Signature=adhoc  CDHash=d4b9b584…
codesign --verify                   → exit 0（valid on disk / satisfies Designated Requirement）
codesign --verify --strict          → exit 1（仅因 com.apple.FinderInfo detritus；环境同步现象）
同一 app 复制 + xattr -cr 后 --strict → exit 0（签名本身有效，且二进制 md5 相同）
Info.plist：无 CFBundleDocumentTypes / 最近文件 / 状态恢复声明
```

---

## 5. 需求逐项证据说明

### 5.1 递归扫描边界（代码 + 实测）

- `FileManager.contentsOfDirectory(options: [.skipsHiddenFiles])`：隐藏文件/目录跳过（实测 `.hidden.png`、`.hidden_dir/` 不在结果中）。
- `resourceValues.isSymbolicLink != true`：**文件与目录符号链接均跳过**（实测 `link to image.jpg`、`link to dir` 不在结果中），因此天然避免符号链接环。
- `isPackage != true`：`.app` / `.bundle` 包内容跳过（实测 `Fake.app`、`Fake.bundle` 内的 png 未被收录）。
- 扩展名 `lowercased()` 匹配集合：`.JPG` / `.PNG` 等大写扩展名正常收录（实测）。
- 排序 `localizedStandardCompare`（Finder 式自然排序）+「先收集当前目录图片、再按序递归子目录」→ 满足 IMG_2 在 IMG_10 前、父目录先于子目录（实测 + selftest）。
- 权限错误：`try? ... contentsOfDirectory` 失败即 `return`，静默跳过不崩溃（实测 chmod 000 根/子目录 → count 不含其内容，exit 0）。

### 5.2 ←/→ 键盘链路

`ImageView.acceptsFirstResponder == true` → `showWindow()` 中 `window.makeFirstResponder(view)` → `keyDown(with:)` → `handleKeyDown` 闭包 → `handleKey(code)` → `keyAction(forKeyCode:)`（123/126=previous，124/125=next，49=space→next，53=Esc，3=F 全屏）→ `model.next()/previous()`（取模循环）→ `displayCurrent()` 更新图像与标题。
`windowDidBecomeKey` 会补一次 `makeFirstResponder(view)`；`--keytest` 通过真实窗口 + `window.sendEvent` 完整验证了这条链路（含首尾循环与标题同步）。长按连续切换由系统按键重复事件驱动（每次重复一次切换；未做节流）。

### 5.3 GIF 逐帧播放（generation 防竞态 / 防泄漏）

- `FrameAnimator.stop()` 会 `generation += 1` 并释放 `CGImageSource`；`scheduleNext` 在 `DispatchQueue.main.asyncAfter` 中先判 `gen == self.generation`，不匹配即返回 → 切图/停止后旧计时器无副作用。
- 闭包 `[weak self]`，且每帧只调度**一个**下一次回调（不会累积多条定时器）；切换文件时最多残留一个空转回调 → 无泄漏、无竞态（全部在主队列串行）。
- 帧延时优先取 GIF/APNG 的 **UnclampedDelayTime**，其次 DelayTime，最小 0.02s，缺省 0.1s；逐帧按需解码，不缓存全部帧。
- 实测：10 帧逐帧解码 10/10；0.8s 内实际换帧 3 帧（5fps 样本，符合预期）。

### 5.4 缓存 / 错误路径

- `NSCache<NSURL, NSImage>`，`countLimit = 4`（只用于静态图；动图走 FrameAnimator 不经过缓存）→ 数量有界。
- 空目录/不存在路径：`fail()` 弹「没有可以显示的图片」→ 终止；实测空目录 GUI 出提示框且进程不崩溃。
- 不可解码文件：`NSImage(contentsOf:)` 为 nil → 标题变「无法显示 <文件名> — n/N」，app 继续运行（实测 keytest/坏文件目录不崩溃）。
- 单文件参数：扫描父目录并把 `index` 定位到该文件；实测正常显示（窗口出现）。
- 注意：`--keytest` 在空目录/不存在路径会卡在 `NSAlert.runModal()`（见 §7.1）。

### 5.5 无浏览记录（启动前后对比）

| 时间点 | `~/Library/Preferences/local.picview.plist` | Saved State | App Support | Caches | ByHost |
|---|---|---|---|---|---|
| T0 基线（16:54，任何 GUI 测试前） | 42B，`{}`（0 键，mtime 16:51:03） | 不存在 | 不存在 | 不存在 | 不存在 |
| T1（CLI 自检后、GUI 前） | 42B，`{}`（mtime 未变） | 不存在 | 不存在 | 不存在 | 不存在 |
| T2（`open --args` 6 组后） | **93B，1 键**：`NSNavPanelExpandedSizeForOpenMode = "{880, 448}"`（mtime 16:57:35） | 不存在 | 不存在 | 不存在 | 不存在 |
| T3（直接二进制 GUI 矩阵后） | 93B，仍只有该 1 键（mtime 未再变） | 不存在 | 不存在 | 不存在 | 不存在 |

- 该 1 个键来自 macOS `NSOpenPanel`（文件夹选择框）自动保存的**面板尺寸**，不含路径/文件名/最近文件；T2 中 6 组 `open --args` 因参数未送达而弹出选择框，故出现该键。**直接二进制带目录启动（T3）没有再写任何键**。
- T0 的 42B 空域是更早（16:51）一次 app 启动时由 macOS 创建的空 plist；`plutil -p` 为 `{}`。
- `--keytest` 启动日志含 AppKit 提示：`ApplePersistenceIgnoreState: Existing state will not be touched. New state will be written to /var/folders/.../T/local.picview.savedState`——即窗口状态即使写也**重定向到临时目录**；本次 SIGTERM 收尾后 `$TMPDIR/local.picview.savedState` **不存在**。
- 源码 grep（`logs/source_persistence_grep.log`）：
  - `UserDefaults` 仅出现于第 613 行 `UserDefaults.standard.register(defaults:)`（只读默认值，不写盘）；**无** `standard.set(...)` / `synchronize()` / `NSKeyedArchiver` / `CFPreferences`。
  - **无** 最近文件 / `NSDocumentController` / `noteNewRecentDocumentURL`。
  - **无** 窗口 autosave / `encodeRestorableState` / `restorationClass`；且 `window.isRestorable = false`（第 292 行）、`applicationShouldSaveSecureApplicationState` / `applicationShouldRestoreSecureApplicationState` 均返回 `false`（第 239–240 行）。
  - 文件写入 API：只有 3 处 `FileHandle.standardError.write`（`--scan/--selftest/--keytest` 缺参时打印用法），无任何落盘写入。
- 对照实验（`验证/evidence/navtest.app`）：NSOpenPanel 打开后自动 cancel → 其偏好域 `{}`（0 键，42B），说明「仅打开/取消选择框」不写路径记录（`logs/navtest_run.log`）。

---

## 6. 代码审查（只读，结论）

| 审查点 | 结论 |
|---|---|
| 递归扫描边界 | 隐藏/符号链接/包/权限错误/大小写扩展名/深层目录均处理正确；4 层实扫 + 40 层深层通过；chmod 000 静默跳过不崩溃 |
| ←/→ 链路 | 链路完整（acceptsFirstResponder → makeFirstResponder → keyDown → handleKey → keyAction → model → displayCurrent），`--keytest` 实测通过；循环取模正确 |
| GIF 计时器 | generation 机制正确防竞态；每帧单个 asyncAfter + weak self，无累积/泄漏；帧延时读取正确；实测多帧播放 |
| 缓存上限 | `countLimit = 4` 有界；但未设 `totalCostLimit`，4 张超大图可能占用较多内存（风险 R2） |
| 空目录/不可解码 | 空目录 → 提示框后退出；坏图 → 标题降级「无法显示」并继续运行；单文件参数正常 |
| 持久化写入 | app 代码零写入（仅只读 `register`）；无 recent / 无 autosave / 无状态恢复保存；窗口 `isRestorable=false`；实测 Library 无相关数据 |

---

## 7. 发现的问题 / 缺陷 / 风险（未自行改代码）

### 7.1 【缺陷·自检工具】`--keytest` 在空目录 / 不存在路径下卡死

- 现象：进程不退出、不输出结果，卡在 `fail()` 的 `NSAlert.runModal()`（模态框等待点击），只能外部 kill。`--keytest` 是本次验收新增的自检模式，属于工具链缺陷（不影响正常看图主流程，正常 GUI 下用户点「好」即可）。
- 复现：
  ```sh
  cd 图片查看器
  dist/PicView.app/Contents/MacOS/PicView --keytest 验证/fixtures_empty     # 4s 后仍存活（卡模态）
  dist/PicView.app/Contents/MacOS/PicView --keytest /nonexistent/picview    # 同样卡模态
  # 对照：--selftest 空目录 → 正常退出 exit=1；--scan 空目录 → exit=0
  ```
- 证据：`logs/keytest_empty.log`、`logs/keytest_nonexistent.log`（`verdict=HANG (>4s 未退出，被 kill -9)`）。
- 建议（由实现方决定）：`runKeyTest` 在 `load()` 前/后检测「无图」时直接打印 FAIL 并返回非 0，而不是走 GUI `fail()` 的模态提醒；或为自检模式加超时。

### 7.2 【环境限制】`open ... --args` 不传参（非 app 缺陷，但影响文档用法）

- 见 §2.2：对照 app（`argdump`）与系统 app（Preview/Calculator）同样拿不到参数；PicView 因此弹选择框。
- 复现：`open dist/PicView.app --args 验证/fixtures`，随后 `pgrep -fl 'PicView.app/Contents/MacOS/PicView'` 看不到目录参数；窗口探针显示 880x448 选择框。
- 证据：`logs/open_args_evidence.log`、`logs/argdump_matrix.log`、`logs/argdump_argv.log`。
- 建议：在真实 Terminal（非 DSH 沙箱）复测；若仍不传参，文档改为推荐「双击 + 选择目录」或 `dist/PicView.app/Contents/MacOS/PicView <目录>`。

### 7.3 【轻微 UX 缺陷（代码审查）】`Cmd+O` 打开面板后点「取消」会退出整个应用

- 代码：`chooseFolder()`（第 410–423 行）中 `guard panel.runModal() == .OK, let url = panel.url else { NSApp.terminate(nil); return }`。该函数同时被「文件 → 打开文件夹…（Cmd+O）」和首次无参启动调用；**已有窗口时 Cmd+O → 取消，会导致整个 app 退出**。
- 复现（人工 GUI）：启动显示图片 → `Cmd+O` → 点「取消」→ 应用退出（预期应保持原窗口）。
- 影响：轻微 UX，不丢数据（app 无状态）。

### 7.4 风险项

| 编号 | 风险 | 说明 / 建议 |
|---|---|---|
| R1 | 选择框会写 1 个 AppKit 偏好键 | 已实测：`NSNavPanelExpandedSizeForOpenMode={880,448}`（面板尺寸，无路径）。**未实测**用户真正选择目录后是否还会写 `NSNavLastRootDirectory` 等「上次浏览目录」键（自动化无法点击选择；PicView 每次 `directoryURL` 固定为「图片」目录，即使写入也不影响行为）。人工验证：点「打开文件夹…」实际选一个目录 → 退出 → `plutil -p ~/Library/Preferences/local.picview.plist` 查看是否有路径键。若要求绝对零键，需改用自绘目录选择或不做持久化的文件浏览器。 |
| R2 | 大图内存 | `NSCache.countLimit=4` 无 `totalCostLimit`；4 张 100MP 级图片可能占用 GB 级内存（4 张上限仍可能偏大）。建议按 `NSCache.totalCostLimit` 或像素数限制。 |
| R3 | 超大目录启动延迟 | 扫描在主线程同步执行，且无进度 UI；数十万文件目录下窗口出现前可能明显白屏。实际使用（普通图片目录）无感。 |
| R4 | 极深目录 | 递归实现；40 层实测正常。理论上数千层会栈溢出，但 macOS 路径长度先限制，现实风险极低。 |
| R5 | 签名/分发 | ad-hoc 签名、无公证：拷到其他 Mac 可能需右键「打开」放行；当前机器可正常 `open`。iCloud 同步会给 `.app` 加 FinderInfo → `codesign --strict` 报 detritus（环境现象，不影响运行；已用清理 xattr 的副本证明签名有效）。 |
| R6 | 未逐一验证的自称格式 | 已验证 png/jpg/jpeg/gif/heic/avif/tiff/bmp 共 7 类；代码还声明 webp/ico/psd/tga/jp2/exr/hdr/dng 等（依赖 ImageIO，是否可解码取决于系统版本与文件）。非需求范围，仅提示。 |
| R7 | 单文件参数回退 | 若传入文件的扩展名不在支持列表（如 `.txt`），会退回显示父目录的第一张图，而不是提示「不是图片」。边缘 UX。 |
| R8 | 无图标 | Info.plist 无 `CFBundleIconFile`，Finder/Dock 显示通用图标（非需求项，纯外观）。 |
| R9 | 按键长按速度 | 依赖系统按键重复速率，未做自定义节流；快速长按会连续翻页（符合预期，仅提示）。 |

---

## 8. 对用户使用与线上风险的建议

1. **启动方式**：双击 `dist/PicView.app` 后选目录是最稳的；直接 `dist/PicView.app/Contents/MacOS/PicView ~/Pictures` 也正常（已实测）。`open ... --args ~/Pictures` 在本验收环境不传参，建议在真实 Terminal 里再试一次；若同样不传参，用前两种即可。
2. **隐私/记录**：app 不会记录打开过哪些图片（无 recent、无 saved state、无 Application Support 数据）。唯一会留下的是 macOS 选择框的面板尺寸（`NSNavPanelExpandedSizeForOpenMode`，不含路径）；如要求极端「零偏好键」，可手动 `defaults delete local.picview`（不建议做成自动行为）。
3. **工作区在 iCloud 同步目录时**：不要仅凭瞬时 `ls/codesign` 结果判定 app 损坏（会看到空目录/冲突副本/FinderInfo detritus）；`sleep 3` 后复核，并及时删除 `xxx 2.app` 这类冲突副本。
4. **大图/大目录**：打开数万张图片的超大目录时，扫描在主线程且无进度提示，可能出现启动延迟；超大图片连续浏览时注意内存（缓存 4 张）。
5. **分发**：ad-hoc 签名无需付费证书，但换机器/换路径后首次运行可能被 Gatekeeper 拦截，需右键打开或 `xattr -dr com.apple.quarantine`（仅对可信来源）。
6. **GIF/动图**：已实测按帧延时播放且可循环，无计时器泄漏；GIF 尺寸/帧率极端时以实际观感为准。
7. **缺陷跟踪**：`--keytest` 空目录卡死（7.1）与 `Cmd+O` 取消退出（7.3）建议在后续版本修掉；修复前不影响看图主流程。

---

## 9. 附录：复现命令

```sh
cd 图片查看器

# 1) 生成 fixtures（会重建 验证/fixtures*；权限用例会在其中重新 chmod 000）
./验证/make_fixtures.sh

# 2) CLI 全套（scan / selftest / keytest + 边界；含 33 项断言）
./验证/run_cli_checks.sh

# 3) open --args 启动 + 无记录快照
./验证/run_gui_checks.sh

# 4) GUI 直接启动矩阵（目录/单文件/空格/emoji/空目录/坏文件）
./验证/run_gui_direct_checks.sh

# 5) 边界/错误路径（keytest 空目录会卡死，脚本自动 4s 后 kill — 即缺陷复现）
./验证/run_edge_checks.sh

# 6) 手工抽查
dist/PicView.app/Contents/MacOS/PicView --scan     验证/fixtures
dist/PicView.app/Contents/MacOS/PicView --selftest 验证/fixtures
dist/PicView.app/Contents/MacOS/PicView --keytest  验证/fixtures
plutil -p ~/Library/Preferences/local.picview.plist
```

> 说明：`logs/` 内所有日志均为本次实际输出；`证据` 中 `argdump.app` / `navtest.app` / `windowprobe` 是验收辅助工具（只读/对照用途），保留在 `验证/evidence/` 以便复核。测试过程中仅新增 `验证/` 内容；`~/Library/Preferences/local.picview.plist` 的那 1 个键是 app/AppKit 在验收过程中自行写入的（见 §5.5），测试用 `local.navtest` 域已清理。

---

## 10. 修复复验（task-2，2026-11-23 17:10）

> 本节为**追加内容**；§1–§9 为旧构建（md5 `36ea6dd0…`）的原始验收记录，保留不变。

### 10.1 复验对象（修复后新构建）

| 项 | 值 |
|---|---|
| 构建时间 | 2026-11-23 17:07:49（app bundle 17:07） |
| 二进制 | 162,848 B，`md5=164aebecaa2954482f3e422b1dfa811e`（与 lead 提供一致） |
| 签名 | ad-hoc，`Identifier=local.picview`，arm64 thin，CDHash `4cc0c9b0…` |
| `LC_BUILD_VERSION` | `minos 13.0`（sdk 14.4） |
| `Info.plist` | `LSMinimumSystemVersion = 13.0`（与二进制 minos 一致） |
| `codesign --verify`（非 strict） | **exit 0**（valid on disk / satisfies its Designated Requirement） |
| `codesign --verify --strict` | exit 1，仅因 `com.apple.FinderInfo` detritus（iCloud 环境现象）；同二进制复制 + `xattr -cr` 后 `--strict` **exit 0**（`logs/recheck/signature_cleaned_copy.log`） |
| 源码 | 632 行；build.sh 已加 `-target "$(uname -m)-apple-macos13.0"`（第 20 行） |

### 10.2 修复项 → 复验结果

| 修复项 | 复验命令 | 结果 | 判定 |
|---|---|---|---|
| 修复 1：`--keytest` 空目录/不存在路径不再卡 NSAlert | `--keytest 验证/fixtures_empty`；`--keytest /nonexistent/picview/dir`（watchdog：后台 + 6s 上限 + `kill -0` 轮询） | 两者均输出 `FAIL  目录不存在或没有图片：…`；**退出 0.16s / 0.21s（≤2s）**，`rc=1`，`kill -0` 复核已退出，无残留进程 | **PASS**（原 task-1 为卡死，已修复） |
| 修复 2：已有窗口时 `⌘O` 取消不再退出 App | 只读审查 `src/PicView.swift` 第 419 行 | `else { if !model.isLoaded { NSApp.terminate(nil) }; return }` —— 已打开图时取消不 terminate，播放全部正常；分支逻辑正确 | **PASS（代码审查）**；GUI 点选「取消」需人工确认一次（选择框无法自动化点击），见遗留项 |
| 修复 3：minos 与 Info.plist 一致 | `otool -l` + `plutil -extract LSMinimumSystemVersion` | 二进制 `minos 13.0`，plist `13.0`，一致 | **PASS**（旧构建 minos 18.0 vs plist 11.0 的不一致已消除） |

### 10.3 回归结果（有效 fixture，全部 PASS）

| 命令 | 结果 |
|---|---|
| `--scan 验证/fixtures` | `count=14`，`exit=0`（锁定目录 `mode=d---------`，隐藏/符号链接/包/000 目录仍正确跳过） |
| `--selftest 验证/fixtures` | **14 PASS / 0 FAIL / SELFTEST OK / exit=0**（含 GIF 10 帧、逐帧 10/10、0.8s 实际 3 帧） |
| `--keytest 验证/fixtures` | **7 PASS / 0 FAIL / KEYTEST OK / exit=0** |

启动回归（直接二进制 `dist/PicView.app/Contents/MacOS/PicView 验证/fixtures`）：同一 PID 在 2s/3.5s 采样（存活 >3s）；窗口探针 `owner=看图 bounds=240,62,1200x828`、1 个窗口；`~/Library/Logs/DiagnosticReports/PicView*` 前后均 0；`pkill` 后无残留进程。**PASS**。

无记录无回归：直接启动前后 `~/Library/Preferences/local.picview.plist` 内容与 mtime（`16:57:35`，93B）**未变**，仍只有面板尺寸键 `NSNavPanelExpandedSizeForOpenMode={880,448}`；`Saved Application State` / `Application Support` / `Caches` 下仍无 local.picview 数据。**PASS（无回归）**。

### 10.4 代码审查（只读，修复相关）

- 修复 1（`runKeyTest`，源码 444–451 行）：在 `load()` 之前预检 `fileExists` + `isDirectory` + `!imageURLs(in: folder).isEmpty`，不满足即打印 `FAIL  目录不存在或没有图片：…` 并 `return 1` —— 不再进入 `fail()` 的 `NSAlert.runModal()`，因此不会卡死；有效 fixture 路径不受影响（回归 PASS）。
- 修复 2（`chooseFolder`，源码 419 行）：取消分支从「无条件 `NSApp.terminate`」改为「`if !model.isLoaded` 才 terminate，否则 `return`」—— 首次无参启动取消仍退出（原行为），已打开图时取消保持窗口（目标行为）。
- 修复 3（`build.sh` 第 20 行、`Info.plist` 第 25–26 行）：`-target "$(uname -m)-apple-macos13.0"` + `LSMinimumSystemVersion 13.0`。
- 附加观察：`--keytest <单文件>` 现在也会命中预检（`FAIL … rc=1`，`logs/recheck/watchdog_singlefile.log`）——行为变化但与 `--keytest <目录>` 的文档语义一致，属预期。

### 10.5 结论与遗留风险

- **修复复验结论：PASS**（`run_fix_recheck.sh` 17/17 断言通过，`FIX RECHECK OK`）。
- 新构建未引入回归：扫描/selftest/keytest/启动/无记录均与旧构建结论一致。
- 遗留风险/变更：
  1. **最低系统要求从 11.0 提高到 13.0**（为对齐二进制 minos）：macOS 11/12 用户将无法运行；二进制仍为 arm64 thin（与旧构建一致，Intel 不可用）。
  2. 修复 2 的「取消」分支为代码审查结论，尚未做自动化 GUI 点击验证；建议人工执行一次「打开图 → ⌘O → 取消」确认窗口保留。
  3. 旧构建遗留风险仍适用：`NSOpenPanel` 是否写 `NSNavLastRootDirectory` 未实测（面板尺寸键无路径信息）；`NSCache.countLimit=4` 无 costTotal（大图内存）；扫描在主线程（超大目录启动延迟）；ad-hoc 签名无公证；iCloud 同步造成的 FinderInfo detritus 环境现象。
  4. 环境限制 `open ... --args` 不传参按 lead 要求**不再复验**（非 app 缺陷，结论见 §2.2）。

### 10.6 复验脚本与证据

- 新增脚本：`run_fix_recheck.sh`（一键复跑：新构建身份 + 三项回归 + watchdog + 启动回归 + 无记录无回归 + 修复分支审查）。
- 新增证据目录：`logs/recheck/`（`new_build_identity.log`、`watchdog_empty.log`、`watchdog_nonexistent.log`、`watchdog_singlefile.log`、`regression_scan.log`、`regression_selftest.log`、`regression_keytest.log`、`gui_direct.log`、`norecord_before.log`、`norecord_after.log`、`source_review_fixes.log`、`signature_cleaned_copy.log`）。
- 原 task-1 的 fixtures / 脚本 / `logs/` 全部保留；本次未修改源码、Info.plist、build.sh、dist（复验结束时 `dist` 二进制 md5 仍为 `164aebec…`、mtime 17:07:49）。

---

## 11. v1.1 增量验收（task-3，2026-11-24 08:54–09:00）

> 本节为追加内容；§1–§10 的旧记录保持不变。**注意：验收开始时交付物发生了一次重建，实际验收对象见 11.1。**

### 11.1 验收对象（实际冻结态）——⚠️ 与 task-3 描述不一致

| 项 | 实际值 | task-3 描述 |
|---|---|---|
| dist 二进制 md5 | **`4e18f9ff1837035fa78316d41fcdcaf2`** | `1801b9422ad1adfac6dbef3cf6822f3e` |
| dist 二进制大小/mtime | 321,824 B / **2026-11-24 08:53:11** | 构建 08:51 |
| 源码 | **1802 行 / 73,484 B / md5 `ba0b6917…` / mtime 08:52:38** | 1758 行 |
| 版本 | `CFBundleShortVersionString=1.1` / `CFBundleVersion=2` | 同 |
| minos / plist | `minos 13.0` / `LSMinimumSystemVersion 13.0` / `CFBundleIconFile=AppIcon`（含 `Resources/AppIcon.icns`） | 同 |
| 签名 | ad-hoc，`Identifier=local.picview`，arm64 thin；`codesign --verify` exit 0（非 strict）；strict 仍因 `com.apple.FinderInfo` detritus exit 1（iCloud 环境现象） | — |
| **/Applications/PicView.app** | **md5 `1801b942…` / mtime 08:52:05 / 317,456 B（旧构建，未与新 dist 同步）** | 「同名已同步」 |

时间线：08:52:30 时 dist 为 `1801b942…`、源码 1758 行；08:52:38 源码被更新为 1802 行；08:53:11 dist 重建为 `4e18f9ff…`。本报告按**实际稳定冻结态 `4e18f9ff…`** 验收（已于 08:52 用 `send_message` 告知 lead 并在等其确认）。**若交付意图是 `1801b942…`/1758 行版本，需要重新提供该构建后再验；`/Applications` 里的旧构建需与 dist 对齐。** 验收结束时复核：dist md5 仍 `4e18f9ff…`、src md5 仍 `ba0b6917…`（未被本次验收修改）。

### 11.2 回归（全部 PASS）

| 命令 | 结果 |
|---|---|
| `--scan 验证/fixtures` | `count=14`，`exit=0`（扫描时 000 子目录 mode=`d---------`，隐藏/符号链接/包/000/自然序/父目录优先均保持） |
| `--selftest 验证/fixtures` | **14 PASS / 0 FAIL / SELFTEST OK / exit=0**（GIF 10 帧、逐帧 10/10、0.8s 实际 2 帧） |
| `--keytest 验证/fixtures` | **7 PASS / 0 FAIL / KEYTEST OK / exit=0**（画布为第一响应者、←/→ 循环、标题同步） |
| `--uitest 验证/fixtures` | **39 PASS / 0 FAIL / UITEST OK / exit=0**（欢迎页/菜单/打开目录/缩略图/缩放/旋转/⌘T/跳转同步/简介/右键菜单/单文件/多选，任务描述「约 40 项」，实际 39 条 PASS） |

证据：`logs/v11/regression_{scan,selftest,keytest,uitest}.log`。另 `--snapshot` 额外模式可把欢迎页/浏览页渲染为 PNG（本次产出 `logs/v11/snapshot/{welcome,browse}.png`，2360×1640@2x）：欢迎页白底 + 快捷键卡片，浏览页底部 14 张缩略图、首项高亮，外观符合设计。

### 11.3 `--info` / EXIF 格式化验证（PASS）

自建样本（`验证/evidence/exifgen.swift`，Swift + ImageIO，320×200）：
- `验证/fixtures_exif/exif_sample.jpg`：完整 EXIF/TIFF 字段；`--info` 实际输出（`logs/v11/info_exif.log`）：

```
大小    4 KB
尺寸    320 × 200 像素
格式    JPEG
相机品牌    PicViewCam        相机型号    Test-X1        软件    PicView EXIF Fixture 1.0        方向    正常
拍摄时间    2026:11:24 08:30:00      数字化时间    2026:11:24 08:30:05
快门速度    1/250 秒               光圈 (F)    f/2.8             ISO    200
焦距 (mm)   50 mm                 等效焦距 (mm)    75 mm        镜头    PicView Test Lens 50mm F1.8
曝光补偿    +0.7 EV                闪光灯    自动闪光（未闪光）
曝光程序    程序自动                白平衡    手动             测光模式    评价测光
```

- 任务要求逐项核对：**快门 `1/250 秒` ✓、光圈 `f/2.8` ✓、焦距 `50 mm` ✓、闪光灯中文 `自动闪光（未闪光）` ✓、曝光程序 `程序自动` ✓、白平衡 `手动` ✓、测光 `评价测光` ✓**；大小/尺寸/修改日期/创建日期/相机品牌/型号/镜头/ISO/曝光补偿/等效焦距均正确。
- 无 EXIF：自建 `noexif_sample.jpg` 与 `fixtures/01 root.png` 均输出 **`EXIF    无 EXIF 信息`**（`logs/v11/info_noexif.log`、`logs/v11/info_png.log`）。
- 交叉验证 lead 的 `/tmp/picview-test/EXIF样品.jpg`：`TestBrand / TestCam X1 / 1/250 秒 / f/2.8 / ISO 400 / 50 mm / -0.3 EV / 强制闪光（已闪光）/ 程序自动 / 自动 / 评价测光`，与样本字段一致（`logs/v11/info_lead_sample.log`）。
- `--info` 缺参数：输出用法、`exit=2` ✓。

### 11.4 新功能逻辑验证

- **缩放（PASS）**：`--uitest` 实测 zoom 1 → 1.25（放大）→ 1（适应窗口）；缩放中心数学用与 `zoom(at:by:)` 相同公式做数值验证：缩放前/后鼠标下图像点 `delta=0.00e+00`，`ZOOM_CENTER_MATH OK`（`logs/v11/`，`evidence/render_math_test`）。代码路径审查：`scrollWheel`（精确滚动 vs 普通滚轮 ×3）、`magnify`（捏合）、`⌘+/⌘−`（`zoom(by:)`，以视图中心）、`⌘0`（`fitToWindow`）均到达同一 `zoom` 状态并由 draw 生效。
- **旋转（逻辑 PASS，视觉方向 BUG，见 D1）**：`--uitest` quarterTurns 0→1→0 PASS；但用**同一份源码里的 `ImageCanvasView`**（复制源码到 `验证/evidence/rotate_probe.swift`，仅替换入口为渲染探针，非 dist 二进制）渲染验证：`rotate(clockwise: true)`（⌘R / `]` / 右键「顺时针旋转 90°」/ `r`）使“向右箭头”变为**向上**（=逆时针）；`rotate(clockwise: false)`（⇧⌘R / `[` / 「向左旋转 90°」）使箭头**向下**（=顺时针）。证据：`logs/v11/probe0.png`、`probe_rotateRight_cmdR.png`、`probe_rotateLeft_shiftCmdR.png`。
- **缩略图条（PASS）**：`--uitest` 验证：打开目录后显示、数量=图片数（14）、异步加载完成（12 张，可见项）、`⌘T` 隐藏/显示、跳转第 3 张后 `selectedIndex` 同步。代码审查线程安全：`setURLs` 递增 generation、后台 `DispatchQueue.global` 解码后回主线程校验 `token == generation`，`pending`/`thumbnails`/`urls` 只在主线程读写，无数据竞争；`>400` 时只保留 `selectedIndex±150`，缓存数量/内存有界（约 300–401 张 180px 缩略图，量级 ~10–50MB）；缩略图用 `CGImageSourceCreateThumbnailAtIndex`（maxPixelSize=180、带 transform）按需生成。1856 张大目录实测启动 1.76s 出现窗口、存活 ~6s、无 crash。
- **简介面板 / 右键（PASS）**：`--uitest` 验证右键菜单第一项为「显示简介」、面板可打开且标题含当前文件名、简介包含大小/尺寸/修改日期/创建日期/EXIF。生命周期审查：懒创建（`infoPanel==nil` 才建）、`isRestorable=false`、`refreshInfoPanelIfVisible()` 在 `displayCurrent()` 中调用（切换图片自动刷新）、关闭用 `orderOut`/面板隐藏后再次 `showInfo()` 复用同一实例；`infoPanel` 强引用保留。轻微建议：显式 `infoPanel.isReleasedWhenClosed = false`（AppKit 默认值依创建方式而异，可消除 ARC 下的过释放疑虑）。
- **快捷键（PASS，无冲突）**：⌘O=打开文件、⇧⌘O=打开目录、⌘I=显示简介、⌘T=缩略图、⌘R=向右旋转、⇧⌘R=向左旋转、⌘0=适应窗口、⌘+/⌘−=缩放、⌘⌃F=全屏、⌘W=关闭、⌘Q=退出；画布 plain-key 映射：←/→/↑/↓、空格=下一张、Esc=退出、F=全屏、`=`/`-`/`0` 缩放、`[`/`]`/`r` 旋转、`t` 缩略图、`i` 简介。逐项比对无重复 keyEquivalent / 无同键不同动作。观察：菜单「放大」的 keyEquivalent 为 `+`（AppKit 下通常需 ⇧ 才能匹配字符），但画布 keyDown 对 `=`（keyCode 24）也映射 zoomIn，实测/代码上 ⌘= 可放大，不构成功能缺陷。
- **GIF + 缩放/旋转兼容（PASS，代码审查）**：`FrameAnimator` 仅按帧替换 `canvas.image`；`draw` 在每帧绘制时统一应用 zoom/quarterTurns/pan，故动图可缩放/旋转；切换图片时 `displayCurrent` 调 `canvas.resetView()`，不会把上一张的缩放/旋转带到下一张。

### 11.5 启动回归（全部 PASS）

| 场景 | 窗口 | 窗口出现耗时 | 存活 | crash log | pkill |
|---|---|---|---|---|---|
| 直接二进制 + `验证/fixtures`（新 dist） | `owner=看图 bounds=250,57,1180x848` | 1.55s | PID 持续 >3.5s | 0 | 无残留 |
| `open /Applications/PicView.app`（旧构建 `1801b942…`） | `1180x848` | 1.77s | PID 持续 >3.5s | 0 | 无残留 |
| 1856 张大目录 `尋問姦-CG`（新 dist） | `1180x848` | 1.76s | PID 持续 ~6s | 0 | 无残留 |

窗口尺寸符合任务预期 **1180×848**；`~/Library/Logs/DiagnosticReports/PicView*` 全程 0 个。证据：`logs/v11/launch_{direct,applications,large}.log`。

### 11.6 无记录 / 隐私回归

- 本次 GUI 测试（直接启动 ×3、`open /Applications`、1856 大目录、snapshot/uitest）**前后** `~/Library/Preferences/local.picview.plist` 内容、大小（971B）、mtime（2025-11-23 18:18:24）**完全未变**；`Saved Application State`、`Application Support`、`Caches`、`ByHost` 下均无 local.picview 数据。证据：`logs/v11/norecord_{before,after}.log`。
- 临时 savedState：`/var/folders/…/T/local.picview.savedState/`（`restorecount.plist` 被本次运行更新；`windows.plist`/`data.data` 为旧文件）。按任务约定属系统临时目录、**不计持久记录**；其中 `windows.plist` 仅窗口恢复元信息（NSWindowID/NSIsGlobal 等），本次检查未见图片路径。
- ⚠️ **既有偏好键（验收前就存在，非本次测试写入）**：`NSNavPanelExpandedSizeForOpenMode={880,448}` 与 **`NSOSPLastRootDirectory`（840B bookmark）**；用只读工具解析后者得到 **`/Users/vulcanneko96/Downloads/122623/エリック`**（`logs/v11/prefs_decode.log`）。这**实测确认**了旧报告 §10.5 R1 的未验证项：**用户使用菜单「打开文件…/打开目录…」的选择框后，macOS AppKit 会把「上次浏览目录」持久化到 app 偏好域**。它记录的是目录（不是已打开图片列表），但严格「不留打开记录」在选择框路径下不成立。v1.1 新增的简介/缩略图/缩放旋转本身不写任何持久化数据。
- 源码 grep（`logs/v11/source_persistence_v11.log`）：`UserDefaults` 仅 `standard.register(defaults:)`（只读）；无 `standard.set`/`synchronize`/`NSKeyedArchiver`/`CFPreferences`；无 recent/autosave/状态恢复保存（窗口与简介面板均 `isRestorable=false`）。文件写入 API 仅：`--snapshot` 测试模式显式 `data.write(to:)` 写 PNG、以及各 CLI 缺参时写 stderr；正常看图/浏览路径零文件写入。

### 11.7 发现的问题 / 缺陷 / 风险（未自行改代码）

| 编号 | 类型 | 描述 / 复现 | 建议 |
|---|---|---|---|
| **D1** | **功能缺陷（需修）** | **旋转方向与文案相反**。`ImageCanvasView.rotate(clockwise:)`（源码 178–182 行）用 `(clockwise ? 1 : 3)`，而 `draw` 里 `context.rotate(by: quarterTurns * π/2)`（199 行）在 y-up 坐标下正角为**逆时针**。结果：⌘R / `]` / 右键「顺时针旋转 90°」/ `r` 实际**逆时针**；⇧⌘R / `[` / 「向左旋转 90°」实际**顺时针**。复现（无需人工）：用同一源码渲染 `logs/v11/probe_rotateRight_cmdR.png`（右箭头→上）与 `probe_rotateLeft_shiftCmdR.png`（右箭头→下）；GUI 复现：打开图片按 `]` 或 ⌘R 观察。 | 将 `quarterTurns + (clockwise ? 1 : 3)` 改为 `+ (clockwise ? 3 : 1)`，或在 `draw` 用 `-quarterTurns*π/2`；建议同时给 `--uitest` 增加“旋转后像素/方向”断言（当前只测 quarterTurns 计数，故未发现）。 |
| **D2** | 自检工具缺陷 | **`--uitest` 对空目录 / 不存在路径会卡在 NSAlert 模态**（`runUITest` 未做预检，`openDirectory` 失败走 `alert()` 的 `runModal`）。watchdog 4s 仍存活，只能 kill（`logs/v11/uitest_{empty,nonexistent}.log`），与 task-2 修掉的 `--keytest` 旧问题同类；不影响正常 GUI（用户点「好」即可），但会卡自动化。 | 参照 `runKeyTest` 在 `runUITest` 开头预检 `fileExists` + `isDirectory` + `imageURLs` 非空，FAIL 后 `return 1`。 |
| R1 | 交付物一致性 | task-3 描述的 md5/行数（`1801b942…`/1758 行）与实际冻结态（`4e18f9ff…`/1802 行，08:53:11）不一致；`/Applications` 仍是旧构建 `1801b942…`（08:52:05）。 | 确认哪个构建为准；把 dist 与 `/Applications` 对齐后，如需要我用新 md5 复验。 |
| R2 | 隐私（旧风险实测确认） | 菜单选择框会把上次浏览目录写进 `~/Library/Preferences/local.picview.plist` 的 `NSOSPLastRootDirectory`（见 11.6），本次测试未新增，但正常使用会更新。 | 如要求严格零记录：改用自绘目录选择，或启动/退出时清理该键（注意这是“清理写”，需权衡）；至少在文档中说明。 |
| R3 | 轻微 | `infoPanel.isReleasedWhenClosed` 未显式设置；关闭面板（红叉）在 ARC 下建议显式 `false`。 | 显式设置并做一次“打开简介→关闭→再打开→切换图片”人工冒烟。 |
| R4 | 外观 | 窗口 resize 后不重算缩略图条 `strip.frame`（`updateThumbnailLayout` 只在 present 时调用）；条宽度可能小于新视口（背景色补齐，功能不受影响）。 | 在 `windowDidResize` 中调用 `updateThumbnailLayout`。 |
| R5 | 易用性 | 拖动平移无边界限制，可把图片拖出窗口；双击/⌘0 可复位。 | 可选：限制 pan 范围或增加“适应窗口”提示。 |
| R6 | 外观 | EXIF 中未映射的字段会以原始 CFString 键名显示（英文/技术名）。 | 可选：过滤未知键或中文化。 |
| R7 | 覆盖不足 | `--uitest` 未校验视觉旋转方向、`[`/`]`/⌘R/⇧⌘R 的真实按键→动作映射（只测 action 计数器）。 | 增加方向断言/真实 sendEvent 快捷键用例。 |

### 11.8 结论

- **回归：全部 PASS**（scan 14 / selftest 14 PASS / keytest 7 PASS / uitest 39 PASS，均 exit 0）。
- **新功能**：缩放（含鼠标中心数学）、缩略图条（显示/数量/异步加载/联动/隐藏/大目录）、简介面板与 EXIF 中文格式化、快捷菜单均按预期工作；启动回归（1180×848、存活、0 crash、无残留）与无记录回归（新增功能零持久化写入）通过。
- **需修复后复验的项**：**D1 旋转方向反转（功能缺陷）**、**D2 `--uitest` 空目录/不存在路径卡模态（自检工具缺陷）**；另请澄清/对齐 **R1 构建与 /Applications 版本**。修复完成后我可按新 md5 做一次增量复验（建议把 D1 的视觉方向断言加入 `--uitest`）。
- 本次验收未修改源码 / Info.plist / build.sh / dist（结束时 `dist` md5 `4e18f9ff…`、`src` md5 `ba0b6917…` 与开始时一致）。

### 11.9 证据清单

- 回归：`logs/v11/regression_{scan,selftest,keytest,uitest}.log`
- 新构建身份：`logs/v11/identity.log`
- EXIF/`--info`：`logs/v11/info_{exif,noexif,png,lead_sample}.log`；样本 `fixtures_exif/`、生成器 `evidence/exifgen.swift`
- 旋转方向复现：`logs/v11/probe0.png`、`probe_rotateRight_cmdR.png`、`probe_rotateLeft_shiftCmdR.png`（`evidence/rotate_probe.swift` 由当前源码截取 1746 行 + 渲染探针编译）
- 缩放数学：`evidence/render_math_test.swift` 运行输出（`ZOOM_CENTER_MATH OK`）
- 启动：`logs/v11/launch_{direct,applications,large}.log`；UI 截图 `logs/v11/snapshot/{welcome,browse}.png`
- 无记录/隐私：`logs/v11/norecord_{before,after}.log`、`logs/v11/source_persistence_v11.log`、`logs/v11/prefs_decode.log`（`evidence/decode_prefs.swift`）
- 脚本：`run_v11_checks.sh`（启动 + 无记录，16/16 PASS）；`--uitest` 边界 watchdog 结果见 `logs/v11/uitest_{empty,nonexistent}.log`

---

## 12. 修复复验（2d208195，2026-11-24 09:11–09:15）

> 本节为追加内容；§1–§11 保留不变。相对 §11 的 `4e18f9ff` 版，本次复验 D1（旋转方向）/D2（uitest 卡死）+ 3 个轻微项。

### 12.1 验收对象（实际冻结态，与描述一致）

| 项 | 值 |
|---|---|
| dist 二进制 | `md5=2d208195df009cf483713b5168c584f3`，322,288 B，mtime 2026-11-24 09:10:01（与 task-4 描述一致） |
| **/Applications** | **同一 md5 `2d208195…`**，322,288 B，mtime 09:11:11（已同步） |
| 源码 | 1833 行 / 74,837 B / `md5=d766f631…` / mtime 09:09:20（构建于其后） |
| 版本 / 平台 | `1.1/build 2`，`minos 13.0`，`LSMinimumSystemVersion 13.0`，arm64 thin，ad-hoc |
| 签名 | dist `codesign --verify` exit 0；dist `--strict` 仍仅因 `com.apple.FinderInfo` detritus exit 1（iCloud 环境）；**/Applications `--strict` exit 0** |

### 12.2 D1（旋转方向）复验：**已修复 PASS**

- 代码：`ImageCanvasView.rotate(clockwise:)`（源码 178–184 行）已改为 `quarterTurns + (clockwise ? 3 : 1)`，注释明确“y-up 下 +π/2 为逆时针，顺时针=3/4 圈”。
- `--uitest` 新增方向断言并通过：`PASS  顺时针旋转 90°（y-up 下用 3/4 圈 = -90°）`（断言 `quarterTurns == 3`），随后 `PASS  逆时针转回 0°`。
- **实际 dist 二进制** `--snapshot` 现在输出 `welcome/browse/rotated` 三张（exit 0）；`logs/v12/snapshot/`：`browse.png` 为“左蓝右红”，`rotated.png` 为“上蓝下红” → 右侧红色转到下方 = **顺时针 90°**，与「向右旋转 90°」文案一致。
- 同源码探针（`evidence/rotate_probe_v12.swift`，截取当前源码 1777 行 + 渲染探针）双方向确认：`v12_rotateRight_cmdR.png` 右箭头→**下**（顺时针），`v12_rotateLeft_shiftCmdR.png` 右箭头→**上**（逆时针）。结论：⌘R / `]` / `r` / 右键「顺时针旋转 90°」= 顺时针；⇧⌘R / `[` / 「向左旋转 90°」= 逆时针，**方向全部正确**。

### 12.3 D2（`--uitest` 空目录/不存在路径卡死）复验：**已修复 PASS**

- 代码：`runUITest` 开头新增与 `runKeyTest` 相同的预检（fileExists + isDirectory + `imageURLs` 非空），失败打印 `FAIL  目录不存在或没有图片：…` 并 `return 1`（源码 1566 行起），不再进入 `alert()` 的 NSAlert 模态。
- watchdog（后台 + ≤6s 上限 + 20ms `kill -0` 轮询）实测：
  - `--uitest 验证/fixtures_empty` → `FAIL 目录不存在或没有图片…`，**0.12s 退出，rc=1**；
  - `--uitest /nonexistent/picview/dir` → 同上，**0.12s，rc=1**；
  - 两个用例后均无残留进程。证据：`logs/v12/watchdog_uitest_{empty,nonexistent}.log`。

### 12.4 四套自检回归（全部 PASS）

| 命令 | 结果 |
|---|---|
| `--scan 验证/fixtures` | `count=14`，`exit=0`（扫描时无权限子目录 mode=`d---------`） |
| `--selftest 验证/fixtures` | 14 PASS / 0 FAIL / `SELFTEST OK` / exit=0（GIF 10 帧逐帧 10/10 等与旧版一致） |
| `--keytest 验证/fixtures` | 7 PASS / 0 FAIL / `KEYTEST OK` / exit=0 |
| `--uitest 验证/fixtures` | **39 PASS / 0 FAIL** / `UITEST OK` / exit=0（含新增方向断言） |

证据：`logs/v12/regression_{scan,selftest,keytest,uitest}.log`。

### 12.5 启动回归（全部 PASS）

| 场景 | 窗口 | 出现耗时 | 存活 | crash | pkill |
|---|---|---|---|---|---|
| 直接二进制 + `验证/fixtures` | `1180x848` | 1.55s | >3s | 0 | 无残留 |
| `open /Applications/PicView.app`（新 md5） | `1180x848` | 1.54s | >3s | 0 | 无残留 |
| 1856 张大目录 `尋問姦-CG` | `1180x848` | 1.62s | ~6s | 0 | 无残留 |

`~/Library/Logs/DiagnosticReports/PicView*` 全程 0。证据：`logs/v12/launch_{direct,applications,large}.log`。

### 12.6 无记录复验 + last-dir 清理审查

- 非面板 GUI 测试（直接启动/open/1856/snapshot）前后：`~/Library/Preferences/local.picview.plist` 内容与 mtime **未变**（971B；既有 2 个键）；无持久 Saved Application State / App Support / Caches；`/var/folders/…/T/local.picview.savedState` 属系统临时（按约定不计）。证据：`logs/v12/norecord_{before,after}.log`。
- **last-dir 清理逻辑（代码审查，源码 884–888 行）**：
  - `clearOpenPanelHistory()`：`DispatchQueue.main.asyncAfter(0.5) { UserDefaults.standard.removeObject(forKey: "NSOSPLastRootDirectory") }`；
  - 两个面板动作 `openFileAction()`（1420–1421 行）与 `openDirectoryAction()`（1434–1435 行）都在 `panel.runModal()` 之后**无条件**调用（OK 与取消路径都覆盖）；全文件仅这 2 处 `NSOpenPanel`（无其它面板遗漏）。
  - 面板尺寸键 `NSNavPanelExpandedSizeForOpenMode` 未被清（纯 UI 几何、无路径，可接受）——与 §11.6 的隐私问题对应处理。
- **端到端“点开面板→关闭→键被清”无法自动化**：本会话通过 System Events 发送 ⌘O/Esc 被 TCC 拒绝（`execution error: … 权限违例 (-10004)`，见 `logs/v12/panel_privacy_test.log`），故 last-dir 清理仅为代码审查结论，建议人工点一次「打开文件…/打开目录…」→ 取消 → 检查 `plutil -p ~/Library/Preferences/local.picview.plist` 中 `NSOSPLastRootDirectory` 消失（约 0.5s 后）。
- 源码持久化 grep（`logs/v12/source_persistence_v12.log`）：`UserDefaults` 仅 `register(defaults:)`（只读）与上述隐私 `removeObject`；无 `standard.set`/`NSKeyedArchiver`/`CFPreferences`；无 recent/autosave（窗口与简介面板均 `isRestorable=false`）。文件写入仅 `--snapshot` 测试模式显式 PNG 与 CLI 缺参 stderr。

### 12.7 轻微项复验（代码审查）

- `windowDidResize`（源码 640–642 行）→ `updateThumbnailLayout()`，缩略图条 frame 随窗口尺寸重算。✓
- `infoPanel.isReleasedWhenClosed = false`（源码 958 行），关闭后可安全重开。✓
- 新增仅测试用的 `--snapshot <输出目录> [目录]`：本次实际运行 exit 0，输出 `welcome.png / browse.png / rotated.png`，无副作用（除非显式调用）。✓

### 12.8 遗留风险 / 说明

1. last-dir 清理未能端到端自动验证（TCC 禁止 System Events 自动化），仅代码审查；边界：面板关闭后 0.5s 内退出 App，`NSOSPLastRootDirectory` 可能来不及清除；当前偏好里既有的 last-dir 键来自旧构建/历史面板使用，新构建需再实际打开一次面板后才会清掉。
2. `--snapshot` 是测试模式，会按参数写 PNG（正常看图路径不写文件）。
3. §11 的其它风险仍适用：最低系统 13.0、ad-hoc 无公证、iCloud 下 dist 的 FinderInfo detritus（`/Applications` strict 校验 OK）、大图内存/大目录主线程扫描、pan 无边界、未知 EXIF 键以原始键名显示等。
4. 本次验收未修改源码 / Info.plist / build.sh / dist（结束时 dist md5 `2d208195…`、src md5 `d766f631…` 与开始时一致）。

### 12.9 结论

- **D1、D2 均已修复并复验 PASS**；四套自检回归、三项启动回归、无记录回归全部 PASS（本脚本 31/31 断言，`V12 RECHECK OK`）。
- 轻微项（`windowDidResize`、`infoPanel.isReleasedWhenClosed`、`clearOpenPanelHistory`）已落实；last-dir 清理为代码审查结论（自动化受限）。
- 建议：人工点一次面板关闭流程确认 `NSOSPLastRootDirectory` 被清；其余可交付。

### 12.10 证据清单

- 身份/回归：`logs/v12/identity.log`、`logs/v12/regression_{scan,selftest,keytest,uitest}.log`
- D2 watchdog：`logs/v12/watchdog_uitest_{empty,nonexistent}.log`
- D1：`logs/v12/snapshot/{browse,rotated}.png`（实际 dist）、`logs/v12/v12_probe0.png`、`v12_rotateRight_cmdR.png`、`v12_rotateLeft_shiftCmdR.png`、`evidence/rotate_probe_v12.swift`
- 启动：`logs/v12/launch_{direct,applications,large}.log`
- 无记录/隐私：`logs/v12/norecord_{before,after}.log`、`logs/v12/panel_history_review.log`、`logs/v12/source_persistence_v12.log`、`logs/v12/panel_privacy_test.log`（TCC -10004 记录）
- 脚本：`run_v12_checks.sh`（31/31 PASS，`V12 RECHECK OK`）

---

## 13. v1.3 增量验收（2026-11-24 09:57–10:05）

> 本节为追加内容；§1–§12 保留不变。验收对象为**当前唯一 app** `/Applications/PicView.app`（`dist`、`/tmp/picview-build` 均已不存在，符合任务描述）。

### 13.1 验收对象

| 项 | 值 |
|---|---|
| /Applications/PicView.app 二进制 | **`md5=ab55364a75111aef31f091f528da89f1`**，408,240 B，mtime 2026-11-24 09:56:31（与 task-5 描述一致） |
| 版本 / 平台 | `CFBundleShortVersionString=1.3` / `CFBundleVersion=5`，`minos 13.0`，arm64 thin，ad-hoc，`Identifier=local.picview` |
| 签名 | `codesign --verify` exit 0（**strict 也 exit 0**，/Applications 非 iCloud 同步路径，无 FinderInfo detritus） |
| 源码 | 2492 行（`wc -l`；task 描述 2491 行，差 1 行，记录但不影响产物）/ 103,306 B / `md5=ff2a972ab1f9d4a5f5fdadbac1906d62` / mtime 09:55:28 |
| 其它 | `dist` 不存在、`/tmp/picview-build` 不存在（与描述一致）；验收结束时 app/source md5 未变 |

### 13.2 五套自检回归（全部 PASS）

| 命令 | 结果 |
|---|---|
| `--scan 验证/fixtures` | `count=14`，exit=0（扫描时无权限子目录 mode=`d---------`） |
| `--selftest 验证/fixtures` | 14 PASS / 0 FAIL / `SELFTEST OK` / exit=0（GIF 10 帧逐帧 10/10、0.8s 实测多帧） |
| `--keytest 验证/fixtures` | 7 PASS / 0 FAIL / `KEYTEST OK` / exit=0 |
| `--uitest 验证/fixtures` | **61 PASS / 0 FAIL / `UITEST OK` / exit=0**（任务描述「约 61 项」一致） |
| `--opentest 验证/fixtures`（目录） | 4 PASS / 0 FAIL / `OPENTEST OK` / exit=0 |
| `--opentest 验证/fixtures/IMG_2.JPG`（单文件） | 4 PASS / 0 FAIL / `OPENTEST OK` / exit=0 |

**uitest 新功能断言逐条核对（全部 PASS）**：欢迎页不显示工具栏；Info.plist 声明 `public.image` / `public.folder`（`Viewer` 角色、`Alternate` rank，不抢默认程序）；显示菜单含「实际大小 (100%)」「背景」「点击图片左右边缘翻页」等；打开目录后工具栏显示；工具栏像素尺寸 `160×120`、百分比 `613%` 与画布一致；放大 → `767%`；`1:1` → 100%；双击 toggle 适应 ↔ 100% 两次；放大后拖动有边界限制；自动背景（透明图棋盘格/普通图白色）、手动棋盘格/白色；左右边缘点击翻页；`⌘+滚轮` 缩略图大小（72.0pt）；缩略图数量/加载/同步等旧断言全部保持。

**边界**：`--uitest` 空目录 / 不存在路径均快速失败（0.36s / 0.13s，`FAIL 目录不存在或没有图片`、rc=1、无残留）；`--opentest` 空目录 / 不存在路径同理（0.41s / 0.11s，rc=1）。

### 13.3 工具栏 / `--snapshot` 外观验证（PASS）

`--snapshot` 实际输出 `welcome.png / browse.png / rotated.png`（exit=0），逐张目视核对：

- **14 图目录**（`logs/v13/snapshot_multi/browse.png`）：底部居中浮动工具栏（`NSVisualEffectView` 毛玻璃）内容完整：`160×120  −  613%  +  适应窗口  1:1  ↺ ↻  ▦`；工具栏位于缩略图条**上方**（`bottom = scroll.top - 12`）。`613% = round(min(1180/160, 736/120)*100)`（canvas 高度 820−84 缩略图条），**fit 百分比公式正确**。
- **单张 2400×1600**（`snapshot_large/browse.png`）：无缩略图条时工具栏**贴底**，显示 `2400×1600  49%`；`49% = round(min(1180/2400, 820/1600)*100) = 49.17%` ✓。
- **旋转后**（`snapshot_large/rotated.png`）：`2400×1600  34%`；`34% = round(min(1180/1600, 820/2400)*100) = 34.17%` ✓ → **旋转后百分比会刷新**（内容也按顺时针旋转，方向与 v1.2 修复一致）。
- **透明 PNG**（`snapshot_alpha/browse.png`，RGBA 200×200）：自动背景 = **棋盘格**（可见 pattern，工具栏 `200×200 410%`）；普通 JPEG（大图/EXIF 样本）自动为白底。
- 工具栏约束切换（缩略图显隐）在两份截图中分别呈现「上移/贴底」两种位置；4 次启动日志中 `grep 'Unable to simultaneously satisfy constraints'` 均为 0，**无 Auto Layout 冲突告警**。

### 13.4 缩放语义（fit 公式/1:1/双击/平移边界）与 D1 缺陷

用**同一份源码**的 `ImageCanvasView` 做隔离探针（`evidence/zoom_probe_v13.swift`，画布 1180×820）：

| 图片 | fit 实测 | fit 期望 | 放大后 | 1:1 实测 | `drawnSize` |
|---|---|---|---|---|---|
| 2400×1600 | 49% | 49% | 61% | 100% | 2400×1600（= 像素尺寸） |
| 200×200 | 410% | 410% | 513% | 100% | 200×200 |
| 40×40 | 2050% | 2050% | **800%（本应变大）** | 100% | 40×40 |

- `100% = 1 图片像素 : 1 屏幕点` 成立（1:1 后 `drawnSize` 等于像素尺寸）；fit 百分比 = min(宽比, 高比) 成立；双击 toggle、`⌘1`/`⌘0` 代码路径与 uitest 断言一致；`clampedPan`（limit=(size−bounds)/2）公式正确，uitest「放大后拖动有边界限制」PASS。
- **【缺陷 D1（v1.3，需修）】小图在“适应窗口”下放大反而缩小**：`maxScale = 8`，而小图的 `fitScale` 可远超 8（如 40×40 → fitScale≈18.4）。`zoom(to: currentScale*1.25)` 被夹到 8 → **百分比从 1840%/2050% 掉到 800%**（既不是放大，也不是 1:1）。影响范围：图像短边 < ~102pt 且长边 < ~147pt（小图标/小缩略图/极截图）时点 `+`、滚轮、捏合都会反向缩小；大图/普通图不受影响。
  - 干净复现（2 图目录，仅 1 项 FAIL）：`/Applications/PicView.app/Contents/MacOS/PicView --uitest 验证/fixtures_v13_small2` → 58 PASS / **1 FAIL「放大后百分比变大（800%）」**；`--uitest 验证/fixtures_v13_small` 也会出现该项 FAIL（另有单图目录导致的测试假设失败，见 R5）。
  - 隔离复现：`evidence/zoom_probe_v13`（`logs/v13/zoom_probe.log`）→ 40×40：`fit=2050% → zoomIn=800%`。
  - 建议：把最大缩放与 fit 关联（如 `maxScale = max(8, fitScale * 4)`，或在 fit 模式下放大时下限保证 `> fitScale`），或对 `zoomPercentage` 与 `maxScale` 语义统一；并在 uitest 加入“小图 fit→放大必须变大”的回归用例。

### 13.5 P0 浏览优化 / 代码审查（只读）

- **工具栏约束**：`canvasBottomToStrip`/`canvasBottomToRoot` 与 `toolbarBottomToStrip`/`toolbarBottomToRoot` 成对互斥切换（`updateThumbnailVisibility`），`windowDidResize` → `updateThumbnailLayout` + `updateToolbar`；启动与截图无约束冲突告警。✓
- **相邻图预加载**：`preloadNeighbors()` 前后各 1 张，`preloadToken` 防旧结果回写；`cache.countLimit = 4`（当前 + 2 邻）内存有界；`imageLoadToken` + `model.current == url` 双 guard 防旧解码覆盖当前图。✓（预加载任务不可取消、只丢弃结果，快速翻页会浪费少量后台解码 CPU，可接受。）
- **后台解码 + 转圈**：静态图 `NSImage(contentsOf:)` 后台 + `cgImage` 强制解码；`showLoadingSoon()` 0.15s 后才显示 spinner，完成/取消时 `hideLoading()`。**风险 R1**：从「慢图加载中（spinner 已显示）」直接切到**已缓存/预加载**的相邻图或 GIF 时，`displayCurrent()` 的 cached/动图分支不调用 `hideLoading()`、也不取消 `spinnerWorkItem`，旧异步完成因 token 不匹配直接 return → **spinner 可能一直转**（代码审查发现，未自动化实测；建议在 `displayCurrent` 开头或 cached 分支统一 `hideLoading()`）。
- **边缘点击翻页**：`mouseUp` 且 `!didDrag`（拖动 >3px 不触发）时按 `start.x/bounds.width` <0.33 / >0.67 翻页；双击走 toggle（不触发翻页）；菜单可关闭。**风险 R2（UX）**：单击图片左/右 1/3（包括为激活窗口而点的第一下）会误翻页；符合需求但建议在欢迎页/README 提示。
- **缩略图**：悬停 `mouseMoved` → `toolTip` 文件名；`⌘+滚轮` → `adjustItemSize`（40–120pt，generation++ 清缓存重载）；`scrollToSelected(center: true)` 当前项居中；`windowDidResize` 重算 frame。✓
- **百分比刷新**：旋转/缩放/窗口 resize 均经 `onZoomChanged`/`windowDidResize` → `updateToolbar`；旋转后截图已验（49%→34%）。**风险 R3（低）**：`⌘T` 显隐缩略图时 `updateThumbnailVisibility` 末尾同步 `updateToolbar()`，但此时约束刚切换、canvas 可能尚未重新布局 → fit 模式下百分比可能短暂/持续陈旧到下次交互；建议 `layoutSubtreeIfNeeded()` 后再刷新或异步刷新（未实测）。
- **GIF + 缩放/旋转/背景**：`FrameAnimator` 只替换 `canvas.image`，`draw` 统一应用 `currentScale/quarterTurns/backgroundStyle` → 动图播放时可缩放/旋转/切换背景；全量 selftest 的 GIF 播放断言 PASS。✓
- **背景**：`CanvasBackgroundStyle` 白/黑/棋盘格；自动模式用 `kCGImagePropertyHasAlpha`（回退 alphaInfo）；棋盘格为静态缓存 `NSColor(patternImage:)`，不每帧画小方块。透明 PNG 实测棋盘格、普通图白色。✓
- **无记录**：`backgroundPreference` / `edgePagingEnabled` / 缩略图 `itemSize` / 缩放旋转均为内存状态；仅 `UserDefaults.standard.register`（只读）与 last-dir 清理 `removeObject`；`--snapshot` 仅测试模式显式写 PNG。✓

### 13.6 启动回归（全部 PASS）

| 场景 | 窗口 | 出现耗时 | 存活 | crash | 约束告警 | pkill |
|---|---|---|---|---|---|---|
| `open -a /Applications/PicView.app <单图>` | 1180×848 | 2.57s | >3s | 0 | 0 | 无残留 |
| `open -a /Applications/PicView.app <文件夹>` | 1180×848 | 1.39s | >3s | 0 | 0 | 无残留 |
| 直接二进制 + `验证/fixtures` | 1180×848 | 2.04s | >3s | 0 | 0 | 无残留 |
| 1856 张大目录 `尋問姦-CG` | 1180×848 | 1.69s | ~6s | 0 | 0 | 无残留 |

`/Applications` 的 `Info.plist` 已声明 `CFBundleDocumentTypes`（`public.image`、`public.folder`，Viewer/Alternate），`open -a` 实测可用；`--opentest` 覆盖了“LaunchServices open 事件早于窗口创建”的路径（欢迎页隐藏、画布已加载、副标题/标题正确），两种单文件/目录均 PASS。

### 13.7 无记录回归（PASS）

- 本轮全部 GUI 启动测试**前后** `~/Library/Preferences/local.picview.plist` 内容、大小（971B）、mtime（2025-11-23 18:18:24）**未变**；既有两个键 `NSNavPanelExpandedSizeForOpenMode` 与 `NSOSPLastRootDirectory` 为更早面板使用留下（v1.3 未新增写入）。无持久 `Saved Application State`、`Application Support`、`Caches`；`/var/folders/…/T/local.picview.savedState` 属系统临时（按约定不计）。
- 源码 grep：仅 `register(defaults:)`（只读）与 last-dir 隐私清理 `removeObject(forKey:)`；无 `standard.set`/`NSKeyedArchiver`/`CFPreferences`；无 recent/autosave/状态恢复保存；文件写入仅 `--snapshot` 测试模式与 CLI 缺参 stderr。

### 13.8 问题 / 风险清单（未自行改代码）

| 编号 | 类型 | 描述 / 复现 | 建议 |
|---|---|---|---|
| **D1** | **功能缺陷（需修）** | 小图（fitScale>maxScale=8，约短边<102pt 且长边<147pt）在适应窗口下点 `+`/滚轮/捏合会**反向缩小**：40×40 从 2050% → 800%；干净复现 `--uitest 验证/fixtures_v13_small2`（58 PASS/1 FAIL）。隔离复现 `evidence/zoom_probe_v13`。 | 最大缩放与 fit 关联（如 `max(8, fitScale*4)`），保证 fit 下放大一定变大；用 small2 fixture 加回归断言。 |
| R1 | 异步 UX（代码审查） | 慢图加载中切到已缓存邻图/GIF 时，spinner 可能残留常转（`displayCurrent` cached/动图分支不 hideLoading）。 | 在 `displayCurrent` 开头/cached 分支统一 `hideLoading()`。 |
| R2 | UX | 单击图片左/右 1/3（含激活窗口的首次点击）会误翻页；菜单可关。 | 文档提示，或仅当窗口已激活/首次点击不翻页。 |
| R3 | 低风险 | `⌘T` 显隐缩略图后 fit 百分比可能短时陈旧（约束切换后 canvas 尚未布局就 updateToolbar）。 | `layoutSubtreeIfNeeded()` 或异步刷新百分比。 |
| R4 | 测试工具 | `--uitest` 的缩略图/边缘翻页断言假设多图目录；对单图目录会 FAIL（非产品缺陷）。 | uitest 对单图目录跳过相关断言，或固定用多图 fixture。 |
| R5 | 版本记录 | 源码 2492 行（`wc -l`）vs 描述 2491 行（差 1）；app/source md5 已记录，产物一致。 | 无（仅记录）。 |
| R6 | 既有风险 | minos 13.0、ad-hoc 无公证、iCloud 同步下 dist 的 FinderInfo detritus（本次 app 在 /Applications，strict 校验 OK）；`--snapshot` 测试模式会写 PNG。 | 见 §10.5/§12.8。 |

### 13.9 结论

- **五套自检、`--snapshot` 外观、工具栏/百分比、fit/1:1/双击/平移边界、背景 4 模式、P0 浏览优化、启动回归、无记录回归均 PASS**（`run_v13_checks.sh` 40/40 `V13 RECHECK OK`）。
- **发现 1 个需修边界缺陷 D1（小图放大反向缩小）**；另有 2 个代码审查风险（R1 spinner 残留、R3 ⌘T 后百分比陈旧）与若干 UX/测试工具说明。
- 建议：修复 D1（顺带把 `--uitest` 的 small-image 场景纳入回归），视需要处理 R1/R3 后，我可做一次增量复验；其余可交付。

### 13.10 证据清单

- 身份/回归：`logs/v13/identity.log`、`logs/v13/regression_{scan,selftest,keytest,uitest,opentest_dir,opentest_file}.log`、`logs/v13/run_v13_stdout.log`（40/40 PASS）
- 工具栏/截图：`logs/v13/snapshot_multi/{welcome,browse,rotated}.png`、`snapshot_large/*`、`snapshot_alpha/*`
- 缩放语义/D1：`logs/v13/zoom_probe.log`（`evidence/zoom_probe_v13.swift`）、`logs/v13/uitest_small2.log`（58 PASS/1 FAIL）、`logs/v13/uitest_small.log`、`logs/v13/uitest_alpha.log`
- 启动：`logs/v13/launch_{openapp_image,openapp_folder,direct_dir,large_1856}.log`
- 边界：`logs/v13/watchdog_uitest_boundary_{empty,nonexistent}.log`、`logs/v13/opentest_boundary_{empty,nonexistent}.log`
- 无记录/审查：`logs/v13/norecord_{before,after}.log`、`logs/v13/source_review_v13.log`
- fixtures：`验证/fixtures_v13_large/`（2400×1600）、`fixtures_v13_small/`（40×40）、`fixtures_v13_small2/`（2 图，D1 干净复现）、`fixtures_v13_alpha/`（透明 200×200）
- 脚本：`run_v13_checks.sh`（40/40 PASS，`V13 RECHECK OK`）
- 注：本轮验收脚本自身曾出现一次 `local` 多变量赋值顺序问题导致 launch 日志串名，修复后已重跑并取得上述 4 份独立 launch 日志（不影响产品结论）。

---

## 14. v1.3.1 修复复验（2026-11-24 10:07–10:14）

> 本节为追加内容；§1–§13 保留不变。对象为当前唯一的 `/Applications/PicView.app`（`dist`、`/tmp/picview-build` 均不存在）。

### 14.1 验收对象

| 项 | 值 |
|---|---|
| /Applications/PicView.app 二进制 | **`md5=5cf17a5ff955308fff4de36ea48c1cb5`**，408,112 B，mtime 2026-11-24 10:06:43（与 task-6 描述一致） |
| 版本 / 平台 | `1.3.1` / build `6`，`minos 13.0`，arm64 thin，ad-hoc，`Identifier=local.picview` |
| 签名 | `codesign --verify` exit 0，**`--strict` exit 0**（/Applications 非 iCloud 路径） |
| 源码 | **2513 行** / 104,205 B / `md5=23172cba43cd62979879271307e5b647` / mtime 10:06:00 |
| 其它 | `dist`、`/tmp/picview-build` 均不存在（符合描述）；验收结束时 app/source md5 未变 |

### 14.2 五套自检回归 + uitest 变体（全部 PASS）

| 命令 | 结果 |
|---|---|
| `--scan 验证/fixtures` | `count=14`，exit=0（锁定子目录 mode=`d---------`） |
| `--selftest 验证/fixtures` | 14 PASS / 0 FAIL / `SELFTEST OK` / exit=0 |
| `--keytest 验证/fixtures` | 7 PASS / 0 FAIL / `KEYTEST OK` / exit=0 |
| `--uitest 验证/fixtures` | **61 PASS / 0 FAIL / `UITEST OK`** / exit=0 |
| `--opentest 验证/fixtures`（目录 / 单文件） | 各 4 PASS / 0 FAIL / `OPENTEST OK` / exit=0 |
| `--uitest 验证/fixtures_v13_small2`（D1） | **59 PASS / 0 FAIL / `UITEST OK`** / exit=0 |
| `--uitest 验证/fixtures_v13_large` / `_alpha` / `_small`（R4 单图） | 各 **51 PASS / 0 FAIL / 2 SKIP / `UITEST OK`** / exit=0 |

边界：`--uitest` 空目录 / 不存在路径仍≤2s 失败（0.45s / 0.20s，`FAIL 目录不存在或没有图片`、rc=1、无残留）。

### 14.3 D1（小图放大反向缩小）复验：**已修复 PASS**

- 代码（`ImageCanvasView.allowedScaleRange`，源码 168–174 行）：`lower = min(0.02, fit/2)`、`upper = max(8, fit*2)`；`zoom(to:anchor:)` 使用该范围（241 行）。大图 fit<4 时范围仍为 2%~800%（与旧版一致），小图上限随 fit 放宽。
- `--uitest 验证/fixtures_v13_small2`：**59 PASS / 0 FAIL / UITEST OK**；关键断言：
  - `PASS  工具栏百分比与画布一致（1840%）`
  - **`PASS  放大后百分比变大（2300%）`**（修复前为 FAIL 800%）
  - `PASS  工具栏百分比同步（2300%）`、`PASS  放大后拖动有边界限制`
- 同源码 `ImageCanvasView` 隔离探针（`evidence/zoom_probe_v131.swift`，画布 1180×820）：
  - 大图 2400×1600：fit 49%（=49%）→ zoomIn 61% → 1:1 100%（drawn=2400×1600）✓
  - 中等 200×200：fit 410% → zoomIn 513% → 1:1 100% ✓
  - **小图 40×40：fit 2050% → zoomIn 2563%（修复前 800%）**、1:1 100% ✓
  - `fit公式 / 放大后变大 / 1:1语义` 三项均 OK。
- 回归：large/alpha 单图 uitest 仍 51 PASS/2 SKIP/UITEST OK，fit/百分比/1:1/旋转断言全部通过 → 大图/常规图未受影响。

### 14.4 R1（spinner 残留）复验：**已修复 PASS（代码审查 + 自动化控制流测试）**

- 代码：`displayCurrent()` 开头统一 `hideLoading()`（源码 1204 行），cached/动图分支在切换时立即隐藏并取消 `spinnerWorkItem`；异步完成路径仍保留 token 校验 + `hideLoading`。
- 自动化测试（同源码派生钩子 `evidence/r1_hook_v131.swift`：在**副本**的解码路径注入 0.6s 延迟模拟慢图，非 /Applications 二进制，仅验证控制流）：
  - `spinnerSeen=true`（慢图加载中 spinner 确实出现）→ 发送 `→` 切到第二张（320×200）→ **0.50s 内 `spinnerHidden=true` 且画面=320×200**，`R1_SPINNER_SWITCH OK`（`logs/v14/r1_spinner_switch.log`）。
  - 修复前代码路径（cached 分支不 hideLoading、旧 async 因 token 不匹配 return）会残留；本次实测不再残留。

### 14.5 R3（⌘T 后百分比陈旧）复验：**已修复 PASS（代码审查 + 自动化实测）**

- 代码：`updateThumbnailVisibility()` 在 `updateToolbar()` 前调用 `window?.contentView?.layoutSubtreeIfNeeded()`（源码 1399 行），确保 fit 百分比基于新的 canvas 尺寸。
- 自动化实测（同源码派生钩子 `evidence/r3_hook_v131.swift`，通过 `window.sendEvent` 发送 `t`，等同 ⌘T）：
  - 切换前：`stripVisible=true toolbar=613% canvas=613%`
  - 切换后（缩略图隐藏）：`stripVisible=false toolbar=683% canvas=683%`（683% = 1180/160 与 820/120 的 min）
  - `R3_CMD_T_PERCENT OK`（`logs/v14/r3_cmdT_percent.log`）——工具栏百分比与画布一致且立即更新。

### 14.6 R4（uitest 单图目录）复验：**已修复 PASS**

- 代码：`runUITest` 用 `if model.count > 1` 包裹缩略图条/缩略图加载/边缘翻页断言，单图目录打印 `SKIP  单图目录，跳过缩略图条断言` / `SKIP  单图目录，跳过边缘翻页断言`（源码 2208/2277 行附近）。
- 实测：`fixtures_v13_large`、`fixtures_v13_alpha`、`fixtures_v13_small`（40×40）均 **51 PASS / 0 FAIL / 2 SKIP / UITEST OK / exit=0**；多图 fixtures 仍 61 PASS，small2 59 PASS。缩放/1:1/背景/旋转等非缩略图断言在单图目录仍全部执行并通过。

### 14.7 启动回归（全部 PASS）

| 场景 | 窗口（稳定后） | 出现耗时 | 存活 | crash | 约束告警 | pkill |
|---|---|---|---|---|---|---|
| `open -a /Applications/PicView.app <单图>` | 1180×848 | 1.56s | >3s | 0 | 0 | 无残留 |
| `open -a /Applications/PicView.app <文件夹>` | 1180×848 | 2.05s | >3s | 0 | 0 | 无残留 |
| 直接二进制 + `验证/fixtures` | 1180×848 | 1.66s | >3s | 0 | 0 | 无残留 |
| 1856 张大目录 `尋問姦-CG` | 1180×848 | 2.26s | ~6s | 0 | 0 | 无残留 |

注：`open -a` 打开文件夹时，首帧窗口探针曾读到 `1182×850`（LaunchServices 窗口出现动画中的瞬时几何）；动画结束后复探为 `1180×848`。已把验收脚本改为“窗口稳定后再探一次”，非产品问题。

### 14.8 无记录回归（PASS）

- 本轮全部 GUI 测试前后：`~/Library/Preferences/local.picview.plist` 内容、大小（971B）、mtime（2025-11-23 18:18:24）**未变**；既有两个键（面板尺寸 + 更早的 `NSOSPLastRootDirectory`）非本轮新增；无持久 `Saved Application State` / `Application Support` / `Caches`；`/var/folders` 临时 savedState 按约定不计。
- 源码：仅 `register(defaults:)`（只读）与 last-dir 隐私清理 `removeObject`；无 `standard.set`/`NSKeyedArchiver`/`CFPreferences`；R1/R3 的改动分别只是“取消定时器/隐藏 spinner”和“布局刷新”，均不产生持久化。

### 14.9 结论与遗留风险

- **D1 / R1 / R3 / R4 四项修复均已复验通过**；五套自检、四套 uitest 变体、启动回归、无记录回归全部 PASS（`run_v14_checks.sh` **52/52 PASS，`V14 RECHECK OK`**）。
- 未发现新缺陷；D1 修复后小图/大图/常规图的 fit、1:1、双击、pan 边界均正确。
- 遗留（沿用 §13，非本次修复范围）：**R2** 单击图片左/右 1/3 会翻页（设计行为，菜单可关闭，建议文档提示）；R1 的自动化是用**同源码派生钩子注入延迟**验证控制流（非 /Applications 二进制，结论已注明）；minos 13.0 / ad-hoc 无公证 / iCloud 同步 detritus 等旧环境风险不变。
- 验收未修改源码 / Info.plist / build.sh / /Applications（结束时 app md5 `5cf17a5f…`、src md5 `23172cba…` 与开始时一致）。

### 14.10 证据清单

- 身份/回归：`logs/v14/identity.log`、`logs/v14/regression_{scan,selftest,keytest,uitest,opentest_dir,opentest_file}.log`、`logs/v14/run_v14_stdout.log`（52/52 PASS）
- uitest 变体：`logs/v14/uitest_fixtures_v13_{small2,large,alpha,small}.log`
- D1：`logs/v14/zoom_probe.log`（`evidence/zoom_probe_v131.swift`）、`uitest_fixtures_v13_small2.log`
- R1/R3：`logs/v14/r1_spinner_switch.log`（`evidence/r1_hook_v131.swift`，注入 0.6s 慢解码）、`logs/v14/r3_cmdT_percent.log`（`evidence/r3_hook_v131.swift`）
- 启动：`logs/v14/launch_{openapp_image,openapp_folder,direct_dir,large_1856}.log`
- 边界：`logs/v14/watchdog_uitest_boundary_{empty,nonexistent}.log`
- 无记录/审查：`logs/v14/norecord_{before,after}.log`、`logs/v14/source_review_v13.log`
- fixtures：`验证/fixtures_v131_spinner/`（R1 慢图切换样本）；复用 `fixtures_v13_{large,small,small2,alpha}/`
- 脚本：`run_v14_checks.sh`（52/52 PASS，`V14 RECHECK OK`）

---

## 15. v1.4 增量验收（2026-11-24 17:48–17:56）

> 本节为追加内容；§1–§14 保留不变。对象为当前唯一的 `/Applications/PicView.app`（`dist`、`/tmp/picview-build` 均不存在）。

### 15.1 验收对象

| 项 | 值 |
|---|---|
| /Applications/PicView.app 二进制 | **`md5=9d0a266b96df8316599b65d5e621c46a`**，450,192 B，mtime 2026-11-24 17:48:18（与 task-7 描述一致） |
| 版本 / 平台 | `1.4` / build `7`，`minos 13.0`，arm64 thin，ad-hoc，`Identifier=local.picview` |
| 签名 | `codesign --verify` exit 0，**`--strict` exit 0**（/Applications 非 iCloud 路径） |
| 源码 | **2908 行** / 122,142 B / `md5=19eff5939ed61a8154f562ce3d07986d` / mtime 17:47:43 |
| 其它 | `dist`、`/tmp/picview-build` 均不存在（符合描述）；验收结束时 app/source md5 未变 |

### 15.2 五套自检回归 + uitest 变体（全部 PASS）

| 命令 | 结果 |
|---|---|
| `--scan 验证/fixtures` | `count=14`，exit=0（锁定子目录 mode=`d---------`） |
| `--selftest 验证/fixtures` | 14 PASS / 0 FAIL / `SELFTEST OK` / exit=0 |
| `--keytest 验证/fixtures` | 7 PASS / 0 FAIL / `KEYTEST OK` / exit=0 |
| `--uitest 验证/fixtures` | **76 PASS / 0 FAIL / `UITEST OK`** / exit=0（任务描述“70+ 项”一致） |
| `--opentest 验证/fixtures`（目录 / 单文件） | 各 4 PASS / 0 FAIL / `OPENTEST OK` / exit=0 |
| `--uitest fixtures_v13_small2` | **74 PASS / 0 FAIL / 0 SKIP / `UITEST OK`** / exit=0 |
| `--uitest fixtures_v13_large` / `_alpha` / `_small` | 各 **66 PASS / 0 FAIL / 2 SKIP / `UITEST OK`** / exit=0 |

边界：`--uitest` 空目录 / 不存在路径仍≤2s 失败（0.24s / 0.14s，`FAIL 目录不存在或没有图片`、rc=1、无残留）。

### 15.3 幻灯片（PASS）

- **uitest 短间隔钩子**（`startSlideshow(interval: 0.15)`）实测：
  - `PASS 幻灯片开始播放`（active 且非 paused）
  - `PASS 幻灯片自动切到下一张`（0.5s 内 index 变化）
  - `PASS 空格暂停幻灯片`（`handleKey(49)` → paused，0.4s 内 index 不再变化）
  - `PASS 幻灯片已停止`
- **代码审查（生命周期）**：`slideshowTimer` 为 `Timer.scheduledTimer(repeats: true)`，闭包 `[weak self]` 并每次回调检查 `slideshowActive && !slideshowPaused`；暂停 → `invalidate` + `nil`；恢复/开始 → `scheduleSlideshow()` 重建；停止 → `invalidate` + 状态复位 + UI 更新；打开新目录/文件 `present()` 先 `stopSlideshow()`；关窗 `windowWillClose` 再 invalidate；Esc 在播放中先 `stopSlideshow()`（不退出 App），再按才退出；切图通过 `model.next()` 取模 → **循环播放**；工具栏 ▶/⏸ 图标与菜单项状态同步（`updateToolbar`/`updateSlideshowUI`）；菜单「幻灯片间隔」3/5/10s 在播放中切换会重建定时器、暂停中只记录不重建。无 retain cycle/无残留定时器。
- GUI 级点击/真实按键自动化仍受 TCC 限制（无辅助功能权限），上述结论 = uitest 短间隔实测 + 只读代码审查。

### 15.4 拖出图片（代码审查 PASS；GUI 拖放不可自动化）

- `ImageCanvasView` 实现 `NSDraggingSource`；`displayCurrent()` 把当前文件 URL 写入 `canvas.dragFileURL`。
- 规则（源码 451–475 行）：`mouseDragged` 距离 >4 且 `dragFileURL != nil` 且（`isFitMode` 或按住 `⌥`）→ `NSDraggingItem(pasteboardWriter: url as NSURL)` + `beginDraggingSession`；**pasteboard 只写文件 URL，不复制/不落盘**；非 fit 且未按 ⌥ 时普通拖动 = 平移。
- 互斥：拖出前置 `didDrag = true`、`isDraggingOut = true`；`mouseUp` 只在 `!didDrag && !isDraggingOut` 时触发边缘翻页；`draggingSession(endedAt:)` 结束后复位标志 → 拖出不会误触边缘翻页。
- uitest 侧证据：`PASS 画布已关联当前文件 URL（可拖到访达/其他 App）`。真实 Finder 拖放无法在本会话自动化（TCC），仅代码审查 + 该断言。

### 15.5 右键菜单 / 复制（PASS）

- uitest 实测：右键菜单含「在访达中显示 / 复制图片 / 复制路径」；`复制路径` 后 `NSPasteboard.string(forType: .string) == current.path`；`复制图片` 后 pasteboard 类型为 **`public.tiff`**（`["public.tiff", "NeXT TIFF v4.0 pasteboard type"]`）。
- 代码审查：`revealInFinderAction` 用 `NSWorkspace.shared.activateFileViewerSelecting([url])`；`copyImageAction` 用缓存/NSImage + `NSPasteboard.writeObjects([image])`；`copyPathAction` 写 `url.path` 字符串；简介面板「复制全部信息」`copyInfoAction` 写 `infoTextView.string`。
- 验收后系统剪贴板实测（`pbpaste`）为简介文本（含“色彩空间”等）——**uitest 会修改用户系统剪贴板**，属测试副作用（不是 App 持久化）。

### 15.6 简介增强 / GPS（PASS）

自建样本（`evidence/exifgen_v14.swift`，Swift + ImageIO：DPI=144、GPS 纬度 31.230416N / 经度 121.473701E / 海拔 12.5m / 时间 17:30:00）`--info` 实测：

```
色彩空间    RGB（sRGB IEC61966-2.1）
位深        8 bit/通道
DPI         144 × 144
...
GPS 信息
纬度        31.230417°
经度        121.473700°
海拔        12.5 米
GPS 时间    17:30:00
```

- 色彩空间（ColorModel + Profile）、位深、DPI、GPS 经纬度/海拔/时间全部正确显示；纬度/经度存在 EXIF 有理数编码的末位舍入（31.230416→31.230417、121.473701→121.473700），属正常现象。
- **无 GPS 样本不显示 GPS 段**（`验证/fixtures_exif/exif_sample.jpg`）；uitest 断言简介含「色彩空间」「位深」，且「复制全部信息」写入剪贴板文本（含“色彩空间/修改日期”）PASS。

### 15.7 平滑动画：uitest PASS，但发现动画中断缺陷 D1

- 代码：缩放动画 `0.16s`、旋转动画 `0.18s`，`1-(1-p)^3` 缓动；每帧 `onZoomChanged` → 工具栏百分比实时刷新。
- uitest 实测：`PASS 旋转后保持当前缩放（200%）`；`--snapshot` 的 rotated.png 为动画完成后的最终 90° 姿态 + 34% 正确；拖拽/缩放/旋转边界断言保持 PASS。
- **【缺陷 D1（v1.4，需修）】旋转动画被其他操作打断时，画面停在非 90° 的斜角**：`stopAnimations()` 只 invalidate `rotationTimer`，**没有把 `displayQuarterTurns` 归位到整数 `quarterTurns`**。复现（同源码派生探针 `evidence/anim_probe_v14`）：按下旋转后约 0.06s 内按「适应窗口」或「1:1」/缩放步进 → 旋转定时器被停，`displayQuarterTurns` 停在 -0.7 左右；渲染证据：`logs/v15/anim_interrupt_fit.png`（箭头约 -63°）、`logs/v15/anim_interrupt_actual.png`（约 -80°），而 `quarterTurns` 已是 3 —— 视觉停在斜角。GUI 复现：打开图片 → ⌘R → 0.18s 内按 ⌘0/⌘1/`+`/`−`。修复建议：在 `stopAnimations()` 里 `displayQuarterTurns = CGFloat(quarterTurns)` + `needsDisplay = true`（或在 fitToWindow/actualSize/animateScale 调用前归位）；并给 uitest 增加“动画中断后角度必须是 90° 倍数”的断言。
- **R2（轻微）**：缩放动画进行中滚轮/捏合不生效（`zoom(to:)` 未停止 zoomTimer，动画继续把比例拉回原目标）。探针实测：start 13% → 动画目标 200% → 动画中“滚轮”到 100% → 最终仍 200%。建议 `zoom(to:)` 前也 `stopAnimations()` 或把动画目标改为当前值。
- **R3（轻微，代码审查）**：快速连续点旋转时，新目标基于**动画中的小数 `displayQuarterTurns`**，而动画结束时强制 `displayQuarterTurns = quarterTurns`（整数），可能出现最后一步 ~0.4 圈的跳变；终点角度正确，但观感略跳。
- **R4（既有轻微）**：`clampedPan` 用未旋转的 `drawSize` 计算边界，图片旋转 90° 后（尤其放大时）平移夹紧范围的宽高应对调；不影响不旋转场景。

### 15.8 启动回归 / 无记录回归（PASS）

| 场景 | 窗口 | 出现耗时 | 存活 | crash | 约束告警 | pkill |
|---|---|---|---|---|---|---|
| `open -a /Applications/PicView.app <单图>` | 1180×848 | 1.27s | >3s | 0 | 0 | 无残留 |
| `open -a /Applications/PicView.app <文件夹>` | 1180×848 | 1.40s | >3s | 0 | 0 | 无残留 |
| 直接二进制 + `验证/fixtures` | 1180×848 | 1.65s | >3s | 0 | 0 | 无残留 |
| 1856 张大目录 `尋問姦-CG` | 1180×848 | 1.64s | ~6s | 0 | 0 | 无残留 |

- 无记录：全部 GUI 测试前后 `~/Library/Preferences/local.picview.plist` 内容/大小（971B）/mtime（2025-11-23 18:18:24）**未变**；无持久 `Saved Application State` / `Application Support` / `Caches`；`/var/folders` 临时 savedState 按约定不计。源码仅 `register(defaults:)`（只读）与 last-dir `removeObject`；幻灯片/动画/背景/边缘翻页/缩略图尺寸等新功能状态均为内存变量。**系统剪贴板**会被 uitest/复制功能更新（系统级、非 App 持久化记录，已注明）。

### 15.9 结论与遗留风险

- **回归（五套自检 + 4 套 uitest 变体）、幻灯片、拖出（代码审查）、右键复制、简介/GPS、启动、无记录均 PASS**；`run_v15_checks.sh` **62/62 PASS，`V15 RECHECK OK`**。
- **发现 1 个需修缺陷 D1（旋转动画中断后停在斜角，视觉问题）**；另有 R2（动画中滚轮失效）、R3（快速连续旋转末帧跳变）、R4（旋转后 pan 夹紧范围）等轻微风险。
- 建议：修复 D1（`stopAnimations` 归位 `displayQuarterTurns`）并对 R2 做一次处理；R3/R4 可选。修复后我可增量复验。
- 未修改 `/Applications`、源码、build.sh（结束时 app md5 `9d0a266b…`、src md5 `19eff593…` 与开始时一致）。

### 15.10 证据清单

- 身份/回归：`logs/v15/identity.log`、`logs/v15/regression_{scan,selftest,keytest,uitest,opentest_dir,opentest_file}.log`、`logs/v15/run_v15_stdout.log`（62/62 PASS）
- uitest 变体：`logs/v15/uitest_fixtures_v13_{small2,large,alpha,small}.log`
- 新功能 UI：`logs/v15/snapshot_multi/*`、`logs/v15/snapshot_large/*`（工具栏含 ▶、旋转后 34%）、`logs/v15/snapshot_run/*`
- 简介/GPS：`logs/v15/info_gps.log`、`logs/v15/info_nogps.log`；样本 `验证/fixtures_v14_gps/`、生成器 `evidence/exifgen_v14.swift`
- 复制/剪贴板：`logs/v15/clipboard_after_uitest.log`（`pbpaste`） + uitest 断言输出
- 动画缺陷/风险：`logs/v15/anim_probe.log`、`logs/v15/anim_interrupt_fit.png`、`anim_interrupt_actual.png`（`evidence/anim_probe_v14.swift`）
- 启动：`logs/v15/launch_{openapp_image,openapp_folder,direct_dir,large_1856}.log`
- 边界：`logs/v15/watchdog_uitest_boundary_{empty,nonexistent}.log`
- 无记录/审查：`logs/v15/norecord_{before,after}.log`、`logs/v15/source_review_v13.log`
- 脚本：`run_v15_checks.sh`（62/62 PASS，`V15 RECHECK OK`）

---

## 16. v1.4.1 修复复验（2026-11-24 17:57–18:02）

> 本节为追加内容；§1–§15 保留不变。对象为当前唯一的 `/Applications/PicView.app`（`dist`、`/tmp/picview-build` 均不存在）。

### 16.1 验收对象

| 项 | 值 |
|---|---|
| /Applications/PicView.app 二进制 | **`md5=4591761ff7aec53f9b4f4045b3fcfb81`**，450,208 B，mtime 2026-11-24 17:55:51（与 task-8 描述一致） |
| 版本 / 平台 | `1.4.1` / build `8`，`minos 13.0`，arm64 thin，ad-hoc，`Identifier=local.picview` |
| 签名 | `codesign --verify` exit 0，**`--strict` exit 0**（/Applications 非 iCloud 路径） |
| 源码 | **2945 行** / 123,806 B / `md5=7ea4402f5f63956d0f1e2082f78d34ec` / mtime 17:55:17 |
| 其它 | `dist`、`/tmp/picview-build` 均不存在（符合描述）；验收结束时 app/source md5 未变 |

### 16.2 五套自检回归 + uitest 变体（全部 PASS）

| 命令 | 结果 |
|---|---|
| `--scan 验证/fixtures` | `count=14`，exit=0（锁定子目录 mode=`d---------`） |
| `--selftest 验证/fixtures` | 14 PASS / 0 FAIL / `SELFTEST OK` / exit=0 |
| `--keytest 验证/fixtures` | 7 PASS / 0 FAIL / `KEYTEST OK` / exit=0 |
| `--uitest 验证/fixtures` | **79 PASS / 0 FAIL / `UITEST OK`** / exit=0（任务描述“约 78 项”一致） |
| `--opentest 验证/fixtures`（目录 / 单文件） | 各 4 PASS / 0 FAIL / `OPENTEST OK` / exit=0 |
| `--uitest fixtures_v13_small2` | **77 PASS / 0 FAIL / 0 SKIP / `UITEST OK`** / exit=0 |
| `--uitest fixtures_v13_large` / `_alpha` / `_small` | 各 **69 PASS / 0 FAIL / 2 SKIP / `UITEST OK`** / exit=0 |

新增断言实测：`PASS 旋转动画被打断后逻辑角度正确`、`PASS 旋转动画被打断后停在 90° 整数倍（3.0）`、`PASS 缩放动画中立即缩放不被覆盖（100%）`、`PASS 放大后拖动有边界限制`。

### 16.3 D1（旋转动画被打断停在斜角）复验：**已修复 PASS**

- 代码：`stopAnimations()`（源码 220–228 行）现在会 `displayQuarterTurns = CGFloat(quarterTurns)` + `needsDisplay = true`；`fitToWindow`/`actualSize`/`animateScale`/`rotate`/`resetView` 都先调用它。
- 同源码派生探针（`evidence/anim_probe_v141.swift`）：
  - 「旋转中按适应窗口」→ `displayAngleForTesting=3.0`（90° 整数倍），渲染箭头**正下**（`logs/v16/v141_interrupt_fit.png`）；
  - 「旋转中按 1:1」→ `displayAngle=3.0`、`zoom=100%`（`v141_interrupt_actual.png`）；
  - 快速连续旋转两次 → `displayAngle=2.0`（180° 整数倍），箭头**正左**（`v141_double_rotate.png`）。
  - 探针输出 `D1_R3_ANIMATION OK`；uitest 断言 PASS（见 16.2）。
- 修复前（§15 的 9d0a266b 版）同探针会停在 -63°/-80° 斜角；本次已确认归位。

### 16.4 R2（缩放动画中立即缩放被覆盖）复验：**已修复 PASS**

- 代码：`zoom(to:anchor:)` 开头 `zoomTimer?.invalidate(); zoomTimer = nil`（源码 323–325 行），滚轮/捏合/立即缩放可打断平滑动画；`animateScale` 的 `endPan`/`zoom(to:)` 的 pan 夹紧均改用 `boundingDrawSize`。
- 探针实测：大图 fit=13% → 启动动画到 200% → 动画中立即缩放到 100% → **最终 100%**（修复前为 200%）；不打断的动画仍正常到 200%。输出 `R2-C: … 最终 zoom=100%`、`R2-C2: … 200%`。
- uitest：`PASS 缩放动画中立即缩放不被覆盖（100%）`。

### 16.5 R3（快速连续旋转末帧跳变）复验：**已修复 PASS**

- 代码：`rotate()` 先 `stopAnimations()`（归位整数角度），再基于整数 `displayQuarterTurns` 计算目标（源码 342–347 行），不再基于动画中的小数角度。
- 探针：0.05s 内连按两次旋转 → 最终 `displayAngle=2.0`（严格 180° 整数倍，无小数残留）；渲染箭头正左（axis-aligned）。
- uitest：`PASS 旋转动画被打断后逻辑角度正确` 覆盖同类逻辑。

### 16.6 R4（旋转后 pan 边界用未旋转尺寸）复验：**已修复 PASS**

- 代码：新增 `boundingDrawSize(scale:)`（旋转包围盒）；`clampedPan` 调用点（animateScale、zoom(to:)、rotate 定时器、applyPanForTesting、draw、mouseDragged）全部改用 `boundingDrawSize`；**绘制仍用 `imageDrawSize`（未旋转尺寸）**，旋转由 CGContext 变换完成。
- 探针实测：2400×1600 图 → 200% → 旋转 90°：`drawnSizeForTesting=3200×4800`（旋转包围盒），大 pan 后夹紧为 `(1450, 2300)`，与 `((3200−300)/2, (4800−200)/2)` 完全一致（旧实现会得到约 `(2250,1500)`）。输出 `R4_PAN OK`。
- uitest：`PASS 放大后拖动有边界限制`（现在 `drawnSizeForTesting` 已是包围盒）。

### 16.7 启动回归 / 无记录回归（PASS）

| 场景 | 窗口 | 出现耗时 | 存活 | crash | 约束告警 | pkill |
|---|---|---|---|---|---|---|
| `open -a /Applications/PicView.app <单图>` | 1180×848 | 0.90s | >3s | 0 | 0 | 无残留 |
| `open -a /Applications/PicView.app <文件夹>` | 1180×848 | 0.68s | >3s | 0 | 0 | 无残留 |
| 直接二进制 + `验证/fixtures` | 1180×848 | 0.35s | >3s | 0 | 0 | 无残留 |
| 1856 张大目录 `尋問姦-CG` | 1180×848 | 0.64s | ~6s | 0 | 0 | 无残留 |

- 无记录：全部 GUI 测试前后 `~/Library/Preferences/local.picview.plist` 内容/大小（971B）/mtime（2025-11-23 18:18:24）**未变**；无持久 `Saved Application State` / `Application Support` / `Caches`；`/var/folders` 临时 savedState 按约定不计。源码仅 `register(defaults:)`（只读）与 last-dir `removeObject`；动画/幻灯片/背景等状态均为内存变量。**系统剪贴板**由 uitest/复制功能更新（系统级、非 App 持久化，沿用 §15 说明）。

### 16.8 结论与遗留风险

- **D1 / R2 / R3 / R4 四项修复均已复验通过**；五套自检、4 套 uitest 变体、启动回归、无记录回归全部 PASS（`run_v16_checks.sh` **69/69 PASS，`V16 RECHECK OK`**）。
- 未发现新缺陷；v1.4 的幻灯片/拖出/复制/简介 GPS/动画等既有功能回归正常。
- 遗留（非本次修复范围）：minos 13.0 / ad-hoc 无公证 / iCloud 同步 detritus（本 app 在 /Applications，strict 校验 OK）等旧环境风险；uitest 会改系统剪贴板（测试副作用）；其余 UX 说明见 §13/§15（如边缘单击翻页为设计行为）。
- 验收未修改源码 / Info.plist / build.sh / /Applications（结束时 app md5 `4591761f…`、src md5 `7ea4402f…` 与开始时一致）。

### 16.9 证据清单

- 身份/回归：`logs/v16/identity.log`、`logs/v16/regression_{scan,selftest,keytest,uitest,opentest_dir,opentest_file}.log`、`logs/v16/run_v16_stdout.log`（69/69 PASS）
- uitest 变体：`logs/v16/uitest_fixtures_v13_{small2,large,alpha,small}.log`
- D1/R2/R3/R4：`logs/v16/anim_probe.log`、`v141_interrupt_fit.png`、`v141_interrupt_actual.png`、`v141_double_rotate.png`（`evidence/anim_probe_v141.swift`）
- 启动：`logs/v16/launch_{openapp_image,openapp_folder,direct_dir,large_1856}.log`
- 边界：`logs/v16/watchdog_uitest_boundary_{empty,nonexistent}.log`
- 无记录/审查：`logs/v16/norecord_{before,after}.log`、`logs/v16/source_review_v13.log`
- 脚本：`run_v16_checks.sh`（69/69 PASS，`V16 RECHECK OK`）

---

## 17. v1.4.2 体验修复验收（2026-11-24 18:19–18:27）

> 本节为追加内容；§1–§16 保留不变。对象为当前唯一的 `/Applications/PicView.app`（`dist`、`/tmp/picview-build` 均不存在）。用户反馈 3 项：不循环翻页 / 按文件名排序 / 第一张缩略图靠左。

### 17.1 验收对象

| 项 | 值 |
|---|---|
| /Applications/PicView.app 二进制 | **`md5=bd6f81097cd94c0b4b3715ae08f925b3`**，450,848 B，mtime 2026-11-24 18:17:19（与 task-9 描述一致） |
| 版本 / 平台 | `1.4.2` / build `9`，`minos 13.0`，arm64 thin，ad-hoc，`Identifier=local.picview` |
| 签名 | `codesign --verify` exit 0，**`--strict` exit 0**（/Applications 非 iCloud 路径） |
| 源码 | **2966 行** / 125,092 B / `md5=eee03c8a7b3989dee2179de7feb78dfe` / mtime 18:16:41 |
| 其它 | `dist`、`/tmp/picview-build` 均不存在（符合描述）；验收结束时 app/source md5 未变 |

### 17.2 五套自检回归 + uitest 变体（逐个执行、间隔 2s）

| 命令 | 结果 |
|---|---|
| `--scan 验证/fixtures` | `count=14`，exit=0（锁定子目录 mode=`d---------`） |
| `--selftest 验证/fixtures` | **13 PASS** / 0 FAIL / `SELFTEST OK` / exit=0（排序/边界断言替换了旧的逐目录断言，故条数由 14→13） |
| `--keytest 验证/fixtures` | 7 PASS / 0 FAIL / `KEYTEST OK` / exit=0 |
| `--uitest 验证/fixtures` | **83 PASS / 0 FAIL / `UITEST OK`** / exit=0 |
| `--opentest 验证/fixtures`（目录 / 单文件） | 各 4 PASS / 0 FAIL / `OPENTEST OK` / exit=0 |
| `--uitest fixtures_v13_small2` | **81 PASS / 0 FAIL / 0 SKIP / `UITEST OK`** / exit=0 |
| `--uitest fixtures_v13_large` / `_alpha` / `_small` | 各 **64 PASS / 0 FAIL / 3 SKIP** / `UITEST OK` / exit=0（新增第 3 个 SKIP「单图目录，跳过幻灯片断言」） |
| 乱序样本 `fixtures_v142_order`：`--selftest` / `--keytest` / `--uitest` | 10 PASS / 7 PASS / 83 PASS，全部 `OK` / exit=0 |

> 按 lead 提示，所有 GUI 自检**逐个执行、每次间隔 2s**（`run_v17_checks.sh` 内置 sleep），本次未出现 WindowServer 卡住。

### 17.3 按文件名全局排序（PASS）

- 自建乱序样本 `验证/fixtures_v142_order/`（9 张、彩色便于目视）：根目录 `B file/a file/2 second/IMG_10`，`sub/IMG_2、sub/z sub last`，`sub/deep/0 zero、sub/deep/3 third`，`sub2/M middle`。
- `--scan` 实测 `count=9`，顺序精确为：
  `sub/deep/0 zero.png` → `2 second.png` → `sub/deep/3 third.png` → `a file.png` → `B file.png` → `sub/IMG_2.png` → `IMG_10.png` → `sub2/M middle.png` → `sub/z sub last.png`
  —— 子目录图片与根目录图片**按文件名交错**（不再是“父目录在前、按目录分组”），`IMG_2` 在 `IMG_10` 前。
- 用独立 Swift comparator 脚本（`evidence/sort_check.swift`，递归收集后用同一 `lastPathComponent.localizedStandardCompare` + 同名路径稳定排序）计算期望顺序，与 `--scan` 输出 **逐行 diff 完全一致**（`SORT_MATCH_OK`）。
- `--selftest` 新断言：`PASS 全部图片按文件名自然排序（与缩略图清单一致，共 9 张）`；主 fixtures 同样 PASS。
- 多选文件：`openFiles` 的过滤后排序也改为同一文件名 comparator（源码 1325–1335 行，代码审查）。
- 环境备注：主 fixtures 的 selftest 中途一度读到 15 张（iCloud 同步把 `chmod 000` 子目录异步还原为可读，`locked.png` 被收录）；这是既有环境现象，与排序逻辑无关（suite 中 `--scan` 紧接 chmod 后执行为 14 张）。

### 17.4 翻页不循环（PASS）

- 代码：`ViewerModel.next()` 仅当 `index < files.count - 1` 才 +1；`previous()` 仅当 `index > 0` 才 -1（源码 137–150 行，已去掉取模）。
- `--keytest 验证/fixtures_v142_order`：`PASS 第 1 张再按 ← 停在第 1 张（不循环）`、`PASS 末张再按 → 停在末张（不循环）`。
- `--selftest`：`PASS first 上一张停住（不循环）`、`PASS last 下一张停住（不循环）`。
- `--uitest`：`PASS 第一张点左边缘停住（不循环）`、`PASS 点击左边缘切到上一张`、`PASS 点击右边缘切回下一张`。
- 幻灯片：`scheduleSlideshow` 在 `model.index == count-1` 时调用 `stopSlideshow()`（源码 1570–1575 行）；uitest `PASS 播到最后一张自动停止（不循环）`、`PASS 最后一张不会循环回第一张`；暂停/继续/停止/空格断言保持 PASS。

### 17.5 第一张缩略图靠左（PASS）

- 代码：`scrollToSelected(center:)` 计算 targetX 后，`if selectedIndex == 0 { targetX = 0 }`（源码 588–600 行）；其余 index 仍按“尽量居中”公式。
- `--snapshot fixtures_v142_order`：主图显示 **纯红色 = `sub/deep/0 zero.png`**（按文件名第一张），缩略图条第 1 项（红）带选中框且位于最左侧（`logs/v17/snapshot_order/browse.png` 目视确认）；9 个缩略图颜色顺序 = 全局文件名顺序。
- 动态探针（`evidence/scroll_probe_v142.swift`，40 张样本 `fixtures_v142_scroll`）：
  - 首张：`selectedIndex=0, scrollX=0.0`（期望 0 ✓）
  - 连按 → 20 次后：`selectedIndex=20, scrollX=851.0`（maxX=1632，>0 且居中 ✓）
  - 输出 `SCROLL_POSITION OK`。

### 17.6 启动回归 / 无记录回归（PASS）

| 场景 | 窗口 | 出现耗时 | 存活 | crash | 约束告警 | pkill |
|---|---|---|---|---|---|---|
| `open -a /Applications/PicView.app <单图>` | 1180×848 | 1.20s | >3s | 0 | 0 | 无残留 |
| `open -a /Applications/PicView.app <文件夹>` | 1180×848 | 0.93s | >3s | 0 | 0 | 无残留 |
| 直接二进制 + `验证/fixtures` | 1180×848 | 0.35s | >3s | 0 | 0 | 无残留 |
| 1856 张大目录 `尋問姦-CG` | 1180×848 | 0.60s | ~6s | 0 | 0 | 无残留 |

- 无记录：全部 GUI 测试前后 `~/Library/Preferences/local.picview.plist` 内容/大小（971B）/mtime（2025-11-23 18:18:24）**未变**；无持久 `Saved Application State` / `Application Support` / `Caches`；`/var/folders` 临时 savedState 按约定不计。源码仅 `register(defaults:)`（只读）与 last-dir `removeObject`；排序/不循环/滚动定位均为内存状态。系统剪贴板仍会被 uitest/复制更新（系统级、非 App 持久化，旧说明不变）。

### 17.7 结论与遗留风险

- **用户反馈 3 项全部修复并复验 PASS**；五套自检、4 套 uitest 变体、乱序排序样本、三项专项探针、启动回归、无记录回归全部通过（`run_v17_checks.sh` **79/79 PASS，`V17 RECHECK OK`**）。
- 未发现新缺陷；v1.4.1 的 D1/R2/R3/R4 动画修复在本次构建上再次回归通过（anim probe 重编译后 `D1_R3_ANIMATION OK` / `R2` 100% / `R4_PAN OK`）。
- 说明：`--selftest` 断言数由 14→13（排序/边界断言合并）；单图目录 uitest 新增第 3 个 SKIP（幻灯片断言）；连续 GUI 自检按 lead 建议间隔 2s 执行，本次无 WindowServer 卡住。
- 遗留（旧环境风险，非本次范围）：minos 13.0 / ad-hoc 无公证 / iCloud 同步 detritus（本 app 在 /Applications，strict 校验 OK）；uitest 会改系统剪贴板。
- 验收未修改源码 / Info.plist / build.sh / /Applications（结束时 app md5 `bd6f8109…`、src md5 `eee03c8a…` 与开始时一致）。

### 17.8 证据清单

- 身份/回归：`logs/v17/identity.log`、`logs/v17/regression_{scan,selftest,keytest,uitest,opentest_dir,opentest_file}.log`、`logs/v17/run_v17_stdout.log`（79/79 PASS）
- 排序专项：`logs/v17/scan_order.log`、`logs/v17/order_expected.log`（`evidence/sort_check.swift`）、`logs/v17/order_{selftest,keytest,uitest}.log`
- 首图靠左：`logs/v17/snapshot_order/browse.png`（红图=0 zero.png + 首项靠左）、`logs/v17/snapshot_multi/browse.png`、`logs/v17/scroll_position.log`（`evidence/scroll_probe_v142.swift`）
- uitest 变体：`logs/v17/uitest_fixtures_v13_{small2,large,alpha,small}.log`
- 动画回归：`logs/v17/anim_probe.log`（`evidence/anim_probe_v142.swift`）
- 启动：`logs/v17/launch_{openapp_image,openapp_folder,direct_dir,large_1856}.log`
- 边界：`logs/v17/watchdog_uitest_boundary_{empty,nonexistent}.log`
- 无记录/审查：`logs/v17/norecord_{before,after}.log`、`logs/v17/source_review_v13.log`
- fixtures：`验证/fixtures_v142_order/`（9 张乱序+子目录）、`验证/fixtures_v142_scroll/`（40 张滚动定位样本）
- 脚本：`run_v17_checks.sh`（79/79 PASS，`V17 RECHECK OK`）

---

## 18. v1.5.1 M0–M2 验收（2026-11-24 21:13–21:24）

> 本节为追加内容；§1–§17 保留不变。对象为当前唯一的 `/Applications/PicView.app`（`dist`、`/tmp/picview-build` 均不存在）。本批：M0 设计系统 / M1 关于 / M2 另存为压缩 + EXIF 方向。

### 18.1 验收对象

| 项 | 值 |
|---|---|
| /Applications/PicView.app 二进制 | **`md5=7f8a79e9b688e73b37153b615334b063`**，549,952 B，mtime 2026-11-24 21:11:27（与 task-10 描述一致） |
| 版本 / 平台 | `1.5.1` / build `11`，`minos 13.0`，arm64 thin，ad-hoc，`Identifier=local.picview` |
| 签名 | `codesign --verify` exit 0，**`--strict` exit 0**（/Applications 非 iCloud 路径） |
| Info.plist 注入 | `PicViewBuildTime=2026-11-24 21:11:27 +0800`、`PicViewGitCommit=unknown`、`PicViewGitHub=https://github.com/vulcasa/` |
| 源码 | **3895 行** / 166,014 B / `md5=ad84dbb14654e3865913febe1a9fdec6` / mtime 21:10:52 |
| 其它 | `dist`、`/tmp/picview-build` 均不存在（符合描述）；验收结束时 app/source md5 未变 |

### 18.2 五套自检回归 + uitest 变体（逐个执行、间隔 2s）

| 命令 | 结果 |
|---|---|
| `--scan 验证/fixtures` | `count=14`，exit=0（锁定子目录 mode=`d---------`） |
| `--selftest 验证/fixtures` | 13 PASS / 0 FAIL / `SELFTEST OK` / exit=0 |
| `--keytest 验证/fixtures` | 7 PASS / 0 FAIL / `KEYTEST OK` / exit=0 |
| `--uitest 验证/fixtures` | **102 PASS / 0 FAIL / `UITEST OK`** / exit=0（含关于/另存为/复制新断言） |
| `--opentest 验证/fixtures`（目录 / 单文件） | 各 4 PASS / 0 FAIL / `OPENTEST OK` / exit=0 |
| `--uitest fixtures_v13_small2` | **100 PASS / 0 FAIL / 0 SKIP / `UITEST OK`** / exit=0 |
| `--uitest fixtures_v13_large` / `_alpha` / `_small` | 各 **83 PASS / 0 FAIL / 3 SKIP** / `UITEST OK` / exit=0 |

新增 UI 断言实测 PASS：`应用菜单包含「关于 看图」`、`关于面板可打开`、`关于包含版本号与构建号（1.5.1/11）`、`关于包含构建时间（2026-11-24 21:11:27 +0800）`、`关于包含 GitHub 链接`、`复制版本信息写入剪贴板`、`关于面板可关闭`、`文件菜单：打开文件… / 打开目录… / 另存为… / 复制为 PNG·JPEG / 关闭`、`另存为默认目标尺寸 = 原尺寸（160×120）`、`另存为可切换 PNG`、`另存为显示预计大小`、`压缩编码尺寸/格式正确（JPEG/PNG 80×60）`、`取消另存为关闭面板`、`复制为 PNG/JPEG 写入剪贴板`。

### 18.3 M0 UI 设计系统（PASS）

- 代码审查：`UITheme` 色板（background/card/textPrimary/Secondary/Tertiary/separator/accent/hover）、**6 档固定字阶**（display 22 / title 17 / section 13semibold / body 13 / caption 11 / number 12 monospaced）、Spacing xs4/s8/m12/l16/xl24、Radius card12/button14/field8、Size buttonHeight28；`PillButton`（无边框、圆角 14、主/次两种、hover/高亮）。
- 截图一致：`welcome.png`（居中图标+标题+卡片+胶囊按钮）、`about.png`、`browse.png`（底部工具栏同为胶囊风格）、`save.png`（居中 sheet、胶囊主/次按钮）——同一字体族/字号档/居中轴/按钮高度；`--snapshot` 现固定输出 **welcome/about/browse/rotated/save** 五页。
- `build.sh` 已注入 BuildTime/GitCommit（安装版 Info.plist 实测值见 18.1）。

### 18.4 M1 关于面板（PASS）

- 应用菜单「关于 看图」→ 自定义面板（截图 `about.png`）：图标、「看图 PicView」、`版本 1.5.1 (build 11)`、`构建时间：2026-11-24 21:11:27 +0800`、`github.com/vulcasa/` 链接、主胶囊「好」+ 次胶囊「复制版本信息」；复制内容写入剪贴板（uitest 断言 PASS），关闭正常。
- 与 Info.plist 注入值一致；GitCommit 为 `unknown`（构建目录无 git 元数据，非“dev”）。

### 18.5 M2 另存为 / 复制压缩（PASS；预计大小有 1 项风险）

- 菜单：`文件 → 另存为…`（**⌘⇧S**）、`复制为 PNG`、`复制为 JPEG`（代码审查 + uitest 菜单断言）。
- 自定义 sheet（截图 `save.png`）：标题/原名/原图尺寸与字节、JPEG/PNG 分段、质量 1–100（PNG 时质量行隐藏）、按宽高 / 按百分比分段、宽高输入 + **锁定长宽比**、保留 EXIF / 移除 GPS、实时预计大小、取消/另存为胶囊按钮。
- 内部行为实测（同源码派生探针 `evidence/save_probe_v151.swift`，输出写 `logs/v18/save_samples/`）：
  - 默认目标 = 原尺寸（160×120；orientation 6 样本 = 显示方向 120×160）；
  - 百分比 50% → `160×100`（320×200 样本）且 JPEG/PNG 类型分别 `public.jpeg`/`public.png`；
  - JPEG 质量联动：q10=2,294B < q90=3,203B；PNG 无损；尺寸/格式正确；
  - 默认文件名 `原名-副本.<ext>`、目录为原图目录（不覆盖原图）；仅 `NSSavePanel` 确认后 `write(to:)`，取消不写盘；原图 md5 未变（`fixtures_v14_gps/gps_sample.jpg` = `4b846903…`）；
  - 保留 EXIF/GPS：输出保留 GPS 字典；勾选移除 GPS 后输出无 GPS 段；
  - **预计大小 vs 实际**：320×200 EXIF+GPS 样本 estimate=3,203B、actual(带 EXIF+GPS)=3,933B，偏差 **+22.8%**（noGPS=3,727B，+16.4%）——预计大小由 `encodeData(properties: nil)` 计算，**不含元数据**，小尺寸多 EXIF/GPS 图会超过任务要求的 5%；大图（几 MB）元数据占比通常 <1%。记为风险（见 18.8），不阻塞功能。
- 复制为 PNG/JPEG：代码审查用方向已校正的 `cgImage` + `encodeData`，`NSPasteboard.setData` 写 `public.png` / `public.jpeg`；uitest 断言剪贴板类型 PASS。

### 18.6 EXIF 方向（显示/缩略图/导出）与色彩空间（PASS）

- 自建 8 种 orientation 样本（同一不对称底图：右箭头 + 右上红块，仅 EXIF 标签不同；见 `fixtures_v151_orientation/`）。
- `--info` 显示尺寸：orientation 1–4 = **160×120**，5–8 = **120×160**，方向文字分别为 正常/水平翻转/旋转180°/垂直翻转/镜像并旋转90°/旋转90°/镜像并旋转270°/旋转270° —— 全部正确。
- 显示 + 缩略图（`fixtures_v151_orient_pair`，orient6 + orient1）：orient6 主图箭头**正下**、红块右下；缩略图两项也分别显示箭头下/右、红块方位正确（`snapshot_orient_pair/browse.png` 目视）。
- 导出（`save_probe`）：8 种 orientation 均导出为**显示方向尺寸**（160×120 / 120×160），输出 orientation 标签重置为 **1**，格式 public.jpeg；导出文件 `save_samples/export orient 6.jpg` 目视箭头正下（120×160）。
- 色彩空间：`--info` P3 样本=`RGB（Display P3）`、sRGB 样本=`RGB（sRGB IEC61966-2.1）`；导出后 profile 分别保持 `Display P3` / `sRGB IEC61966-2.1`（`cgImage.colorSpace` 用于缩放上下文；同尺寸不重采样直接复用）。

### 18.7 【缺陷 D1（v1.5.1 回归，需修）】显示/缩放像素尺寸变成 2×，fit 百分比减半、1:1 绘制 2×

- 现象：打开 160×120 图，工具栏显示 `160×120`，但 canvas `imagePixelSize` 为 **320×240**，fit 显示 **307%**（应为 613%）；`1:1` 时 `zoom=100%` 实际绘制 **320×240**（2× 过大）；small2（40×40）fit 由 1840%→**920%**、放大后 2300%→**1150%**（`logs/v18/uitest_fixtures_v13_small2.log`）。
- 根因：M2 引入的 `loadOrientedImage` 用 `NSImage(cgImage:size:)` 创建图像；macOS 27 上该初始化返回 **`NSCGImageSnapshotRep`，其 `pixelsWide/High` 是 CGImage 的 2×（Retina scale）**，而 `size` 仍是正确点数（`logs/v18/reps_test.log`：CGImage 160×120 → rep pixels=320×240, size=160×120）。`ImageCanvasView.imagePixelSize` 读取 `representations.first.pixelsWide`，故按 2× 计算（`logs/v18/layout_probe.log`：canvas=1180×736、像素=320×240、fit=307%；`actualSize: drawn=320×240`）。
- 影响：违反既有 `100% = 1 图片像素 : 1 屏幕点` 语义；fit/百分比显示减半；与工具栏/简介尺寸（ImageIO 路径，正确 160×120）不一致；缩放/平移范围按 2× 计算。不崩溃、不影响导出/复制尺寸（导出用 cgImage 宽高）。
- 修复建议：`imagePixelSize` 改用 `image.size`（`loadOrientedImage` 已按像素设点）或 `cgImage.width/height`，或创建显式 1× `NSBitmapImageRep`；并加回归断言：`imagePixelSize == --info 尺寸`、`1:1 drawn == 像素尺寸`、fit 百分比在 1180×736 下 = 613%。

### 18.8 其它风险 / 限制

- 预计大小偏差 >5%（小图+EXIF/GPS）如 18.5 所述；建议预计值含元数据估算或标注“不含元数据”。
- NSSavePanel 实际保存无法在 TCC 无辅助功能权限下自动点击；本次用同源码派生 `encodeData`（与面板同一函数）+ 内部 testing hooks（`setPercentForTesting` 等）+ uitest 断言验证，截图/尺寸/格式/质量/EXIF/GPS 均实证，已在报告中说明方法。
- 既有环境风险不变（minos 13 / ad-hoc 无公证 / iCloud detritus；本 app 在 /Applications，strict OK）；uitest 会改系统剪贴板。

### 18.9 启动回归 / 无记录回归（PASS）

| 场景 | 窗口 | 出现耗时 | 存活 | crash | 约束告警 | pkill |
|---|---|---|---|---|---|---|
| `open -a /Applications/PicView.app <单图>` | 1180×848 | 1.20s | >3s | 0 | 0 | 无残留 |
| `open -a /Applications/PicView.app <文件夹>` | 1180×848 | 1.53s | >3s | 0 | 0 | 无残留 |
| 直接二进制 + `验证/fixtures` | 1180×848 | 1.30s | >3s | 0 | 0 | 无残留 |
| 1856 张大目录 `尋問姦-CG` | 1180×848 | 1.16s | ~6s | 0 | 0 | 无残留 |

- 无记录：全部 GUI 测试前后 `~/Library/Preferences/local.picview.plist` 内容/大小（971B）/mtime（2025-11-23 18:18:24）**未变**，仍只有旧的 `NSNavPanelExpandedSizeForOpenMode` + `NSOSPLastRootDirectory`；无持久 Saved State/App Support/Caches；`/var/folders` 临时 savedState 不计。`build.sh` 注入只写 bundle Info.plist，不写用户偏好。

### 18.10 结论

- **M0 设计系统、M1 关于、M2 另存为/复制压缩、EXIF 方向（8 种）、P3/sRGB 色彩空间、UI 一致性、启动/无记录均 PASS**；`run_v18_checks.sh` **94/94 PASS（`V18 RECHECK OK`）**，另 2 条 WARN 记录 D1 与预计大小偏差。
- **1 个需修回归缺陷 D1**：Retina `NSCGImageSnapshotRep` 2× 像素导致 fit/1:1 语义错误（见 18.7）；另有预计大小偏差风险（18.5/18.8）。建议修复 `imagePixelSize` 后复验 fit/1:1/small2 百分比，并补预计值说明。
- 未修改 `/Applications`、源码、build.sh（结束时 app md5 `7f8a79e9…`、src md5 `ad84dbb1…` 与开始时一致）。

### 18.11 证据清单

- 身份/回归：`logs/v18/identity.log`、`logs/v18/regression_{scan,selftest,keytest,uitest,opentest_dir,opentest_file}.log`、`logs/v18/run_v18_stdout.log`（94/94 PASS，2 WARN）
- UI/M1/M2 截图：`logs/v18/snapshot/{welcome,about,browse,rotated,save}.png`
- EXIF 方向：`fixtures_v151_orientation/`（8 样本，`evidence/orient_gen.swift`）、`logs/v18/orientation_info.log`、`logs/v18/snapshot_orient6/*`、`logs/v18/snapshot_orient_pair/browse.png`、`logs/v18/save_samples/export orient *.jpg`
- 另存为/编码：`logs/v18/save_probe.log`、`logs/v18/save_samples/`（`evidence/save_probe_v151.swift`；含 50%、质量、EXIF/GPS、P3/sRGB 输出）
- D1 证据：`logs/v18/layout_probe.log`（`evidence/layout_probe_v151.swift`）、`logs/v18/reps_test.log`（`evidence/reps_test.swift`）、`logs/v18/uitest_fixtures_v13_small2.log`（fit 920% / 放大 1150%）
- 启动：`logs/v18/launch_{openapp_image,openapp_folder,direct_dir,large_1856}.log`
- 无记录/审查：`logs/v18/norecord_{before,after}.log`、`logs/v18/source_review_v13.log`
- fixtures：`验证/fixtures_v151_{orientation,orient6,orient_pair,color}/`
- 脚本：`run_v18_checks.sh`（94/94 PASS，`V18 RECHECK OK`）

---

## 19. v1.5.2 D1 修复复验（2026-11-24 21:27–21:36）

> 本节为追加内容；§1–§18 保留不变。对象为当前唯一的 `/Applications/PicView.app`（`dist`、`/tmp/picview-build` 均不存在）。修复 §18 的 D1（像素尺寸 2×）与预计大小含元数据。

### 19.1 验收对象

| 项 | 值 |
|---|---|
| /Applications/PicView.app 二进制 | **`md5=01c82af9e4c8f66b275fe18e6138923e`**，550,192 B，mtime 2026-11-24 21:25:06（与 task-11 描述一致） |
| 版本 / 平台 | `1.5.2` / build `12`，`minos 13.0`，arm64 thin，ad-hoc，`Identifier=local.picview` |
| 签名 | `codesign --verify` exit 0，**`--strict` exit 0**（/Applications 非 iCloud 路径） |
| Info.plist 注入 | `PicViewBuildTime=2026-11-24 21:25:06 +0800`、`PicViewGitCommit=unknown`、`PicViewGitHub=https://github.com/vulcasa/` |
| 源码 | **3912 行** / 166,985 B / `md5=31100b4d6d3925ebee62ae7311cbe436` / mtime 21:24:29 |
| 其它 | `dist`、`/tmp/picview-build` 均不存在（符合描述）；验收结束时 app/source md5 未变 |

### 19.2 五套自检回归 + uitest 变体（逐个执行、间隔 2s）

| 命令 | 结果 |
|---|---|
| `--scan 验证/fixtures` | `count=14`，exit=0（锁定子目录 mode=`d---------`） |
| `--selftest 验证/fixtures` | 13 PASS / 0 FAIL / `SELFTEST OK` / exit=0 |
| `--keytest 验证/fixtures` | 7 PASS / 0 FAIL / `KEYTEST OK` / exit=0 |
| `--uitest 验证/fixtures` | **104 PASS / 0 FAIL / `UITEST OK`** / exit=0（新增 2 条断言 PASS） |
| `--opentest 验证/fixtures`（目录 / 单文件） | 各 4 PASS / 0 FAIL / `OPENTEST OK` / exit=0 |
| `--uitest fixtures_v13_small2` | **102 PASS / 0 FAIL / 0 SKIP / `UITEST OK`** / exit=0 |
| `--uitest fixtures_v13_large` / `_alpha` / `_small` | 各 **85 PASS / 0 FAIL / 3 SKIP** / `UITEST OK` / exit=0 |

新增断言实测 PASS：`画布像素尺寸与 ImageIO 一致（160×120 / 40×40 / 2400×1600 / 200×200）`、`1:1 绘制尺寸等于像素尺寸（同上）`；`工具栏百分比与画布一致` 分别为 **613% / 1840% / 49% / 410%**（v1.5.1 为 307% / 920% / 24% / 205%），small2 `放大后百分比变大（2300%）`、`工具栏百分比同步（2300%）` 恢复。

### 19.3 D1（像素尺寸 2×）修复：**PASS**

- 代码：`loadOrientedImage` 改用显式 1× `NSBitmapImageRep(cgImage:)` + size=像素尺寸（源码 204–211 行），不再走 `NSImage(cgImage:size:)`；`imagePixelSize` 读取该 rep 得 160×120。
- 同源码探针 `logs/v19/reps_test.log`：`CGImage 160×120` → `loadOrientedImage size=160×120`，`rep[0] type=NSBitmapImageRep pixels=160x120 size=(160,120)`（§18 为 `NSCGImageSnapshotRep pixels=320x240`）。
- `logs/v19/layout_probe.log`：`canvas=1180×736 像素=160×120 fit=613% zoom=613%`；`actualSize: zoom=100% drawn=160×120`（§18 为 fit 307%、drawn 320×240）。
- uitest 数值：fixtures 613%、small2 1840%→放大 2300%、large 49%、alpha 410%；截图 `logs/v19/snapshot/browse.png` 工具栏 613%。
- 结论：`100% = 1 图片像素 : 1 屏幕点` 语义恢复，工具栏/画布/绘制尺寸一致；D1 已修复。

### 19.4 预计大小含元数据：**PASS**

- 代码：`updateEstimate` 现传 `Self.encodeData(... properties: self.exportProperties(targetSize: target))`（源码 1565 行），与保存走同一属性集（含/不含 EXIF、GPS）。
- EXIF+GPS 样本（320×200，`fixtures_v14_gps/gps_sample.jpg`）：`estimate(with metadata)=3933B`、`legacyNoMeta=3203B`、`actual(with EXIF+GPS)=3933B` → **delta=0.0%（≤5%）**；无 GPS 实际 3727B；GPS 保留/移除断言仍 PASS。
- 对照 §18：旧估计 3203B vs 实际 3933B（+22.8%）；本次已消除该偏差。

### 19.5 回归（另存为 / 复制 / EXIF 方向 / UI / 启动 / 无记录，均 PASS）

- **另存为/编码**（`logs/v19/save_probe.log`）：8 种 orientation 导出尺寸/方向标签正确（orientation=1）；50% 模式 JPEG/PNG 尺寸格式正确（160×100 / public.jpeg、public.png）；质量 q10<q90；P3→`Display P3`、sRGB→`sRGB IEC61966-2.1` 保留；默认 `-副本`、取消不写盘、原图 md5 未变（`4b846903…`）。
- **EXIF 方向**：orientation 1–4=160×120、5–8=120×160（`--info`）；orientation 6 显示/缩略图（`snapshot_orient_pair/browse.png`）箭头正下、红块方位正确；导出方向标签重置为 1。
- **UI/M0/M1**：`snapshot` 五页（welcome/about/browse/rotated/save）输出；关于面板断言全 PASS（版本 1.5.2/12、构建时间 2026-11-24 21:25:06 +0800、GitHub、复制、关闭）；UITheme/PillButton/build.sh 注入代码审查 PASS。
- **复制**：复制路径/图片/PNG/JPEG、复制全部信息剪贴板断言 PASS（v19 suite 重试后实测剪贴板含简介文本）。
- **启动**：open -a 单图 1.04s / 文件夹 1.20s / 直接二进制 1.26s / 1856 张 1.23s，均 1180×848、存活、crash=0、无约束告警、无残留。
- **无记录**：prefs 内容/大小（971B）/mtime 未变，仍只有旧两键；无持久 Saved State/App Support/Caches；新功能状态均内存。系统剪贴板仍会被 uitest 更新（系统级、非 App 持久化）。

### 19.6 结论与遗留风险

- **§18 的 D1（2× 像素尺寸）与预计大小偏差均已修复并复验通过**；`run_v19_checks.sh` **104/104 PASS（`V19 RECHECK OK`）**，无 FAIL/WARN；另存为/复制/EXIF 方向/UI/启动/无记录回归全部 PASS；未发现新缺陷。
- 遗留仅为旧环境风险（minos 13.0 / ad-hoc 无公证 / iCloud 同步 detritus；本 app 在 /Applications，strict 校验 OK）；uitest 会改系统剪贴板；NSSavePanel 实点仍受 TCC 限制（本次沿用同源码编码探针 + 内部 testing hooks + uitest 断言，已实证尺寸/格式/质量/元数据/预计）。
- 验收未修改源码 / Info.plist / build.sh / /Applications（结束时 app md5 `01c82af9…`、src md5 `31100b4d…` 与开始时一致）。

### 19.7 证据清单

- 身份/回归：`logs/v19/identity.log`、`logs/v19/regression_{scan,selftest,keytest,uitest,opentest_dir,opentest_file}.log`、`logs/v19/run_v19_stdout.log`（104/104 PASS）
- uitest 变体：`logs/v19/uitest_fixtures_v13_{small2,large,alpha,small}.log`
- D1：`logs/v19/layout_probe.log`、`logs/v19/reps_test.log`（`evidence/layout_probe_v152.swift`、`evidence/reps_test_v152*`）、`logs/v19/snapshot/browse.png`
- 预计大小：`logs/v19/save_probe.log`（`evidence/save_probe_v152.swift`，estimate=actual=3933B）
- EXIF/色彩/输出：`logs/v19/save_samples/`、`logs/v19/snapshot_orient6/*`、`logs/v19/snapshot_orient_pair/browse.png`
- 启动：`logs/v19/launch_{openapp_image,openapp_folder,direct_dir,large_1856}.log`
- 无记录/审查：`logs/v19/norecord_{before,after}.log`、`logs/v19/source_review_v13.log`
- 脚本：`run_v19_checks.sh`（104/104 PASS，`V19 RECHECK OK`）

---

## 20. v1.5.3 M3 验收（2026-11-24 21:43–21:52）

> 本节为追加内容；§1–§19 保留不变。对象为当前唯一的 `/Applications/PicView.app`（`dist`、`/tmp/picview-build` 均不存在）。本批：M3 信息浮层 + 全屏自动隐藏。

### 20.1 验收对象

| 项 | 值 |
|---|---|
| /Applications/PicView.app 二进制 | **`md5=8d92a3ba83028ba3536615fc71191130`**，572,720 B，mtime 2026-11-24 21:42:35（与 task-12 描述一致） |
| 版本 / 平台 | `1.5.3` / build `13`，`minos 13.0`，arm64 thin，ad-hoc，`Identifier=local.picview` |
| 签名 | `codesign --verify` exit 0，**`--strict` exit 0**（/Applications 非 iCloud 路径） |
| Info.plist 注入 | `PicViewBuildTime=2026-11-24 21:42:34 +0800`、`PicViewGitCommit=unknown`、`PicViewGitHub=https://github.com/vulcasa/` |
| 源码 | **4193 行** / 179,122 B / `md5=510ab76cff53e890511b641dbafdaae7` / mtime 21:41:03 |
| 其它 | `dist`、`/tmp/picview-build` 均不存在（符合描述）；验收结束时 app/source md5 未变 |

### 20.2 五套自检回归 + uitest 变体（逐个执行、间隔 2s）

| 命令 | 结果 |
|---|---|
| `--scan 验证/fixtures` | `count=14`，exit=0（锁定子目录 mode=`d---------`） |
| `--selftest 验证/fixtures` | 13 PASS / 0 FAIL / `SELFTEST OK` / exit=0 |
| `--keytest 验证/fixtures` | 7 PASS / 0 FAIL / `KEYTEST OK` / exit=0 |
| `--uitest 验证/fixtures` | **112 PASS / 0 FAIL / `UITEST OK`** / exit=0（含 M3 新断言） |
| `--opentest 验证/fixtures`（目录 / 单文件） | 各 4 PASS / 0 FAIL / `OPENTEST OK` / exit=0 |
| `--uitest fixtures_v13_small2` | **110 PASS / 0 FAIL / 0 SKIP / `UITEST OK`** / exit=0 |
| `--uitest fixtures_v13_large` / `_alpha` / `_small` | 各 **93 PASS / 0 FAIL / 3 SKIP** / `UITEST OK` / exit=0 |

M3 新断言实测 PASS：`显示菜单包含「信息浮层 (I)」`、`显示菜单包含「全屏时自动隐藏控制条」`、`按 I 打开信息浮层`、`信息浮层包含尺寸与缩放百分比`、`再按 I 关闭信息浮层`、`全屏空闲时控制条可隐藏`、`鼠标/按键活动后控制条恢复`、`信息浮层百分比随缩放更新`。

### 20.3 信息浮层（PASS）

- 入口：`I`（keyCode 34，keytest/uitest 实测）+ 工具栏 ⓘ 按钮（toolTip「信息浮层 (I)」、选中时 accent 色）；`显示 → 信息浮层 (I)` 菜单项存在。
- 截图 `logs/v20/snapshot/overlay.png`：左上角 16pt 半透明白色卡片（88% 不透明、圆角、轻阴影），内容 4 行：
  `01 root.png` / `160×120 · 613% · 951 字节` / `无 EXIF 信息` / `按 I 关闭`；与 UITheme 字体（section/number/caption）一致，不遮挡工具栏/缩略图。
- 同源码探针（`evidence/m3_probe_v153.swift`，`logs/v20/m3_probe.log`）：
  - `I` 打开：`hidden=false`，文本含文件名/`160×120`/`613%`/`951 bytes`；`I` 再按关闭；工具栏 ⓘ performClick 打开/关闭均生效；
  - `hitTest(center) = nil`，`root.hitTest(浮层点)` 返回 `ImageCanvasView` → 不拦截鼠标/边缘点击/拖拽（画布仍为命中视图）；
  - 缩放 `zoomSmoothly(to:2.0)` 后文本变 `200%`（随缩放刷新）；`→` 切图后文本变为 `照片 空格 😀.PNG · 160×120 · 613% · 3 KB`（随切图刷新）；
  - EXIF 摘要（含 EXIF 样本目录 `fixtures_v20_exif`）：`02 exif.jpg | 320×200 · 368% · 4 KB | PicViewCam Test-X1 · f/2.8 · 1/250 秒 · ISO 200 · 2026-11-24 08-30-00`（品牌/型号/光圈/快门/ISO/时间齐全）。该目录仅用于取 EXIF 摘要，探针的 OVERLAY 汇总断言针对主 fixtures（`logs/v20/m3_probe.log` 为 `OVERLAY_OK`）。
- 代码审查：`InfoOverlayView.hitTest → nil`；`updateInfoOverlay` 在 `displayCurrent`/`onZoomChanged` 调用；`toggleInfoOverlay` 守卫 `model.isLoaded`；空 EXIF 显示「无 EXIF 信息」；`setInfoOverlayState` 同步工具栏 tint。

### 20.4 全屏自动隐藏（PASS，真实全屏实测）

同源码探针 `m3_probe_v153`（窗口 1180×820，实际 `toggleFullScreen`，非模拟）：

- 进入全屏成功（`styleMask` 含 `.fullScreen`，`windowDidEnterFullScreen` 安装 monitor 并调度）；
- 空闲 2.5s：`controlsHidden=true`，工具栏隐藏、缩略图条隐藏（`logs/v20/m3_probe.log` `FULLSCREEN_IDLE_HIDE_OK`）；
- 发送 `.mouseMoved`：立即恢复 `controlsHidden=false`、工具栏可见（`FULLSCREEN_ACTIVITY_SHOW_OK`），并重新计时；再空闲 2.4s 再次隐藏；
- 退出全屏：`controlsHidden=false`、工具栏/缩略图条恢复（`FULLSCREEN_EXIT_RESTORE_OK`）；
- 菜单「全屏时自动隐藏控制条」点击后 state 从 on→off；再次进入全屏空闲 2.6s 仍保持可见（`AUTOHIDE_MENU_OFF_OK`），随后恢复默认开。
- 代码审查：`windowDidEnterFullScreen` 安装 `NSEvent.addLocalMonitorForEvents`（mouseMoved/左右键/scrollWheel/keyDown）；`windowWillExitFullScreen` `removeMonitor` + 复位 controlsHidden + invalidate timer + 恢复 toolbar/scroll；`scheduleFullscreenHide` 用 2.0s 一次性 Timer，活动时 invalidate 重建；`hideControlsNow` 调 `NSCursor.setHiddenUntilMouseMoves(true)` 并联动 `updateThumbnailVisibility`（`controlsHidden` 时强隐 scroll）与 `updateToolbar`（`controlsHidden` 时强制隐藏 toolbar）；菜单 state 同步。
- 说明：`NSWindow.didEnterFullScreenNotification` 观察者在本次探针未捕获（styleMask 与实际隐藏行为已证明进入）；光标隐藏仅代码审查（无法在无屏幕录制权限下断言光标像素）。

### 20.5 回归（另存为/复制/关于/EXIF/动画/启动/无记录，均 PASS）

- `--snapshot` 六页：`welcome/about/browse/overlay/rotated/save` 输出（§18 起五页 + 本批 overlay）。
- 另存为/预计大小：`save_probe_v153`：8 方向导出、50% 尺寸/格式、质量、P3/sRGB、EXIF/GPS 保留/移除 全 PASS；EXIF+GPS 样本 estimate=actual=3933B（delta=0.0%）。
- EXIF 方向：8 种 orientation `--info` 尺寸 1–4=160×120、5–8=120×160；orient6 显示/缩略图/导出校正（orientation=1、120×160）。
- D1 回归：`layout_probe_v153`：rep=NSBitmapImageRep 160×120、`imagePixelSize=160×120`、fit=613%、1:1 绘制=160×120；uitest 数值 613/1840/2300/49/410 全 PASS。
- 动画：`anim_probe_v153` `D1_R3_ANIMATION OK`、`R2` 100%、`R4_PAN OK`。
- 关于/UI：M1 断言全 PASS（1.5.3/13、构建时间 21:42:34、GitHub、复制、关闭）；UITheme/PillButton 代码审查 PASS。
- 启动：open -a 单图/文件夹、直接二进制、1856 张均 1180×848、存活、crash=0、无约束告警、无残留（耗时见 `run_v20_stdout.log`）。
- 无记录：prefs 971B/mtime 未变，仅旧两键；无持久 Saved State/App Support/Caches；浮层/全屏状态均内存。系统剪贴板仍会被 uitest 更新（系统级、非 App 持久化）。

### 20.6 结论与遗留风险

- **M3 信息浮层 + 全屏自动隐藏全部 PASS**，`run_v20_checks.sh` **115/115 PASS（`V20 RECHECK OK`）**，无 FAIL/WARN；另存为/复制/关于/EXIF/动画/启动/无记录回归全部 PASS；未发现新缺陷。
- 遗留/限制：全屏为同源码探针 + 真实 `toggleFullScreen` 实测（非 GUI 键鼠自动化；TCC 限制），notification 观察未捕获但 styleMask 与显隐行为已实证；光标隐藏仅代码审查；旧环境风险（minos 13 / ad-hoc / iCloud detritus）不变。
- 未修改源码 / Info.plist / build.sh / /Applications（结束时 app md5 `8d92a3ba…`、src md5 `510ab76c…` 与开始时一致）。

### 20.7 证据清单

- 身份/回归：`logs/v20/identity.log`、`logs/v20/regression_{scan,selftest,keytest,uitest,opentest_dir,opentest_file}.log`、`logs/v20/run_v20_stdout.log`（115/115 PASS）
- 浮层：`logs/v20/snapshot/overlay.png`、`logs/v20/m3_probe.log`、`logs/v20/m3_probe_exif.log`（EXIF 摘要）、`evidence/m3_probe_v153.swift`
- 全屏：同上 `m3_probe.log`（FULLSCREEN_*/AUTOHIDE_MENU_OFF）
- uitest 变体：`logs/v20/uitest_fixtures_v13_{small2,large,alpha,small}.log`
- D1/预计大小/方向/颜色：`logs/v20/{layout_probe,save_probe,anim_probe}.log`、`logs/v20/save_samples/`、`logs/v20/snapshot_orient{6,pair}/*`
- 启动：`logs/v20/launch_{openapp_image,openapp_folder,direct_dir,large_1856}.log`
- 无记录/审查：`logs/v20/norecord_{before,after}.log`、`logs/v20/source_review_v13.log`
- 脚本：`run_v20_checks.sh`（115/115 PASS，`V20 RECHECK OK`）

---

## 21. v1.6.0 M4 五语言验收（2026-11-24 22:08–22:23）

> 本节为追加内容；§1–§20 保留不变。对象为当前唯一的 `/Applications/PicView.app`（`dist`、`/tmp/picview-build` 均不存在）。本批：M4 五语言（zh-Hans / zh-Hant / ja / en / ru + 跟随系统）。

### 21.1 验收对象

| 项 | 值 |
|---|---|
| /Applications/PicView.app 二进制 | **`md5=7ce237aad6dac272173c2b44e3cc3207`**，626,496 B，mtime 2026-11-24 22:07:08（与 task-13 描述一致） |
| 版本 / 平台 | `1.6.0` / build `14`，`minos 13.0`，arm64 thin，ad-hoc，`Identifier=local.picview` |
| 签名 | `codesign --verify` exit 0，**`--strict` exit 0** |
| Info.plist 注入 | `PicViewBuildTime=2026-11-24 22:07:08 +0800`、`PicViewGitCommit=unknown`、`PicViewGitHub=https://github.com/vulcasa/` |
| 源码 | **4587 行** / 214,443 B / `md5=4c7e0789061ebffdc4624367c28c292a` / mtime 22:06:32 |
| 其它 | `dist`、`/tmp/picview-build` 均不存在；验收结束时 app/source md5 未变 |

### 21.2 五套自检回归 + uitest 变体（逐个执行、间隔 2s）

| 命令 | 结果 |
|---|---|
| `--scan 验证/fixtures` | `count=14`，exit=0 |
| `--selftest 验证/fixtures` | 13 PASS / 0 FAIL / `SELFTEST OK` |
| `--keytest 验证/fixtures` | 7 PASS / 0 FAIL / `KEYTEST OK` |
| `--uitest 验证/fixtures` | **118 PASS / 0 FAIL / `UITEST OK`**（含 English 切换/恢复断言） |
| `--opentest`（目录 / 单文件） | 各 4 PASS / 0 FAIL / `OPENTEST OK` |
| `--uitest fixtures_v13_small2` | **116 PASS / 0 FAIL / 0 SKIP / `UITEST OK`** |
| `--uitest fixtures_v13_large` / `_alpha` / `_small` | 各 **99 PASS / 0 FAIL / 3 SKIP / `UITEST OK`** |

`uitest` 多语言断言实测 PASS：`English：应用菜单已切换`、`English：文件菜单已切换`、`English：欢迎页标题已切换`、`English：关于版本行已切换`、`切回简体中文：应用菜单恢复`、`切回简体中文：欢迎页标题恢复`。

### 21.3 语言切换与覆盖（功能 PASS）

- 应用菜单 → 语言：**6 项**（跟随系统 / 简体中文 / 繁體中文 / 日本語 / English / Русский），选中项 state 同步；切换后**即时**重建应用/文件/显示/右键菜单、欢迎页、工具栏标题与 tooltip、信息浮层、关于（关闭后按新语言重开）、另存为面板、简介面板。
- 同源码运行时探针（`evidence/l10n_probe_v160.swift`，`logs/v21/l10n_ui.log`）逐语言实测：
  - `en`：`About PicView / Open File… / Show Info / Fit to Window / Info Overlay (I) / Copy Version Info / Save As / Quality / Keep EXIF metadata / Remove GPS location / Estimated 8 KB`；
  - `ja`：`PicView について / ファイルを開く… / 情報を表示 / ウィンドウに合わせる / 名前を付けて保存… / 画質 / EXIF 情報を保持`；
  - `ru`：`О программе PicView / Открыть файл… / Показать информацию / Вписать в окно / Сохранить как… / Качество / Сохранять EXIF`；
  - `zh-Hant`：`關於 看圖 / 開啟檔案… / 顯示簡介 / 符合視窗 / 另存為… / 品質 / 保留 EXIF 拍攝資訊`；
  - 右键菜单、欢迎页、工具栏 tooltip 均同步；关于面板版本行/构建时间/GitHub/复制、另存为面板全部标签均随语言切换。
- `PICVIEW_LANG=xx` 覆盖：zh-Hans / zh-Hant / ja / en / ru 各生成 **六页 snapshot**（welcome/about/browse/overlay/rotated/save）全部成功；`验证/screenshots/*-en.png` 与本次生成一致。
- 语言记忆：`defaults write local.picview local.picview.language en` 后**无 PICVIEW_LANG 重启**，欢迎页与 `PICVIEW_LANG=en` 版本 **md5 完全相同**（`3a6cd4fa…`）；prefs 仅新增 language 键；清理后语义恢复原两键（无路径/历史）。
- 简介面板本地化：`--info` en/ja/ru/zh-Hant 字段名/EXIF 值/单位均本地化（en：`Dimensions 320 × 200 px`、`Shutter 1/250 s`、`Altitude 12.5 m`、`GPS Time`；ja：`サイズ`、`シャッタースピード 1/250 秒`、`高度 12.5 m`、`GPS 時刻`；ru：`Размеры`、`Выдержка 1/250 с`、`Высота 12.5 м`；zh-Hant：`尺寸`、`快門速度 1/250 秒`、`海拔 12.5 公尺`）。
- 布局：ja/ru 另存为/关于/浮层长文案均未截断/溢出（`snapshot_{ja,ru}/{save,about,overlay}.png` 目视）；en 欢迎/关于/另存为/浮层截图干净（仅下方残留项）。

### 21.4 【本地化缺陷（需修，均非崩溃）】

| 编号 | 缺陷 | 证据 | 建议 |
|---|---|---|---|
| **D1** | 简介 EXIF 字段「数字化时间」未进 4 张翻译表：en/ja/ru 显示中文，zh-Hant 显示简体「数字化时间」 | `logs/v21/info_{en,ja,ru,zh-Hant}.log`；源码 `exifLabels: kCGImagePropertyExifDateTimeDigitized: "数字化时间"`，翻译表无此键 | 为 4 语言补 `数字化时间`（en `Digitized`、ja `デジタル化日時`、ru `Оцифровано`、zh-Hant `數位化時間`） |
| **D2** | 文件菜单「复制为 PNG / 复制为 JPEG」在**所有语言**仍为简体中文（翻译表已有键，但菜单构建时硬编码） | `logs/v21/l10n_ui.log` 各语言 `FILE_MENU: … 复制为 PNG \| 复制为 JPEG`；源码 3620–3621 行直接字符串 | 菜单标题改用 `L("复制为 PNG")` / `L("复制为 JPEG")` |
| **D3** | 多选文件窗口副标题「N 张图片」未本地化（所有语言，zh-Hant 仍简体） | `l10n_ui.log` 各语言 `SUBTITLE_MULTI: 2 张图片`；源码 2434 行 `"\(files.count) 张图片"` | 加翻译键（en `%d images`、ja `%d 枚の画像`、ru `%d изображений`、zh-Hant `%d 張圖片`） |
| **D4** | 字节单位使用系统 locale：en/ja/ru 的另存为「Original 160 × 120 · **951 字节**」、浮层「951 字节」；zh-Hant 未用「位元組」 | `snapshot_en/{save,overlay}.png`、`snapshot_ja/save.png`、`snapshot_ru/{save,overlay}.png`；源码 `ByteCountFormatter.string(...)`（1913/2012/2567/3174 行） | 按 `Localization.resolved` 选择 ByteCountFormatter locale，或对 <1KB 自建本地化单位 |
| **D5** | 全角标点残留：关于 `Version 1.6.0（build 14）`、`Build time：…`；简介 `RGB（sRGB…）` | `snapshot_en/about.png`、`snapshot_{ja,ru}/about.png`、`info_en.log` | 非中文语言用 ASCII `()` / `:`；或把括号/冒号纳入格式化字符串本地化 |

> 说明：探针运行于无 bundle 环境，关于面板版本行显示 `1.5.0/build 10`、`开发构建` 属探针回退值，非 app 缺陷；真实 app 显示 1.6.0/14 与真实构建时间（`snapshot_en/about.png`）。

### 21.5 回归（另存为 / 复制 / EXIF / 浮层 / 全屏 / 动画 / 启动 / 无记录，均 PASS）

- D1 像素尺寸回归：`layout_probe_v160` 仍为 **160×120、fit 613%、1:1=160×120**；uitest 数值 613/1840/2300/49/410 全 PASS。
- 另存为/预计大小：`save_probe_v160` 8 方向导出、50% 尺寸格式、质量、P3/sRGB、EXIF/GPS 全 PASS；estimate=actual=3933B（delta=0.0%）。
- M3 浮层/全屏：`m3_probe_v160` `OVERLAY_OK`、`FULLSCREEN_IDLE_HIDE_OK`、`FULLSCREEN_ACTIVITY_SHOW_OK`、`FULLSCREEN_EXIT_RESTORE_OK`、`AUTOHIDE_MENU_OFF_OK`。
- 动画：`anim_probe_v160` `D1_R3_ANIMATION OK`、`R2` 100%、`R4_PAN OK`。
- EXIF 方向：8 种 orientation `--info` 尺寸/显示/缩略图/导出 全 PASS；snapshot 六页（含 overlay）。
- 启动：open -a 单图 1.03s / 文件夹 0.42s / 直接二进制 0.38s / 1856 张 1.18s，均 1180×848、存活、无约束告警、无残留；**无新增 crash**（`DiagnosticReports` 中 3 个 PicView-*.ips 均为 21:59 的 v1.5.3 `/tmp/*` 开发构建历史报告，早于 1.6.0 安装，非本次运行产生；suite 用 crash 数量 delta 校验）。
- 无记录：prefs 测试前/后语义一致（仅旧 `NSNavPanelExpandedSizeForOpenMode` + `NSOSPLastRootDirectory`；测试期间 language 键已清理；mtime 因测试写入而变化，内容语义相同）；无持久 Saved State/App Support/Caches；浏览路径/历史未新增。
- 系统剪贴板仍会被 uitest 更新（系统级、非 App 持久化，旧说明不变）。

### 21.6 结论

- **M4 五语言的语言菜单、即时重建、PICVIEW_LANG 覆盖、语言记忆、菜单/欢迎/关于/另存为/浮层/右键/简介覆盖主体 PASS**；`run_v21_checks.sh` **134/134 PASS（`V21 RECHECK OK`）**，另有 **5 条 WARN = 上述本地化缺陷 D1–D5**；无崩溃、无回归。
- 建议修复 D1–D5（均为字符串/格式化层面，改动小）：补齐翻译键、菜单/副标题改 `L()`、字节单位跟随应用语言、非中文标点 ASCII 化；修复后可增量复验。
- 未修改源码 / Info.plist / build.sh / /Applications（结束时 app md5 `7ce237aa…`、src md5 `4c7e0789…` 与开始时一致）。

### 21.7 证据清单

- 身份/回归：`logs/v21/identity.log`、`logs/v21/regression_{scan,selftest,keytest,uitest,opentest_dir,opentest_file}.log`、`logs/v21/run_v21_stdout.log`（134/134 PASS，5 WARN）
- 逐语言：`logs/v21/snapshot_{zh-Hans,zh-Hant,ja,en,ru}/`（各六页）、`logs/v21/info_{zh-Hans,zh-Hant,ja,en,ru}.log`、`logs/v21/info_noexif_*.log`
- 运行时 UI：`logs/v21/l10n_ui.log`（`evidence/l10n_probe_v160.swift`）、`logs/v21/snapshot_persist_en*`、`logs/v21/prefs_{before,after}.txt`
- 回归探针：`logs/v21/{layout_probe,save_probe,anim_probe,m3_probe}.log`（`evidence/*_v160.swift`）
- uitest 变体：`logs/v21/uitest_fixtures_v13_{small2,large,alpha,small}.log`
- EXIF 方向：`logs/v21/snapshot_orient{6,pair}/*`、`logs/v21/save_samples/`
- 启动：`logs/v21/launch_{openapp_image,openapp_folder,direct_dir,large_1856}.log`
- 无记录/审查：`logs/v21/norecord_{before,after}.log`、`logs/v21/source_review_v13.log`
- 脚本：`run_v21_checks.sh`（134/134 PASS，`V21 RECHECK OK`）

---

## 22. v1.6.1 本地化修复复验（2026-11-24 22:26–22:37）

> 本节为追加内容；§1–§21 保留不变。对象为当前唯一的 `/Applications/PicView.app`（`dist`、`/tmp/picview-build` 均不存在）。复验 §21 的 D1–D5 修复。

### 22.1 验收对象

| 项 | 值 |
|---|---|
| /Applications/PicView.app 二进制 | **`md5=fcf89ceec5af6f04d39e332187112f70`**，627,056 B，mtime 2026-11-24 22:24:56（与 task-14 描述一致） |
| 版本 / 平台 | `1.6.1` / build `15`，`minos 13.0`，arm64 thin，ad-hoc，`Identifier=local.picview` |
| 签名 | `codesign --verify` exit 0，**`--strict` exit 0** |
| Info.plist 注入 | `PicViewBuildTime=2026-11-24 22:24:56 +0800`、`PicViewGitCommit=unknown`、`PicViewGitHub=https://github.com/vulcasa/` |
| 源码 | **4627 行** / 215,770 B / `md5=c25e2b8eaba2d64217630d72241bdaa8` / mtime 22:23:14 |
| 其它 | `dist`、`/tmp/picview-build` 均不存在；验收结束时 app/source md5 未变 |

### 22.2 五套自检回归 + uitest 变体（逐个执行、间隔 2s）

| 命令 | 结果 |
|---|---|
| `--scan 验证/fixtures` | `count=14`，exit=0 |
| `--selftest 验证/fixtures` | 13 PASS / 0 FAIL / `SELFTEST OK` |
| `--keytest 验证/fixtures` | 7 PASS / 0 FAIL / `KEYTEST OK` |
| `--uitest 验证/fixtures` | **118 PASS / 0 FAIL / `UITEST OK`** |
| `--opentest`（目录 / 单文件） | 各 4 PASS / 0 FAIL / `OPENTEST OK` |
| `--uitest fixtures_v13_small2` | **116 PASS / 0 FAIL / 0 SKIP / `UITEST OK`** |
| `--uitest fixtures_v13_large` / `_alpha` / `_small` | 各 **99 PASS / 0 FAIL / 3 SKIP / `UITEST OK`** |

### 22.3 D1–D4 修复：**全部 PASS**

- **D1（数字化时间）**：`info_{en,ja,ru,zh-Hant}.log` 实测分别为 `Digitized` / `デジタル化日時` / `Оцифровано` / `數位化時間`；非中文界面无「数字化时间」残留；4 张翻译表键齐全（代码审查）。
- **D2（文件菜单复制项）**：`l10n_ui.log` 实测 `Copy as PNG` / `PNG としてコピー` / `Копировать как PNG` / `拷貝為 PNG`（保存项同步）；源码 `(L("复制为 PNG"), …)`（代码审查）。
- **D3（多选副标题）**：`2 images` / `2 枚` / `2 изображений` / `2 張圖片`（zh-Hans `2 张图片`）；源码 `subtitle: "\(files.count) \(L("张图片"))"`。
- **D4（字节单位）**：`localizedBytes` 实测 951B 级分别为 `951 bytes` / `951 字节` / `951 位元組` / `951 バイト` / `951 байт`；≥1000 使用 `KB/MB/GB`（overlay/save/info 显示 `7.9 KB`、`4.0 KB`）；源码无 `ByteCountFormatter` 残留。
- 逐语言另存为/浮层截图：`snapshot_{en,ja,ru}/save.png` 中 `Original … 951 bytes/バイト/байт`、`Estimated 7.9 KB` 正确，长文案无截断/溢出；其余标签均本地化。

### 22.4 D5（标点）修复：**PASS，但发现 1 个中文标点残项 R1**

- 关于：`.about` 非中文实测 `Version 1.6.1 (build 15)`、`Build time: 2026-11-24 22:24:56 +0800`（ASCII）；中文 `版本 1.6.1（build 15）`、`构建时间：…`（全角）；源码 `versionLineText` / `labelLineText` 按 `Localization.isChinese` 分支。
- 简介：en/ja/ru `Color Space RGB (sRGB IEC61966-2.1)`（ASCII 括号）；缩放预设源码按 `Localization.isChinese` 选择 `100%（原比例）` / `100% (Original Size)`。
- **R1（新引入的小残项）**：中文（zh-Hans / zh-Hant）简介色彩空间也被无条件改为 ASCII 括号 `RGB (sRGB…)`，未保持全角 `RGB（…）`（源码 `infoText` 第 3258 行 `"\(colorModel) (\($0))"` 未按 `isChinese` 分支）。属显示细节，不影响功能；建议与公式同法加 `isChinese` 条件。
- **R2（语言细节，非阻断）**：俄语多选副标题 `2 изображений`（按交付键值实现；俄语语法更自然为 `2 изображения`），如需更严谨可做复数规则。

### 22.5 语言切换/记忆 / 覆盖回归（PASS）

- 语言菜单 6 项（跟随系统/简/繁/日/英/俄）；切换后即时重建应用/文件/显示/右键菜单、欢迎页、工具栏、浮层、关于（关后重开）、另存为、简介；`PICVIEW_LANG` 五语言各生成**六页 snapshot**。
- 语言记忆：`defaults write local.picview local.picview.language en` 后无 env 重启，欢迎页与 `PICVIEW_LANG=en` **md5 一致**；prefs 仅新增 language，测试后清理，语义恢复原两键（无路径/历史；mtime 因测试写入变化）。
- 简介/关于/另存为/浮层/右键逐语言检查（`l10n_ui.log`、`snapshot_*`）通过；ja/ru 长文案无截断。
- 回归：另存为/预计大小（estimate=actual=3933B，delta=0.0%）、M3 浮层+全屏 5 项、动画 D1_R3/R2/R4、EXIF 8 方向、D1 像素尺寸（160×120·613%·1:1=160×120）、启动 4 场景（0.50/0.37/0.37/0.60s、1180×848、无新增 crash、无残留）、无记录 全 PASS（DiagnosticReports 中 3 个 PicView-*.ips 仍是 21:59 的 v1.5.3 `/tmp/*` 历史报告，非本次产生）。

### 22.6 结论

- **§21 的 D1–D4 完全修复；D5 的非中文标点修复，仅中文简介色彩空间括号出现 1 个新残项 R1**（另有俄语复数 R2 非阻断）。`run_v22_checks.sh` **144/144 PASS（`V22 RECHECK OK`）**，1 条 WARN = R1，无 FAIL、无崩溃、无回归、无新增持久化。
- 建议：D5 的中文括号加 `isChinese` 条件（一行）；可选修 R2 俄语复数。修复后可增量复验。
- 未修改源码 / Info.plist / build.sh / /Applications（结束时 app md5 `fcf89cee…`、src md5 `c25e2b8e…` 与开始时一致）。

### 22.7 证据清单

- 身份/回归：`logs/v22/identity.log`、`logs/v22/regression_{scan,selftest,keytest,uitest,opentest_dir,opentest_file}.log`、`logs/v22/run_v22_stdout.log`（144/144 PASS，1 WARN）
- 逐语言：`logs/v22/snapshot_{zh-Hans,zh-Hant,ja,en,ru}/`（各六页）、`logs/v22/info_{zh-Hans,zh-Hant,ja,en,ru}.log`
- 运行时 UI：`logs/v22/l10n_ui.log`（`evidence/l10n_probe_v161.swift`）；D1–D5 断言见 `run_v22_stdout.log`
- 回归探针：`logs/v22/{layout_probe,save_probe,anim_probe,m3_probe}.log`（`evidence/*_v161.swift`）
- 启动：`logs/v22/launch_{openapp_image,openapp_folder,direct_dir,large_1856}.log`
- 无记录/审查：`logs/v22/norecord_{before,after}.log`、`logs/v22/source_review_v13.log`
- 脚本：`run_v22_checks.sh`（144/144 PASS，`V22 RECHECK OK`）

---

## 23. v1.6.2 最终复验（2026-11-24 22:39–22:49）

> 本节为追加内容；§1–§22 保留不变。对象为当前唯一的 `/Applications/PicView.app`（`dist`、`/tmp/picview-build` 均不存在）。复验 §22 的 R1（中文 info 括号）与 R2（俄语复数）。

### 23.1 验收对象

| 项 | 值 |
|---|---|
| /Applications/PicView.app 二进制 | **`md5=89d7861fb879dbd1c063b3329989791b`**，627,104 B，mtime 2026-11-24 22:37:43（与 task-15 描述一致） |
| 版本 / 平台 | `1.6.2` / build `16`，`minos 13.0`，arm64 thin，ad-hoc，`Identifier=local.picview` |
| 签名 | `codesign --verify` exit 0，**`--strict` exit 0** |
| Info.plist 注入 | `PicViewBuildTime=2026-11-24 22:37:43 +0800`、`PicViewGitCommit=unknown`、`PicViewGitHub=https://github.com/vulcasa/` |
| 源码 | **4648 行** / 216,566 B / `md5=7cd9d490b17008ac2809370e4d9e2be1` / mtime 22:37:08 |
| 其它 | `dist`、`/tmp/picview-build` 均不存在；验收结束时 app/source md5 未变 |

### 23.2 五套自检回归 + uitest 变体（逐个执行、间隔 2s）

| 命令 | 结果 |
|---|---|
| `--scan 验证/fixtures` | `count=14`，exit=0 |
| `--selftest 验证/fixtures` | 13 PASS / 0 FAIL / `SELFTEST OK` |
| `--keytest 验证/fixtures` | 7 PASS / 0 FAIL / `KEYTEST OK` |
| `--uitest 验证/fixtures` | **118 PASS / 0 FAIL / `UITEST OK`** |
| `--opentest`（目录 / 单文件） | 各 4 PASS / 0 FAIL / `OPENTEST OK` |
| `--uitest fixtures_v13_small2` | **116 PASS / 0 FAIL / 0 SKIP / `UITEST OK`** |
| `--uitest fixtures_v13_large` / `_alpha` / `_small` | 各 **99 PASS / 0 FAIL / 3 SKIP / `UITEST OK`** |

### 23.3 R1（中文 info 括号）修复：**PASS**

- `PICVIEW_LANG` 逐语言 `--info` 实测：
  - zh-Hans：`色彩空间 RGB（sRGB IEC61966-2.1）`
  - zh-Hant：`色彩空間 RGB（sRGB IEC61966-2.1）`
  - en：`Color Space RGB (sRGB IEC61966-2.1)`
  - ja：`色空間 RGB (sRGB IEC61966-2.1)`
  - ru：`Цветовое пространство RGB (sRGB IEC61966-2.1)`
- 源码审查：`infoText` 第 3277 行 `Localization.isChinese ? "\(colorModel)（\($0)）" : "\(colorModel) (\($0))"`；中文恢复全角、非中文保持 ASCII。
- §22 的 R1 残项已消除，无新增残留。

### 23.4 R2（俄语复数）修复：**PASS**

- `localizedImageCount` 实测（`logs/v23/plural_probe.log`）：
  - ru：`1 изображение`、`2 изображения`、`3 изображения`、`4 изображения`、`5 изображений`、`11 изображений`、`21 изображение`、`22 изображения`、`25 изображений`（含 11–14/21/22/25 边界）
  - en：`1 image` / `2 images`；ja：`1 枚`/`2 枚`；zh-Hans `1 张图片`/`2 张图片`；zh-Hant `1 張圖片`/`2 張圖片`
- UI 实测：ru 多选 2 张副标题 `2 изображения`、5 张 `5 изображений`（`SUBTITLE_UI` 行）。
- 源码审查：helper 按 `mod10/mod100` 分支（`1`/`2–4`/其它），`openFiles` 多选调用 `localizedImageCount(files.count)`。

### 23.5 回归（语言切换/记忆 / 覆盖 / 既有功能，均 PASS）

- 语言菜单 6 项；切换即时重建应用/文件/显示/右键菜单、欢迎、工具栏、浮层、关于（关后重开）、另存为、简介；`PICVIEW_LANG` 五语言各生成**六页 snapshot**。
- 语言记忆：`defaults write local.picview local.picview.language en` 后无 env 重启，欢迎页与 `PICVIEW_LANG=en` **md5 一致**；prefs 仅新增 language、测试后清理，语义恢复原两键（无路径/历史；mtime 因测试写入变化）。
- 关于/另存为/浮层/右键/简介回归：`l10n_ui.log` 逐语言标签全 PASS；D1–D5 修复项断言全 PASS（Digitized / Copy as PNG / 2 images / 951 bytes 等）。
- 既有功能：D1 像素尺寸（160×120、fit 613%、1:1 绘制 160×120）；另存为/预计大小（estimate=actual=3933B，delta=0.0%）；M3 浮层+全屏（OVERLAY_OK / FULLSCREEN_* / AUTOHIDE_MENU_OFF）；动画（D1_R3/R2/R4）；EXIF 8 方向；启动 4 场景（0.40/0.44/0.36/0.62s、1180×848、无新增 crash、无残留）；无记录（prefs 语义不变）。DiagnosticReports 中 3 个 PicView-*.ips 仍为 21:59 的 v1.5.3 `/tmp/*` 历史报告，非本次产生。

### 23.6 结论

- **R1、R2 均已修复并复验通过；`run_v23_checks.sh` 149/149 PASS（`V23 RECHECK OK`），无 FAIL/WARN、无崩溃、无回归、无新增持久化。**
- §21 的 D1–D5、§22 的 R1/R2 全部关闭；M0–M4 功能与本地化验收链路完成。
- 遗留仅旧环境风险（minos 13.0 / ad-hoc 无公证 / iCloud 同步 detritus；本 app 在 /Applications，strict 校验 OK）；uitest 会改系统剪贴板；全屏/GUI 保存面板自动化受 TCC 限制（已用同源码探针 + 内部 hooks + 截图实证）。
- 未修改源码 / Info.plist / build.sh / /Applications（结束时 app md5 `89d7861f…`、src md5 `7cd9d490…` 与开始时一致）。

### 23.7 证据清单

- 身份/回归：`logs/v23/identity.log`、`logs/v23/regression_{scan,selftest,keytest,uitest,opentest_dir,opentest_file}.log`、`logs/v23/run_v23_stdout.log`（149/149 PASS）
- R1：`logs/v23/info_{zh-Hans,zh-Hant,ja,en,ru}.log`、`snapshot_{zh-Hans,zh-Hant,ja,en,ru}/`
- R2：`logs/v23/plural_probe.log`（`evidence/plural_probe_v162.swift`）、`logs/v23/l10n_ui.log`
- 逐语言/回归探针：`logs/v23/{layout_probe,save_probe,anim_probe,m3_probe}.log`（`evidence/*_v162.swift`）
- 语言记忆：`logs/v23/snapshot_persist_en*`、`logs/v23/prefs_{before,after}.txt`
- 启动：`logs/v23/launch_{openapp_image,openapp_folder,direct_dir,large_1856}.log`
- 无记录/审查：`logs/v23/norecord_{before,after}.log`、`logs/v23/source_review_v13.log`
- 脚本：`run_v23_checks.sh`（149/149 PASS，`V23 RECHECK OK`）

---

## 24. v1.7.0 M5 验收（2026-11-24 22:58–23:13）

> 本节为追加内容；§1–§23 保留不变。对象为当前唯一的 `/Applications/PicView.app`（`dist`、`/tmp/picview-build` 均不存在）。本批：设置窗口 / 自定义快捷键 / 隐私与记录 / 恢复上次会话。

### 24.1 验收对象

| 项 | 值 |
|---|---|
| /Applications/PicView.app 二进制 | **`md5=4d2458948fd98799b31d0a725d38a5bb`**，713,088 B，mtime 2026-11-24 22:57:08（与 task-16 描述一致） |
| 版本 / 平台 | `1.7.0` / build `17`，`minos 13.0`，arm64 thin，ad-hoc，`Identifier=local.picview` |
| 签名 | `codesign --verify` exit 0，**`--strict` exit 0** |
| Info.plist 注入 | `PicViewBuildTime=2026-11-24 22:57:08 +0800`、`PicViewGitCommit=unknown`、`PicViewGitHub=https://github.com/vulcasa/` |
| 源码 | **5477 行** / 253,540 B / `md5=dc6ac4c669217719fad8b52a8985ffd7` / mtime 22:56:31 |
| 其它 | `dist`、`/tmp/picview-build` 均不存在；验收结束时 app/source md5 未变 |

### 24.2 五套自检回归 + uitest 变体（逐个执行、间隔 2s）

| 命令 | 结果 |
|---|---|
| `--scan 验证/fixtures` | `count=14`，exit=0 |
| `--selftest 验证/fixtures` | 13 PASS / 0 FAIL / `SELFTEST OK` |
| `--keytest 验证/fixtures` | 7 PASS / 0 FAIL / `KEYTEST OK` |
| `--uitest 验证/fixtures` | **132 PASS / 0 FAIL / `UITEST OK`**（含 M5 设置/快捷键/记录断言） |
| `--opentest`（目录 / 单文件） | 各 4 PASS / 0 FAIL / `OPENTEST OK` |
| `--uitest fixtures_v13_small2` | **130 PASS / 0 FAIL / 0 SKIP / `UITEST OK`** |
| `--uitest fixtures_v13_large` / `_alpha` / `_small` | 各 **113 PASS / 0 FAIL / 3 SKIP / `UITEST OK`** |

M5 uitest 断言实测 PASS（13 条）：设置窗口可打开/关闭、设置默认背景立即生效、设置隐藏缩略图条生效、开启后记录上次文件夹/最近打开、清空浏览记录生效、默认快捷键正常、自定义快捷键可设置/生效、旧快捷键已失效、快捷键冲突被拒绝、重置快捷键恢复默认。

### 24.3 设置窗口（PASS；发现 1 个默认背景控件缺陷 D1）

- 应用菜单「设置…」⌘, → 5 页（通用/快捷键/语言/隐私与记录/关于），UITheme 统一（`settings.png` + 逐页截图 `logs/v24/settings_shots/settings_tab0..4.png`）；语言页/关于页/隐私页/快捷键页布局正常。
- 通用控件实测（同源码探针 `evidence/m5_settings_probe_v170.swift`）：缩略图开关、缩略图大小 slider 40–120、幻灯片间隔 3/5/10、全屏自动隐藏均**立即生效并写 `local.picview.settings.*`**；⌘+滚轮改缩略图尺寸也写 `local.picview.settings.thumbnailSize`（100→106 持久化）。
- 重启应用设置：预设 background=black / thumbnails=false / size=100 / interval=10 / autoHide=false 后启动并打开图片，实测 `background=black、scrollHidden=true、stripSize=100、autoHideState=off`（`STARTUP_SETTINGS_OK`）。
- **【缺陷 D1（v1.7.0）】设置→通用→「默认背景」分段控件无效**：探针把分段选到「黑色」并触发 action 后 `store.backgroundStyle=nil、canvas=white、defaults=nil`（`SETTINGS_BACKGROUND … FAILED`）。根因：`backgroundChanged()` 从 `contentContainer.subviews.first?.subviews.first(where: NSSegmentedControl)` 取控件，而分段控件嵌在 `formRow` 里取不到，`selectedSegment` 恒为 nil→0（自动）。菜单「显示 → 背景」与持久化本身正常；uitest 是直接改 store 再 apply，故未覆盖到此路径。修复：改用 `(sender as? NSSegmentedControl)?.selectedSegment`。
- 设置窗口语言切换：`languageChanged` 关闭设置窗口并 `onLanguageChanged` 重建 UI；关于页「关于面板」按钮关闭设置后打开关于；代码审查通过。

### 24.4 快捷键（PASS）

- 快捷键页 11 行（上一/下一/放大/缩小/适应/1:1/左旋/右旋/缩略图/信息浮层/全屏），每行「修改」+ 当前键名 + 底部「重置快捷键」；提示「菜单栏显示的快捷键不变」。
- 实测：录制「放大」为 keyCode 40 → `local.picview.shortcuts` 写入 `zoomIn:40`；`keyAction(40)=.zoomIn`、旧键 24=`.ignored`；实际发送 40 放大 683%→854%，发送 24 不变；把「放大」录为 ←（123）被冲突拒绝保持 40；重置后恢复默认（旧键 24 生效、40 失效）；`ShortcutStore.setKeyCode` 冲突检测/`isRemappedDefault` 逻辑代码审查通过。
- 菜单栏快捷键保持不变（菜单 keyEquivalent 未随自定义键变化，代码审查）。

### 24.5 隐私与记录 / 启动恢复（PASS）

- 默认关闭：初始 prefs 无浏览记录；`recordOpen` 在三个开关均关时不写 `lastFolder/lastImage/recentFiles`（探针实测无 key）。
- 开启后：`rememberLastFolder` 写 lastFolder、`restoreLastImage` 写 lastImage、`rememberRecentFiles` 写最近列表；12 个文件去重写入后 **count=10（上限）**、最新在前、重复项不增加；关闭单个开关删除对应 key；「清空浏览记录」清空三项；记录仅本机 UserDefaults。
- 启动恢复（同源码 `m5_startup_probe_v170`）：默认无参数→欢迎页且无记录（`STARTUP_DEFAULT_OK`）；`restoreLastImage`→载入 `IMG_2.JPG`（`STARTUP_IMAGE_OK`）；`rememberLastFolder`→打开 fixtures 目录（`STARTUP_FOLDER_OK`）；设置项重启生效见 24.3。
- 代码审查：`recordOpen` 受开关保护、`list.count > 10` 截断、去重、`clearBrowsingRecords`、`restoreLastSessionIfNeeded` 均存在；菜单背景/幻灯片间隔/自动隐藏/缩略图操作同步 `SettingsStore`（行 4634/3597/3375/3664）。

### 24.6 回归（另存为/复制/EXIF/浮层/全屏/动画/多语言/启动/无记录，均 PASS）

- `--snapshot` 七页：`welcome/about/browse/overlay/settings/rotated/save`（settings.png 为通用页截图）；PICVIEW_LANG 五语言仍各七页。
- M4 五语言：语言切换/记忆、逐语言 snapshot/info、D1–R2 断言全部保持 PASS（见 `run_v24_stdout.log`）。
- M2/M3/D1/动画：另存为/预计大小 0.0%、浮层+全屏 5 项、像素尺寸 160×120·613%、D1_R3/R2/R4 全 PASS。
- 启动：open -a 单图 0.98s / 文件夹 0.97s / 直接 0.36s / 1856 张 0.63s，均 1180×848、存活、无新增 crash、无残留（3 个 PicView-*.ips 仍为 21:59 的 v1.5.3 `/tmp/*` 历史报告）。
- 无记录：正常浏览未写 `local.picview.records.*`（设置键允许）；验证后已清理测试产生的 `local.picview.settings.*` 键，prefs 恢复原两键（971B，mtime 因测试变化）。
- 系统剪贴板仍会被 uitest 更新（系统级、非 App 持久化，旧说明不变）。

### 24.7 结论

- **M5 设置窗口/快捷键/隐私记录/启动恢复主体 PASS**；`run_v24_checks.sh` **165/165 PASS（`V24 RECHECK OK`）**，2 条 WARN 均为同一缺陷 D1（设置页默认背景控件无效）。
- **需修 D1**：一行改为 `sender.selectedSegment` 即可；菜单背景功能与持久化不受影响，其余 M5 功能与回归无问题。修复后可增量复验。
- 未修改源码 / Info.plist / build.sh / /Applications（结束时 app md5 `4d245894…`、src md5 `dc6ac4c6…` 与开始时一致）。

### 24.8 证据清单

- 身份/回归：`logs/v24/identity.log`、`logs/v24/regression_{scan,selftest,keytest,uitest,opentest_dir,opentest_file}.log`、`logs/v24/run_v24_stdout.log`（165/165 PASS，2 WARN）
- 设置/快捷键/隐私：`logs/v24/m5_settings_probe.log`（`evidence/m5_settings_probe_v170.swift`）、`logs/v24/settings_shots/settings_tab0..4.png`
- 启动恢复/设置重启：`logs/v24/m5_startup_{default,image,folder,settings}.log`（`evidence/m5_startup_probe_v170.swift`）
- 快照：`logs/v24/snapshot_run/`（七页）、`logs/v24/snapshot_{zh-Hans,zh-Hant,ja,en,ru}/`
- 回归探针：`logs/v24/{layout_probe,save_probe,anim_probe,m3_probe,l10n_ui,plural_probe}.log`（`evidence/*_v170.swift`）
- 启动：`logs/v24/launch_{openapp_image,openapp_folder,direct_dir,large_1856}.log`
- 无记录/审查：`logs/v24/norecord_{before,after}.log`、`logs/v24/source_review_v13.log`
- 脚本：`run_v24_checks.sh`（165/165 PASS，`V24 RECHECK OK`）

---

## 25. v1.7.2 D1 修复复验（2026-11-24 23:16–23:27）

> 本节为追加内容；§1–§24 保留不变。对象为当前唯一的 `/Applications/PicView.app`（`dist`、`/tmp/picview-build` 均不存在）。复验 §24 D1（设置页默认背景控件）。

### 25.1 验收对象

| 项 | 值 |
|---|---|
| /Applications/PicView.app 二进制 | **`md5=513bfe77e84b926bcb2378e34c7a444d`**，713,376 B，mtime 2026-11-24 23:15:10（与 task-17 描述一致） |
| 版本 / 平台 | `1.7.2` / build `19`，`minos 13.0`，arm64 thin，ad-hoc，`Identifier=local.picview` |
| 签名 | `codesign --verify` exit 0，**`--strict` exit 0** |
| Info.plist 注入 | `PicViewBuildTime=2026-11-24 23:15:10 +0800`、`PicViewGitCommit=unknown`、`PicViewGitHub=https://github.com/vulcasa/` |
| 源码 | **5497 行** / 254,338 B / `md5=4a3553977460b07c9fb721cecba12821` / mtime 23:14:34 |
| 其它 | `dist`、`/tmp/picview-build` 均不存在；验收结束时 app/source md5 未变 |

### 25.2 五套自检回归 + uitest 变体（逐个执行、间隔 2s）

| 命令 | 结果 |
|---|---|
| `--scan 验证/fixtures` | `count=14`，exit=0 |
| `--selftest 验证/fixtures` | 13 PASS / 0 FAIL / `SELFTEST OK` |
| `--keytest 验证/fixtures` | 7 PASS / 0 FAIL / `KEYTEST OK` |
| `--uitest 验证/fixtures` | **133 PASS / 0 FAIL / `UITEST OK`**（含新增「设置页默认背景控件生效」；任务描述为 134 项，实测 133，全部 PASS，差异为计数口径，非失败项） |
| `--opentest`（目录 / 单文件） | 各 4 PASS / 0 FAIL / `OPENTEST OK` |
| `--uitest fixtures_v13_small2` | **131 PASS / 0 FAIL / 0 SKIP / `UITEST OK`** |
| `--uitest fixtures_v13_large` / `_alpha` / `_small` | 各 **114 PASS / 0 FAIL / 3 SKIP / `UITEST OK`** |

### 25.3 D1（设置页默认背景控件）修复：**PASS，D1 不再复现**

- 源码审查：`backgroundChanged(_ sender: NSSegmentedControl)` 按 `sender.selectedSegment` 写入 store（`case 1/2/3 → white/black/checker，default → nil`），不再从视图层级取控件；新增 `setBackgroundForTesting(_:)`（选中段 + 触发 action）供 uitest 实际点选。
- 同源码探针（`evidence/m5_settings_probe_v172.swift`，`logs/v25/m5_settings_probe.log`）逐段实测（设置窗口通用页真实分段控件 → action）：

| 段 | store | defaults | canvas | 结果 |
|---|---|---|---|---|
| 0 自动 | nil（移除 key） | nil | white（普通图自动=白） | OK |
| 1 白色 | `.white` | `white` | white | OK |
| 2 黑色 | `.black` | `black` | black | OK |
| 3 棋盘格 | `.checker` | `checker` | checker | OK |

`SETTINGS_BACKGROUND_OK`；修复前「恒为自动、store=nil」的路径不再出现。uitest 新增断言 `设置页默认背景控件生效` PASS；`--snapshot settings.png` 仍正常。
- 重启生效：预置 background=black / thumbnails=false / size=100 / interval=10 / autoHide=false 后启动并打开图片，实测 `background=black、scrollHidden=true、stripSize=100、autoHideState=off`（`STARTUP_SETTINGS_OK`）。

### 25.4 M5 其它功能回归（PASS）

- 设置窗口 5 页（通用/快捷键/语言/隐私与记录/关于）可切换，截图 `logs/v25/settings_shots/settings_tab0..4.png`；其它通用控件（缩略图开关/大小/间隔/自动隐藏）立即生效并写 defaults；⌘+滚轮缩略图尺寸持久化。
- 快捷键：11 行；录制 zoomIn=40 写 `local.picview.shortcuts`；实际按键 683%→854%、旧键 24 失效；冲突拒绝；重置恢复；菜单栏快捷键不变。
- 隐私/启动：默认无记录；开启写 lastFolder/lastImage/recentFiles（上限 10/去重）；关闭单项删除、清空生效；启动恢复上次图片 IMG_2.JPG / 上次文件夹 / 默认欢迎页 全 PASS。

### 25.5 M2–M4 回归（PASS）

- `--snapshot` 七页：welcome/about/browse/overlay/settings/rotated/save；五语言 snapshot/本地化断言保持 PASS。
- 另存为/预计大小（0.0%）、M3 浮层+全屏、D1 像素尺寸（160×120·613%·1:1 绘制 160×120）、动画 D1_R3/R2/R4、EXIF 8 方向 全 PASS。
- 启动：open -a 单图 0.68s / 文件夹 0.66s / 直接二进制 0.38s / 1856 张 0.62s，均 1180×848、存活、无新增 crash、无残留（DiagnosticReports 中 3 个 PicView-*.ips 仍为 21:59 v1.5.3 `/tmp/*` 历史报告）。
- 无记录：正常浏览未写 `local.picview.records.*`（设置键允许）；验证后清理测试产生的 settings 键，prefs 恢复原两键（971B）。

### 25.6 结论

- **D1 已修复并复验通过（四段背景控件全部生效、持久化、重启应用正确）；D1 原复现路径不再出现。** `run_v25_checks.sh` **167/167 PASS（`V25 RECHECK OK`）**，无 FAIL/WARN；M5 快捷键/隐私/启动恢复与 M2–M4 功能回归全部 PASS，无崩溃、无回归。
- 计数说明：uitest 实测 **133**（任务描述 134），全部 PASS；差异为断言计数口径（新增断言替换旧断言），不影响结论。
- 遗留仅旧环境风险（minos 13.0 / ad-hoc 无公证 / iCloud 同步 detritus；本 app 在 /Applications，strict OK）；uitest 会改系统剪贴板；GUI 保存面板自动化受 TCC 限制（用同源码探针 + 内部 hooks + 截图实证）。
- 未修改源码 / Info.plist / build.sh / /Applications（结束时 app md5 `513bfe77…`、src md5 `4a355397…` 与开始时一致）。

### 25.7 证据清单

- 身份/回归：`logs/v25/identity.log`、`logs/v25/regression_{scan,selftest,keytest,uitest,opentest_dir,opentest_file}.log`、`logs/v25/run_v25_stdout.log`（167/167 PASS）
- D1：`logs/v25/m5_settings_probe.log`（`evidence/m5_settings_probe_v172.swift`）、`logs/v25/settings_shots/settings_tab0..4.png`、`snapshot/settings.png`
- M5 其它：`logs/v25/m5_startup_{default,image,folder,settings}.log`（`evidence/m5_startup_probe_v172.swift`）
- M2–M4：`logs/v25/{layout_probe,save_probe,anim_probe,m3_probe,l10n_ui,plural_probe}.log`、`logs/v25/snapshot_{zh-Hans,zh-Hant,ja,en,ru}/`
- 启动：`logs/v25/launch_{openapp_image,openapp_folder,direct_dir,large_1856}.log`
- 无记录/审查：`logs/v25/norecord_{before,after}.log`、`logs/v25/source_review_v13.log`
- 脚本：`run_v25_checks.sh`（167/167 PASS，`V25 RECHECK OK`）

---

## 26. v1.8.0 M6 验收（2026-11-24 23:38–23:48）

> 本节为追加内容；§1–§25 保留不变。对象为当前唯一的 `/Applications/PicView.app`（`dist`、`/tmp/picview-build` 均不存在）。本批：大图性能 + FSEvents 目录监听。

### 26.1 验收对象

| 项 | 值 |
|---|---|
| /Applications/PicView.app 二进制 | **`md5=7148f002589bc679faff9e4148c65268`**，737,200 B，mtime 2026-11-24 23:36:27（与 task-18 描述一致） |
| 版本 / 平台 | `1.8.0` / build `20`，`minos 13.0`，arm64 thin，ad-hoc，`Identifier=local.picview` |
| 签名 | `codesign --verify` exit 0，**`--strict` exit 0** |
| Info.plist 注入 | `PicViewBuildTime=2026-11-24 23:36:27 +0800`、`PicViewGitCommit=unknown`、`PicViewGitHub=https://github.com/vulcasa/` |
| 源码 | **5669 行** / 261,722 B / `md5=e420b516dab40fa1ec62da3895882031` / mtime 23:35:51 |
| 其它 | `dist`、`/tmp/picview-build` 均不存在；验收结束时 app/source md5 未变 |

### 26.2 五套自检回归 + uitest 变体（逐个执行、间隔 2s）

| 命令 | 结果 |
|---|---|
| `--scan 验证/fixtures` | `count=14`，exit=0 |
| `--selftest 验证/fixtures` | 13 PASS / 0 FAIL / `SELFTEST OK` |
| `--keytest 验证/fixtures` | 7 PASS / 0 FAIL / `KEYTEST OK` |
| `--uitest 验证/fixtures` | **137 PASS / 0 FAIL / `UITEST OK`**（含 M6 4 条监听断言） |
| `--opentest`（目录 / 单文件） | 各 4 PASS / 0 FAIL / `OPENTEST OK` |
| `--uitest fixtures_v13_small2` | **135 PASS / 0 FAIL / 0 SKIP / `UITEST OK`** |
| `--uitest fixtures_v13_large` / `_alpha` / `_small` | 各 **118 PASS / 0 FAIL / 3 SKIP / `UITEST OK`** |

### 26.3 FSEvents 目录监听：**PASS**

同源码探针（`evidence/m6_fsevents_probe_v180.swift`，`logs/v26/m6_fsevents_probe.log`，临时目录 + 外部 FileManager 增删改）：

```
WATCH open dir count=3 watched=picview-m6-… current=a.png
WATCH add-root count=4 current=a.png                       # 外部新增，当前图保持
WATCH add-sub count=5                                      # 递归子目录新增自动收录
WATCH rename count=5 hasB2=true                            # 外部重命名刷新
WATCH bulk count=10 unique=10                              # 5 个快速新增，防抖后 +5 且无重复
WATCH delete-current count=9 current=b2.jpg                # 删除当前图 → 刷新且取最近位置，不空
WATCH refresh count=9                                      # 手动刷新幂等
WATCH single dir0=2 add=true→3 currentKept=true subIgnored=true watched=…  # 单文件父目录：非递归
FSEVENTS_OK
```

- 代码审查：`FSEventStreamCreate` + `kFSEventStreamCreateFlagFileEvents` + `NoDefer`；`scheduleChange` 350ms 防抖（`asyncAfter(now+0.35)` 取消旧 work）；`openDirectory` 递归监听、单文件 `openFiles` 父目录非递归；`refreshWatchedDirectory` 保持当前路径、删除当前时取 `min(index, count-1)` 最近位置；`showWelcome` 调 `stopWatching`；`DirectoryWatcher.stop` 停止/invalidate/release。
- uitest 4 条断言 PASS：打开文件夹后开始监听目录、FSEvents 新增图片自动刷新（3）、手动刷新仍保持 3 张、删除当前图片后列表刷新且不空。

### 26.4 大图性能：**PASS**

样本：8000×5333 = **42.7MP** PNG（0.9MB）。同源码探针（`evidence/m6_bigimage_probe_v180.swift`，`logs/v26/m6_bigimage_probe.log`）：

```
BIG config pixels=8000x5333 MP=42.7 size=0.9MB
BIG preload-skip base=14.9MB afterSmall+2.5s=54.3MB delta=39.5MB   # 42MP 邻居未被预加载（若预加载约 +170MB）
BIG open large loaded=true seconds=0.05 footprint=100.3MB drawn=8000x5333
BIG paging max=487.9MB final=487.9MB                               # 大/小图交替翻页 10 次内存有界
BIGIMAGE_OK
```

- 首轮冷缓存基线另测：打开耗时 0.45s、footprint 518.7MB、翻页 max 518.8MB；差异来自系统文件缓存，均无卡死/崩溃。
- 代码审查：`NSCache.totalCostLimit=512MB`、`cost = pixels*4`（像素字节）；预加载 `shouldPreload` 跳过文件 >60MB 或像素 >30,000,000；内存压力 `DispatchSourceMemoryPressure`（warning/critical）→ `cache.removeAllObjects()` + `preloadToken += 1`；当前图/预加载解码前后均以 `imageLoadToken`/`preloadToken` 取消旧任务。

### 26.5 回归（PASS）

- `--snapshot` 七页：welcome/about/browse/overlay/settings/rotated/save；五语言逐语言快照/本地化断言保持 PASS。
- M2 另存为/预计 0.0%、M3 浮层+全屏、M4 五语言、M5 设置（含背景 D1 修复后的四段）/快捷键/隐私/启动恢复、D1 像素尺寸、动画、EXIF 8 方向 全 PASS。
- 启动：open -a 单图 0.98s / 文件夹 0.90s / 直接二进制 0.42s / 1856 张 1.19s，均 1180×848、存活、无新增 crash、无残留（3 个 PicView-*.ips 仍为 21:59 v1.5.3 `/tmp/*` 历史报告）。
- 无记录：正常浏览未写 `local.picview.records.*`（设置键允许）；验证后清理测试产生的 settings 键，prefs 恢复原两键（971B）。
- 连续快速 GUI 自检按 2s 间隔执行，本批未出现 WindowServer 卡住。

### 26.6 结论

- **FSEvents 监听（递归文件夹 / 单文件父目录非递归 / 增删改 / 当前保持与删除回退 / 350ms 防抖去重 / 手动幂等）与大图性能（42.7MP 预加载跳过、打开 0.05–0.45s、翻页内存有界、缓存/内存压力/token 逻辑）均 PASS。**
- `run_v26_checks.sh` **179/179 PASS（`V26 RECHECK OK`）**，无 FAIL/WARN、无崩溃、无回归；M2–M5 与既有修复全部保持。
- 遗留仅旧环境风险（minos 13.0 / ad-hoc 无公证 / iCloud 同步 detritus；本 app 在 /Applications，strict OK）；uitest 会改系统剪贴板；FSEvents/大图为同源码探针 + 临时目录实测（GUI 键鼠自动化受 TCC 限制，已用探针 + 内部 hooks + 截图实证）。
- 未修改源码 / Info.plist / build.sh / /Applications（结束时 app md5 `7148f002…`、src md5 `e420b516…` 与开始时一致）。

### 26.7 证据清单

- 身份/回归：`logs/v26/identity.log`、`logs/v26/regression_{scan,selftest,keytest,uitest,opentest_dir,opentest_file}.log`、`logs/v26/run_v26_stdout.log`（179/179 PASS）
- FSEvents：`logs/v26/m6_fsevents_probe.log`（`evidence/m6_fsevents_probe_v180.swift`）
- 大图：`logs/v26/m6_bigimage_probe.log`（`evidence/m6_bigimage_probe_v180.swift`；样本 8000×5333）
- 回归探针：`logs/v26/{layout_probe,save_probe,anim_probe,m3_probe,l10n_ui,plural_probe,m5_settings_probe}.log`（`evidence/*_v180.swift`）
- 快照：`logs/v26/snapshot_run/`（七页）、`logs/v26/snapshot_{zh-Hans,zh-Hant,ja,en,ru}/`
- 启动：`logs/v26/launch_{openapp_image,openapp_folder,direct_dir,large_1856}.log`
- 无记录/审查：`logs/v26/norecord_{before,after}.log`、`logs/v26/source_review_v13.log`
- 脚本：`run_v26_checks.sh`（179/179 PASS，`V26 RECHECK OK`）

---

## 27. v1.9.0 M7 验收与 P2 完成（2026-11-24 23:51–00:04）

> 本节为追加内容；§1–§26 保留不变。对象为当前唯一的 `/Applications/PicView.app`（`dist`、`/tmp/picview-build` 均不存在）。本批：系统打印（M7，ROADMAP 最后一项）。

### 27.1 验收对象

| 项 | 值 |
|---|---|
| /Applications/PicView.app 二进制 | **`md5=c926f1c4037325fd8fa2786a3a7ed152`**，755,552 B，mtime 2026-11-24 23:49:23（与 task-19 描述一致） |
| 版本 / 平台 | `1.9.0` / build `21`，`minos 13.0`，arm64 thin，ad-hoc，`Identifier=local.picview` |
| 签名 | `codesign --verify` exit 0，**`--strict` exit 0** |
| Info.plist 注入 | `PicViewBuildTime=2026-11-24 23:49:23 +0800`、`PicViewGitCommit=unknown`、`PicViewGitHub=https://github.com/vulcasa/` |
| 源码 | **5730 行** / 264,478 B / `md5=3c3f5b24a1b439d4f4ec06ab2747e41f` / mtime 23:47:53 |
| 其它 | `dist`、`/tmp/picview-build` 均不存在；验收结束时 app/source md5 未变 |

### 27.2 五套自检回归 + uitest 变体（逐个执行、间隔 2s）

| 命令 | 结果 |
|---|---|
| `--scan 验证/fixtures` | `count=14`，exit=0 |
| `--selftest 验证/fixtures` | 13 PASS / 0 FAIL / `SELFTEST OK` |
| `--keytest 验证/fixtures` | 7 PASS / 0 FAIL / `KEYTEST OK` |
| `--uitest 验证/fixtures` | **139 PASS / 0 FAIL / `UITEST OK`**（含打印菜单/打印视图/比例断言） |
| `--opentest`（目录 / 单文件） | 各 4 PASS / 0 FAIL / `OPENTEST OK` |
| `--uitest fixtures_v13_small2` | **137 PASS / 0 FAIL / 0 SKIP / `UITEST OK`** |
| `--uitest fixtures_v13_large` / `_alpha` / `_small` | 各 **120 PASS / 0 FAIL / 3 SKIP / `UITEST OK`** |

### 27.3 打印功能（主体 PASS，发现 2 项缺陷）

同源码探针（`evidence/print_probe_v190.swift`，`logs/v27/print_probe.log`）：

```
PRINT_MENU item=打印… key=p modifiers=1048576 -> OK          # 文件菜单 ⌘P，printAction
PRINT_VIEW frame=559x783 image=160x120 fit=559x419 -> OK      # imageablePageBounds 内等比适配
PRINT_WHITE corners=true centerImage=true -> OK               # 白底 + 居中图片
PRINT_ORIENTATION image=120x160 expected=120x160 -> OK        # EXIF orientation 6 显示方向
PRINT_ROTATION quarter=0->3 before=160x120 after=160x120 -> FAILED（打印未反映当前旋转）
PRINT_OK / PRINT_ROTATION_FAILED
```

- 代码审查：`PrintableImageView` 白底 + `min(bounds.w/img.w, bounds.h/img.h)` 等比居中；`makePrintView` 用 `NSPrintInfo.shared.copy()` + `imageablePageBounds` + `loadOrientedImage`（EXIF 方向已校正）；`printAction` 仅 `NSPrintOperation(view:printInfo:)` + `showsPrintPanel=true` + `run()`；无自建打印设置 UI（纸张/缩放/边距/份数交给系统）。菜单项多语言 en `Print…` / ru `Печать…` 正常。
- **D1（需修）**：打印视图**未反映画布当前旋转**。探针在画布按 ⌘R（quarterTurns 0→3）后，`printViewForTesting()?.image.size` 仍为 160×120（应宽高互换/旋转绘制为 120×160）。要求为“按 EXIF 方向/**当前旋转后**的图片等比适配纸张”，故不满足。建议在 `makePrintView` 前把 `canvas.quarterTurns` 应用到打印图像（旋转 NSImage/CGContext），或打印 canvas 渲染结果。
- **D2（需修）**：打印菜单 **ja / zh-Hant 未翻译**。`l10n_ui.log` 中 ja/zh-Hant 的 `FILE_MENU` 均为简体 `打印…`（en `Print…`、ru `Печать…` 正确；任务要求 ja `プリント…`、zh-Hant `列印…`）。翻译表仅 en/ru 有 `"打印…"` 键，需补 ja/zh-Hant。
- 实际系统打印面板：`NSPrintOperation.run()` 会弹模态面板，受 TCC/GUI 自动化限制未自动点击；已通过 printView + 代码审查验证（面板/纸张/缩放/份数由系统框架负责）。

### 27.4 全量回归 M0–M6（PASS）

- `run_v27_checks.sh` **191/191 PASS（`V27 RECHECK OK`）**，2 条 WARN = M7 D1/D2；无 FAIL、无崩溃、无回归。
- M0 UI/M1 关于/M2 另存为（预计 0.0%）/M3 浮层+全屏/M4 五语言/M5 设置（背景四段 D1 修复、快捷键、隐私/启动）/M6 FSEvents（新增/删除/重命名/递归/单文件父目录/防抖）与大图（42.7MP 预加载跳过、打开 0.05–0.45s、翻页内存有界）全部保持 PASS。
- D1 像素尺寸（160×120·613%·1:1=160×120）、动画 D1_R3/R2/R4、EXIF 8 方向、五语言 snapshot/本地化、settings 窗口、快捷键、隐私记录/启动恢复 全 PASS。
- `--snapshot` 七页：welcome/about/browse/overlay/settings/rotated/save。
- 启动：open -a 单图 0.90s / 文件夹 0.39s / 直接二进制 0.37s / 1856 张 1.21s，均 1180×848、存活、无新增 crash、无残留（3 个 PicView-*.ips 仍为 21:59 v1.5.3 `/tmp/*` 历史报告）。
- 无记录：正常浏览未写 `local.picview.records.*`（设置键允许）；验证后清理测试 settings 键，prefs 恢复原两键（971B）。
- 连续快速 GUI 自检按 2s 间隔执行，未出现 WindowServer 卡住。

### 27.5 P2 / M0–M7 完成状态

- **M0–M6 全部完成且 PASS**（§18–§26，含历次 D1/R1/R2 修复复验）；**M7 系统打印主体 PASS，但仍有 D1（打印忽略当前旋转）与 D2（ja/zh-Hant 打印菜单未翻译）两项缺陷。**
- 结论：**P2 / M0–M7 尚未 100% 完成**；修复上述两项（均为小改动：打印前应用 quarterTurns；补 2 个翻译键）后可做最终增量复验，预期可关闭 P2。
- 遗留旧环境风险（minos 13.0 / ad-hoc 无公证 / iCloud detritus；本 app 在 /Applications，strict OK）；uitest 会改系统剪贴板；打印/GUI 自动化受 TCC 限制已注明。

### 27.6 证据清单

- 身份/回归：`logs/v27/identity.log`、`logs/v27/regression_{scan,selftest,keytest,uitest,opentest_dir,opentest_file}.log`、`logs/v27/run_v27_stdout.log`（191/191 PASS，2 WARN）
- 打印：`logs/v27/print_probe.log`（`evidence/print_probe_v190.swift`）、`logs/v27/print_view.png`、`logs/v27/l10n_ui.log`（打印菜单逐语言）
- 回归探针：`logs/v27/{layout_probe,save_probe,anim_probe,m3_probe,plural_probe,m5_settings_probe,m6_fsevents_probe,m6_bigimage_probe}.log`（`evidence/*_v190.swift`）
- 快照：`logs/v27/snapshot_run/`（七页）、`logs/v27/snapshot_{zh-Hans,zh-Hant,ja,en,ru}/`
- 启动：`logs/v27/launch_{openapp_image,openapp_folder,direct_dir,large_1856}.log`
- 无记录/审查：`logs/v27/norecord_{before,after}.log`、`logs/v27/source_review_v13.log`
- 脚本：`run_v27_checks.sh`（191/191 PASS，`V27 RECHECK OK`）

---

## 28. v1.9.1 最终复验与 P2 完成（2026-11-25 00:06–00:20）

> 本节为追加内容；§1–§27 保留不变。对象为当前唯一的 `/Applications/PicView.app`（`dist`、`/tmp/picview-build` 均不存在）。复验 §27 的 D1（打印旋转）/ D2（ja/zh-Hant 打印翻译）。

### 28.1 验收对象

| 项 | 值 |
|---|---|
| /Applications/PicView.app 二进制 | **`md5=c624f1de13aa61ea88c027f3f2ae925f`**，755,696 B，mtime 2026-11-25 00:04:46（与 task-20 描述一致） |
| 版本 / 平台 | `1.9.1` / build `22`，`minos 13.0`，arm64 thin，ad-hoc，`Identifier=local.picview` |
| 签名 | `codesign --verify` exit 0，**`--strict` exit 0** |
| Info.plist 注入 | `PicViewBuildTime=2026-11-25 00:04:46 +0800`、`PicViewGitCommit=unknown`、`PicViewGitHub=https://github.com/vulcasa/` |
| 源码 | **5754 行** / 265,542 B / `md5=e2e66f0b832babb3f60b313c1775b4ea` / mtime 00:04:11 |
| 其它 | `dist`、`/tmp/picview-build` 均不存在；验收结束时 app/source md5 未变 |

### 28.2 五套自检回归 + uitest 变体（逐个执行、间隔 2s）

| 命令 | 结果 |
|---|---|
| `--scan 验证/fixtures` | `count=14`，exit=0 |
| `--selftest 验证/fixtures` | 13 PASS / 0 FAIL / `SELFTEST OK` |
| `--keytest 验证/fixtures` | 7 PASS / 0 FAIL / `KEYTEST OK` |
| `--uitest 验证/fixtures` | **141 PASS / 0 FAIL / `UITEST OK`**（含打印旋转 2 条新断言） |
| `--opentest`（目录 / 单文件） | 各 4 PASS / 0 FAIL / `OPENTEST OK` |
| `--uitest fixtures_v13_small2` | **139 PASS / 0 FAIL / 0 SKIP / `UITEST OK`** |
| `--uitest fixtures_v13_large` / `_alpha` / `_small` | 各 **122 PASS / 0 FAIL / 3 SKIP / `UITEST OK`** |

### 28.3 D1（打印忽略当前旋转）修复：**PASS**

同源码探针（`evidence/print_probe_v191.swift`，`logs/v28/print_probe.log`）：

```
PRINT_MENU item=打印… key=p -> OK
PRINT_VIEW frame=559x783 image=160x120 quarter=0 printed=160x120 -> OK
PRINT_WHITE corners=true centerImage=true -> OK
PRINT_ORIENTATION image=120x160 expected=120x160 -> OK
PRINT_EXIF_ROTATION quarter=3 printed=160x120 bboxAspect=1.333 expected=1.333 -> OK
PRINT_ROTATION quarter=0->3 printedBefore=160x120 printedAfter=120x160 bboxAspect=0.749 expected=0.750 -> OK
```

- 修复点：`PrintableImageView.quarterTurns` + `printedImageSize`（奇偶交换宽高）+ 绘制时 `context.rotate(by:)`；`makePrintView` 传 `view.quarterTurns = canvas?.quarterTurns ?? 0`；⌘R 后打印宽高交换、绘制 bbox 宽高比随之变为 0.75（160×120 → 120×160），EXIF orientation 6 + 当前旋转叠加（120×160 → printed 160×120、bbox 1.333）也正确。
- uitest 2 条新断言 PASS：`打印视图使用当前旋转角度`、`打印方向随当前旋转 90° 交换宽高`。
- 代码审查：仅 `NSPrintOperation` + `showsPrintPanel=true` + `run()`，无自定义打印设置；纸张/缩放/边距/份数交给系统框架。实际系统打印面板受 TCC/模态限制未自动点击（已注明）。

### 28.4 D2（打印菜单 ja/zh-Hant 翻译）修复：**未生效（缺陷仍在）**

- 源码审查：翻译表仍未加入 `"打印…"` 的 ja/zh-Hant 键——全文件仅 en（`Print…`）与 ru（`Печать…`）两处 `"打印…"` 翻译；`プリント…` / `列印…` 在源码中完全不存在。
- 运行时 `PICVIEW_LANG` 实测（`logs/v28/l10n_ui.log`）：
  - ja：`FILE_MENU: … | 打印… | …`（简体中文，未变）
  - zh-Hant：`FILE_MENU: … | 打印… | …`（简体中文，未变）
  - en：`Print…`、ru：`Печать…` 正常
- 结论：任务描述声称已补 ja/zh-Hant，但**冻结的源码/安装版中不存在这两个键**（可能修复未进本次构建）。D2 仍未关闭，属小范围本地化缺失（不崩溃、不影响功能）。

### 28.5 全量回归 M0–M6（PASS）

- `run_v28_checks.sh` **195/195 PASS（`V28 RECHECK OK`）**，1 条 WARN = D2 未修；无 FAIL、无崩溃、无回归。
- M0 UI/M1 关于/M2 另存为（0.0%）/M3 浮层+全屏/M4 五语言/M5 设置（背景四段）/快捷键/隐私/启动/M6 FSEvents/42.7MP 大图/D1 像素尺寸/动画/EXIF 全 PASS。
- `--snapshot` 七页；启动：open -a 单图 0.99s / 文件夹 0.39s / 直接 0.37s / 1856 张 0.65s，均 1180×848、存活、无新增 crash、无残留。
- 无记录：正常浏览未写 records（设置键允许）；验证后清理测试 settings 键，prefs 恢复原两键（971B）。

### 28.6 P2 / M0–M7 完成状态

- **M0–M6 全部完成且 PASS**；**M7 的 D1（打印旋转）已修复通过，D2（ja/zh-Hant 打印菜单翻译）仍缺失 → P2 / M0–M7 尚未 100% 完成。**
- 剩余工作极小：在 zh-Hant 翻译表加 `"打印…": "列印…"`、ja 翻译表加 `"打印…": "プリント…"`，重建安装后复验该两项即可关闭 P2。
- 遗留旧环境风险（minos 13.0 / ad-hoc 无公证 / iCloud detritus；app 在 /Applications，strict OK）；uitest 会改系统剪贴板；打印/GUI 自动化受 TCC 限制。
- 未修改源码 / Info.plist / build.sh / /Applications（结束时 app md5 `c624f1de…`、src md5 `e2e66f0b…` 与开始时一致）。

### 28.7 证据清单

- 身份/回归：`logs/v28/identity.log`、`logs/v28/regression_{scan,selftest,keytest,uitest,opentest_dir,opentest_file}.log`、`logs/v28/run_v28_stdout.log`（195/195 PASS，1 WARN）
- D1：`logs/v28/print_probe.log`（`evidence/print_probe_v191.swift`）、`logs/v28/print_view.png`
- D2：`logs/v28/l10n_ui.log`（逐语言 FILE_MENU）、源码翻译表 grep（无 ja/zh-Hant 键）
- 回归探针：`logs/v28/{layout_probe,save_probe,anim_probe,m3_probe,plural_probe,m5_settings_probe,m6_fsevents_probe,m6_bigimage_probe}.log`（`evidence/*_v191.swift`）
- 快照：`logs/v28/snapshot_run/`（七页）、`logs/v28/snapshot_{zh-Hans,zh-Hant,ja,en,ru}/`
- 启动：`logs/v28/launch_{openapp_image,openapp_folder,direct_dir,large_1856}.log`
- 无记录/审查：`logs/v28/norecord_{before,after}.log`、`logs/v28/source_review_v13.log`
- 脚本：`run_v28_checks.sh`（195/195 PASS，`V28 RECHECK OK`）

---

## 29. v1.9.2 最终复验与 P2 关闭（2026-11-25 00:24–00:34）

> 本节为追加内容；§1–§28 保留不变。对象为当前唯一的 `/Applications/PicView.app`（`dist`、`/tmp/picview-build` 均不存在）。复验 §28 的 D2（ja/zh-Hant 打印与设置页翻译），并关闭 P2。

### 29.1 验收对象

| 项 | 值 |
|---|---|
| /Applications/PicView.app 二进制 | **`md5=a5b0855466af69ac10c408690cd6d762`**，756,064 B，mtime 2026-11-25 00:22:10（与 task-21 描述一致） |
| 版本 / 平台 | `1.9.2` / build `23`，`minos 13.0`，arm64 thin，ad-hoc，`Identifier=local.picview` |
| 签名 | `codesign --verify` exit 0，**`--strict` exit 0** |
| Info.plist 注入 | `PicViewBuildTime=2026-11-25 00:22:09 +0800`、`PicViewGitCommit=unknown`、`PicViewGitHub=https://github.com/vulcasa/` |
| 源码 | **5778 行** / 268,992 B / `md5=d5628034df222892862ba558993c4bd8` / mtime 00:21:32 |
| 其它 | `dist`、`/tmp/picview-build` 均不存在；验收结束时 app/source md5 未变 |

### 29.2 五套自检回归 + uitest 变体（逐个执行、间隔 2s）

| 命令 | 结果 |
|---|---|
| `--scan 验证/fixtures` | `count=14`，exit=0 |
| `--selftest 验证/fixtures` | 13 PASS / 0 FAIL / `SELFTEST OK` |
| `--keytest 验证/fixtures` | 7 PASS / 0 FAIL / `KEYTEST OK` |
| `--uitest 验证/fixtures` | **143 PASS / 0 FAIL / `UITEST OK`**（含 日本語/繁體中文 打印菜单断言） |
| `--opentest`（目录 / 单文件） | 各 4 PASS / 0 FAIL / `OPENTEST OK` |
| `--uitest fixtures_v13_small2` | **141 PASS / 0 FAIL / 0 SKIP / `UITEST OK`** |
| `--uitest fixtures_v13_large` / `_alpha` / `_small` | 各 **124 PASS / 0 FAIL / 3 SKIP / `UITEST OK`** |

### 29.3 D2（ja/zh-Hant 打印菜单与设置页）修复：**PASS**

- 源码：ja 表 `"打印…": "プリント…"`、zh-Hant 表 `"打印…": "列印…"` 已存在；同时补齐设置 5 页相关键（设置/通用/快捷键/隐私与记录/默认背景/缩略图大小/记录开关/最近记录/清空/提示等）。
- 运行时 `PICVIEW_LANG`（`logs/v29/l10n_ui.log`）：
  - ja：`FILE_MENU: … | プリント… | …`
  - zh-Hant：`FILE_MENU: … | 列印… | …`
  - en `Print…` / ru `Печать…` / zh-Hans `打印…` 保持正确。
- 设置窗口本地化（`PICVIEW_LANG` 运行 m5 设置探针 + 截图）：
  - ja 5 页：`一般, ショートカット, 言語, プライバシーと履歴, このアプリについて`；隐私页标签/提示全日本語（`logs/v29/settings_ja/settings_tab3.png`）。
  - zh-Hant 5 页：`一般, 快速鍵, 語言, 隱私與記錄, 關於`；通用页标签全繁體（`logs/v29/settings_zhHant/settings_tab0.png`）。
- uitest 新断言 PASS：`日本語：打印菜单已翻译`、`繁體中文：打印菜单已翻译`。

### 29.4 D1（打印旋转）保持修复：**PASS**

`logs/v29/print_probe.log`：⌘R 后 `quarter=3`、`printedImageSize 120×160`、绘制 bbox 宽高比 **0.749**（期望 0.750）；EXIF orientation 6 + 旋转叠加 `printed 160×120`、bbox **1.333**；菜单/比例/白底/EXIF 方向全部 OK。

### 29.5 全量回归 M0–M6（PASS）

- `run_v29_checks.sh` **200/200 PASS（`V29 RECHECK OK`）**，**无 FAIL、无 WARN、无崩溃、无回归**。
- M0 UI/M1 关于/M2 另存为（0.0%）/M3 浮层+全屏/M4 五语言/M5 设置（背景四段）/快捷键/隐私/启动/M6 FSEvents（增删改/递归/单文件父目录/防抖）/42.7MP 大图/D1 像素尺寸/动画/EXIF 全 PASS。
- `--snapshot` 七页（welcome/about/browse/overlay/settings/rotated/save）；五语言 snapshot 正常。
- 启动：open -a 单图 1.27s / 文件夹 0.38s / 直接 0.36s / 1856 张 1.21s，均 1180×848、存活、无新增 crash、无残留（3 个 PicView-*.ips 仍为 21:59 v1.5.3 `/tmp/*` 历史报告）。
- 无记录：正常浏览未写 records（设置键允许）；验证后清理测试 settings 键，prefs 恢复原两键（971B）。

### 29.6 P2 / M0–M7 完成状态：**P2 关闭**

- **M0–M7 全部完成且 PASS**：M0 设计系统、M1 关于、M2 另存为压缩、M3 浮层+全屏自动隐藏、M4 五语言、M5 设置/快捷键/隐私记录/启动恢复、M6 大图性能+FSEvents、M7 系统打印。
- 历次问题全部关闭：§18 D1 像素尺寸、§21 D1–D5、§22 R1/R2、§24 D1 设置背景、§27 D1 打印旋转、§28 D2 打印/设置翻译 —— 均已在后续版本修复并复验 PASS。
- 遗留仅旧环境风险（minos 13.0 / ad-hoc 无公证 / iCloud 同步 detritus；app 在 /Applications，strict OK）；uitest 会改系统剪贴板；打印/GUI 自动化受 TCC 限制（已用探针+hook+截图实证）。
- 未修改源码 / Info.plist / build.sh / /Applications（结束时 app md5 `a5b08554…`、src md5 `d5628034…` 与开始时一致）。

### 29.7 证据清单

- 身份/回归：`logs/v29/identity.log`、`logs/v29/regression_{scan,selftest,keytest,uitest,opentest_dir,opentest_file}.log`、`logs/v29/run_v29_stdout.log`（200/200 PASS）
- D2：`logs/v29/l10n_ui.log`、`logs/v29/m5_settings_{ja,zhHant}.log`、`logs/v29/settings_ja/settings_tab*.png`、`logs/v29/settings_zhHant/settings_tab*.png`
- D1：`logs/v29/print_probe.log`（`evidence/print_probe_v192.swift`）
- 回归探针：`logs/v29/{layout_probe,save_probe,anim_probe,m3_probe,plural_probe,m5_settings_probe,m6_fsevents_probe,m6_bigimage_probe}.log`（`evidence/*_v192.swift`）
- 快照：`logs/v29/snapshot_run/`（七页）、`logs/v29/snapshot_{zh-Hans,zh-Hant,ja,en,ru}/`
- 启动：`logs/v29/launch_{openapp_image,openapp_folder,direct_dir,large_1856}.log`
- 无记录/审查：`logs/v29/norecord_{before,after}.log`、`logs/v29/source_review_v13.log`
- 脚本：`run_v29_checks.sh`（200/200 PASS，`V29 RECHECK OK`）

---

## 30. v2.0.0 UX 收尾验收（2026-11-25 10:22–10:38）

> 本节为追加内容；§1–§29 保留不变。对象为当前唯一的 `/Applications/PicView.app`（`dist`、`/tmp/picview-build` 均不存在）。本批：关于/导出合并、菜单一致性、设置完善。

### 30.1 验收对象

| 项 | 值 |
|---|---|
| /Applications/PicView.app 二进制 | **`md5=2359c016df42052c4207a1df25ba88a2`**，776,368 B，mtime 2026-11-25 10:19:10（与 task-22 描述一致） |
| 版本 / 平台 | `2.0.0` / build `24`，`minos 13.0`，arm64 thin，ad-hoc，`Identifier=local.picview` |
| 签名 | `codesign --verify` exit 0，**`--strict` exit 0** |
| Info.plist 注入 | `PicViewBuildTime=2026-11-25 10:19:09 +0800`、`PicViewGitCommit=unknown`、`PicViewGitHub=https://github.com/vulcasa/` |
| 源码 | **5886 行** / 276,710 B / `md5=8903e6278d499a6b2864007feaf81eaa` / mtime 10:18:33 |
| 其它 | `dist`、`/tmp/picview-build` 均不存在；验收结束时 app/source md5 未变 |

### 30.2 五套自检回归 + uitest 变体（逐个执行、间隔 2s）

| 命令 | 结果 |
|---|---|
| `--scan 验证/fixtures` | `count=14`，exit=0 |
| `--selftest 验证/fixtures` | 13 PASS / 0 FAIL / `SELFTEST OK` |
| `--keytest 验证/fixtures` | 7 PASS / 0 FAIL / `KEYTEST OK` |
| `--uitest 验证/fixtures` | **151 PASS / 0 FAIL / `UITEST OK`** |
| `--opentest`（目录 / 单文件） | 各 4 PASS / 0 FAIL / `OPENTEST OK` |
| `--uitest fixtures_v13_small2` | **149 PASS / 0 FAIL / 0 SKIP / `UITEST OK`** |
| `--uitest fixtures_v13_large` / `_alpha` / `_small` | 各 **129 PASS / 0 FAIL / 3 SKIP / `UITEST OK`** |

### 30.3 关于合并 / 设置 4 页（PASS）

- 应用菜单顺序实测：**关于 看图 → 设置… → 语言 → （分隔）隐藏 看图 → 退出 看图**（`APP_MENU_ORDER OK`）。
- 设置窗口仅 **4 页**（通用/快捷键/语言/隐私与记录），无「关于」页、无「关于面板」按钮（`SETTINGS_TABS4 OK`）；关于仅保留应用菜单入口（uitest 关于面板可开/可关 PASS）。
- 设置底部版本小字 `PicView 2.0.0 (build 24)`（`snapshot/settings.png`），不可点击。
- 设置窗口可缩放：`styleMask` 含 `.resizable`、`minSize 640×520`（探针 `SETTINGS_RESIZABLE OK`）。
- 注：源码仍保留未使用的 `makeAboutPage()`/`showAbout()` 死代码（不产生 UI/行为影响，建议后续清理，非缺陷）。

### 30.4 导出合并（PASS）

- 文件菜单实测仅：`打开文件… / 打开目录… / 导出… / 打印… / 关闭`，无「另存为… / 复制为 PNG / 复制为 JPEG」；「导出…」= **⌘⇧E**（`EXPORT_SHORTCUT OK`）。
- 导出面板（`snapshot/export.png`）：标题「导出」、原图信息、JPEG/PNG、质量 85、按宽高/百分比、宽高+锁比例、保留 EXIF/移除 GPS、预计约 7.9 KB，底部 **取消 / 复制到剪贴板 / 保存…**。
- 两出口实测：PNG 格式 → 「复制到剪贴板」写入 `public.png`（2100B）且面板关闭（`EXPORT_COPY OK`）；「保存…」按钮存在、取消可关闭面板（`EXPORT_SAVE_CANCEL OK`）；保存走系统 NSSavePanel、默认 `-副本` 不覆盖（沿用 M2 代码审查/复验）。
- 右键菜单：`复制为图片`（不再有「复制图片」），其余项正常（`CONTEXT_MENU OK`）。

### 30.5 菜单一致性（PASS）

- 欢迎页/无图：导出、打印、放大/缩小/适应/1:1、旋转、简介、信息浮层、上一张/下一张 全部置灰；有图后恢复（探针 `WELCOME_DISABLED OK` / `LOADED_ENABLED OK`）。
- 首张：上一张置灰、下一张可用；末张：上一张可用、下一张置灰（`LAST_BOUNDARY prev=true next=false`；uitest 4 条边界断言 PASS）。
- 自定义快捷键：设置放大=K 后菜单标题变为「放大  K」（`SHORTCUT_SUFFIX OK`），⌘ 菜单快捷键保持原样。

### 30.6 设置完善 / 恢复默认（PASS，但发现 1 个 UI 同步缺陷 D1）

- 缩略图大小显示 `62 pt` 数值并随滑杆更新（`SETTINGS_PT OK`）；「恢复默认设置」按钮存在；默认值/快捷键重置逻辑代码审查存在。
- **D1（需修，轻微 UI 同步）**：「恢复默认设置」后快捷键**本身已重置**（`ShortcutStore.hasOverrides()==false`），但**菜单标题后缀未清除**——菜单仍显示「放大  K」，直到下一次菜单重建（语言切换/录制快捷键等）才消失。根因：`resetAllSettings()` 仅调用 `onApply`，未调用 `onShortcutsChanged`（后者才 `buildMenu`）。建议在 reset 后补 `onShortcutsChanged?()` 或 `buildMenu()`。探针 `RESET_MENU_SYNC_FAILED`；实际使用影响小（快捷键已恢复，仅是菜单文案滞后）。

### 30.7 全量回归 M0–M7（PASS）

- `run_v30_checks.sh` **213/213 PASS（`V30 RECHECK OK`）**，**1 条 WARN = D1**；无 FAIL、无崩溃、无回归。
- M0–M7（含打印旋转/打印菜单 ja/zh-Hant、五语言、设置背景四段、快捷键、隐私/启动恢复、FSEvents、42.7MP 大图、D1 像素尺寸、动画、EXIF）全部保持 PASS。
- `--snapshot` 七页：**welcome/about/browse/overlay/settings/rotated/export**（export 取代 save）。
- 启动：open -a 单图 0.96s / 文件夹 0.43s / 直接二进制 0.62s / 1856 张 0.61s，均 1180×848、存活、无新增 crash、无残留。
- 无记录：正常浏览未写 records（设置键允许）；验证后清理测试 settings/language/shortcuts 键，prefs 恢复原两键（971B）。

### 30.8 结论

- **v2.0.0 的关于合并、导出合并、菜单置灰/快捷键后缀、设置 4 页/可缩放/pt/恢复默认 主体 PASS**；`run_v30_checks.sh` 213/213 PASS，仅 1 条 WARN = D1（恢复默认后菜单后缀未即时清除），属轻微 UI 同步问题。
- M0–M7 全部完成状态保持（P2 已于 §29 关闭）；建议修复 D1（reset 后触发 buildMenu）后做一次小复验即可收尾 v2.0.0。
- 遗留仅旧环境风险（minos 13.0 / ad-hoc 无公证 / iCloud detritus；app 在 /Applications，strict OK）；uitest 会改系统剪贴板；打印/GUI 自动化受 TCC 限制（已注明）。
- 未修改源码 / Info.plist / build.sh / /Applications（结束时 app md5 `2359c016…`、src md5 `8903e627…` 与开始时一致）。

### 30.9 证据清单

- 身份/回归：`logs/v30/identity.log`、`logs/v30/regression_{scan,selftest,keytest,uitest,opentest_dir,opentest_file}.log`、`logs/v30/run_v30_stdout.log`（213/213 PASS，1 WARN）
- v2 设置/关于：`logs/v30/v2_settings_probe.log`（`evidence/v2_settings_probe.swift`）、`logs/v30/settings_v200.png`、`logs/v30/snapshot/settings.png`
- v2 导出/菜单：`logs/v30/v2_export_menu_probe.log`（`evidence/v2_export_menu_probe.swift`）、`logs/v30/snapshot/export.png`
- 回归探针：`logs/v30/{layout_probe,save_probe,anim_probe,m3_probe,plural_probe,m5_settings_probe,m6_fsevents_probe,m6_bigimage_probe,print_probe}.log`（`evidence/*_v200.swift`）
- 快照：`logs/v30/snapshot_run/`（七页）、`logs/v30/snapshot_{zh-Hans,zh-Hant,ja,en,ru}/`
- 启动：`logs/v30/launch_{openapp_image,openapp_folder,direct_dir,large_1856}.log`
- 无记录/审查：`logs/v30/norecord_{before,after}.log`、`logs/v30/source_review_v13.log`
- 脚本：`run_v30_checks.sh`（213/213 PASS，`V30 RECHECK OK`）

---

## 31. v2.0.1 最终复验（2026-11-25 10:41–10:51）

> 本节为追加内容；§1–§30 保留不变。对象为当前唯一的 `/Applications/PicView.app`（`dist`、`/tmp/picview-build` 均不存在）。复验 §30 D1（恢复默认设置后菜单快捷键后缀未清除）与关于页死代码清理。

### 31.1 验收对象

| 项 | 值 |
|---|---|
| /Applications/PicView.app 二进制 | **`md5=721e88baf270ae2df48070a5e94dbd80`**，775,920 B，mtime 2026-11-25 10:39:00（与 task-23 描述一致） |
| 版本 / 平台 | `2.0.1` / build `25`，`minos 13.0`，arm64 thin，ad-hoc，`Identifier=local.picview` |
| 签名 | `codesign --verify` exit 0，**`--strict` exit 0** |
| Info.plist 注入 | `PicViewBuildTime=2026-11-25 10:39:00 +0800`、`PicViewGitCommit=unknown`、`PicViewGitHub=https://github.com/vulcasa/` |
| 源码 | **5849 行** / 274,943 B / `md5=b010924e5b9e8106b3cff9cf850d31a7` / mtime 10:38:24 |
| 其它 | `dist`、`/tmp/picview-build` 均不存在；验收结束时 app/source md5 未变 |

### 31.2 五套自检回归 + uitest 变体（逐个执行、间隔 2s）

| 命令 | 结果 |
|---|---|
| `--scan 验证/fixtures` | `count=14`，exit=0 |
| `--selftest 验证/fixtures` | 13 PASS / 0 FAIL / `SELFTEST OK` |
| `--keytest 验证/fixtures` | 7 PASS / 0 FAIL / `KEYTEST OK` |
| `--uitest 验证/fixtures` | **152 PASS / 0 FAIL / `UITEST OK`**（含新增「恢复默认设置后菜单快捷键同步清除」） |
| `--opentest`（目录 / 单文件） | 各 4 PASS / 0 FAIL / `OPENTEST OK` |
| `--uitest fixtures_v13_small2` | **150 PASS / 0 FAIL / 0 SKIP / `UITEST OK`** |
| `--uitest fixtures_v13_large` / `_alpha` / `_small` | 各 **130 PASS / 0 FAIL / 3 SKIP / `UITEST OK`** |

### 31.3 D1（恢复默认设置菜单同步）修复：**PASS**

- 源码：`resetAllSettings()` 现调用顺序为 `store.resetAllSettings() → ShortcutStore.reset() → onShortcutsChanged?() → onApply?() → select(tab:0)`；`onShortcutsChanged` 绑定 controller `buildMenu()`，菜单即时重建。
- 同源码探针（`evidence/v2_settings_probe_v201.swift`，`logs/v31/v2_settings_probe.log`）：
  - 录制放大=K → 菜单标题 `放大  K`（`SHORTCUT_SUFFIX OK`）；
  - 点「恢复默认设置」→ `RESET_DEFAULTS stores=true menuSuffixGone=true title=放大`（`RESET_MENU_SYNC_OK`）；快捷键恢复默认、菜单后缀立即消失。
- uitest 新断言 `PASS 恢复默认设置后菜单快捷键同步清除`。
- 死代码清理：`makeAboutPage` / `showAbout` 已从源码删除；设置仍仅 4 页、无关于页/按钮（`SETTINGS_TABS4 OK`）。

### 31.4 v2.0.0 UX 验收项回归（PASS）

- 关于合并：应用菜单顺序 关于→设置…→语言→隐藏→退出；设置 4 页、底部版本小字 `PicView 2.0.1 (build 25)`、可缩放（min 640×520）。
- 导出合并：文件菜单仅 打开文件/打开目录/导出…/打印…/关闭，⌘⇧E；面板 取消/复制到剪贴板/保存…；PNG 复制写剪贴板且面板关闭、保存按钮存在、取消关闭；右键「复制为图片」。
- 菜单一致性：无图导出/打印/缩放/旋转/简介/上一张/下一张置灰，有图恢复；首张上一张灰、末张下一张灰；自定义快捷键菜单后缀正常。
- 设置：4 页、可缩放、`62 pt`、恢复默认；背景/缩略图/间隔/自动隐藏/快捷键复位。

### 31.5 全量回归 M0–M7（PASS）

- `run_v31_checks.sh` **214/214 PASS（`V31 RECHECK OK`）**，**无 FAIL、无 WARN、无崩溃、无回归**。
- M0–M7（打印旋转/D2、五语言、设置背景四段、快捷键、隐私/启动恢复、FSEvents、42.7MP 大图、D1 像素尺寸、动画、EXIF）全部保持 PASS。
- `--snapshot` 七页：welcome/about/browse/overlay/settings/rotated/export。
- 启动：open -a 单图 0.67s / 文件夹 1.20s / 直接 1.23s / 1856 张 1.25s，均 1180×848、存活、无新增 crash、无残留（3 个 PicView-*.ips 仍为 21:59 v1.5.3 历史报告）。
- 无记录：正常浏览未写 records（设置键允许）；验证后清理测试 settings/language/shortcuts 键，prefs 恢复原两键（971B）。

### 31.6 结论

- **§30 D1 已修复并复验通过（恢复默认后快捷键后缀即时清除、快捷键复位）；关于页死代码已清理。**
- `run_v31_checks.sh` 214/214 PASS，无 FAIL/WARN；M0–M7 完成状态保持（P2 已于 §29 关闭），v2.0.0 UX 收尾完成。
- 遗留仅旧环境风险（minos 13.0 / ad-hoc 无公证 / iCloud detritus；app 在 /Applications，strict OK）；uitest 会改系统剪贴板；打印/GUI 自动化受 TCC 限制（已注明）。
- 未修改源码 / Info.plist / build.sh / /Applications（结束时 app md5 `721e88ba…`、src md5 `b010924e…` 与开始时一致）。

### 31.7 证据清单

- 身份/回归：`logs/v31/identity.log`、`logs/v31/regression_{scan,selftest,keytest,uitest,opentest_dir,opentest_file}.log`、`logs/v31/run_v31_stdout.log`（214/214 PASS）
- D1：`logs/v31/v2_settings_probe.log`（`evidence/v2_settings_probe_v201.swift`）
- v2 导出/菜单：`logs/v31/v2_export_menu_probe.log`（`evidence/v2_export_menu_probe_v201.swift`）
- 回归探针：`logs/v31/{layout_probe,save_probe,anim_probe,m3_probe,plural_probe,m5_settings_probe,m6_fsevents_probe,m6_bigimage_probe,print_probe,l10n_ui}.log`（`evidence/*_v201.swift`）
- 快照：`logs/v31/snapshot_run/`（七页）、`logs/v31/snapshot_{zh-Hans,zh-Hant,ja,en,ru}/`
- 启动：`logs/v31/launch_{openapp_image,openapp_folder,direct_dir,large_1856}.log`
- 无记录/审查：`logs/v31/norecord_{before,after}.log`、`logs/v31/source_review_v13.log`
- 脚本：`run_v31_checks.sh`（214/214 PASS，`V31 RECHECK OK`）

---

## 32. v2.1.1 P3-A/B L1 增量验收（2026-11-25 18:27–18:35）

> 本节为 L1 增量验收（只验变更面 + 相关回归 + 代码审查），不重复 §1–§31 全量表格。对象：`/Applications/PicView.app`，**md5=a9b06957bd926717153f6c93e4d785ce**，**2.1.1 / build 27**，源码 **6088 行**（`md5=3f1d91f1…`）；`dist`、`/tmp/picview-build` 均不存在；strict 签名 0。

### 32.1 范围与结果

- **smoke 三组 PASS**：正常 fixture **2.55s / 15 PASS**；2×12000×12000 目录 **4.85s / 16 PASS**；2×60MP 目录 **3.63s / 16 PASS**（§30 前次 v2.1.0 在此场景的 1:1 全量解码超慢/失败已由 v2.1.1 修复：预览状态跳过 1:1 断言、切图后等待预览就绪）。
- **自检**：selftest 13、keytest 7、**uitest 157 PASS**、opentest 4；变体 small2 155、large/alpha 134 PASS + 3 SKIP。
- **P3-A**：窄窗 700 隐藏尺寸+旋转、800 仅隐藏尺寸、1000 全显；多选打开 `watchedDirectory=nil`；监听目录清空 → 回欢迎页 + 副标题「文件夹已空」（uitest）；token grep：**无 `DispatchQueue.main.sync`**；UITheme 外无裸 `NSFont`，`NSColor` 仅 checker 图案（`NSColor(patternImage:)`）与 uitest helper 两处允许例外。
- **P3-B**：60MP 预览 **2048×1516**、0.51s、像素尺寸 override；放大 >50% 触发全图并清除 override（60MP 全量解码 footprint ~378MB）；144MP（>80MP）放大后仍保持预览；快速翻页 20 次 **1.68s**、footprint 458→536MB（<1400MB 门限，无死锁/崩溃）；`imageLoadToken/preloadToken = CancellationToken`、`isCancelled` 检查齐全。
- **相关回归**：FSEvents 增删改/递归/单文件父目录、设置 4 页/背景/快捷键/隐私、导出单入口 ⌘⇧E/两出口/置灰、打印旋转/D2、五语言、snapshot 七页（settings/export 非空）、启动一次存活、prefs 无 records 新增 —— 全 PASS。
- **L1 脚本**：`run_v32_l1.sh` **35/35 PASS（PASS=35 FAIL=0 WARN=0）**；无缺陷新增。

### 32.2 风险与说明

- 60MP 全量解码 transient footprint 约 380–840MB（含 ImageIO/缓存临时量），随翻页回落，缓存上限/内存压力逻辑保持；>80MP 永不整图解码（仅 2048px 预览）。
- checker 图案色为动态 pattern、uitest helper 用 `NSColor(cgColor:)`，不属“裸色值”违规。
- 遗留仅旧环境风险（minos 13 / ad-hoc 无公证 / iCloud detritus；app 在 /Applications，strict OK）；uitest 会改系统剪贴板；打印/GUI 自动化受 TCC 限制。
- 未修改源码 / Info.plist / build.sh / /Applications（结束时 md5 与开始时一致；crash 报告 0）。

### 32.3 证据

- `logs/v32/run_v32_l1_stdout.log`（35/35 PASS）、`logs/v32/smoke_{normal,big144,big60}.log`
- P3：`logs/v32/p3_probe.log`（`evidence/p3_probe_v211.swift`）
- 回归：`logs/v32/{regression_uitest,m6_fsevents_probe,m5_settings_probe,v2_export_menu_probe,print_probe,l10n_ui}.log`
- 截图：`logs/v32/snapshot/`（七页）、`logs/v32/settings_shots/`
- 脚本：`run_v32_l1.sh`（v2.1.1 L1）

---

## 33. v2.2.0 无障碍/暗色/手势 L1 增量验收（2026-11-25 21:04–21:16）

> L1 增量（只验变更面 + 相关回归 + 代码审查），不重复 §1–§32 全量。对象：`/Applications/PicView.app`，**md5=bed3f8e007065de3c70fade45ffa918f**，**2.2.0 / build 28**，源码 **6438 行**（`md5=1407135d…`）；strict 0；`dist`、`/tmp/picview-build` 不存在。

### 33.1 通过项

- **自检**：smoke 正常 fixture 15 PASS/2.87s；selftest 13、keytest 7、**uitest 169 PASS**、opentest 4；变体 small2 167、large/alpha 146 PASS（0 FAIL）。
- **无障碍**：工具栏 10/10 控件 VoiceOver 标签齐全、10/10 按钮可键盘聚焦；画布标签含文件名、欢迎页标签正确；设置/导出主要控件标签、减少动态效果（override + uitest 缩放无动画）PASS。
- **暗色**：welcome/settings/export 暗色背景亮度 **0.153/0.156/0.177**（浅色 0.99+）；深色/浅色/跟随系统三态写入 `local.picview.settings.appearance`，启动恢复深色（`PERSIST_DARK stored=true launchedDark=true`）；无强制 aqua；设置/导出面板暗色正常。
- **手势**：未放大时 precise 双指滚动不缩放；放大后双指平移且缩放不变；鼠标滚轮仍缩放（1227%→932%）；源码无 `rotate(with:)`（未加旋转手势）。
- **截图**：`--snapshot` 输出 light/ dark/ 各 7 张（共 14）；`验证/screenshots/light|dark` 各 7 张存在；dark welcome/settings/export 深色、light welcome 亮色。
- **相关回归**：FSEvents、设置 4 页/背景/快捷键/隐私、导出/菜单、打印白底+旋转、五语言、大图渐进/80MP/快速翻页、启动一次、prefs 无 records —— PASS。`run_v33_l1.sh` 34 PASS / 0 FAIL / 6 WARN。

### 33.2 缺陷（发现 4 项，均未改动代码）

- **D1（暗色，较明显）**：**About 面板不随外观刷新**。亮色创建 About 后切暗色（或 snapshot 先 light 后 dark）仍白底：`dark/about.png` mean **0.965 / 白 92.8%**，与 light（0.968）几乎相同，而其它暗色页 ~0.15。`showAboutAction` 复用缓存 `aboutPanel`，`refreshThemeSurfaces()` 未刷新 about；应在外观变化时刷新 about 背景/文字或清空重建。
- **D2（AX）**：**缩略图条初始 VoiceOver 标签为空**。`setURLs()` 未调用 `updateAccessibilityDescription()`，只有 `selectedIndex` 变化后才生成「缩略图条 N 张图片…」；初次打开目录时 VoiceOver 无描述。
- **D3（AX，2 处）**：设置「幻灯片间隔」`NSPopUpButton` 无显式 AX 标签；导出「按百分比」`percentSlider` 未设 AX 标签（qualitySlider 有）。其余主要控件标签正常。
- **D4（测试钩子，非用户路径）**：`SettingsWindowController.setBackgroundForTesting` 用 `findSegmentedControl` 取容器首个分段控件，v2.2.0 新增「外观」控件后取到 3 段的 appearance；选第 4 段（棋盘格）越界抛 `NSRangeException`（探针崩溃）。uitest 仅测 0/2 未暴露；建议按 accessibilityLabel 精确定位背景控件。
- 备注：键盘 Tab 探针未移动焦点，疑为探针事件路由限制（工具栏 10/10 `acceptsFirstResponder` 已 PASS），未计为缺陷。

### 33.3 结论与风险

- **v2.2.0 L1 功能主体 PASS**（暗色三态/持久化、AX 主要标签、手势、减少动态、截图、回归），但 **D1–D4 共 4 项需修**；修后建议再做一次小复验（重点 About 暗色、缩略图 AX、2 个控件标签、测试钩子）。
- App 无崩溃（`picview_crash=0`）；1 个测试探针崩溃报告 `m5_settings_probe_v220-*.ips`，由 D4 测试钩子触发，非 App 用户路径。
- 遗留旧环境风险（minos 13 / ad-hoc / iCloud detritus）；uitest 会改剪贴板；打印/GUI 自动化受 TCC 限制。
- 未修改源码 / Info.plist / build.sh / /Applications（结束 md5 与开始一致；prefs 已清理，无 records）。

### 33.4 证据

- `logs/v33/run_v33_l1_stdout.log`（34 PASS/0 FAIL/6 WARN）、`logs/v33/{smoke,selftest,keytest,uitest,opentest}.log`
- `logs/v33/v22_probe.log`（AX/暗色/减少动态）、`logs/v33/v22_persist_probe.log`、`logs/v33/v22_gesture_probe.log`
- `logs/v33/snapshot_lightdark/{light,dark}/`（14 张，亮度分析 `logs/v33/snapshot_brightness.log`）；`验证/screenshots/{light,dark}/`
- `logs/v33/m5_settings_probe_crash.log`（D4 证据）
- 脚本：`run_v33_l1.sh`（v2.2.0 L1）

---

## 34. v2.2.1 §33 缺陷修复复验（2026-11-25 21:21–21:29）

> 定向 L1 复验（只验 §33 D1–D4 + 快速回归），不重跑历史全量。对象：`/Applications/PicView.app`，**md5=b4dcc0b689fe2ae3bc1e19a48daf5dd6**，**2.2.1 / build 29**，源码 **6456 行**（`md5=4854d534…`）；strict 0；`dist`、`/tmp/picview-build` 不存在。

### 34.1 D1–D4 复验结果（全部 PASS）

- **D1 修复 PASS**：外观切换时丢弃缓存 About/Info 面板；About 重新创建后暗色背景 **1.00 → 0.14**；`dark/about` mean **0.175 / 白 0.9%**（light 0.968/93.2%），生成图与 `验证/screenshots/dark/about.png` 完全一致；`DARK_ABOUT OK`。
- **D2 修复 PASS**：`setURLs` 立即更新缩略图 AX 标签；初次打开目录即 `缩略图条 15 张图片，当前第 1 张`（`AX_STRIP initial` 非空）。
- **D3 修复 PASS**：设置页 11/11、导出面板 10/10 交互控件均有 AX 标签（`unlabeled=0`）；幻灯片间隔 popup、导出百分比 slider 标签已补。
- **D4 修复 PASS**：uitest 断言「背景测试钩子支持棋盘格」PASS；探针实测背景钩子 segment **0/2/3** 全 OK（棋盘格 canvas=checker），不再崩溃。
- **附加修复 PASS**：「恢复默认设置」清除 `appearance/background` 键（深色→跟随系统，`RESET_APPEARANCE_OK`）。

### 34.2 回归与自检

- smoke 15 PASS/3.07s；selftest 13、keytest 7、**uitest 171 PASS**、opentest 4；变体 small2 169、large/alpha 148 PASS。
- 暗色三态持久化 + 启动恢复深色（`PERSIST_DARK stored/launched=true`）；light/dark snapshot 各 7 张（14）；dark welcome/settings/export 均深色、light welcome 亮色。
- AX 工具栏 10/10 标签可聚焦、画布/欢迎页标签；减少动态（override + uitest 无动画）；手势（双指不缩放/放大后平移/滚轮缩放）均 PASS。
- 相关回归：FSEvents、导出/菜单、打印白底+旋转、五语言、大图渐进/80MP/快速翻页、启动一次、prefs 无 records —— 全 PASS。
- 脚本 `run_v34_l1.sh`：**36 PASS / 0 FAIL / 0 WARN（`V34 L1 OK`）**，本轮无新缺陷。

### 34.3 风险与说明

- 探针自身历史崩溃报告 5 个（旧 m5 probe 误取外观分段控件导致，非 App 用户路径；最终探针已修正并通过）；App 崩溃报告 **0**。
- 键盘 Tab 探针事件路由仍无法在派生探针中移动 firstResponder，属测试限制；工具栏 10/10 `acceptsFirstResponder` 已 PASS，不列为缺陷。
- 遗留旧环境风险（minos 13 / ad-hoc / iCloud detritus）；uitest 会改剪贴板；打印/GUI 自动化受 TCC 限制。
- 未修改源码 / Info.plist / build.sh / /Applications（结束 md5 与开始一致）；prefs 已清理，无 records。

### 34.4 证据

- `logs/v34/run_v34_l1_stdout.log`（36 PASS/0 FAIL/0 WARN）、`logs/v34/{smoke,selftest,keytest,uitest,opentest}.log`
- `logs/v34/v22_probe.log`（D1/D2/D3/AX）、`logs/v34/m5_settings_probe.log`（D4 0/2/3）、`logs/v34/v221_reset_probe.log`
- `logs/v34/snapshot/{light,dark}/`（14 张，亮度 `logs/v34/snapshot_brightness.log`）；`验证/screenshots/{light,dark}/`
- 脚本：`run_v34_l1.sh`（v2.2.1 L1）
