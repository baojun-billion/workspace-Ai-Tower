# 炁塔 · QiTower

> **新手推荐先看：[大白话使用说明书 (GUIDE.md)](./GUIDE.md)**（零黑话，30 秒看懂每个按钮怎么用）

面向 Apple Silicon Mac mini 的原生 macOS 本地 AI 调度与防护中枢。
**零第三方依赖**，采用 macOS 14+ / Swift 5.10 / SwiftUI + AppKit 构建，以「净负资源占用、全自动零手填、永不卡死宿主 Agent」为核心准则。

---

## 视觉与交互设计

借鉴现代都市道系国漫视觉语言（纯矢量绘制，零 Emoji）：

- **双主题一键切换**：「玄夜墨金」与「宣纸昼间」
- **漫画分镜语汇**：2px 墨线分镜边框、硬偏移零模糊投影、极淡网点微纹、朱砂方印、等宽表格数字
- **四色炁系语义**：金光（模型权重 / 炼丹）、阳五雷（多 Agent 并发 / 运行态）、朱砂（高危敕令 / 警告）、玄紫（定身软冻结 / 夜间守夜）
- **交互原型预览**：直接用浏览器打开 [docs/prototype.html](docs/prototype.html) 体验全部交互（含 0.8s 高危长按镇印、主题切换、心法切换与灵池散炁）

---

## 核心架构

```text
+-------------------------------------------------------------------+
|  QiTower.app (SwiftUI MenuBarExtra + AppKit NSPanel)              |
|  - 统一内存灵池色带 & 3 种心法 (多 Agent 协同 / 本地炼丹 / 夜间守夜)   |
|  - 浮动无焦点灵炁胶囊 NSPanel + 钉住悬浮窗 (Carbon ⌥Space 全局唤窗)  |
|  - 符印就地微审批 (常规 ⌘↵ + 驳并传音纠偏 | 高危强制 0.8s 长按镇印)   |
|  - 收起面板 0 定时器休眠 + SMAppService 开机自启                     |
+------------------------------+------------------------------------+
                               | 0600 Local Unix Socket (~/.qitower/qitower.sock)
                               | getpeereid() 同 UID 核验 + 45s Fail-Open
+------------------------------v------------------------------------+
|  qitower-hook (独立极轻 CLI，无 SwiftUI/AppKit 链接)                |
|  - claude-event PermissionRequest | Notification | Stop           |
|  - report (单行脚本/Agent 状态上报) | ping | install | uninstall    |
+------------------------------+------------------------------------+
                               |
+------------------------------v------------------------------------+
|  QiTowerCore (纯 Darwin / IOKit / libproc / Foundation 内核层)     |
|  - AutoDiscoveryEngine: O_EVTONLY 目录监听 + 非阻塞端口探测 + MCP 体检|
|  - SystemMetrics: host_statistics64 + MemoryPressure + HIDIdleTime|
|                   + Ollama /api/ps & keep_alive:0 优雅卸模          |
|  - SessionWatcher: libproc 无 fork 扫描 + ~/.claude/projects 尾扫  |
|                    + PID 核验 SIGSTOP/SIGCONT 定身软冻结与解封       |
|  - IPCProtocol / HookInstaller (.bak + _managed_by) / StateStore  |
+-------------------------------------------------------------------+
```

---

## 核心特性

1. **净负资源占用与 0 定时器休眠**
   - 收起菜单栏弹窗与钉住悬浮窗后，立即销毁所有 UI 轮询定时器（0 定时器休眠），仅保留内核被动事件源（Unix Socket `DispatchSourceRead`、`DispatchSourceMemoryPressure`、`O_EVTONLY` 目录监听）。
   - `SessionWatcher` 完全基于 Darwin `libproc` + `sysctl(KERN_PROCARGS2)` 零 `fork` 扫描，杜绝周期性拉起 `ps` / `lsof` 子进程。
   - 只读尾扫 `~/.claude/projects/**/*.jsonl` 最后 32 KB，不加载全量会话记录，绝不写入 Claude 数据目录。

2. **统一内存灵池与本地炼丹护航**
   - 直接调用 Darwin `host_statistics64(HOST_VM_INFO64)` 精准区分联动内存、模型权重、应用内存与压缩内存。
   - 自动查询 Ollama `GET /api/ps` 驻留权重，一键通过 `POST /api/generate` (`keep_alive: 0`) 优雅散炁释放统一内存。
   - 非阻塞 POSIX TCP 探测本地端口：Ollama (`:11434`)、LM Studio (`:1234`)、MLX (`:8000`)、ComfyUI (`:8188`)、n8n (`:5678`)、OpenClaw (`:18789`)。
   - **跨客户端重复 MCP 内存体检**：同时扫描 Claude Code / Claude Desktop / Cursor / Windsurf / OpenCode 配置与存活 MCP 进程，标出重复常驻实例与可回收内存。

