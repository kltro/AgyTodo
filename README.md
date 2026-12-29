# AgyDock（原 AgyTodo）

轻量级、纯本地、零第三方服务依赖的跨平台（macOS 原生 SwiftUI + Windows Edge WebView2 桌面浮窗）双板块工具与 CLI，专为与 Google Antigravity 协同工作流设计，集成 **「待办」** 与 **「Token 统计」** 两大板块。

## 特性

- **双板块桌面浮窗（「待办 | Token」）**：顶部栏一键在待办管理与 Token 用量统计之间切换，共用三态窗口层级、双透明度调节与自由缩放能力。
- **Token 精确统计（「统计 | 概览 | 分析」三子页 · 交互自动增量刷新 / 零轮询）**：
  - 按需扫描本地 `~/.gemini/antigravity/brain/*/.system_generated/logs/transcript.jsonl` 中的 `PLANNER_RESPONSE`、`CHECKPOINT` 与 `USER_INPUT` 事件（含 `tool_calls` 与活跃时间区间合并），按文件 `(mtime, size)` 增量缓存至 `~/.gemini/todo/token_cache.json`（v4）。切换到 Token 板块/子页、鼠标移入或窗口重新激活时（距上次更新超过 30 秒）自动静默增量刷新，亦可随时点击顶栏 `↻` 手动刷新（按住 `⌥` 强制全量重扫）。
  - **统计页（默认）**：`今日 / 近 7 天 / 近 30 天 / 全部` 四档筛选 + 2×2 KPI 卡（总 Token / 净消耗 / 缓存读取 / 调用次数）+ 每日趋势（`总计 / 去缓存` 切换）+ 模型分布（点击展开精确明细）+ 消耗最高对话 Top 5。
  - **概览页**：Codex 风格 3×2 统一成就指标卡（累计 Token、峰值 Token、最长聊天时长、当前/最长连续天数、缓存命中率）+ **Token 活动卡片**（**每日** 52 周钴蓝热力图 / **每周** 12 周柱状图 / **累计** 渐变面积曲线）+ 热门模型 Top 4。
  - **分析页**：**用量历史记录**（`7 天 / 30 天` + `按来源 / 按模型 / 按类型` 下拉切换 + `< >` 日期翻页 + 多色堆叠柱状图 + 2 列竖线图例网格）+ **聊天用量排行** + **每周用量**（自然周折叠展开来源/模型/调用/工具/提问明细）+ **工具活动折线图**（`tool_calls` 多线趋势）+ **消息与调用折线图**（`按模型 / 按来源` 多线趋势）。
  - 底部状态栏支持一键 **「复制汇总」**。
- **纯本地实时同步（零轮询 / 零定时器）**：待办数据存储于 `~/.gemini/todo/todos.json`，应用通过 macOS 内核 `DispatchSource` 文件目录事件监听变更并秒级刷新 UI（兼容既有 `bin/agy-todo` CLI）。
- **贴桌面层固定 + 交互即清晰**：
  - **贴桌面层（默认）**：固定在桌面壁纸之上、普通应用窗口之下，不可拖动误触；平时淡化至可自定义透明度，鼠标悬停或点击时平滑切换至实底清晰状态。
  - **始终置顶 / 普通窗口**：支持一键在三种窗口层级间切换；在非贴桌面层模式下可自由拖动位置与缩放窗口尺寸，位置与模式自动持久化记忆。
