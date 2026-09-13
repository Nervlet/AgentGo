import { icons, escapeHtml } from './icons.js';
import { resolveLayout } from './layout.js';
import { createSettings } from './settings.js';
import { createToolDock } from './tools.js';
import { installNativePreview, syncNativeTheme } from './native.js';

const $ = id => document.getElementById(id);
const app = $('app');
const state = { width: 960, projectsExpanded: true, toolsOpen: true, focus: 'none', compactPane: 'chat', ratio: .52, headerHidden: false, device: 'unfolded', scenario: 'workspace', page: null, theme: 'dark' };
state.projectOverlayOpen = false;
const projects = [
  { id: 'nervlet', name: 'Nervlet', host: 'mac-mini', directory: '~/projects/nervlet', collapsed: false, sessions: [{ id: 'auth', title: '修复登录后的重定向', draft: '', scroll: 0, example: true }, { id: 'terminal', title: '优化终端的字体显示', draft: '', scroll: 0 }] },
  { id: 'notes', name: 'Personal notes', host: 'dev-server', directory: '~/workspace/notes', collapsed: false, sessions: [{ id: 'notes-api', title: '整理同步接口', draft: '', scroll: 0 }] },
];
let currentProject = projects[0], currentSession = currentProject.sessions[0], layout;
let toastTimer, voiceTimer, pageSnapshot;
const messageViews = new Map();

function toast(text) {
  clearTimeout(toastTimer); $('toast').textContent = text; $('toast').hidden = false;
  toastTimer = setTimeout(() => { $('toast').hidden = true; }, 2700);
}
function setIcon(id, name) { $(id).innerHTML = icons(name); }
[['nav-projects','panel-left'],['nav-new','plus'],['nav-search','search'],['nav-tools','panel-right'],['nav-header','panel-top'],['nav-settings','settings'],['project-collapse','chevron-left'],['project-add','plus'],['compact-projects','panel-left'],['chat-focus','expand'],['chat-header-toggle','chevron-up'],['chat-tools','panel-right'],['peek-projects','panel-left'],['peek-header','chevron-down'],['peek-tools','panel-right'],['voice-toggle','mic'],['send-message','arrow-up']].forEach(([id, name]) => setIcon(id, name));
$('project-settings').innerHTML = icons('settings', 16) + '<span>设置</span>';

const toolDocks = new Map();
let tools;
function activateProjectTools(project) {
  for (const dock of toolDocks.values()) dock.element.hidden = true;
  if (!toolDocks.has(project.id)) {
    const dock = createToolDock({ icons, host: project.host, directory: project.directory, onHide: hideTools, onFocus: toggleToolFocus, onToast: toast, onOpenFile: () => {} });
    toolDocks.set(project.id, dock); $('tools-seat').append(dock.element);
  }
  tools = toolDocks.get(project.id); tools.element.hidden = false;
}
activateProjectTools(currentProject);
const settings = createSettings({ icons, onClose: closePage, onToast: toast, onCreateProject: connection => openProjectForm(connection.name), onPreferences: preferences => {
  if (preferences.theme) { state.theme = preferences.theme; applyTheme(); }
  const fontNames = { 'jetbrains-mono': 'NervletMono', 'fira-code': 'NervletFira', hack: 'NervletHack', 'system-mono': 'monospace' };
  if (preferences.fontId) app.style.setProperty('--mono', (fontNames[preferences.fontId] || 'NervletMono') + ', monospace');
  if (preferences.fontSize) app.style.setProperty('--terminal-size', preferences.fontSize + 'px');
} });
const darkQuery = window.matchMedia('(prefers-color-scheme: dark)');
function applyTheme() { app.dataset.theme = state.theme === 'system' ? (darkQuery.matches ? 'dark' : 'light') : state.theme; syncNativeTheme(app.dataset.theme); }
darkQuery.addEventListener('change', applyTheme);

