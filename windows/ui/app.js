(() => {
  const TOKEN = document.querySelector('meta[name="agydock-token"]')?.getAttribute("content") || "";

  const PROJECT_PALETTE = [
    "#4ea6fc", "#f2994a", "#26b5cf", "#eb5757",
    "#a873f5", "#3dc285", "#f5c238", "#e86bba",
  ];
  const CHART_PALETTE = [
    "#5ea8ff", "#f59e56", "#5cd685", "#f472b6", "#a78bfa", "#38bdf8",
  ];
  const PRIO_META = {
    urgent: { label: "紧急", color: "#f04f4f" },
    high: { label: "高", color: "#f59930" },
    medium: { label: "中", color: "#40a0fa" },
    low: { label: "低", color: "#8f9eae" },
    none: { label: "普通", color: "#8b949e" },
  };
  const SVG_ICONS = {
    modeNormal: `<svg class="ui-ico" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"><rect x="2" y="2.5" width="12" height="11" rx="2.5"/><path d="M2 5.8h12"/></svg>`,
    modeFloating: `<svg class="ui-ico" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"><path d="M9.8 2.4 13.6 6.2 11.4 7.3 9.7 9.9 8.7 8.9 5.5 11.4 4.6 10.5 7.1 7.3 6.1 6.3 8.7 4.6Z"/><path d="M5.1 10.9 2.5 13.5"/></svg>`,
    modeDesktop: `<svg class="ui-ico" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"><rect x="2" y="3" width="9.5" height="7.5" rx="1.8"/><path d="M5 13h9V6.5"/></svg>`,
    monitor: `<svg class="ui-ico" style="width:12.5px;height:12.5px" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.55" stroke-linecap="round" stroke-linejoin="round"><rect x="2" y="2.8" width="12" height="8.2" rx="1.6"/><path d="M5.5 13.5h5M8 11v2.5"/></svg>`,
    laptop: `<svg class="ui-ico" style="width:12.5px;height:12.5px" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.55" stroke-linecap="round" stroke-linejoin="round"><rect x="3" y="3.2" width="10" height="7" rx="1.3"/><path d="M1.8 12.5h12.4"/></svg>`,
    checkDone: `<svg class="ui-ico" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round"><circle cx="8" cy="8" r="5.5" fill="currentColor" fill-opacity="0.14"/><path d="M5.6 8.2 7.2 9.8 10.5 6.4"/></svg>`,
    checkOpen: `<svg class="ui-ico" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.65"><circle cx="8" cy="8" r="5.5"/></svg>`,
    checkSquareDone: `<svg class="ui-ico" style="width:13px;height:13px" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.65" stroke-linecap="round" stroke-linejoin="round"><rect x="2.2" y="2.2" width="11.6" height="11.6" rx="2.6"/><path d="M5.2 8.2 7.1 10.1 10.8 5.9"/></svg>`,
    checkSquareOpen: `<svg class="ui-ico" style="width:13px;height:13px" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.6"><rect x="2.2" y="2.2" width="11.6" height="11.6" rx="2.6"/></svg>`,
    checkSmall: `<svg class="ui-ico" style="width:11.5px;height:11.5px" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round"><rect x="2" y="2" width="12" height="12" rx="3"/><path d="M5.2 8.2 7.1 10.1 10.8 5.9"/></svg>`,
    edit: `<svg class="ui-ico" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.55" stroke-linecap="round" stroke-linejoin="round"><path d="M10.8 2.8 13.2 5.2 6 12.4 3.2 13l.6-2.8Z"/></svg>`,
    trash: `<svg class="ui-ico" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.55" stroke-linecap="round" stroke-linejoin="round"><path d="M3 4.5h10M6.2 4.5V3h3.6v1.5M5 4.5l.6 8.5h4.8l.6-8.5"/></svg>`,
    externalLink: `<svg class="ui-ico" style="width:13px;height:13px" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.65" stroke-linecap="round" stroke-linejoin="round"><path d="M9.5 3h3.5v3.5"/><path d="M13 3 7.5 8.5"/><path d="M12.5 9.5V12A1.5 1.5 0 0 1 11 13.5H4A1.5 1.5 0 0 1 2.5 12V5A1.5 1.5 0 0 1 4 3.5h2.5"/></svg>`,
    chevronUp: `<svg class="ui-ico" style="width:13px;height:13px" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round"><path d="m4.5 9.8 3.5-3.6 3.5 3.6"/></svg>`,
    chevronDown: `<svg class="ui-ico" style="width:13px;height:13px" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round"><path d="m4.5 6.2 3.5 3.6 3.5-3.6"/></svg>`,
    checkMark: `<svg class="ui-ico" style="width:12.5px;height:12.5px;color:var(--accent)" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M3.5 8.3 6.5 11.3 12.5 4.8"/></svg>`,
  };

  const WINDOW_MODES = [
    { id: "normal", label: "普通窗口", iconSvg: SVG_ICONS.modeNormal },
    { id: "floating", label: "始终置顶", iconSvg: SVG_ICONS.modeFloating },
    { id: "desktop", label: "贴桌面层", iconSvg: SVG_ICONS.modeDesktop },
  ];

  const state = {
    section: "todo", // todo | token
    subTab: "stats", // stats | overview | analysis
    selectedProject: null,
    selectedRange: "last7Days",
    metricMode: "total", // total | net
    activityMode: "daily", // daily | weekly | cumulative
    heatmapPageOffset: 0, // 0=最近26周, 1=更早26周
    selectedHeatmapDay: null,
    analysisWindow: 7,
    analysisOffset: 0,
    analysisDimension: "source",
    toolWindow: 7,
    messageWindow: 7,
    messageDimension: "model",
    selectedDeviceId: null,
    expandedTodos: new Set(),
    expandedNotes: new Set(),
    expandedModels: new Set(),
    expandedConvs: new Set(),
    expandedWeeks: new Set(),
    showAllDays: false,
    showAllModels: false,
    showMoreConvs: false,

    prefs: {},
    todos: null,
    token: null,
    sync: null,
    launchAtLogin: { supported: false, enabled: false },
    capsuleMetrics: null,
    version: "2.0.7",
    editingTodo: null,
    pendingDeleteTodo: null,
    lastTokenFetchMs: 0,
    lastSyncCheckMs: 0,
    isWindowHovered: false,
    isWindowFocused: true,
    previewOpacity: null,
  };

  async function apiGet(path) {
    const res = await fetch(path, { cache: "no-store" });
    const data = await res.json();
    if (!res.ok) throw new Error(data.error || `HTTP ${res.status}`);
    return data;
  }

  async function apiPost(path, body = {}) {
    const res = await fetch(path, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "X-AgyDock-Token": TOKEN,
      },
      body: JSON.stringify(body),
    });
    const data = await res.json();
    if (!res.ok) throw new Error(data.error || `HTTP ${res.status}`);
    return data;
  }

  function esc(str) {
    return String(str ?? "")
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;");
  }

  function projectColor(name, idx) {
    if (typeof idx === "number" && idx >= 0) {
      return PROJECT_PALETTE[idx % PROJECT_PALETTE.length];
    }
    let h = 5381;
    for (let i = 0; i < name.length; i++) {
      h = ((h << 5) + h + name.charCodeAt(i)) >>> 0;
    }
    return PROJECT_PALETTE[h % PROJECT_PALETTE.length];
  }

  function chartColor(idx) {
    return CHART_PALETTE[Math.abs(idx) % CHART_PALETTE.length];
  }

  function fmtExact(v) {
    return Number(v || 0).toLocaleString("en-US");
  }

  function fmtCompact(v) {
    const n = Number(v || 0);
    const abs = Math.abs(n);
    const sign = n < 0 ? "-" : "";
    if (abs >= 1e8) return `${sign}${(abs / 1e8).toFixed(1)} 亿`;
    if (abs >= 1e4) {
      const wan = abs / 1e4;
      return `${sign}${wan >= 100 ? wan.toFixed(0) : wan.toFixed(1)} 万`;
    }
    return fmtExact(n);
  }

  function fmtDuration(seconds) {
    const total = Math.max(0, Math.round(Number(seconds || 0)));
    if (total === 0) return "0 分";
    if (total < 60) return "< 1 分";
    if (total >= 86400) {
      const d = Math.floor(total / 86400);
      const h = Math.floor((total % 86400) / 3600);
      return h > 0 ? `${d} 天 ${h} 小时` : `${d} 天`;
    }
    if (total >= 3600) {
      const h = Math.floor(total / 3600);
      const m = Math.floor((total % 3600) / 60);
      return m > 0 ? `${h} 小时 ${m} 分` : `${h} 小时`;
    }
    return `${Math.floor(total / 60)} 分`;
  }

  function fmtPct(r) {
    return `${(Number(r || 0) * 100).toFixed(1)}%`;
  }

  function fmtShare(r) {
    const v = Number(r || 0);
    if (v <= 0) return "0%";
    if (v < 0.001) return "<0.1%";
    return `${(v * 100).toFixed(1)}%`;
  }

  function compactModel(raw) {
    return String(raw || "").startsWith("gemini-") ? String(raw).slice(7) : String(raw || "");
  }

  function showBanner(msg) {
    const bar = document.getElementById("bannerBar");
    const txt = document.getElementById("bannerText");
    txt.textContent = msg;
    bar.classList.remove("hidden");
  }

  function tokenQueryString(includeDeviceId = true) {
    const q = new URLSearchParams({
      subTab: state.subTab,
      range: state.selectedRange,
      analysisWindow: String(state.analysisWindow),
      analysisOffset: String(state.analysisOffset),
      analysisDimension: state.analysisDimension,
      toolWindow: String(state.toolWindow),
      messageWindow: String(state.messageWindow),
      messageDimension: state.messageDimension,
    });
    if (includeDeviceId && state.selectedDeviceId) q.set("deviceId", state.selectedDeviceId);
    return q.toString();
  }

  function applyAppearancePrefs() {
    const p = state.prefs || {};
    let theme = p.theme || "system";
    if (theme === "system") {
      theme = window.matchMedia && window.matchMedia("(prefers-color-scheme: light)").matches ? "light" : "dark";
    }
    document.documentElement.setAttribute("data-theme", theme);
    document.documentElement.style.setProperty("--dock-scale", String(p.fontScale || 1.0));
    const fc = p.fontChoice || "system";
    let family = '"Segoe UI Variable Text", "Microsoft YaHei UI", "PingFang SC", system-ui, sans-serif';
    if (fc === "rounded") family = 'var(--dock-font-rounded)';
    else if (fc === "serif") family = 'var(--dock-font-serif)';
    else if (fc === "mono") family = 'var(--dock-font-mono)';
    document.documentElement.style.setProperty("--dock-font", family);

    // 同步设置面板控件
    const wm = WINDOW_MODES.find((m) => m.id === (p.windowMode || "normal")) || WINDOW_MODES[0];
    document.getElementById("windowModeIcon").innerHTML = wm.iconSvg;
    document.getElementById("windowModeLabel").textContent = wm.label;

    const themeLabelMap = { system: "跟随系统", dark: "深色", light: "浅色" };
    document.getElementById("themeValLabel").textContent = themeLabelMap[p.theme || "system"] || "跟随系统";
    document.querySelectorAll("[data-theme-choice]").forEach((el) => {
      el.classList.toggle("active", el.getAttribute("data-theme-choice") === (p.theme || "system"));
    });

    const idlePct = Math.round((p.desktopIdleOpacity ?? 0.62) * 100);
    const activePct = Math.round((p.activeOpacity ?? 1.0) * 100);
    const scalePct = Math.round((p.fontScale ?? 1.0) * 100);
    document.getElementById("idleOpacityLabel").textContent = `${idlePct}%`;
    document.getElementById("sliderIdleOpacity").value = String(idlePct);
    document.getElementById("activeOpacityLabel").textContent = `${activePct}%`;
    document.getElementById("sliderActiveOpacity").value = String(activePct);
    document.getElementById("fontScaleLabel").textContent = `${scalePct}%`;
    document.getElementById("sliderFontScale").value = String(scalePct);
    document.querySelectorAll("#fontScalePresets [data-scale]").forEach((el) => {
      el.classList.toggle("active", Math.abs(parseFloat(el.getAttribute("data-scale")) - (p.fontScale ?? 1.0)) < 0.02);
    });
    const fcLabelMap = { system: "系统默认", rounded: "圆润", serif: "衬线", mono: "等宽" };
    document.getElementById("fontChoiceLabel").textContent = fcLabelMap[fc] || fc;
    document.querySelectorAll("#fontPresetGroup [data-font]").forEach((el) => {
      el.classList.toggle("active", el.getAttribute("data-font") === fc);
    });

    document.getElementById("btnToggleCompleted").classList.toggle("active", Boolean(p.showCompleted));
  }

  function renderAll() {
    applyAppearancePrefs();
    renderHeader();
    renderTodos();
    renderToken();
    renderSyncSettings();
    renderCapsuleAndGeneralSettings();
  }

  function renderHeader() {
    document.getElementById("btnSectionTodo").classList.toggle("active", state.section === "todo");
    document.getElementById("btnSectionToken").classList.toggle("active", state.section === "token");
    document.getElementById("todoHeaderActions").classList.toggle("hidden", state.section !== "todo");
    document.getElementById("tokenHeaderActions").classList.toggle("hidden", state.section !== "token");
    document.getElementById("todoSection").classList.toggle("hidden", state.section !== "todo");
    document.getElementById("tokenSection").classList.toggle("hidden", state.section !== "token");
    document.getElementById("todoOpenBadge").textContent = String(state.todos?.openCount ?? 0);
  }

  function renderTodos() {
    const td = state.todos;
    if (!td) return;
    const projects = td.projects || [];
    if (state.selectedProject && !projects.some((p) => p.name === state.selectedProject)) {
      state.selectedProject = null;
    }

    const chipsEl = document.getElementById("projectChipsScroll");
    let chipsHtml = `<button type="button" class="chip-pill ${state.selectedProject === null ? "active" : ""}" data-proj="">
      <span class="dot-color" style="background:var(--accent)"></span>
      <span>全部</span>
      <span class="tabular">${td.openCount}</span>
    </button>`;
    projects.forEach((p, idx) => {
      const active = state.selectedProject === p.name ? "active" : "";
      const col = projectColor(p.name, idx);
      chipsHtml += `<button type="button" class="chip-pill ${active}" data-proj="${esc(p.name)}">
        <span class="dot-color" style="background:${col}"></span>
        <span>${esc(p.name)}</span>
        <span class="tabular">${p.openCount}</span>
      </button>`;
    });
    chipsEl.innerHTML = chipsHtml;
    document.getElementById("projectCountBadge").textContent = String(projects.length);

    const syncEnabled = Boolean(state.sync?.config?.enabled);
    const showRemoteBtn = syncEnabled || td.hasRemoteTodos || !td.showRemoteTodos;
    const rfBtn = document.getElementById("btnRemoteFilter");
    rfBtn.classList.toggle("hidden", !showRemoteBtn);
    rfBtn.classList.toggle("active", !td.showRemoteTodos);
    document.getElementById("remoteFilterIcon").innerHTML = td.showRemoteTodos ? SVG_ICONS.monitor : SVG_ICONS.laptop;
    document.getElementById("remoteFilterLabel").textContent = td.showRemoteTodos ? "全设备" : "仅本机";
    rfBtn.title = td.showRemoteTodos
      ? (td.remoteItemCount > 0 ? `当前显示全部设备（含 ${td.remoteItemCount} 条其他设备待办），点击切到仅本机` : "当前显示全部设备，点击切到仅本机")
      : `仅显示本机待办（已隐藏 ${td.remoteItemCount} 条其他设备待办），点击显示全部设备`;

    const listEl = document.getElementById("todoListScroll");
    const targetSections = (td.sections || []).filter((s) => !state.selectedProject || s.project === state.selectedProject);
    if (targetSections.length === 0) {
      if (!td.showRemoteTodos && td.remoteItemCount > 0) {
        listEl.innerHTML = `<div class="empty-state">
          <div>暂无本机待办（已隐藏 ${td.remoteItemCount} 条其他设备待办）</div>
          <button type="button" class="btn-secondary-sm" id="btnRestoreRemoteTodos">显示全部设备</button>
        </div>`;
        document.getElementById("btnRestoreRemoteTodos")?.addEventListener("click", () => toggleShowRemoteTodos(true));
      } else {
        listEl.innerHTML = `<div class="empty-state">${td.showCompleted ? "暂无待办记录" : "当前筛选下所有待办均已完成"}</div>`;
      }
      return;
    }

    let html = "";
    targetSections.forEach((sec) => {
      const pIdx = projects.findIndex((p) => p.name === sec.project);
      if (state.selectedProject === null) {
        html += `<div class="proj-group-header">
          <span class="dot-color" style="background:${projectColor(sec.project, pIdx)}"></span>
          <span>${esc(sec.project)}</span>
          <span class="proj-group-count">(${sec.items.length})</span>
        </div>`;
      }
      sec.items.forEach((item) => {
        const exp = state.expandedTodos.has(item.id);
        const notesExp = state.expandedNotes.has(item.id);
        const pm = PRIO_META[item.priority] || PRIO_META.none;
        const checks = item.checklist || [];
        const doneCnt = checks.filter((c) => c.done).length;
        const isWinDev = String(item.sourceDeviceId || "").toLowerCase().startsWith("win-");

        html += `<div class="dock-card todo-card ${item.completed ? "completed" : ""}" data-todo-id="${esc(item.id)}">
          <div class="todo-head">
            <button type="button" class="todo-check-btn" data-action="toggle" data-id="${esc(item.id)}" style="color:${item.completed ? "var(--green)" : pm.color}">
              ${item.completed ? SVG_ICONS.checkDone : SVG_ICONS.checkOpen}
            </button>
            <div class="todo-main" data-action="expand" data-id="${esc(item.id)}">
              <div class="todo-title">${esc(item.title)}</div>
              <div class="todo-meta">
                ${item.priority !== "none" ? `<span class="tag-chip" style="color:${pm.color};background:${pm.color}26">${pm.label}</span>` : ""}
                ${checks.length ? `<span class="tag-chip tabular">${SVG_ICONS.checkSmall} ${doneCnt}/${checks.length}</span>` : ""}
                ${!item.isLocal ? `<span class="tag-chip">${isWinDev ? SVG_ICONS.monitor : SVG_ICONS.laptop} ${esc(item.resolvedDeviceName)}</span>` : ""}
                ${item.conversationTitle ? `<button type="button" class="tag-chip conv-btn" data-action="copy-conv" data-id="${esc(item.id)}" title="点击复制对话标题"><span>${esc(item.conversationTitle)}</span> ${SVG_ICONS.externalLink}</button>` : ""}
              </div>
            </div>
            ${item.conversationId ? `<button type="button" class="icon-btn" data-action="copy-conv" data-id="${esc(item.id)}" title="复制对话信息">${SVG_ICONS.externalLink}</button>` : ""}
            <button type="button" class="icon-btn" data-action="expand" data-id="${esc(item.id)}" title="展开详情">${exp ? SVG_ICONS.chevronUp : SVG_ICONS.chevronDown}</button>
          </div>
          ${exp ? `<div class="todo-details">
            ${item.summary ? `<div class="todo-summary">${esc(item.summary)}</div>` : ""}
            ${checks.length ? `<div class="checklist-box">
              <div class="checklist-title">验收清单</div>
              ${checks.map((c) => `<button type="button" class="check-row ${c.done ? "done" : ""}" data-action="toggle-check" data-id="${esc(item.id)}" data-cid="${esc(c.id)}">
                <span style="color:${c.done ? "var(--green)" : "var(--text-secondary)"};display:inline-flex;margin-top:1px">${c.done ? SVG_ICONS.checkSquareDone : SVG_ICONS.checkSquareOpen}</span>
                <span>${esc(c.text)}</span>
              </button>`).join("")}
            </div>` : ""}
            ${item.notes ? `<div>
              <button type="button" class="notes-toggle" data-action="toggle-notes" data-id="${esc(item.id)}">${notesExp ? "▾" : "▸"} 技术备注与路径</button>
              ${notesExp ? `<pre class="notes-pre">${esc(item.notes)}</pre>` : ""}
            </div>` : ""}
            <div class="todo-actions">
              ${item.conversationId ? `<button type="button" class="btn-primary-sm" data-action="copy-conv" data-id="${esc(item.id)}">复制对话</button>` : ""}
              ${item.conversationId ? `<button type="button" class="btn-secondary-sm" data-action="copy-cid" data-id="${esc(item.id)}">复制 ID</button>` : ""}
              <div class="header-spacer"></div>
              <button type="button" class="icon-btn" data-action="edit" data-id="${esc(item.id)}" title="编辑">${SVG_ICONS.edit}</button>
              <button type="button" class="icon-btn" data-action="delete" data-id="${esc(item.id)}" style="color:var(--red)" title="删除">${SVG_ICONS.trash}</button>
            </div>
          </div>` : ""}
        </div>`;
      });
    });
    listEl.innerHTML = html;
  }

  function renderToken() {
    const tk = state.token;
    document.querySelectorAll("#tokenSubTabs .seg-btn").forEach((b) => {
      b.classList.toggle("active", b.getAttribute("data-subtab") === state.subTab);
    });
    document.getElementById("tokenRangeBar").classList.toggle("hidden", state.subTab !== "stats");
    document.querySelectorAll("#tokenRangeBar [data-range]").forEach((b) => {
      b.classList.toggle("active", b.getAttribute("data-range") === state.selectedRange);
    });

    if (!tk) return;
    const errBanner = document.getElementById("tokenErrorBanner");
    if (tk.lastError) {
      document.getElementById("tokenErrorText").textContent = tk.lastError;
      errBanner.classList.remove("hidden");
    } else {
      errBanner.classList.add("hidden");
    }

    const rightMeta = document.getElementById("tokenRightMeta");
    const devices = tk.devices || [];
    if (devices.length > 1) {
      const selDev = devices.find((d) => d.id === state.selectedDeviceId);
      const label = selDev ? selDev.name : `全部设备 (${devices.length})`;
      rightMeta.innerHTML = `<button type="button" class="picker-pill" id="btnDeviceMenu">${SVG_ICONS.monitor} <span>${esc(label)}</span> ▾</button>`;
      document.getElementById("btnDeviceMenu")?.addEventListener("click", (e) => {
        e.stopPropagation();
        toggleDeviceMenu();
      });
    } else if (state.subTab === "stats" && tk.stats?.dailyRows?.length) {
      rightMeta.innerHTML = `<span class="meta-right-txt">${tk.stats.dailyRows.length} 天有记录</span>`;
    } else if (tk.overview?.totalCalls > 0) {
      rightMeta.innerHTML = `<span class="meta-right-txt">${fmtExact(tk.overview.totalCalls)} 次调用</span>`;
    } else {
      rightMeta.innerHTML = "";
    }

    document.getElementById("tokenFooterStatus").textContent = tk.isScanning
      ? "正在增量扫描…"
      : `${tk.scopeBadgeText || ""} · ${tk.lastUpdatedText || ""}`;

    const cloudBtn = document.getElementById("btnFooterCloudSync");
    cloudBtn.classList.toggle("hidden", !state.sync?.config?.enabled);
    cloudBtn.disabled = Boolean(state.sync?.isSyncing);
    cloudBtn.style.color = state.sync?.lastSyncError ? "var(--orange)" : "var(--accent)";
    cloudBtn.title = state.sync?.lastSyncError || `立即与 Google Drive 同步（${state.sync?.lastSyncedText || ""}）`;

    const container = document.getElementById("tokenScrollContent");
    if ((tk.overview?.totalCalls || 0) === 0) {
      const isRemoteSel = Boolean(state.selectedDeviceId && devices.some((d) => d.id === state.selectedDeviceId && !d.isLocal));
      container.innerHTML = `<div class="empty-state">${isRemoteSel ? "该设备暂无 Token 记录" : "暂未检测到本地 Token 记录"}</div>`;
      return;
    }

    if (state.subTab === "stats") {
      container.innerHTML = renderTokenStats(tk.stats);
      bindStatsInteractions();
    } else if (state.subTab === "overview") {
      container.innerHTML = renderTokenOverview(tk);
      bindOverviewInteractions(tk);
    } else {
      container.innerHTML = renderTokenAnalysis(tk);
      bindAnalysisInteractions(tk);
    }
  }

  function renderTokenStats(s) {
    const t = s.totals;
    const isNet = state.metricMode === "net";
    const dailyRows = s.dailyRows || [];
    const shownDays = state.showAllDays ? dailyRows : dailyRows.slice(0, 14);
    const maxDay = Math.max(1, ...shownDays.map((r) => isNet ? r.totals.netTokens : r.totals.totalTokens));
    const modelRows = s.modelRows || [];
    const shownModels = state.showAllModels ? modelRows : modelRows.slice(0, 6);
    const maxModel = Math.max(1, ...modelRows.map((m) => m.totals.totalTokens));

    return `
      <div class="kpi-grid-2">
        <div class="dock-card kpi-box" title="精确总计：${fmtExact(t.totalTokens)} Token">
          <div class="kpi-title"><span class="dot-color" style="background:#5ea8ff"></span>总 Token</div>
          <div class="kpi-val">${fmtCompact(t.totalTokens)}</div>
          <div class="kpi-sub">含缓存读取</div>
        </div>
        <div class="dock-card kpi-box" title="净输入 ${fmtExact(t.inputTokens)} · 输出 ${fmtExact(t.outputTokens)}">
          <div class="kpi-title"><span class="dot-color" style="background:#5cd685"></span>净消耗</div>
          <div class="kpi-val">${fmtCompact(t.netTokens)}</div>
          <div class="kpi-sub">入 ${fmtCompact(t.inputTokens)} · 出 ${fmtCompact(t.outputTokens)}</div>
        </div>
        <div class="dock-card kpi-box" title="精确缓存读取：${fmtExact(t.cacheReadTokens)}">
          <div class="kpi-title"><span class="dot-color" style="background:#38bdf8"></span>缓存读取</div>
          <div class="kpi-val">${fmtCompact(t.cacheReadTokens)}</div>
          <div class="kpi-sub">命中率 ${fmtPct(t.cacheHitRate)}</div>
        </div>
        <div class="dock-card kpi-box">
          <div class="kpi-title"><span class="dot-color" style="background:#f59e56"></span>调用次数</div>
          <div class="kpi-val">${fmtExact(t.calls)}</div>
          <div class="kpi-sub">覆盖 ${s.activeConversationCount} / ${s.totalConversationCount} 会话</div>
        </div>
      </div>

      <div class="dock-card">
        <div class="card-head">
          <span class="card-title">每日趋势 ${dailyRows.length ? `<span class="card-sub">(${dailyRows.length} 天)</span>` : ""}</span>
          <div style="display:flex;align-items:center;gap:6px">
            ${dailyRows.length > 14 ? `<button type="button" class="btn-secondary-sm" id="btnToggleAllDays">${state.showAllDays ? "收起" : "展开全部"}</button>` : ""}
            <div class="seg-control compact">
              <button type="button" class="seg-btn ${!isNet ? "active" : ""}" data-metric="total">总计</button>
              <button type="button" class="seg-btn ${isNet ? "active" : ""}" data-metric="net">去缓存</button>
            </div>
          </div>
        </div>
        ${dailyRows.length === 0 ? `<div class="card-sub">该区间暂无记录</div>` : shownDays.map((r) => {
          const val = isNet ? r.totals.netTokens : r.totals.totalTokens;
          const pct = Math.max(3, (val / maxDay) * 100);
          return `<div class="daily-trend-row" title="${esc(r.shortLabel)} · ${fmtExact(val)} Token（${fmtExact(r.totals.calls)} 次）">
            <span class="daily-date">${esc(r.shortLabel)}</span>
            <div class="daily-bar-track"><div class="daily-bar-fill" style="width:${pct.toFixed(1)}%"></div></div>
            <span class="daily-vals"><strong>${fmtCompact(val)}</strong><span class="card-sub">${fmtExact(r.totals.calls)} 次</span></span>
          </div>`;
        }).join("")}
      </div>

      <div class="dock-card">
        <div class="card-head">
          <span class="card-title">模型分布 (${modelRows.length})</span>
          ${modelRows.length > 6 ? `<button type="button" class="btn-secondary-sm" id="btnToggleAllModels">${state.showAllModels ? "收起" : "展开全部"}</button>` : ""}
        </div>
        ${shownModels.map((m, idx) => {
          const exp = state.expandedModels.has(m.model);
          const col = chartColor(idx);
          const pct = Math.max(1.5, (m.totals.totalTokens / maxModel) * 100);
          return `<div class="bar-row" data-model-row="${esc(m.model)}">
            <div class="bar-row-top">
              <div class="bar-row-name"><span class="dot-color" style="background:${col}"></span><span class="mono">${esc(m.model)}</span></div>
              <span class="bar-row-vals"><strong>${fmtCompact(m.totals.totalTokens)}</strong><span class="card-sub">${fmtPct(m.share)}</span></span>
            </div>
            <div class="progress-track"><div class="progress-fill" style="width:${pct.toFixed(1)}%;background:${col}"></div></div>
            ${exp ? `<div class="row-detail-drawer tabular">
              <div>入 ${fmtExact(m.totals.inputTokens)} · 缓存 ${fmtExact(m.totals.cacheReadTokens)} · 出 ${fmtExact(m.totals.outputTokens)}</div>
              <div>调用 ${fmtExact(m.totals.calls)} 次 · 命中率 ${fmtPct(m.totals.cacheHitRate)}</div>
            </div>` : ""}
          </div>`;
        }).join("")}
      </div>

      ${(s.topConversations || []).length ? `<div class="dock-card">
        <div class="card-head"><span class="card-title">消耗最高对话 Top 5</span></div>
        ${s.topConversations.map((c, idx) => `<div class="top-conv-row">
          <span class="top-conv-rank">${idx + 1}</span>
          <div class="top-conv-body">
            <div class="top-conv-title" title="${esc(c.title)}">${esc(c.title)}${!c.isLocalDevice && c.deviceName ? ` <span class="tag-chip" style="margin-left:5px">${esc(c.deviceName)}</span>` : ""}</div>
            <div class="top-conv-meta">
              <span class="top-conv-total">${fmtCompact(c.totals.totalTokens)}</span>
              <span>净 ${fmtCompact(c.totals.netTokens)}</span>
              <span>${fmtExact(c.totals.calls)} 次</span>
            </div>
          </div>
          <button type="button" class="top-conv-btn" data-copy-conv="${esc(c.title)}" title="复制对话标题">${SVG_ICONS.externalLink}</button>
        </div>`).join("")}
      </div>` : ""}
    `;
  }

  function bindStatsInteractions() {
    document.querySelectorAll("[data-metric]").forEach((b) => {
      b.addEventListener("click", () => {
        state.metricMode = b.getAttribute("data-metric");
        renderToken();
      });
    });
    document.getElementById("btnToggleAllDays")?.addEventListener("click", () => {
      state.showAllDays = !state.showAllDays;
      renderToken();
    });
    document.getElementById("btnToggleAllModels")?.addEventListener("click", () => {
      state.showAllModels = !state.showAllModels;
      renderToken();
    });
    document.querySelectorAll("[data-model-row]").forEach((el) => {
      el.addEventListener("click", () => {
        const m = el.getAttribute("data-model-row");
        if (state.expandedModels.has(m)) state.expandedModels.delete(m);
        else state.expandedModels.add(m);
        renderToken();
      });
    });
    document.querySelectorAll("[data-copy-conv]").forEach((el) => {
      el.addEventListener("click", () => {
        const t = el.getAttribute("data-copy-conv") || "";
        navigator.clipboard?.writeText(t);
        showBanner(`已复制对话标题：「${t}」`);
      });
    });
  }

  function renderTokenOverview(tk) {
    const o = tk.overview;
    const mode = state.activityMode;
    let activityBody = "";

    if (mode === "daily") {
      const weeks = tk.heatmapWeeks || [];
      const windowSize = 26;
      const maxOff = Math.max(0, Math.ceil(weeks.length / windowSize) - 1);
      state.heatmapPageOffset = Math.min(state.heatmapPageOffset, maxOff);
      const endIdx = weeks.length - state.heatmapPageOffset * windowSize;
      const startIdx = Math.max(0, endIdx - windowSize);
      const slice = weeks.slice(startIdx, endIdx);

      const cellSz = 10, gap = 3, step = 13;
      const w = Math.max(100, slice.length * step + 22);
      const h = 7 * step + 18;
      let rects = "";
      const dayLabels = { 0: "一", 2: "三", 4: "五" };
      for (const r of [0, 2, 4]) {
        rects += `<text x="0" y="${r * step + 9}" fill="var(--text-tertiary)" font-size="9">${dayLabels[r]}</text>`;
      }
      slice.forEach((wk, colIdx) => {
        const x = 18 + colIdx * step;
        if (wk.monthLabel) {
          rects += `<text x="${x}" y="${7 * step + 12}" fill="var(--text-tertiary)" font-size="9">${esc(wk.monthLabel)}</text>`;
        }
        (wk.cells || []).forEach((cell, rowIdx) => {
          if (!cell) return;
          const y = rowIdx * step;
          const sel = state.selectedHeatmapDay?.day === cell.day ? `stroke="#fff" stroke-width="1.4"` : "";
          rects += `<rect x="${x}" y="${y}" width="${cellSz}" height="${cellSz}" rx="2.5" fill="var(--heat-${cell.level})" ${sel} data-heat-day="${esc(cell.day)}" style="cursor:pointer"><title>${esc(cell.day)} · ${fmtCompact(cell.totals.totalTokens)} (${fmtExact(cell.totals.calls)} 次)</title></rect>`;
        });
      });

      const d = state.selectedHeatmapDay;
      activityBody = `
        <div style="display:flex;align-items:center;justify-content:space-between;margin-bottom:4px">
          <span class="card-sub">近 52 周热力图（每格 1 天）</span>
          <div style="display:flex;gap:4px">
            <button type="button" class="nav-arrow-btn" id="btnHeatPrev" ${state.heatmapPageOffset >= maxOff ? "disabled" : ""}>‹</button>
            <button type="button" class="nav-arrow-btn" id="btnHeatNext" ${state.heatmapPageOffset <= 0 ? "disabled" : ""}>›</button>
          </div>
        </div>
        <div class="heatmap-wrap"><svg width="${w}" height="${h}" viewBox="0 0 ${w} ${h}">${rects}</svg></div>
        <div class="heatmap-legend">
          <span>少</span>
          ${[0, 1, 2, 3, 4].map((lv) => `<span class="heat-sq" style="background:var(--heat-${lv})"></span>`).join("")}
          <span>多</span>
        </div>
        ${d ? `<div class="day-detail-strip">
          <div class="day-detail-top"><span>${esc(d.day)}</span><span class="tabular">总 ${fmtCompact(d.totals.totalTokens)} · ${fmtExact(d.totals.calls)} 次</span></div>
          <div class="day-detail-grid">
            <span>入 ${fmtCompact(d.totals.inputTokens)}</span>
            <span>缓存 ${fmtCompact(d.totals.cacheReadTokens)}</span>
            <span>出 ${fmtCompact(d.totals.outputTokens)}</span>
          </div>
        </div>` : ""}
      `;
    } else if (mode === "weekly") {
      const bars = tk.weeklyBars || [];
      const maxVal = Math.max(1, ...bars.map((b) => b.totals.totalTokens));
      const bw = 20, gap = 8, leftPad = 42, chartH = 110;
      const svgW = leftPad + bars.length * (bw + gap);
      let bodySvg = "";
      [1, 0.5, 0].forEach((r) => {
        const y = 10 + (1 - r) * (chartH - 26);
        bodySvg += `<line x1="${leftPad}" y1="${y}" x2="${svgW}" y2="${y}" stroke="var(--border-subtle)" stroke-dasharray="2,2" />`;
        if (r > 0) bodySvg += `<text x="0" y="${y + 3}" fill="var(--text-tertiary)" font-size="9">${esc(fmtCompact(Math.round(maxVal * r)))}</text>`;
      });
      bars.forEach((b, idx) => {
        const x = leftPad + idx * (bw + gap);
        const h = Math.max(2, (b.totals.totalTokens / maxVal) * (chartH - 26));
        const y = 10 + (chartH - 26) - h;
        bodySvg += `<rect x="${x}" y="${y}" width="${bw}" height="${h}" rx="4" fill="#3b82f6"><title>${esc(b.label)} 周：${fmtCompact(b.totals.totalTokens)}</title></rect>`;
        if (idx % 2 === 0 || idx === bars.length - 1) {
          bodySvg += `<text x="${x + bw / 2}" y="${chartH - 3}" text-anchor="middle" fill="var(--text-tertiary)" font-size="9">${esc(b.label)}</text>`;
        }
      });
      activityBody = `<div class="heatmap-wrap"><svg width="${svgW}" height="${chartH}" viewBox="0 0 ${svgW} ${chartH}">${bodySvg}</svg></div>`;
    } else {
      const pts = tk.cumulativePoints || [];
      const maxY = Math.max(1, ...pts.map((p) => p.cumulativeTokens));
      const w = 360, h = 120, padL = 44, padR = 8, padT = 10, padB = 20;
      const plotW = w - padL - padR, plotH = h - padT - padB;
      const coords = pts.map((p, i) => {
        const x = padL + (pts.length > 1 ? (i / (pts.length - 1)) * plotW : plotW / 2);
        const y = padT + (1 - p.cumulativeTokens / maxY) * plotH;
        return [x, y];
      });
      const linePath = coords.map(([x, y], i) => `${i === 0 ? "M" : "L"}${x.toFixed(1)},${y.toFixed(1)}`).join(" ");
      const areaPath = coords.length
        ? `${linePath} L${coords[coords.length - 1][0].toFixed(1)},${(padT + plotH).toFixed(1)} L${coords[0][0].toFixed(1)},${(padT + plotH).toFixed(1)} Z`
        : "";
      activityBody = `<svg width="100%" viewBox="0 0 ${w} ${h}">
        <defs><linearGradient id="cumGrad" x1="0" y1="0" x2="0" y2="1"><stop offset="0%" stop-color="#3b82f6" stop-opacity="0.38"/><stop offset="100%" stop-color="#3b82f6" stop-opacity="0.02"/></linearGradient></defs>
        <text x="0" y="${padT + 8}" fill="var(--text-tertiary)" font-size="9">${esc(fmtCompact(maxY))}</text>
        <path d="${areaPath}" fill="url(#cumGrad)" />
        <path d="${linePath}" fill="none" stroke="#3b82f6" stroke-width="2" />
        ${pts.length ? `<text x="${padL}" y="${h - 4}" fill="var(--text-tertiary)" font-size="9">${esc(pts[0].shortLabel)}</text>
        <text x="${w - padR}" y="${h - 4}" text-anchor="end" fill="var(--text-tertiary)" font-size="9">${esc(pts[pts.length - 1].shortLabel)}</text>` : ""}
      </svg>`;
    }

    const topModels = (o.topModels || []).slice(0, 4);
    const maxM = Math.max(1, ...topModels.map((m) => m.totals.totalTokens));
    return `
      <div class="dock-card" style="padding:4px 0">
        <div class="overview-grid-3">
          <div class="ov-cell"><div class="ov-val">${fmtCompact(o.totalTokens)}</div><div class="ov-lbl">累计 Token 数</div></div>
          <div class="ov-cell"><div class="ov-val">${fmtCompact(o.peakDayTokens)}</div><div class="ov-lbl">峰值 Token 数</div></div>
          <div class="ov-cell"><div class="ov-val">${fmtDuration(o.longestActiveSeconds)}</div><div class="ov-lbl">最长聊天时长</div></div>
          <div class="ov-cell"><div class="ov-val">${o.currentStreakDays} 天</div><div class="ov-lbl">当前连续天数</div></div>
          <div class="ov-cell"><div class="ov-val">${o.longestStreakDays} 天</div><div class="ov-lbl">最长连续天数</div></div>
          <div class="ov-cell"><div class="ov-val">${fmtPct(o.cacheHitRate)}</div><div class="ov-lbl">缓存命中率</div></div>
        </div>
      </div>

      <div class="dock-card">
        <div class="card-head">
          <span class="card-title">Token 活动</span>
          <div class="seg-control compact">
            <button type="button" class="seg-btn ${mode === "daily" ? "active" : ""}" data-act="daily">每日</button>
            <button type="button" class="seg-btn ${mode === "weekly" ? "active" : ""}" data-act="weekly">每周</button>
            <button type="button" class="seg-btn ${mode === "cumulative" ? "active" : ""}" data-act="cumulative">累计</button>
          </div>
        </div>
        ${activityBody}
      </div>

      <div class="dock-card">
        <div class="card-head">
          <span class="card-title">热门模型</span>
          <button type="button" class="btn-secondary-sm" id="btnGoAnalysis">查看完整分析 →</button>
        </div>
        ${topModels.map((m, idx) => {
          const col = chartColor(idx);
          const pct = Math.max(2, (m.totals.totalTokens / maxM) * 100);
          return `<div class="bar-row">
            <div class="bar-row-top">
              <div class="bar-row-name"><span class="dot-color" style="background:${col}"></span><span class="mono">${esc(m.model)}</span></div>
              <span class="bar-row-vals"><strong>${fmtCompact(m.totals.totalTokens)}</strong><span class="card-sub">${fmtPct(m.share)}</span></span>
            </div>
            <div class="progress-track"><div class="progress-fill" style="width:${pct.toFixed(1)}%;background:${col}"></div></div>
          </div>`;
        }).join("")}
      </div>
    `;
  }

  function bindOverviewInteractions(tk) {
    document.querySelectorAll("[data-act]").forEach((b) => {
      b.addEventListener("click", () => {
        state.activityMode = b.getAttribute("data-act");
        renderToken();
      });
    });
    document.getElementById("btnHeatPrev")?.addEventListener("click", () => {
      state.heatmapPageOffset += 1;
      renderToken();
    });
    document.getElementById("btnHeatNext")?.addEventListener("click", () => {
      state.heatmapPageOffset = Math.max(0, state.heatmapPageOffset - 1);
      renderToken();
    });
    document.querySelectorAll("[data-heat-day]").forEach((el) => {
      el.addEventListener("click", () => {
        const day = el.getAttribute("data-heat-day");
        for (const wk of tk.heatmapWeeks || []) {
          const found = (wk.cells || []).find((c) => c && c.day === day);
          if (found) {
            state.selectedHeatmapDay = found;
            renderToken();
            break;
          }
        }
      });
    });
    document.getElementById("btnGoAnalysis")?.addEventListener("click", () => {
      state.subTab = "analysis";
      refreshTokenView();
    });
  }

  function renderMultiLineSvg(chart) {
    const keys = chart.dayKeys || [];
    const series = chart.series || [];
    const maxVal = Math.max(1, ...series.flatMap((s) => s.values || [0]));
    const w = 360, h = 115, padL = 36, padR = 10, padT = 10, padB = 20;
    const plotW = w - padL - padR, plotH = h - padT - padB;
    let svg = "";
    [1, 0.5, 0].forEach((r) => {
      const y = padT + (1 - r) * plotH;
      svg += `<line x1="${padL}" y1="${y}" x2="${w - padR}" y2="${y}" stroke="var(--border-subtle)" />`;
      svg += `<text x="0" y="${y + 3}" fill="var(--text-tertiary)" font-size="9">${fmtExact(Math.round(maxVal * r))}</text>`;
    });
    series.forEach((s) => {
      const col = chartColor(s.colorIndex);
      const pts = (s.values || []).map((val, i) => {
        const x = padL + (keys.length > 1 ? (i / (keys.length - 1)) * plotW : plotW / 2);
        const y = padT + (1 - val / maxVal) * plotH;
        return `${i === 0 ? "M" : "L"}${x.toFixed(1)},${y.toFixed(1)}`;
      }).join(" ");
      svg += `<path d="${pts}" fill="none" stroke="${col}" stroke-width="1.8" />`;
    });
    if ((chart.dayLabels || []).length) {
      svg += `<text x="${padL}" y="${h - 4}" fill="var(--text-tertiary)" font-size="9">${esc(chart.dayLabels[0])}</text>`;
      svg += `<text x="${w - padR}" y="${h - 4}" text-anchor="end" fill="var(--text-tertiary)" font-size="9">${esc(chart.dayLabels[chart.dayLabels.length - 1])}</text>`;
    }
    const legendHtml = series.map((s) => `
      <div class="legend-item" style="border-left-color:${chartColor(s.colorIndex)}">
        <span class="legend-label">${esc(s.label)}</span>
        <span class="legend-val">${fmtExact(s.total)}</span>
      </div>
    `).join("");
    return `<svg width="100%" viewBox="0 0 ${w} ${h}">${svg}</svg><div class="legend-grid-2">${legendHtml}</div>`;
  }

  function renderTokenAnalysis(tk) {
    const a = tk.analysis;
    const cols = a.columns || [];
    const maxCol = Math.max(1, ...cols.map((c) => c.totalTokens));
    const leftPad = 42, plotW = 310, plotH = 110, svgW = leftPad + plotW, svgH = 132;
    const colStep = cols.length ? plotW / cols.length : 12;
    const barW = Math.max(4, colStep * 0.66);

    let stackedSvg = "";
    [1, 0.5, 0].forEach((r) => {
      const y = 10 + (1 - r) * (plotH - 14);
      stackedSvg += `<line x1="${leftPad}" y1="${y}" x2="${svgW}" y2="${y}" stroke="var(--border-subtle)" stroke-dasharray="2,2" />`;
      if (r > 0) stackedSvg += `<text x="0" y="${y + 3}" fill="var(--text-tertiary)" font-size="9">${esc(fmtCompact(Math.round(maxCol * r)))}</text>`;
    });
    cols.forEach((c, idx) => {
      const x = leftPad + idx * colStep + (colStep - barW) / 2;
      let curY = 10 + (plotH - 14);
      (c.segments || []).forEach((seg) => {
        const sh = Math.max(1, (seg.tokens / maxCol) * (plotH - 14));
        curY -= sh;
        stackedSvg += `<rect x="${x.toFixed(1)}" y="${curY.toFixed(1)}" width="${barW.toFixed(1)}" height="${sh.toFixed(1)}" fill="${chartColor(seg.colorIndex)}"><title>${esc(c.day)} · ${esc(seg.category)}: ${fmtCompact(seg.tokens)}</title></rect>`;
      });
    });
    if (cols.length) {
      stackedSvg += `<text x="${leftPad}" y="${svgH - 4}" fill="var(--text-tertiary)" font-size="9">${esc(cols[0].shortLabel)}</text>`;
      stackedSvg += `<text x="${svgW - 2}" y="${svgH - 4}" text-anchor="end" fill="var(--text-tertiary)" font-size="9">${esc(cols[cols.length - 1].shortLabel)}</text>`;
    }

    const convs = a.conversations || [];
    const shownConvs = state.showMoreConvs ? convs : convs.slice(0, 6);
    const maxConv = Math.max(1, ...convs.map((c) => c.totals.totalTokens));
    const weeks = tk.weeklyGroups || [];
    const maxWeek = Math.max(1, ...weeks.map((w) => w.totalTokens));

    return `
      <div class="dock-card">
        <div class="card-head">
          <span class="card-title">用量历史记录</span>
          <div style="display:flex;align-items:center;gap:4px">
            <select id="selAnalysisDim" class="dim-select">
              <option value="source" ${state.analysisDimension === "source" ? "selected" : ""}>按来源</option>
              <option value="model" ${state.analysisDimension === "model" ? "selected" : ""}>按模型</option>
              <option value="tokenType" ${state.analysisDimension === "tokenType" ? "selected" : ""}>按类型</option>
            </select>
            <div class="seg-control compact">
              <button type="button" class="seg-btn ${state.analysisWindow === 7 ? "active" : ""}" data-aw="7">7 天</button>
              <button type="button" class="seg-btn ${state.analysisWindow === 30 ? "active" : ""}" data-aw="30">30 天</button>
            </div>
          </div>
        </div>
        <div style="display:flex;align-items:center;justify-content:space-between;margin-bottom:6px">
          <span class="card-sub tabular">${esc(a.startDateLabel)} – ${esc(a.endDateLabel)} · 共 ${fmtCompact(a.windowTotals.totalTokens)}</span>
          <div style="display:flex;gap:4px">
            <button type="button" class="nav-arrow-btn" id="btnAnalysisPrev" ${a.canGoPrev ? "" : "disabled"}>‹</button>
            <button type="button" class="nav-arrow-btn" id="btnAnalysisNext" ${a.canGoNext ? "" : "disabled"}>›</button>
          </div>
        </div>
        <svg width="100%" viewBox="0 0 ${svgW} ${svgH}">${stackedSvg}</svg>
        <div class="legend-grid-2">
          ${(a.legend || []).map((l) => `<div class="legend-item" style="border-left-color:${chartColor(l.colorIndex)}">
            <span class="legend-label">${esc(l.category)}</span>
            <span class="legend-val">${fmtShare(l.share)}</span>
          </div>`).join("")}
        </div>
      </div>

      <div class="dock-card">
        <div class="card-head">
          <span class="card-title">聊天用量排行</span>
          <span class="card-sub">${convs.length} 个会话</span>
        </div>
        ${shownConvs.map((c) => {
          const exp = state.expandedConvs.has(c.conversationId);
          const barPct = Math.max(2, (c.totals.totalTokens / maxConv) * 100);
          return `<div class="bar-row" data-conv-row="${esc(c.conversationId)}">
            <div class="bar-row-top">
              <div class="bar-row-name"><span>${esc(c.title)}</span>${!c.isLocalDevice && c.deviceName ? `<span class="tag-chip">${esc(c.deviceName)}</span>` : ""}</div>
              <span class="bar-row-vals"><strong>${fmtCompact(c.totals.totalTokens)}</strong><span class="card-sub">${fmtShare(c.share)}</span></span>
            </div>
            <div class="progress-track"><div class="progress-fill" style="width:${barPct.toFixed(1)}%;background:#5ea8ff"></div></div>
            ${exp ? `<div class="row-detail-drawer tabular">
              <div>入 ${fmtCompact(c.totals.inputTokens)} · 缓存 ${fmtCompact(c.totals.cacheReadTokens)} · 出 ${fmtCompact(c.totals.outputTokens)}</div>
              <div>调用 ${fmtExact(c.totals.calls)} 次 · 活跃 ${fmtDuration(c.activeSeconds)}</div>
              ${(c.topModels || []).length ? `<div>主力：${c.topModels.map((m) => `${compactModel(m.model)} (${fmtCompact(m.tokens)})`).join(" · ")}</div>` : ""}
            </div>` : ""}
          </div>`;
        }).join("")}
        ${convs.length > 6 ? `<div style="margin-top:6px"><button type="button" class="btn-secondary-sm" id="btnToggleMoreConvs">${state.showMoreConvs ? "收起" : `显示全部 (${convs.length})`}</button></div>` : ""}
      </div>

      <div class="dock-card">
        <div class="card-head"><span class="card-title">每周用量</span></div>
        ${weeks.map((w) => {
          const exp = state.expandedWeeks.has(w.id);
          const pct = w.totalTokens > 0 ? Math.max(2, (w.totalTokens / maxWeek) * 100) : 0;
          return `<div class="bar-row" data-week-row="${esc(w.id)}">
            <div class="bar-row-top">
              <span class="tabular">${exp ? "▾" : "▸"} ${esc(w.rangeLabel)}</span>
              <span class="bar-row-vals">${w.totalTokens > 0 ? `<strong>${fmtCompact(w.totalTokens)}</strong>` : `<span class="card-sub">暂无数据</span>`}</span>
            </div>
            ${pct > 0 ? `<div class="progress-track"><div class="progress-fill" style="width:${pct.toFixed(1)}%;background:#5cd685"></div></div>` : ""}
            ${exp ? `<div class="row-detail-drawer">
              <div>${esc(w.subtitle)}</div>
              ${(w.sourceItems || []).map((s) => `<div>• ${esc(s.label)}：${fmtCompact(s.tokens)}（${fmtShare(s.share)}）</div>`).join("")}
              ${(w.modelItems || []).map((m) => `<div class="mono">• ${esc(compactModel(m.label))}：${fmtCompact(m.tokens)}（${fmtShare(m.share)}）</div>`).join("")}
            </div>` : ""}
          </div>`;
        }).join("")}
      </div>

      <div class="dock-card">
        <div class="card-head">
          <span class="card-title">工具活动 (${fmtExact(tk.toolActivityChart.totalCount)} 次)</span>
          <div class="seg-control compact">
            <button type="button" class="seg-btn ${state.toolWindow === 7 ? "active" : ""}" data-tw="7">7 天</button>
            <button type="button" class="seg-btn ${state.toolWindow === 30 ? "active" : ""}" data-tw="30">30 天</button>
          </div>
        </div>
        ${renderMultiLineSvg(tk.toolActivityChart)}
      </div>

      <div class="dock-card">
        <div class="card-head">
          <span class="card-title">${esc(tk.messageActivityChart.metricTitle)} (${fmtExact(tk.messageActivityChart.totalCount)})</span>
          <div style="display:flex;gap:4px">
            <div class="seg-control compact">
              <button type="button" class="seg-btn ${state.messageDimension === "model" ? "active" : ""}" data-md="model">按模型</button>
              <button type="button" class="seg-btn ${state.messageDimension === "source" ? "active" : ""}" data-md="source">按来源</button>
            </div>
            <div class="seg-control compact">
              <button type="button" class="seg-btn ${state.messageWindow === 7 ? "active" : ""}" data-mw="7">7 天</button>
              <button type="button" class="seg-btn ${state.messageWindow === 30 ? "active" : ""}" data-mw="30">30 天</button>
            </div>
          </div>
        </div>
        <div class="card-sub" style="margin-bottom:4px">${esc(tk.messageActivityChart.subtitleCountText)}</div>
        ${renderMultiLineSvg(tk.messageActivityChart)}
      </div>
    `;
  }

  function bindAnalysisInteractions() {
    document.getElementById("selAnalysisDim")?.addEventListener("change", (e) => {
      state.analysisDimension = e.target.value;
      refreshTokenView();
    });
    document.querySelectorAll("[data-aw]").forEach((b) => {
      b.addEventListener("click", () => {
        state.analysisWindow = parseInt(b.getAttribute("data-aw"), 10);
        state.analysisOffset = 0;
        refreshTokenView();
      });
    });
    document.getElementById("btnAnalysisPrev")?.addEventListener("click", () => {
      state.analysisOffset += 1;
      refreshTokenView();
    });
    document.getElementById("btnAnalysisNext")?.addEventListener("click", () => {
      state.analysisOffset = Math.max(0, state.analysisOffset - 1);
      refreshTokenView();
    });
    document.querySelectorAll("[data-conv-row]").forEach((el) => {
      el.addEventListener("click", () => {
        const id = el.getAttribute("data-conv-row");
        if (state.expandedConvs.has(id)) state.expandedConvs.delete(id);
        else state.expandedConvs.add(id);
        renderToken();
      });
    });
    document.getElementById("btnToggleMoreConvs")?.addEventListener("click", () => {
      state.showMoreConvs = !state.showMoreConvs;
      renderToken();
    });
    document.querySelectorAll("[data-week-row]").forEach((el) => {
      el.addEventListener("click", () => {
        const id = el.getAttribute("data-week-row");
        if (state.expandedWeeks.has(id)) state.expandedWeeks.delete(id);
        else state.expandedWeeks.add(id);
        renderToken();
      });
    });
    document.querySelectorAll("[data-tw]").forEach((b) => {
      b.addEventListener("click", () => {
        state.toolWindow = parseInt(b.getAttribute("data-tw"), 10);
        refreshTokenView();
      });
    });
    document.querySelectorAll("[data-mw]").forEach((b) => {
      b.addEventListener("click", () => {
        state.messageWindow = parseInt(b.getAttribute("data-mw"), 10);
        refreshTokenView();
      });
    });
    document.querySelectorAll("[data-md]").forEach((b) => {
      b.addEventListener("click", () => {
        state.messageDimension = b.getAttribute("data-md");
        refreshTokenView();
      });
    });
  }

  function renderSyncSettings() {
    const sy = state.sync;
    if (!sy) return;
    const cfg = sy.config || {};
    document.getElementById("chkSyncEnabled").checked = Boolean(cfg.enabled);
    const chkSyncTodos = document.getElementById("chkSyncTodos");
    chkSyncTodos.checked = cfg.syncTodos !== false;
    chkSyncTodos.disabled = !cfg.enabled;
    document.getElementById("syncTodosSwitchBlock").classList.toggle("disabled", !cfg.enabled);

    document.getElementById("chkShowRemoteTodos").checked = Boolean(state.todos?.showRemoteTodos ?? true);
    const rCnt = state.todos?.remoteItemCount ?? 0;
    document.getElementById("showRemoteTodosHint").textContent = rCnt > 0
      ? `当前包含 ${rCnt} 条其他设备待办（关闭后仅看本机）`
      : "关闭后即使云端已合并，界面也只显示本机待办";

    const dot = document.getElementById("rcloneStatusDot");
    const rTxt = document.getElementById("rcloneStatusText");
    dot.classList.toggle("ok", Boolean(sy.rclonePath));
    if (sy.rclonePath) {
      const rems = sy.configuredRemotes || [];
      rTxt.textContent = rems.length
        ? `已检测 rclone 远端：${rems.join(", ")}`
        : "已安装 rclone（尚未配置远端，请执行 rclone config）";
    } else {
      rTxt.textContent = "未检测到 rclone（请先运行 winget install Rclone.Rclone）";
    }

    const inpDev = document.getElementById("inputDeviceName");
    if (document.activeElement !== inpDev) inpDev.value = cfg.deviceName || "";
    const inpRem = document.getElementById("inputRemotePath");
    if (document.activeElement !== inpRem) inpRem.value = cfg.remote || "gdrive:AgyDockSync";

    const btnSyncNow = document.getElementById("btnSyncNow");
    btnSyncNow.disabled = Boolean(sy.isSyncing || !sy.rclonePath);
    btnSyncNow.textContent = sy.isSyncing ? "同步中…" : "立即同步";
    document.getElementById("syncLastText").textContent = `状态：${sy.lastSyncedText || "尚未云同步"}`;

    const errBox = document.getElementById("syncErrBox");
    if (sy.lastSyncError) {
      errBox.textContent = sy.lastSyncError;
      errBox.classList.remove("hidden");
    } else {
      errBox.classList.add("hidden");
    }

    const devBox = document.getElementById("discoveredDevicesBox");
    const devs = state.token?.devices || [];
    if (devs.length > 0) {
      devBox.classList.remove("hidden");
      devBox.innerHTML = `<div class="card-sub">已发现设备 (${devs.length})</div>` + devs.map((d) => `
        <div class="dev-row">
          <span style="display:inline-flex;align-items:center;gap:5px">${String(d.platform || "").toLowerCase().includes("win") ? SVG_ICONS.monitor : SVG_ICONS.laptop} ${esc(d.name)} ${d.isLocal ? `<span class="tag-chip" style="color:var(--accent)">本机</span>` : ""}</span>
          <span class="card-sub tabular">${d.conversationCount} 会话</span>
        </div>
      `).join("");
    } else {
      devBox.classList.add("hidden");
    }
  }

  function renderCapsuleAndGeneralSettings() {
    const p = state.prefs || {};
    document.getElementById("chkMiniCapsule").checked = p.showMiniCapsuleOnMinimize !== false;
    document.getElementById("chkCapsuleShowTodoCount").checked = Boolean(p.capsuleShowTodoCount);
    document.getElementById("chkHoverPanelShowTodos").checked = p.hoverPanelShowTodos !== false;

    const metric = p.capsuleMetric || "todayTotal";
    document.querySelectorAll("#capsuleMetricGroup [data-cap-metric]").forEach((el) => {
      el.classList.toggle("active", el.getAttribute("data-cap-metric") === metric);
    });
    const metrics = state.capsuleMetrics || state.token?.capsuleMetrics || {};
    const metricPreview = metrics[metric] || "—";
    const metricValEl = document.getElementById("capsuleMetricValLabel");
    metricValEl.textContent = metricPreview;
    metricValEl.title = metrics.scopeLabel ? `当前生效范围：${metrics.scopeLabel}（跟随主界面设备筛选）` : "";
    document.getElementById("capsuleTodoCountHint").textContent = `开启后在总 Token 右侧显示待办数微徽章（当前 ${state.todos?.openCount ?? 0} 项）`;

    const launch = state.launchAtLogin || {};
    const chkLaunch = document.getElementById("chkWinLaunchAtLogin");
    chkLaunch.checked = Boolean(launch.enabled);
    chkLaunch.disabled = launch.supported === false;
    document.getElementById("launchAtLoginHint").textContent = launch.error
      ? `设置失败：${launch.error}`
      : (launch.supported === false
        ? "仅 Windows 环境支持注册表开机自启（当前为预览模式）"
        : "登录 Windows 后自动启动并常驻系统托盘");

    document.getElementById("appVersionBadge").textContent = `v${state.version || "2.0.7"}`;
    const devName = state.sync?.config?.deviceName || "Windows";
    document.getElementById("generalDeviceName").textContent = `当前设备：${devName}`;
  }

  function switchSettingsTab(tab) {
    const valid = ["appearance", "capsule", "sync", "general"].includes(tab) ? tab : "appearance";
    document.querySelectorAll("[data-stab]").forEach((x) => {
      x.classList.toggle("active", x.getAttribute("data-stab") === valid);
    });
    document.getElementById("settingsAppearancePane").classList.toggle("hidden", valid !== "appearance");
    document.getElementById("settingsCapsulePane").classList.toggle("hidden", valid !== "capsule");
    document.getElementById("settingsSyncPane").classList.toggle("hidden", valid !== "sync");
    document.getElementById("settingsGeneralPane").classList.toggle("hidden", valid !== "general");
  }

  // MARK: 业务动作
  async function refreshTokenView(force = false) {
    state.token = await apiGet(`/api/token?${tokenQueryString()}`);
    if (state.token?.capsuleMetrics) state.capsuleMetrics = state.token.capsuleMetrics;
    state.lastTokenFetchMs = Date.now();
    renderToken();
    renderSyncSettings();
    renderCapsuleAndGeneralSettings();
    if (force) {
      state.sync = await apiGet("/api/sync/status");
      renderSyncSettings();
    }
  }

  async function toggleShowRemoteTodos(targetVal) {
    const val = typeof targetVal === "boolean" ? targetVal : !(state.todos?.showRemoteTodos ?? true);
    state.prefs = await apiPost("/api/prefs", { showRemoteTodos: val });
    state.todos = await apiGet("/api/todos");
    renderAll();
  }

  function closeAllPopovers() {
    document.getElementById("settingsPopover").classList.add("hidden");
    document.getElementById("projectPickerPopover").classList.add("hidden");
    document.getElementById("deviceMenuPopover").classList.add("hidden");
    document.getElementById("btnSettings").classList.remove("active");
  }

  function toggleDeviceMenu() {
    const menu = document.getElementById("deviceMenuPopover");
    const willOpen = menu.classList.contains("hidden");
    closeAllPopovers();
    if (!willOpen) return;
    const devs = state.token?.devices || [];
    let html = `<button type="button" class="menu-item-btn" data-sel-dev=""><span>全部设备（合并汇总）</span><span>${state.selectedDeviceId === null ? SVG_ICONS.checkMark : ""}</span></button><div class="hairline soft"></div>`;
    devs.forEach((d) => {
      const label = d.isLocal ? `${d.name}（本机）` : `${d.name}（${d.platform}）`;
      html += `<button type="button" class="menu-item-btn" data-sel-dev="${esc(d.id)}"><span>${esc(label)}</span><span>${state.selectedDeviceId === d.id ? SVG_ICONS.checkMark : ""}</span></button>`;
    });
    menu.innerHTML = html;
    menu.classList.remove("hidden");
    menu.querySelectorAll("[data-sel-dev]").forEach((b) => {
      b.addEventListener("click", async () => {
        const nextDev = b.getAttribute("data-sel-dev") || null;
        state.selectedDeviceId = nextDev;
        state.analysisOffset = 0;
        state.heatmapPageOffset = 0;
        state.selectedHeatmapDay = null;
        state.showAllDays = false;
        menu.classList.add("hidden");
        try {
          state.prefs = await apiPost("/api/prefs", { selectedDeviceId: nextDev });
        } catch (_) {}
        await refreshTokenView();
      });
    });
  }

  function openTodoEditor(item = null) {
    state.editingTodo = item;
    document.getElementById("editorModalTitle").textContent = item ? "编辑待办" : "新建待办";
    const defProj = state.selectedProject || state.todos?.projects?.[0]?.name || "通用待办";
    document.getElementById("edProject").value = item ? item.project : defProj;
    document.getElementById("edTitle").value = item ? item.title : "";
    document.getElementById("edPriority").value = item ? item.priority : "medium";
    document.getElementById("edSummary").value = item ? (item.summary || "") : "";
    document.getElementById("edChecklist").value = item ? (item.checklist || []).map((c) => c.text).join("\n") : "";
    document.getElementById("edNotes").value = item ? (item.notes || "") : "";
    document.getElementById("edConvTitle").value = item ? (item.conversationTitle || "") : "";
    document.getElementById("edConvId").value = item ? (item.conversationId || "") : "";
    document.getElementById("editorModalBackdrop").classList.remove("hidden");
  }

  function findTodoById(id) {
    for (const s of state.todos?.sections || []) {
      const hit = s.items.find((i) => i.id === id);
      if (hit) return hit;
    }
    return null;
  }

  function bindGlobalEvents() {
    document.getElementById("btnSectionTodo").addEventListener("click", async () => {
      state.section = "todo";
      renderHeader();
      state.todos = await apiGet("/api/todos");
      renderTodos();
      maybeTriggerSync();
    });

    document.getElementById("btnSectionToken").addEventListener("click", async () => {
      state.section = "token";
      renderHeader();
      await maybeRefreshTokenAndSync();
    });

    document.querySelectorAll("#tokenSubTabs .seg-btn").forEach((b) => {
      b.addEventListener("click", () => {
        state.subTab = b.getAttribute("data-subtab");
        refreshTokenView();
      });
    });

    document.querySelectorAll("#tokenRangeBar [data-range]").forEach((b) => {
      b.addEventListener("click", () => {
        state.selectedRange = b.getAttribute("data-range");
        state.showAllDays = false;
        refreshTokenView();
      });
    });

    document.getElementById("btnWindowMode").addEventListener("click", async () => {
      const cur = state.prefs.windowMode || "normal";
      const idx = WINDOW_MODES.findIndex((m) => m.id === cur);
      const next = WINDOW_MODES[(idx + 1) % WINDOW_MODES.length].id;
      state.prefs = await apiPost("/api/window/mode", { windowMode: next });
      applyAppearancePrefs();
    });

    document.getElementById("btnMinimize").addEventListener("click", () => apiPost("/api/window/minimize"));
    document.getElementById("btnDismissBanner").addEventListener("click", () => document.getElementById("bannerBar").classList.add("hidden"));
    document.getElementById("btnDismissTokenErr").addEventListener("click", () => document.getElementById("tokenErrorBanner").classList.add("hidden"));

    document.getElementById("btnToggleCompleted").addEventListener("click", async () => {
      state.prefs = await apiPost("/api/prefs", { showCompleted: !state.prefs.showCompleted });
      state.todos = await apiGet("/api/todos");
      renderAll();
    });

    document.getElementById("btnNewTodo").addEventListener("click", () => openTodoEditor(null));
    document.getElementById("btnRemoteFilter").addEventListener("click", () => toggleShowRemoteTodos());

    document.getElementById("btnRefreshToken").addEventListener("click", async (e) => {
      const forceFull = Boolean(e.altKey);
      state.token = await apiPost("/api/token/refresh", {
        forceFull,
        immediate: true,
        withSync: Boolean(state.sync?.config?.enabled),
        params: {
          subTab: state.subTab,
          range: state.selectedRange,
          analysisWindow: state.analysisWindow,
          analysisOffset: state.analysisOffset,
          analysisDimension: state.analysisDimension,
          toolWindow: state.toolWindow,
          messageWindow: state.messageWindow,
          messageDimension: state.messageDimension,
          deviceId: state.selectedDeviceId || "",
        },
      });
      if (state.token?.capsuleMetrics) state.capsuleMetrics = state.token.capsuleMetrics;
      state.lastTokenFetchMs = Date.now();
      renderToken();
      renderCapsuleAndGeneralSettings();
    });

    document.getElementById("btnFooterCloudSync").addEventListener("click", async () => {
      state.sync = await apiPost("/api/sync/now", { force: true });
      renderSyncSettings();
      renderToken();
    });

    document.getElementById("btnCopySummary").addEventListener("click", () => {
      const txt = state.token?.summaryText || "";
      if (txt) {
        navigator.clipboard?.writeText(txt);
        showBanner("已复制 Token 使用统计汇总");
      }
    });

    // 项目条滚轮横滑 & 点击
    const chipsScroll = document.getElementById("projectChipsScroll");
    chipsScroll.addEventListener("wheel", (e) => {
      if (Math.abs(e.deltaY) > Math.abs(e.deltaX)) {
        chipsScroll.scrollLeft += e.deltaY;
        e.preventDefault();
      }
    }, { passive: false });
    chipsScroll.addEventListener("click", (e) => {
      const btn = e.target.closest("[data-proj]");
      if (!btn) return;
      const proj = btn.getAttribute("data-proj");
      state.selectedProject = proj || null;
      renderTodos();
    });

    // 待办卡片事件委托
    document.getElementById("todoListScroll").addEventListener("click", async (e) => {
      const target = e.target.closest("[data-action]");
      if (!target) return;
      const action = target.getAttribute("data-action");
      const id = target.getAttribute("data-id");
      const item = findTodoById(id);

      if (action === "toggle") {
        state.todos = await apiPost("/api/todos/toggle", { id });
        renderTodos();
        renderHeader();
      } else if (action === "expand") {
        if (state.expandedTodos.has(id)) state.expandedTodos.delete(id);
        else state.expandedTodos.add(id);
        renderTodos();
      } else if (action === "toggle-check") {
        const cid = target.getAttribute("data-cid");
        state.todos = await apiPost("/api/todos/toggle-check", { todoId: id, checkId: cid });
        renderTodos();
      } else if (action === "toggle-notes") {
        if (state.expandedNotes.has(id)) state.expandedNotes.delete(id);
        else state.expandedNotes.add(id);
        renderTodos();
      } else if (action === "copy-conv" && item) {
        const txt = item.conversationTitle || item.conversationId;
        navigator.clipboard?.writeText(txt);
        showBanner(item.isLocal
          ? `已复制「${txt}」· 可在 Antigravity 按 Ctrl+K 粘贴定位`
          : `已复制「${txt}」（来自设备：${item.resolvedDeviceName}）`);
      } else if (action === "copy-cid" && item) {
        navigator.clipboard?.writeText(item.conversationId);
        showBanner(`已复制 Conversation ID：${item.conversationId}`);
      } else if (action === "edit" && item) {
        openTodoEditor(item);
      } else if (action === "delete" && item) {
        state.pendingDeleteTodo = item;
        document.getElementById("confirmDeleteMsg").textContent = item.title;
        document.getElementById("confirmDeleteBackdrop").classList.remove("hidden");
      }
    });

    // 设置弹窗
    document.getElementById("btnSettings").addEventListener("click", async (e) => {
      e.stopPropagation();
      const pop = document.getElementById("settingsPopover");
      const willOpen = pop.classList.contains("hidden");
      closeAllPopovers();
      if (willOpen) {
        pop.classList.remove("hidden");
        document.getElementById("btnSettings").classList.add("active");
        renderCapsuleAndGeneralSettings();
        state.sync = await apiPost("/api/sync/refresh-env");
        renderSyncSettings();
      }
    });
    document.getElementById("settingsPopover").addEventListener("click", (e) => e.stopPropagation());
    document.getElementById("projectPickerPopover").addEventListener("click", (e) => e.stopPropagation());
    document.getElementById("deviceMenuPopover").addEventListener("click", (e) => e.stopPropagation());
    document.addEventListener("click", () => closeAllPopovers());
    document.addEventListener("keydown", (e) => {
      if (e.key === "Escape") closeAllPopovers();
    });

    document.querySelectorAll("[data-stab]").forEach((b) => {
      b.addEventListener("click", () => {
        switchSettingsTab(b.getAttribute("data-stab"));
      });
    });

    // 胶囊设置事件
    document.getElementById("chkMiniCapsule").addEventListener("change", async (e) => {
      state.prefs = await apiPost("/api/prefs", { showMiniCapsuleOnMinimize: e.target.checked });
      renderCapsuleAndGeneralSettings();
    });
    document.querySelectorAll("#capsuleMetricGroup [data-cap-metric]").forEach((b) => {
      b.addEventListener("click", async () => {
        state.prefs = await apiPost("/api/prefs", { capsuleMetric: b.getAttribute("data-cap-metric") });
        renderCapsuleAndGeneralSettings();
      });
    });
    document.getElementById("chkCapsuleShowTodoCount").addEventListener("change", async (e) => {
      state.prefs = await apiPost("/api/prefs", { capsuleShowTodoCount: e.target.checked });
      renderCapsuleAndGeneralSettings();
    });
    document.getElementById("chkHoverPanelShowTodos").addEventListener("change", async (e) => {
      state.prefs = await apiPost("/api/prefs", { hoverPanelShowTodos: e.target.checked });
      renderCapsuleAndGeneralSettings();
    });
    document.getElementById("btnResetCapsule").addEventListener("click", async () => {
      state.prefs = await apiPost("/api/prefs", { resetCapsule: true });
      renderCapsuleAndGeneralSettings();
    });

    // 通用设置事件
    document.getElementById("chkWinLaunchAtLogin").addEventListener("change", async (e) => {
      state.launchAtLogin = await apiPost("/api/system/launch-at-login", { enabled: e.target.checked });
      renderCapsuleAndGeneralSettings();
    });
    document.getElementById("btnGeneralDataDir").addEventListener("click", () => apiPost("/api/window/open-data-dir"));
    document.getElementById("btnGeneralGitHub").addEventListener("click", () => {
      window.open("https://github.com/kltro/AgyTodo", "_blank", "noopener");
    });
    document.getElementById("btnGeneralQuit").addEventListener("click", () => apiPost("/api/window/quit"));

    // 外观设置事件
    document.querySelectorAll("[data-theme-choice]").forEach((b) => {
      b.addEventListener("click", async () => {
        state.prefs = await apiPost("/api/prefs", { theme: b.getAttribute("data-theme-choice") });
        applyAppearancePrefs();
      });
    });
    const idleSlider = document.getElementById("sliderIdleOpacity");
    idleSlider.addEventListener("input", () => {
      const val = parseInt(idleSlider.value, 10) / 100;
      document.getElementById("idleOpacityLabel").textContent = `${idleSlider.value}%`;
      apiPost("/api/window/opacity", { hovered: state.isWindowHovered, focused: state.isWindowFocused, previewOpacity: val });
    });
    idleSlider.addEventListener("change", async () => {
      const val = parseInt(idleSlider.value, 10) / 100;
      state.prefs = await apiPost("/api/prefs", { desktopIdleOpacity: val });
      apiPost("/api/window/opacity", { hovered: state.isWindowHovered, focused: state.isWindowFocused, previewOpacity: null });
    });
    const activeSlider = document.getElementById("sliderActiveOpacity");
    activeSlider.addEventListener("input", () => {
      const val = parseInt(activeSlider.value, 10) / 100;
      document.getElementById("activeOpacityLabel").textContent = `${activeSlider.value}%`;
      apiPost("/api/window/opacity", { hovered: state.isWindowHovered, focused: state.isWindowFocused, previewOpacity: val });
    });
    activeSlider.addEventListener("change", async () => {
      const val = parseInt(activeSlider.value, 10) / 100;
      state.prefs = await apiPost("/api/prefs", { activeOpacity: val });
      apiPost("/api/window/opacity", { hovered: state.isWindowHovered, focused: state.isWindowFocused, previewOpacity: null });
    });
    const scaleSlider = document.getElementById("sliderFontScale");
    scaleSlider.addEventListener("input", () => {
      state.prefs.fontScale = parseInt(scaleSlider.value, 10) / 100;
      applyAppearancePrefs();
    });
    scaleSlider.addEventListener("change", async () => {
      state.prefs = await apiPost("/api/prefs", { fontScale: parseInt(scaleSlider.value, 10) / 100 });
      applyAppearancePrefs();
    });
    document.querySelectorAll("#fontScalePresets [data-scale]").forEach((b) => {
      b.addEventListener("click", async () => {
        state.prefs = await apiPost("/api/prefs", { fontScale: parseFloat(b.getAttribute("data-scale")) });
        applyAppearancePrefs();
      });
    });
    document.querySelectorAll("#fontPresetGroup [data-font]").forEach((b) => {
      b.addEventListener("click", async () => {
        state.prefs = await apiPost("/api/prefs", { fontChoice: b.getAttribute("data-font") });
        applyAppearancePrefs();
      });
    });
    document.getElementById("btnResetAppearance").addEventListener("click", async () => {
      state.prefs = await apiPost("/api/prefs", { resetAppearance: true });
      applyAppearancePrefs();
    });

    // 云同步设置事件
    document.getElementById("chkSyncEnabled").addEventListener("change", async (e) => {
      state.sync = await apiPost("/api/sync/config", { enabled: e.target.checked });
      renderSyncSettings();
      renderTodos();
    });
    document.getElementById("chkSyncTodos").addEventListener("change", async (e) => {
      state.sync = await apiPost("/api/sync/config", { syncTodos: e.target.checked });
      renderSyncSettings();
    });
    document.getElementById("chkShowRemoteTodos").addEventListener("change", async (e) => {
      await toggleShowRemoteTodos(e.target.checked);
    });
    document.getElementById("btnSaveSync").addEventListener("click", async () => {
      state.sync = await apiPost("/api/sync/config", {
        deviceName: document.getElementById("inputDeviceName").value,
        remote: document.getElementById("inputRemotePath").value,
      });
      renderSyncSettings();
    });
    document.getElementById("btnSyncNow").addEventListener("click", async () => {
      state.sync = await apiPost("/api/sync/config", {
        deviceName: document.getElementById("inputDeviceName").value,
        remote: document.getElementById("inputRemotePath").value,
        triggerSync: false,
      });
      state.sync = await apiPost("/api/sync/now", { force: true });
      renderSyncSettings();
    });
    document.getElementById("btnOpenDataDir").addEventListener("click", () => apiPost("/api/window/open-data-dir"));

    // 项目搜索弹窗
    document.getElementById("btnProjectPicker").addEventListener("click", (e) => {
      e.stopPropagation();
      const pop = document.getElementById("projectPickerPopover");
      const willOpen = pop.classList.contains("hidden");
      closeAllPopovers();
      if (willOpen) {
        pop.classList.remove("hidden");
        document.getElementById("inputProjectSearch").value = "";
        renderProjectPickerList("");
      }
    });
    document.getElementById("inputProjectSearch").addEventListener("input", (e) => {
      renderProjectPickerList(e.target.value);
    });

    // 编辑器弹窗
    document.getElementById("btnCancelEditor").addEventListener("click", () => {
      document.getElementById("editorModalBackdrop").classList.add("hidden");
    });
    document.getElementById("btnSaveEditor").addEventListener("click", async () => {
      const payload = {
        project: document.getElementById("edProject").value,
        title: document.getElementById("edTitle").value,
        priority: document.getElementById("edPriority").value,
        summary: document.getElementById("edSummary").value,
        checklistTexts: document.getElementById("edChecklist").value.split("\n"),
        notes: document.getElementById("edNotes").value,
        conversationTitle: document.getElementById("edConvTitle").value,
        conversationId: document.getElementById("edConvId").value,
      };
      if (state.editingTodo) {
        payload.id = state.editingTodo.id;
        state.todos = await apiPost("/api/todos/update", payload);
      } else {
        state.todos = await apiPost("/api/todos/add", payload);
      }
      document.getElementById("editorModalBackdrop").classList.add("hidden");
      renderTodos();
      renderHeader();
    });

    // 删除确认
    document.getElementById("btnCancelDelete").addEventListener("click", () => {
      state.pendingDeleteTodo = null;
      document.getElementById("confirmDeleteBackdrop").classList.add("hidden");
    });
    document.getElementById("btnConfirmDelete").addEventListener("click", async () => {
      if (!state.pendingDeleteTodo) return;
      const id = state.pendingDeleteTodo.id;
      state.pendingDeleteTodo = null;
      document.getElementById("confirmDeleteBackdrop").classList.add("hidden");
      state.todos = await apiPost("/api/todos/delete", { id });
      renderTodos();
      renderHeader();
    });

    // 贴桌面交互透明度 + 聚焦增量刷新（零定时器）
    document.addEventListener("mouseenter", () => {
      state.isWindowHovered = true;
      if (state.prefs.windowMode === "desktop") {
        apiPost("/api/window/opacity", { hovered: true, focused: state.isWindowFocused });
      }
    });
    document.addEventListener("mouseleave", () => {
      state.isWindowHovered = false;
      if (state.prefs.windowMode === "desktop") {
        apiPost("/api/window/opacity", { hovered: false, focused: state.isWindowFocused });
      }
    });
    window.addEventListener("focus", () => {
      state.isWindowFocused = true;
      apiPost("/api/window/opacity", { hovered: state.isWindowHovered, focused: true });
      maybeRefreshOnFocus();
    });
    window.addEventListener("blur", () => {
      state.isWindowFocused = false;
      if (state.prefs.windowMode === "desktop") {
        apiPost("/api/window/opacity", { hovered: state.isWindowHovered, focused: false });
      }
    });
  }

  function renderProjectPickerList(query) {
    const q = String(query || "").trim().toLowerCase();
    const listEl = document.getElementById("projectPickerList");
    const projects = state.todos?.projects || [];
    let html = "";
    if (!q || "全部".includes(q)) {
      html += `<button type="button" class="menu-item-btn" data-pick-proj=""><span>全部</span><span>${state.todos?.openCount ?? 0}</span></button>`;
    }
    projects.filter((p) => !q || p.name.toLowerCase().includes(q)).forEach((p) => {
      html += `<button type="button" class="menu-item-btn" data-pick-proj="${esc(p.name)}"><span>${esc(p.name)}</span><span>${p.openCount}</span></button>`;
    });
    listEl.innerHTML = html || `<div class="card-sub" style="padding:8px">无匹配项目</div>`;
    listEl.querySelectorAll("[data-pick-proj]").forEach((b) => {
      b.addEventListener("click", () => {
        const val = b.getAttribute("data-pick-proj");
        state.selectedProject = val || null;
        document.getElementById("projectPickerPopover").classList.add("hidden");
        renderTodos();
      });
    });
  }

  async function maybeTriggerSync() {
    if (!state.sync?.config?.enabled) return;
    if (Date.now() - state.lastSyncCheckMs < 60000) return;
    state.lastSyncCheckMs = Date.now();
    state.sync = await apiPost("/api/sync/now", { force: false });
    renderSyncSettings();
  }

  async function maybeRefreshTokenAndSync() {
    if (Date.now() - state.lastTokenFetchMs >= 30000) {
      await refreshTokenView();
    }
    await maybeTriggerSync();
  }

  async function maybeRefreshOnFocus() {
    state.todos = await apiGet("/api/todos");
    renderTodos();
    renderHeader();
    if (state.section === "token") {
      await maybeRefreshTokenAndSync();
    } else {
      await maybeTriggerSync();
    }
  }

  // 供 pywebview / 托盘主动通知前端立即拉取新状态
  window.__AGYDOCK_RELOAD__ = async (arg1, arg2) => {
    const opts = (arg1 && typeof arg1 === "object")
      ? arg1
      : { section: arg1, openSettingsTab: arg2 };
    const switchSection = opts.section;
    const openSettingsTab = opts.openSettingsTab;
    if (switchSection === "todo" || switchSection === "token") {
      state.section = switchSection;
    }
    if (opts.subTab && ["stats", "overview", "analysis"].includes(opts.subTab)) {
      state.subTab = opts.subTab;
    }
    if (opts.range && ["today", "last7Days", "last30Days", "all"].includes(opts.range)) {
      state.selectedRange = opts.range;
      state.showAllDays = false;
    }
    if (opts.project && state.selectedProject && state.selectedProject !== opts.project) {
      state.selectedProject = opts.project;
    }
    const prevDev = state.selectedDeviceId;
    const data = await apiGet(`/api/bootstrap?${tokenQueryString(false)}`);
    state.prefs = data.prefs;
    state.todos = data.todos;
    state.token = data.token;
    state.selectedDeviceId = data.token?.selectedDeviceId ?? data.prefs?.selectedDeviceId ?? null;
    if (prevDev !== state.selectedDeviceId) {
      state.selectedHeatmapDay = null;
      state.analysisOffset = 0;
      state.heatmapPageOffset = 0;
    }
    state.sync = data.sync;
    state.launchAtLogin = data.launchAtLogin || state.launchAtLogin;
    state.capsuleMetrics = data.capsuleMetrics || data.token?.capsuleMetrics || state.capsuleMetrics;
    state.version = data.version || state.version;
    state.lastTokenFetchMs = Date.now();
    renderAll();
    if (openSettingsTab) {
      closeAllPopovers();
      document.getElementById("settingsPopover").classList.remove("hidden");
      document.getElementById("btnSettings").classList.add("active");
      switchSettingsTab(openSettingsTab);
    }
  };

  async function init() {
    bindGlobalEvents();
    const data = await apiGet(`/api/bootstrap?${tokenQueryString(false)}`);
    state.prefs = data.prefs;
    state.todos = data.todos;
    state.token = data.token;
    state.selectedDeviceId = data.token?.selectedDeviceId ?? data.prefs?.selectedDeviceId ?? null;
    state.sync = data.sync;
    state.launchAtLogin = data.launchAtLogin || state.launchAtLogin;
    state.capsuleMetrics = data.capsuleMetrics || data.token?.capsuleMetrics || state.capsuleMetrics;
    state.version = data.version || state.version;
    state.lastTokenFetchMs = Date.now();
    renderAll();
    if (state.sync?.config?.enabled) {
      maybeTriggerSync();
    }
  }

  init().catch((err) => {
    showBanner(`初始化失败：${err.message}`);
  });
})();