- **双态透明度与字体字号实时调节**：顶栏设置弹窗支持分别调节「贴桌面静置透明度」与「点击 / 窗口透明度」（拖动实时预览），并支持 `85%–125%` 字号缩放以及 4 档内置风格（系统 / 圆润 / 衬线 / 等宽）或本机已安装字体切换。
- **跨设备双向云同步（2 Mac + Windows · Google Drive + rclone）**：采用「一机一文件」零冲突结构同步 Token 快照与待办（基于 `updatedAt` LWW + Tombstone 软删除合并），AgyDock 支持合并全部设备用量并按设备切换查看；支持独立开关控制 **「同步待办事项」**（可仅同步 Token）与 **「仅本机 / 全设备」待办显示切换**（卡片标注来源设备），配套跨平台 `scripts/agy_sync.py` 与 Windows 引导脚本。
- **按项目独立归档**：顶部动态生成各项目标签页，支持在「全部」下按项目分块展示，避免不同仓库/项目的待办混杂。
- **可勾选验收清单与技术备注**：每张待办卡片支持展开查看背景、`checklist` 逐项勾选、外链打开及等宽字体技术路径备注。
- **一键回原对话（零辅助功能权限）**：点击卡片上的「↗ 回对话」按钮，自动复制原对话标题并激活 Antigravity 窗口，按 `⌘K` 粘贴回车即可定位。
- **正式桌面应用体验（`v2.0.0`）**：
  - **统一品牌图标体系**：macOS（`.icns`）与 Windows（`.ico`）采用统一极简暗夜几何 `A-Dock` 图标，通知栏配备矢量自适应模板徽标。
  - **最小化通知栏胶囊 + 悬停控制面板**：macOS 收起主窗后顶部状态栏显示圆角 **总 Token 胶囊**（Windows 端提供可拖动桌面迷你 Token 胶囊 + 托盘入口）；鼠标悬停即弹出 **快捷控制面**（一键显隐桌面浮窗、切换窗口层级、预览今日/7天/全部 Token、勾选高优待办与立即云同步，纯事件驱动、零定时器轮询）。
  - **独立应用化配置**：支持切换显示/隐藏程序坞（Dock）图标、配置双端开机自动启动（macOS `SMAppService` / Windows 注册表）、独立「外观 / 胶囊 / 云同步 / 通用」四分页设置。

## 目录结构

```text
.
├── bin/
│   └── agy-todo             # Python CLI 工具（原子读写 ~/.gemini/todo/todos.json）
├── resources/
│   ├── AppIconMaster.png    # 统一品牌图标底图（Option B 几何 A-Dock）
│   └── Info.plist           # macOS 应用元数据配置
├── scripts/
│   ├── agy_sync.py                 # 跨平台多机同步工具（macOS / Windows，Token + 待办双向合并）
│   ├── build.sh                    # 一键生成图标、编译、签名并安装至 /Applications/AgyDock.app
│   ├── gen_icon.swift              # 基于 AppIconMaster.png 生成 macOS HIG 圆角图标集
│   └── win_setup.ps1               # Windows 一键初始化与可选定时同步任务配置脚本
├── windows/
│   ├── agydock_win.py              # Windows 原生 WebView2 浮窗 + 迷你胶囊 + 快捷控制卡 + 系统托盘 + Win32 层级/透明度
│   ├── backend.py                  # 本地聚合/待办 CRUD/云同步调度/开机自启与随机端口本地 HTTP API
│   ├── build_win.ps1               # Windows PyInstaller 一键打包 AgyDock.exe 脚本
│   ├── gen_icon.py                 # 生成 Windows 多分辨率 app.ico 与 UI 品牌小图标
│   ├── launch.ps1                  # Windows 源码一键启动桌面界面脚本
│   ├── requirements.txt            # Windows 端依赖（pywebview / pystray / Pillow / pyinstaller）
│   └── ui/                         # 离线单页前端（index.html / capsule.html / quickpanel.html / styles.css / app.js）
└── src/
    ├── AppMain.swift               # 窗口管理、三态层级、原生应用菜单与程序生命周期入口
    ├── BrandIcon.swift             # 通知栏自适应矢量模板小图标与品牌徽标视图
    ├── DockAppController.swift     # 应用级状态单一真源（胶囊策略、Dock 图标、SMAppService 开机自启）
    ├── HoverControlPanelView.swift # 状态栏悬停快捷控制面（浮窗开关、Token 预览、待办速览）
    ├── Models.swift                # 待办与 Token 数据模型、胶囊枚举、格式化工具与配色映射
    ├── StatusBarController.swift   # 通知栏 Token 胶囊与纯事件驱动悬停 NSPanel 几何桥接控制器
    ├── SyncManager.swift           # rclone Google Drive 双向同步引擎、系统代理透传与 LWW 合并
    ├── TodoStore.swift             # 本地 JSON 读写、目录事件监听、Tombstone 软删除与 Antigravity 唤起
    ├── TokenAnalysisView.swift     # 分析子页（用量历史堆叠图、会话排行、每周用量、工具与消息折线图）
    ├── TokenOverviewView.swift     # 概览子页（3×2 指标卡、52 周热力图、12 周柱图与累计面积曲线）
    ├── TokenSharedComponents.swift # 通用毛玻璃卡片、胶囊选择器、悬停行高亮与通用折线图组件
    ├── TokenStatsView.swift        # 统计子页（今日/7天/30天/全部、KPI、趋势、模型与 Top 5 对话）
    ├── TokenStore.swift            # transcript.jsonl 增量流式扫描、全局设备预览与 SQLite 会话标题关联
    ├── TokenViews.swift            # Token 看板主容器、子页切换、告警条与底部汇总栏
    └── Views.swift                 # 双板块 SwiftUI 毛玻璃浮窗、待办卡片、编辑器与四分页设置面板
```