function updateLayout() {
  state.width = app.clientWidth;
  layout = resolveLayout({ ...state, projectsExpanded: state.width >= 800 ? state.projectsExpanded : state.projectOverlayOpen });
  app.dataset.compact = String(layout.compact);
  app.dataset.page = String(!!state.page);
  app.dataset.projectMode = layout.projectMode;
  app.classList.toggle('header-hidden', state.headerHidden);
  $('project-sidebar').hidden = !['overlay', 'docked'].includes(layout.projectMode);
  $('project-scrim').hidden = layout.projectMode !== 'overlay';
  $('workspace').inert = !!state.page || layout.projectMode === 'overlay';
  $('workspace').setAttribute('aria-hidden', String(!!state.page || layout.projectMode === 'overlay'));
  $('nav-rail').inert = !!state.page || layout.projectMode === 'overlay';
  $('nav-rail').setAttribute('aria-hidden', String(!!state.page || layout.projectMode === 'overlay'));
  $('project-sidebar').inert = !!state.page;
  const occupied = layout.projectMode === 'docked' ? layout.projectWidth : layout.railWidth;
  $('workspace').style.left = occupied + 'px';
  $('conversation').hidden = !layout.showChat;
  $('conversation').style.width = layout.chatWidth + 'px';
  $('tools-seat').hidden = !layout.showTools;
  $('tools-seat').style.width = layout.toolsWidth + 'px';
  $('splitter').hidden = !layout.showSplitter;
  $('splitter').style.left = layout.chatWidth + 'px';
  $('splitter').setAttribute('aria-valuenow', Math.round(state.ratio * 100));
  $('splitter').setAttribute('aria-valuemin', '35'); $('splitter').setAttribute('aria-valuemax', '65');
  document.querySelector('.compact-peek').hidden = !(layout.compact && state.headerHidden && layout.showChat);
  const projectsVisible = ['overlay', 'docked'].includes(layout.projectMode);
  const projectLabel = projectsVisible ? '收起项目栏' : '展开项目栏';
  $('nav-projects').setAttribute('aria-label', projectLabel); $('nav-projects').title = projectLabel;
  $('nav-projects').setAttribute('aria-pressed', String(projectsVisible));
  $('nav-tools').setAttribute('aria-pressed', String(layout.showTools));
  $('nav-header').setAttribute('aria-label', state.headerHidden ? '显示标题栏' : '隐藏标题栏');
  $('nav-header').title = state.headerHidden ? '显示标题栏' : '隐藏标题栏';
  $('nav-header').setAttribute('aria-pressed', String(state.headerHidden));
  $('chat-focus').setAttribute('aria-label', state.focus === 'chat' ? '恢复分栏' : '专注对话');
  $('chat-focus').title = state.focus === 'chat' ? '恢复分栏' : '专注对话';
  setIcon('chat-focus', state.focus === 'chat' ? 'collapse' : 'expand');
  $('chat-tools').hidden = layout.showTools;
  tools.setFocused(state.focus === 'tools' || layout.compact, layout.compact);
  settings.setViewport(state.width);
  $('viewport-info').textContent = Math.round(state.width) + ' px · ' + (layout.compact ? '单页导航' : layout.showSplitter ? '对话与工具分屏' : state.focus === 'tools' ? '专注工具' : '专注对话');
}
new ResizeObserver(updateLayout).observe(app);
function toggleProjects() { if (state.width >= 800) state.projectsExpanded = !state.projectsExpanded; else state.projectOverlayOpen = !state.projectOverlayOpen; updateLayout(); }
function hideProjects() { if (state.width >= 800) state.projectsExpanded = false; else state.projectOverlayOpen = false; updateLayout(); }
function showTools(kind) {
  if (state.scenario === 'first-use') { toast('先添加连接，即可开始使用工具'); return; }
  if (kind) tools.select(kind);
  state.toolsOpen = true; state.compactPane = 'tools'; state.focus = 'none';
  if (layout.projectMode === 'overlay') state.projectOverlayOpen = false;
  updateLayout();
}
function hideTools() { state.toolsOpen = false; state.compactPane = 'chat'; state.focus = 'none'; updateLayout(); }
function toggleToolFocus() {
  if (layout.compact) { state.compactPane = 'chat'; updateLayout(); return; }
  state.focus = state.focus === 'tools' ? 'none' : 'tools'; updateLayout();
}
function toggleHeader() { state.headerHidden = !state.headerHidden; updateLayout(); }
['nav-projects', 'compact-projects', 'peek-projects'].forEach(id => $(id).addEventListener('click', toggleProjects));
['project-collapse', 'project-scrim'].forEach(id => $(id).addEventListener('click', hideProjects));
['nav-header', 'chat-header-toggle', 'peek-header'].forEach(id => $(id).addEventListener('click', toggleHeader));
['chat-tools', 'peek-tools'].forEach(id => $(id).addEventListener('click', () => showTools()));
$('nav-tools').addEventListener('click', () => layout.showTools ? hideTools() : showTools());
$('chat-focus').addEventListener('click', () => { state.focus = state.focus === 'chat' ? 'none' : 'chat'; updateLayout(); });