3. **安全、可逆、Fail-Open 的符印微审批**
   - 本地 Unix Socket 严格限制 `0700` 目录 + `0600` 套接字，并通过 `getpeereid()` 核验同 UID。
   - **45 秒 Fail-Open 铁律**：若 QiTower 未运行、连接失败或 45 秒未操作，`qitower-hook` 直接静默返回退出码 `0`，交回原终端原生提示，永不卡死 Agent。
   - **高危禁戒防误触**：自动识别 `rm -rf` / `--force` / `git reset --hard` / `sudo` / `.env` / `chmod 777` / `curl | sh` / `DROP TABLE` 等高危命令，禁用 `⌘↵` 快捷放行，强制 **0.8 秒连续长按镇印**。
   - **驳并传音纠偏**：驳回时可直接输入纠偏指令，通过 Claude Code `PermissionRequest` `deny.message` 原路传回 Agent。

4. **定身软冻结与安全退出保障**
   - 对目标进程发送 `SIGSTOP`（定身）或 `SIGCONT`（解封）前，严格核验 `pbi_uid` 与 `pbi_start_tvsec`，彻底防止 PID 复用误杀。
   - 应用退出或执行卸载时自动解封全部曾定身进程。

---

## 快速编译与安装

环境要求：Apple Silicon Mac（macOS 14.0+），**仅需 Command Line Tools（无需完整 Xcode）**即可编译安装与运行内核自检。

```bash
# 1. 一键编译 Release、运行内置内核自检 (qitower-hook self-test)、生成纯矢量图标并安装到 /Applications/QiTower.app
./scripts/build_app.sh --launch

# 2. (可选) 编译安装的同时直接挂载 Claude Code Hooks（自动创建 .bak 备份）
./scripts/build_app.sh --install-hooks --launch

# 3. 若已安装完整 Xcode，也可运行 XCTest 套件
swift test
```

---

## `agent-cast` 多模型协同感知（零侵入联动）

若本机安装了 [agent-cast](https://github.com/KKKKhazix/khazix-skills/tree/main/agent-cast)，QiTower 将零配置自动开启协同透视：
- **15+ 主流 CLI 全家桶发现**：同步覆盖 `claude / codex / agy / gemini / grok / opencode / hermes / openclaw / pi-acp / dsh / zcode / codebuddy / qwen / kimi / mcode` 及 ChatGPT/Claude/ZCode App 内嵌路径。
- **众灵阵协同面板**：只读监听 `~/.config/agent-cast/{config.json,state.json}`（`O_EVTONLY` 零轮询，不碰 `.cast.lock`），实时展示场景默认路由（`派活 / 审改动 / 看方案`）、多轮讨论轮次及成员冷却告警。
- **派发进程树与 Git 战果**：自动标记由 `cast.py` 派出的子 Agent（`cast -> DeepSeek Harness`），并在活阵进程与离席记事中附带轻量 `git diff --shortstat` 改动战果。

---

## `qitower-hook` CLI 用法

安装后 CLI 位于 `/Applications/QiTower.app/Contents/MacOS/qitower-hook` 并自动软链至 `~/.local/bin/qitower-hook`：

```bash
# 检查与 QiTower 守护进程连通性
qitower-hook ping

# 运行内置 7 项核心自检（不依赖 XCTest / Xcode）
qitower-hook self-test

# 单行上报任意脚本 / 外部 Agent 或 agent-cast 协作进度（将记入离席记事并附带 Git 战果）
qitower-hook report --agent codex --scene review --round 2 --status done "方案达成一致，单测通过"

# 手动挂载 Claude Code Hooks（保留 ~/.claude/settings.json.qitower.bak）
qitower-hook install

# 仅移除 _managed_by=qitower 的 Hook，保留你的其他 Hook
qitower-hook uninstall

# 从 .bak 原样恢复 ~/.claude/settings.json 并解封定身进程
qitower-hook uninstall --restore
```

---

## 零残留回滚卸载

```bash
./scripts/uninstall.sh
```

卸载脚本将自动：
1. 调用 `qitower-hook uninstall --restore` 恢复 `~/.claude/settings.json` 并解封所有定身进程；
2. 安全退出 `QiTower`；
3. 移除 `/Applications/QiTower.app`、CLI 软链接与 `~/.qitower` 运行态目录。