## 快速构建与安装

需要 macOS 14.0+ 及 Xcode Command Line Tools（`swiftc`、`iconutil`、`codesign`）：

```bash
chmod +x scripts/build.sh
./scripts/build.sh --launch
```

构建产物默认安装至 `/Applications/AgyDock.app`，`--launch` 参数会在构建完成后自动启动应用（并自动清理旧 `/Applications/AgyTodo.app`）。

## CLI 使用说明

```bash
# 查看各项目待办统计
./bin/agy-todo projects

# 按项目 / 来源设备查看未完成待办（加 --all 包含已完成，--local-only 仅本机，--json 输出原始 JSON）
./bin/agy-todo list
./bin/agy-todo list --project "my_project"
./bin/agy-todo list --local-only

# 新增待办（默认同项目未完成标题防重）
./bin/agy-todo add \
  --project "my_project" \
  --title "完成真机兼容性测试" \
  --priority high \
  --summary "补充验证低版本系统回归项" \
  --check "验证蓝牙重连" \
  --check "验证音频路由切换" \
  --notes "关键文件：src/main.swift" \
  --conv-id "<conversation-uuid>" \
  --conv-title "<对话标题>"

# 勾选子验收项 / 标记完成 / 重新打开 / 更新 / 删除
./bin/agy-todo toggle-check --id todo-001 --index 1
./bin/agy-todo complete --id todo-001
./bin/agy-todo reopen --id todo-001
./bin/agy-todo update --id todo-001 --priority urgent
./bin/agy-todo delete --id todo-001

# 唤起桌面待办窗口 / 手动触发云同步
./bin/agy-todo open
./bin/agy-todo sync
```

## 多机同步（2 台 Mac + 1 台 Windows · Google Drive + rclone）

采用「一机一文件」方式同步至 `gdrive:AgyDockSync`，不依赖 Google Drive 桌面端，只同步 `< 1 MB` 的增量汇总与待办文件：

1. **安装并授权 `rclone`**（每台机器首次执行一次，远端名建议统一为 `gdrive`）：
   - Mac：`brew install rclone && rclone config`
   - Windows：`winget install Rclone.Rclone` 后运行 `rclone config`（或直接运行 `scripts/win_setup.ps1`）
2. **Mac 端启用与待办显示控制**：打开 AgyDock 顶栏右上角设置弹窗 → 切换到 **「云同步」** → 填写设备显示名 → 打开 **「启用 Google Drive 多机同步」** 并点击 **「立即同步」**；可按需独立开关 **「同步待办事项」**（关闭则只同步 Token）以及在待办页顶栏一键切换 **「全设备 / 仅本机」**（非本机待办自动标注来源设备）。
3. **Windows 端接入与桌面界面**：
   - **直接下载运行**：从 [GitHub Releases](https://github.com/kltro/AgyTodo/releases) 下载 `AgyDock-v<version>-Windows-x64.zip`，解压后双击运行 `AgyDock.exe`（支持托盘常驻、深浅色外观、`全设备 / 仅本机`、Token 三子页与云同步设置面板）。
   - **或从源码运行 / 本地打包**：
     ```powershell
     powershell -ExecutionPolicy Bypass -File scripts\win_setup.ps1
     # 启动 Windows 桌面图形界面（首次自动安装依赖，托盘后台运行）
     powershell -ExecutionPolicy Bypass -File windows\launch.ps1
     # 或本地打包成独立 AgyDock.exe：
     # powershell -ExecutionPolicy Bypass -File windows\build_win.ps1

     # 命令行工具也可随时使用：
     python scripts\agy_sync.py todos [--local-only]
     python scripts\agy_sync.py stats --days 7
     ```

## 数据文件格式（`~/.gemini/todo/todos.json`）

```json
{
  "version": 1,
  "items": [
    {
      "id": "todo-001",
      "project": "my_project",
      "title": "示例待办",
      "priority": "high",
      "completed": false,
      "summary": "背景描述",
      "checklist": [
        { "id": "c1", "text": "验收项 1", "done": false }
      ],
      "notes": "技术细节或文件路径",
      "conversationId": "",
      "conversationTitle": "",
      "externalLinks": [],
      "tags": [],
      "createdAt": "2026-12-02T08:00:00Z",
      "updatedAt": "2026-12-02T08:00:00Z"
    }
  ]
}
```