function renderProjects() {
  const list = $('project-list'); list.replaceChildren();
  if (state.scenario === 'first-use') { list.innerHTML = '<div class="empty-projects">连接远程机器后，<br>把常用目录添加为项目。</div>'; return; }
  const query = $('project-search-input').value.trim().toLowerCase();
  let matches = 0;
  for (const project of projects) {
    const sessions = project.sessions.filter(session => !query || (project.name + session.title).toLowerCase().includes(query));
    if (query && !sessions.length) continue;
    matches += 1;
    const group = document.createElement('section'); group.className = 'project-group';
    const title = document.createElement('button'); title.className = 'project-group-heading';
    title.innerHTML = icons('folder', 15) + '<span>' + escapeHtml(project.name) + '</span>' + icons(project.collapsed && !query ? 'chevron-right' : 'chevron-down', 12);
    title.setAttribute('aria-expanded', String(!project.collapsed || !!query));
    title.addEventListener('click', () => { project.collapsed = !project.collapsed; renderProjects(); }); group.append(title);
    if (!project.collapsed || query) for (const session of sessions) {
      const button = document.createElement('button'); button.className = 'task-button' + (session === currentSession ? ' active' : '');
      button.innerHTML = '<span>' + escapeHtml(session.title) + '</span>' + (session.example ? '<span class="task-dot"></span>' : '');
      button.title = session.title; button.setAttribute('aria-current', session === currentSession ? 'page' : 'false');
      button.addEventListener('click', () => selectSession(project, session)); group.append(button);
    }
    list.append(group);
  }
  if (!matches) list.innerHTML = '<p class="no-results">没有找到对应会话</p>';
}
$('nav-search').addEventListener('click', () => {
  if (state.width >= 800) state.projectsExpanded = true; else state.projectOverlayOpen = true;
  document.querySelector('.project-search').hidden = false;
  updateLayout(); $('project-search-input').focus();
});
$('project-search-input').addEventListener('input', renderProjects);

function buildMessages(session) {
  const view = document.createElement('div'); view.dataset.session = session.id;
  if (session.example) {
    view.innerHTML = '<div class="day-label">今天 · 10:24</div><div class="message user">登录成功后没有回到原来的页面，帮我检查一下重定向逻辑，顺便补上测试。</div><div class="message agent"><div class="agent-label"><span class="agent-mark">π</span><span>Pi · 正在处理</span></div><p>问题出在登录回调：页面地址没有传递给跳转逻辑，登录后总会回到首页。</p><details class="execution"><summary>检查了 2 个文件，完成 1 处修复</summary><ol><li>读取 src/auth/callback.ts</li><li>检查登录前的 returnTo 参数</li><li>补充重定向与边界条件测试</li></ol></details><p>已经保留原始地址，并对外部链接做了校验。接下来运行测试，确认这次改动。</p><button class="change-link" data-action="diff">' + icons('git', 18) + '<span>查看文件改动<small>2 个文件 · +15 −1</small></span>' + icons('chevron-right', 16) + '</button><section class="approval"><div class="approval-heading">' + icons('shield', 16) + '<strong>运行项目测试</strong></div><p>需要你确认后继续 · mac-mini</p><div class="approval-command">npm test -- auth-redirect</div><div class="approval-actions"><button class="small-button" data-action="deny">暂不运行</button><button class="small-button primary" data-action="approve">允许本次</button></div></section></div>';
    view.querySelector('[data-action=diff]').addEventListener('click', () => showTools('diff'));
    view.querySelector('[data-action=deny]').addEventListener('click', () => { view.querySelector('.approval').innerHTML = '<div class="approval-result">已暂停，等待你补充要求。</div>'; toast('演示：已暂停这项操作'); });
    view.querySelector('[data-action=approve]').addEventListener('click', () => {
      view.querySelector('.approval').innerHTML = '<div class="approval-result">' + icons('check', 14) + ' 测试通过 · 3 项检查完成</div>';
      view.querySelector('.agent-label span:last-child').textContent = 'Pi · 已完成'; toast('演示：操作已批准，展示完成状态');
    });
  } else {
    view.innerHTML = '<div class="empty-chat"><span class="agent-mark">π</span><strong>' + escapeHtml(session.title === '新会话' ? '从一个具体任务开始' : session.title) + '</strong><p>可以描述想完成的事情，也可以先打开终端，查看当前项目。</p><button class="small-button" data-open-terminal>打开终端</button></div>';
    view.querySelector('[data-open-terminal]').addEventListener('click', () => showTools('terminal'));
  }
  $('messages').append(view); messageViews.set(session.id, view); return view;
}
function saveConversation() { currentSession.draft = $('chat-input').value; currentSession.scroll = $('chat-scroll').scrollTop; }
function selectSession(project, session) {
  cancelVoice();
  saveConversation(); currentProject = project; currentSession = session;
  activateProjectTools(project);
  state.scenario = 'workspace';
  state.compactPane = 'chat';
  if (state.focus === 'tools') state.focus = 'none';
  startView.hidden = true; $('messages').hidden = false;
  for (const view of messageViews.values()) view.hidden = true;
  const firstView = !messageViews.has(session.id);
  const view = messageViews.get(session.id) || buildMessages(session); view.hidden = false;
  $('chat-input').value = session.draft;
  $('chat-title').textContent = session.title;
  $('chat-meta').textContent = project.name + ' · ' + project.host;
  $('composer-host').textContent = project.host;
  $('composer').hidden = false;
  $('scenario-toggle').textContent = '首次使用';
  if (layout?.projectMode === 'overlay') state.projectOverlayOpen = false;
  renderProjects(); updateLayout();
  const scroll = firstView && session.example ? $('chat-scroll').scrollHeight : session.scroll;
  requestAnimationFrame(() => { if (currentSession === session) $('chat-scroll').scrollTop = scroll; });
}
$('chat-input').addEventListener('input', () => { currentSession.draft = $('chat-input').value; });
$('chat-scroll').addEventListener('scroll', () => { currentSession.scroll = $('chat-scroll').scrollTop; });
$('composer').addEventListener('submit', event => {
  event.preventDefault(); const text = $('chat-input').value.trim(); if (!text) return;
  const session = currentSession, view = messageViews.get(session.id);
  const empty = view.querySelector('.empty-chat'); if (empty) empty.remove();
  const message = document.createElement('div'); message.className = 'message user'; message.textContent = text; view.append(message);
  $('chat-input').value = ''; session.draft = '';
  const reply = document.createElement('div'); reply.className = 'message agent';
  reply.innerHTML = '<div class="agent-label"><span class="agent-mark">π</span><span>Pi · 原型回复</span></div><p>已收到你的任务。这个原型用于体验对话、审批与工具切换，实际执行会接入现有远端 Agent。</p>';
  view.append(reply); $('chat-scroll').scrollTop = $('chat-scroll').scrollHeight;
});
$('chat-input').addEventListener('keydown', event => { if (event.key === 'Enter' && !event.shiftKey && !event.isComposing) { event.preventDefault(); $('composer').requestSubmit(); } });
function finishVoice() {
  if ($('voice-status').hidden) return;
  clearTimeout(voiceTimer); $('voice-status').hidden = true;
  $('chat-input').value = ($('chat-input').value ? $('chat-input').value + '\n' : '') + '帮我检查这次改动，重点看异常情况。';
  currentSession.draft = $('chat-input').value; $('chat-input').focus(); toast('语音示例已填入，可以修改后发送');
}
function cancelVoice() { clearTimeout(voiceTimer); $('voice-status').hidden = true; }
$('voice-toggle').addEventListener('click', () => {
  if (!$('voice-status').hidden) { finishVoice(); return; }
  $('voice-status').hidden = false; clearTimeout(voiceTimer); voiceTimer = setTimeout(finishVoice, 4000);
});
$('voice-finish').addEventListener('click', finishVoice);

function openPage(element, type) {
  cancelVoice();
  saveConversation();
  if (!state.page) pageSnapshot = { projectsExpanded: state.projectsExpanded, compactPane: state.compactPane, focus: state.focus };
  state.page = type; state.projectsExpanded = false; state.projectOverlayOpen = false; updateLayout();
  $('page-seat').replaceChildren(element); $('page-seat').hidden = false;
}
function closePage() {
  $('page-seat').hidden = true; state.page = null;
  if (pageSnapshot) Object.assign(state, pageSnapshot);
  pageSnapshot = null; updateLayout();
}
function openSettings(category) { openPage(settings.element, 'settings'); if (category) settings.open(category); else settings.open(); settings.setViewport(state.width); }
['nav-settings', 'project-settings'].forEach(id => $(id).addEventListener('click', () => openSettings()));
const projectForm = document.createElement('form'); projectForm.className = 'project-editor';
projectForm.innerHTML = '<header class="editor-header"><button type="button" class="icon-button" data-back aria-label="返回工作区">' + icons('arrow-left') + '</button><h2>新建项目</h2></header><div class="editor-body"><p>把远程目录保存为项目。项目中的会话会共用这个运行位置。</p><label>项目名称<input name="name" required placeholder="例如 Nervlet"></label><label>远程连接<select name="host"><option>mac-mini</option><option>dev-server</option></select></label><label>工作目录<input name="directory" required value="~/projects/" placeholder="~/projects/my-app"></label><button class="small-button primary" type="submit">创建项目</button></div>';
projectForm.querySelector('[data-back]').addEventListener('click', closePage);
projectForm.addEventListener('submit', event => {
  event.preventDefault(); const values = new FormData(projectForm); const name = String(values.get('name')).trim(); if (!name) return;
  const session = { id: 'session-' + Date.now(), title: '新会话', draft: '', scroll: 0 };
  const project = { id: 'project-' + Date.now(), name, host: String(values.get('host')), directory: String(values.get('directory')), sessions: [session], collapsed: false };
  projects.push(project); closePage(); state.toolsOpen = false; selectSession(project, session); if (state.width >= 800) state.projectsExpanded = true; updateLayout();
  projectForm.reset(); toast('已创建本地示例项目');
});
function openProjectForm(host) {
  const select = projectForm.elements.namedItem('host');
  const selected = host || select.value;
  select.replaceChildren();
  for (const connection of settings.getConnections()) {
    const option = document.createElement('option'); option.value = connection.name; option.textContent = connection.name; select.append(option);
  }
  if (!select.options.length) { openSettings('connections'); settings.openNewConnection(); toast('先添加一台远程机器，再创建项目'); return; }
  if ([...select.options].some(option => option.value === selected)) select.value = selected;
  openPage(projectForm, 'project');
}
$('project-add').addEventListener('click', () => openProjectForm());
function newSession(project) {
  const session = { id: 'session-' + Date.now(), title: '新会话', draft: '', scroll: 0 };
  project.sessions.unshift(session); project.collapsed = false;
  if (state.page) closePage(); state.compactPane = 'chat'; selectSession(project, session); $('chat-input').focus();
}
function chooseNewSession() {
  if (state.scenario === 'first-use') { openProjectForm(); return; }
  newSession(currentProject);
}
['nav-new', 'project-new-chat'].forEach(id => $(id).addEventListener('click', chooseNewSession));

const startView = document.createElement('div'); startView.className = 'start-state';
startView.innerHTML = '<span class="agent-mark">π</span><h1>从连接一台机器开始</h1><p>代码留在你的电脑上。<br>在这里打开终端，把任务交给远端 Agent。</p><button class="small-button primary" data-connect>添加 SSH 连接</button><button class="start-secondary" data-project>已有连接？创建项目</button>';
startView.querySelector('[data-connect]').addEventListener('click', () => { openSettings('connections'); settings.openNewConnection(); });
startView.querySelector('[data-project]').addEventListener('click', () => openProjectForm());
$('scenario-toggle').addEventListener('click', () => {
  cancelVoice();
  if (state.page) closePage();
  if (state.scenario === 'workspace') {
    saveConversation(); state.scenario = 'first-use'; state.toolsOpen = false; state.focus = 'none'; state.compactPane = 'chat'; state.headerHidden = false;
    for (const view of messageViews.values()) view.hidden = true;
    $('messages').hidden = true; $('chat-scroll').append(startView); startView.hidden = false;
    $('composer').hidden = true; $('chat-title').textContent = 'Nervlet'; $('chat-meta').textContent = '你的远程工作台';
    $('scenario-toggle').textContent = '返回工作区'; renderProjects(); updateLayout();
  } else {
    startView.hidden = true; $('messages').hidden = false; state.toolsOpen = true; selectSession(currentProject, currentSession);
  }
});

for (const button of document.querySelectorAll('[data-device]')) button.addEventListener('click', () => {
  state.device = button.dataset.device;
  app.style.width = state.device === 'folded' ? '400px' : state.device === 'unfolded' ? '960px' : '100%';
  app.style.maxWidth = '100%';
  for (const peer of document.querySelectorAll('[data-device]')) peer.setAttribute('aria-pressed', String(peer === button));
  updateLayout();
});

let dragOrigin;
$('splitter').addEventListener('pointerdown', event => {
  if (event.button !== 0) return; event.preventDefault();
  dragOrigin = { x: event.clientX, width: layout.chatWidth, total: layout.chatWidth + layout.toolsWidth };
  $('splitter').setPointerCapture(event.pointerId); $('splitter').classList.add('dragging');
});
$('splitter').addEventListener('pointermove', event => { if (!dragOrigin) return; state.ratio = Math.max(.35, Math.min(.65, (dragOrigin.width + event.clientX - dragOrigin.x) / dragOrigin.total)); updateLayout(); });
for (const event of ['pointerup', 'pointercancel', 'lostpointercapture']) $('splitter').addEventListener(event, () => { dragOrigin = null; $('splitter').classList.remove('dragging'); });
$('splitter').addEventListener('keydown', event => { if (event.key !== 'ArrowLeft' && event.key !== 'ArrowRight') return; event.preventDefault(); state.ratio = Math.max(.35, Math.min(.65, state.ratio + (event.key === 'ArrowRight' ? .025 : -.025))); updateLayout(); });
function goBack() {
  if (state.page === 'settings') { settings.back(); return true; }
  if (state.page) { closePage(); return true; }
  if (layout.projectMode === 'overlay') { hideProjects(); return true; }
  if (layout.showTools && tools.back()) return true;
  if (layout.compact && layout.showTools) { state.compactPane = 'chat'; updateLayout(); return true; }
  if (!layout.compact && state.focus !== 'none') { state.focus = 'none'; updateLayout(); return true; }
  return false;
}
document.addEventListener('keydown', event => { if (event.key === 'Escape' && goBack()) event.preventDefault(); });

selectSession(currentProject, currentSession);
applyTheme();
installNativePreview({ back: goBack, icons });
