const FILES = {
  'src/auth/callback.ts': { language: 'TypeScript', lines: [
    "import { isSafeRedirect } from './redirect';",
    '',
    'export function resolveCallback(url: URL) {',
    "  const requested = url.searchParams.get('next');",
    "  const redirect = isSafeRedirect(requested)",
    "    ? requested : '/';",
    '',
    '  return { redirect, authenticated: true };',
    '}',
  ] },
  'src/auth/redirect.ts': { language: 'TypeScript', lines: [
    'export function isSafeRedirect(value: string | null) {',
    "  if (!value || !value.startsWith('/')) return false;",
    "  if (value.startsWith('//')) return false;",
    '  return true;',
    '}',
  ] },
  'src/app.ts': { language: 'TypeScript', lines: [
    "import { resolveCallback } from './auth/callback';",
    '',
    'export function start() {',
    '  const url = new URL(window.location.href);',
    '  return resolveCallback(url);',
    '}',
  ] },
  'tests/auth-redirect.test.ts': { language: 'TypeScript', lines: [
    "import { describe, it, expect } from 'vitest';",
    "import { isSafeRedirect } from '../src/auth/redirect';",
    '',
    "describe('安全的登录重定向', () => {",
    "  it('保留站内地址', () => {",
    "    expect(isSafeRedirect('/projects')).toBe(true);",
    '  });',
    "  it('拦截站外地址', () => {",
    "    expect(isSafeRedirect('//example.com')).toBe(false);",
    '  });',
    '});',
  ] },
  'package.json': { language: 'JSON', lines: [
    '{',
    '  "name": "nervlet-web",',
    '  "private": true,',
    '  "scripts": {',
    '    "dev": "vite",',
    '    "test": "vitest run"',
    '  }',
    '}',
  ] },
};
const DIFFS = [
  { path: 'src/auth/callback.ts', added: 4, removed: 1, lines: [
    ['context', 1, 1, "import { isSafeRedirect } from './redirect';"],
    ['context', 2, 2, ''],
    ['context', 3, 3, 'export function resolveCallback(url: URL) {'],
    ['removed', 4, '', "  const redirect = url.searchParams.get('next');"],
    ['added', '', 4, "  const requested = url.searchParams.get('next');"],
    ['added', '', 5, '  const redirect = isSafeRedirect(requested)'],
    ['added', '', 6, "    ? requested : '/';"],
    ['added', '', 7, ''],
    ['context', 5, 8, '  return { redirect, authenticated: true };'],
    ['context', 6, 9, '}'],
  ] },
  { path: 'tests/auth-redirect.test.ts', added: 11, removed: 0,
    lines: FILES['tests/auth-redirect.test.ts'].lines.map((line, i) => ['added', '', i + 1, line]) },
];
const COMMITS = [
  { hash: 'c42f0a7', title: '处理登录回调的默认路径', author: 'Hanbing', time: '12 分钟前', branch: 'fix/auth-redirect', lane: 0, files: ['src/auth/callback.ts'], body: '为缺少 next 参数的登录回调补充默认地址，避免进入空白页面。' },
  { hash: '97b13dc', title: '补充项目导航状态', author: 'Hanbing', time: '1 小时前', branch: '', lane: 0, files: ['src/app.ts'], body: '在页面刷新后保留当前项目和导航位置。' },
  { hash: 'a6d9031', title: '合并设置页面调整', author: 'Lin', time: '昨天', branch: 'main', lane: 0, merge: true, files: ['src/app.ts', 'package.json'], body: '合并设置页的分栏布局调整。' },
  { hash: '608fc12', title: '收紧表单与列表间距', author: 'Lin', time: '昨天', branch: '', lane: 1, files: ['src/app.ts'], body: '调整表单间距，保持按钮的触控范围。' },
  { hash: 'e710ea8', title: '初始化工作区', author: 'Hanbing', time: '2 天前', branch: '', lane: 0, files: ['package.json'], body: '创建项目入口和基础开发脚本。' },
];

function node(tag, className, text) {
  const element = document.createElement(tag);
  if (className) element.className = className;
  if (text !== undefined) element.textContent = text;
  return element;
}
function highlight(line) {
  const fragment = document.createDocumentFragment();
  const expression = /(\/\/.*$|"(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*'|\b(?:import|from|export|function|const|let|return|if|new|true|false|null|string|describe|it|expect)\b|\b\d+\b)/g;
  let cursor = 0;
  for (const match of line.matchAll(expression)) {
    fragment.append(document.createTextNode(line.slice(cursor, match.index)));
    const value = match[0];
    const type = value.startsWith('//') ? 'comment' : /^["']/.test(value) ? 'string' : /^\d/.test(value) ? 'number' : 'keyword';
    fragment.append(node('span', 'td-syntax-' + type, value));
    cursor = match.index + value.length;
  }
  fragment.append(document.createTextNode(line.slice(cursor)));
  return fragment;
}
function codeLines(lines) {
  const list = node('ol', 'td-code-lines');
  for (const text of lines) {
    const item = node('li');
    const code = node('code'); code.append(highlight(text || ' ')); item.append(code); list.append(item);
  }
  return list;
}

export function createToolDock({ icons, host = 'mac-mini', directory = '~/projects/nervlet', onHide = () => {}, onFocus = () => {}, onToast = () => {}, onOpenFile = () => {} }) {
  const projectName = directory.split('/').filter(Boolean).at(-1) || host;
  const files = { ...FILES, 'package.json': { ...FILES['package.json'],
    lines: FILES['package.json'].lines.map(line => line.includes('\"name\":') ? '  \"name\": ' + JSON.stringify(projectName) + ',' : line) } };
  let activeKind = 'terminal';
  let focused = false;
  const element = node('section', 'tool-dock');
  element.setAttribute('aria-label', '工作区工具');
  const header = node('div', 'td-header');
  const tabList = node('div', 'td-main-tabs');
  tabList.setAttribute('role', 'tablist'); tabList.setAttribute('aria-label', '工作区工具');
  const panes = new Map(), buttons = new Map();
  const body = node('div', 'td-body');
  const uid = 'tool-dock-' + Math.random().toString(36).slice(2, 9);

  function iconButton(name, label, action, className = '') {
    const button = node('button', 'td-icon-button ' + className);
    button.type = 'button'; button.innerHTML = icons(name, 18);
    button.title = label; button.setAttribute('aria-label', label); button.addEventListener('click', action);
    return button;
  }
  const definitions = [['terminal', 'terminal', '终端'], ['files', 'files', '文件'], ['diff', 'diff', 'Diff'], ['git', 'git', 'Git']];
  for (const [kind, icon, label] of definitions) {
    const button = node('button', 'td-main-tab');
    button.type = 'button'; button.innerHTML = icons(icon, 18);
    button.append(node('span', 'td-tab-label', label)); button.title = label;
    button.id = uid + '-tab-' + kind; button.setAttribute('role', 'tab');
    button.setAttribute('aria-label', label); button.setAttribute('aria-controls', uid + '-pane-' + kind);
    button.addEventListener('click', () => select(kind));
    button.addEventListener('keydown', event => {
      if (!['ArrowLeft', 'ArrowRight', 'Home', 'End'].includes(event.key)) return;
      event.preventDefault(); const index = definitions.findIndex(item => item[0] === kind);
      const next = event.key === 'Home' ? 0 : event.key === 'End' ? definitions.length - 1 :
        (index + (event.key === 'ArrowRight' ? 1 : -1) + definitions.length) % definitions.length;
      select(definitions[next][0]); buttons.get(definitions[next][0]).focus();
    });
    buttons.set(kind, button); tabList.append(button);
    const pane = node('section', 'td-pane td-' + kind + '-pane');
    pane.id = uid + '-pane-' + kind; pane.setAttribute('role', 'tabpanel');
    pane.setAttribute('aria-labelledby', button.id); panes.set(kind, pane); body.append(pane);
  }
  const actions = node('div', 'td-header-actions');
  const focusButton = iconButton('expand', '放大工具区', () => onFocus());
  actions.append(focusButton, iconButton('close', '收起工具区', () => onHide(), 'td-hide-dock'));
  header.append(tabList, actions); element.append(header, body);

  // Each terminal owns its DOM, command history and input. Switching tools never rebuilds it.
  const terminalPane = panes.get('terminal');
  const terminalBar = node('div', 'td-terminal-bar');
  const terminalTabs = node('div', 'td-terminal-tabs');
  terminalTabs.setAttribute('role', 'tablist'); terminalTabs.setAttribute('aria-label', '终端会话');
  const terminalArea = node('div', 'td-terminal-area');
  const terminalEmpty = node('div', 'td-empty');
  terminalEmpty.append(node('span', 'td-empty-title', '还没有终端'));
  const emptyAdd = node('button', 'td-text-button', '新建终端'); emptyAdd.type = 'button';
  terminalEmpty.append(emptyAdd);
  const sessions = [];
  let sessionCounter = 0, selectedSession = null;
  terminalBar.append(terminalTabs, iconButton('plus', '新建终端', () => addTerminal()));
  terminalPane.append(terminalBar, terminalArea, terminalEmpty);

  function activateTerminal(session, focus = false) {
    selectedSession = session;
    for (const item of sessions) {
      item.view.hidden = item !== session; item.tab.classList.toggle('is-active', item === session);
      item.button.setAttribute('aria-selected', String(item === session)); item.button.tabIndex = item === session ? 0 : -1;
    }
    terminalEmpty.hidden = sessions.length !== 0; terminalArea.hidden = sessions.length === 0;
    if (session && focus && activeKind === 'terminal') session.input.focus({ preventScroll: true });
  }
  function addTerminal() {
    const id = ++sessionCounter;
    const tab = node('div', 'td-terminal-chip');
    const button = node('button', 'td-terminal-chip-label', '终端 ' + id);
    button.type = 'button'; button.setAttribute('role', 'tab'); button.id = uid + '-terminal-' + id;
    const view = node('section', 'td-terminal-view'); view.setAttribute('role', 'tabpanel'); view.setAttribute('aria-labelledby', button.id);
    const status = node('div', 'td-terminal-status', '示例 · ' + host + ' · ' + directory);
    status.title = host + ' · ' + directory;
    const output = node('div', 'td-terminal-output');
    output.append(node('div', 'td-terminal-welcome', '输入 help 查看可用命令'));
    const form = node('form', 'td-terminal-prompt');
    form.autocomplete = 'off';
    const prompt = node('label', 'td-prompt-symbol', '❯');
    const input = node('input', 'td-terminal-input'); input.id = uid + '-terminal-input-' + id; prompt.htmlFor = input.id;
    input.setAttribute('aria-label', '终端 ' + id + ' 命令'); input.autocomplete = 'off'; input.spellcheck = false;
    input.autocapitalize = 'off'; input.enterKeyHint = 'send'; input.placeholder = '';
    form.append(prompt, input); view.append(status, output, form);
    const session = { id, tab, button, view, output, input, history: [], historyIndex: 0, draft: '' };
    button.addEventListener('click', () => activateTerminal(session, true));
    button.addEventListener('keydown', event => {
      if (!['ArrowLeft', 'ArrowRight'].includes(event.key)) return;
      event.preventDefault(); const index = sessions.indexOf(session);
      const next = sessions[(index + (event.key === 'ArrowRight' ? 1 : -1) + sessions.length) % sessions.length];
      activateTerminal(next); next.button.focus();
    });
    const close = iconButton('close', '关闭终端 ' + id, event => {
      event.stopPropagation(); const index = sessions.indexOf(session); sessions.splice(index, 1);
      tab.remove(); view.remove();
      if (selectedSession === session) activateTerminal(sessions[Math.min(index, sessions.length - 1)] || null);
      onToast('已关闭终端 ' + id);
    }, 'td-terminal-close');
    tab.append(button, close); sessions.push(session); terminalTabs.append(tab); terminalArea.append(view);
    form.addEventListener('submit', event => { event.preventDefault(); runCommand(session); });
    input.addEventListener('keydown', event => {
      if (!['ArrowUp', 'ArrowDown'].includes(event.key) || !session.history.length) return;
      event.preventDefault();
      if (session.historyIndex === session.history.length) session.draft = input.value;
      session.historyIndex = Math.max(0, Math.min(session.history.length, session.historyIndex + (event.key === 'ArrowUp' ? -1 : 1)));
      input.value = session.history[session.historyIndex] ?? session.draft;
      input.setSelectionRange(input.value.length, input.value.length);
    });
    activateTerminal(session);
    return session;
  }
  function runCommand(session) {
    const command = session.input.value.trim();
    if (!command) return;
    session.history.push(command); session.historyIndex = session.history.length; session.draft = ''; session.input.value = '';
    if (command === 'clear') { session.output.replaceChildren(); return; }
    const echo = node('div', 'td-terminal-echo');
    echo.append(node('span', 'td-prompt-symbol', '❯'), document.createTextNode(command)); session.output.append(echo);
    const responses = {
      pwd: directory,
      ls: 'src/    tests/    package.json    README.md',
      'git status': 'On branch fix/auth-redirect\n\nChanges not staged for commit:\n  modified:   src/auth/callback.ts\n\nUntracked files:\n  tests/auth-redirect.test.ts',
      'npm test': '示例测试结果\n\n ✓ tests/auth-redirect.test.ts (2 tests)\n\n Test Files  1 passed\n      Tests  2 passed',
      help: '可用示例命令：\n  pwd          当前目录\n  ls           项目文件\n  git status   改动状态\n  npm test     示例测试结果\n  clear        清空输出\n\n↑ / ↓ 浏览本终端的命令历史',
    };
    const result = Object.hasOwn(responses, command) ? responses[command] : '这是交互原型，不会执行真实命令。\n输入 help 查看支持的示例命令。';
    const block = node('pre', 'td-terminal-result', result); session.output.append(block);
    session.view.scrollTop = session.view.scrollHeight;
  }
  emptyAdd.addEventListener('click', () => { const session = addTerminal(); session.input.focus(); });
  addTerminal();

  // Narrow tools show a file list or preview; wide tools show both without recreating them.
  const filesPane = panes.get('files');
  const fileLayout = node('div', 'td-file-layout'); fileLayout.dataset.view = 'list';
  const tree = node('div', 'td-file-tree'); tree.setAttribute('aria-label', '项目文件');
  const rootLabel = node('div', 'td-section-label', projectName.toUpperCase());
  rootLabel.title = directory;
  tree.append(rootLabel);
  const preview = node('div', 'td-file-preview');
  const previewHeader = node('div', 'td-file-preview-header');
  const back = iconButton('chevron-right', '返回文件列表', () => { fileLayout.dataset.view = 'list'; }, 'td-file-back');
  const filename = node('span', 'td-preview-filename', '选择文件');
  const language = node('span', 'td-preview-language');
  previewHeader.append(back, filename, language);
  const previewBody = node('div', 'td-file-code');
  const emptyFile = node('div', 'td-empty'); emptyFile.append(node('span', '', '选择文件查看代码')); previewBody.append(emptyFile);
  preview.append(previewHeader, previewBody); fileLayout.append(tree, preview); filesPane.append(fileLayout);
  const fileButtons = new Map();
  function openFile(path) {
    for (const [key, button] of fileButtons) { button.classList.toggle('is-active', key === path); button.setAttribute('aria-current', String(key === path)); }
    filename.textContent = path; filename.title = path; language.textContent = files[path].language;
    previewBody.replaceChildren(codeLines(files[path].lines)); fileLayout.dataset.view = 'preview'; onOpenFile(path);
  }
  function addTree(container, entries, depth = 0) {
    for (const entry of entries) {
      const row = node('button', 'td-tree-row'); row.type = 'button'; row.style.setProperty('--depth', depth);
      if (entry.children) {
        let opened = entry.open !== false;
        const arrow = node('span', 'td-tree-arrow'); arrow.innerHTML = icons(opened ? 'chevron-down' : 'chevron-right', 14);
        const glyph = node('span', 'td-tree-icon'); glyph.innerHTML = icons('folder', 16);
        row.append(arrow, glyph, node('span', 'td-tree-name', entry.name)); row.setAttribute('aria-expanded', String(opened));
        const children = node('div', 'td-tree-group'); children.hidden = !opened;
        row.addEventListener('click', () => { opened = !opened; children.hidden = !opened; row.setAttribute('aria-expanded', String(opened)); arrow.innerHTML = icons(opened ? 'chevron-down' : 'chevron-right', 14); });
        container.append(row, children); addTree(children, entry.children, depth + 1);
      } else {
        const spacer = node('span', 'td-tree-arrow'); const glyph = node('span', 'td-tree-icon'); glyph.innerHTML = icons('file', 16);
        row.append(spacer, glyph, node('span', 'td-tree-name', entry.name)); row.title = entry.path;
        if (entry.changed) row.append(node('span', 'td-file-state', entry.changed));
        row.addEventListener('click', () => openFile(entry.path)); fileButtons.set(entry.path, row); container.append(row);
      }
    }
  }
  addTree(tree, [
    { name: 'src', children: [
      { name: 'auth', children: [
        { name: 'callback.ts', path: 'src/auth/callback.ts', changed: 'M' },
        { name: 'redirect.ts', path: 'src/auth/redirect.ts' },
      ] },
      { name: 'app.ts', path: 'src/app.ts' },
    ] },
    { name: 'tests', children: [{ name: 'auth-redirect.test.ts', path: 'tests/auth-redirect.test.ts', changed: 'U' }] },
    { name: 'package.json', path: 'package.json' },
  ]);

  const diffPane = panes.get('diff');
  const diffSummary = node('div', 'td-detail-bar');
  diffSummary.append(node('span', '', '工作区改动'), node('span', 'td-muted', '2 个文件'), node('span', 'td-added-count', '+15'), node('span', 'td-removed-count', '−1'));
  const diffFiles = node('div', 'td-diff-files');
  const diffContent = node('div', 'td-diff-content');
  diffPane.append(diffSummary, diffFiles, diffContent);
  const diffButtons = [];
  function showDiff(index) {
    diffButtons.forEach((button, i) => { button.classList.toggle('is-active', i === index); button.setAttribute('aria-pressed', String(i === index)); });
    const entry = DIFFS[index], title = node('div', 'td-diff-title', entry.path);
    const hunk = node('div', 'td-diff-hunk', index === 0 ? '@@ -1,6 +1,9 @@' : '@@ -0,0 +1,11 @@');
    const code = node('div', 'td-diff-lines'); code.setAttribute('aria-label', entry.path + ' 的改动');
    for (const [type, oldNumber, newNumber, text] of entry.lines) {
      const line = node('div', 'td-diff-line td-diff-' + type);
      const sign = type === 'added' ? '+' : type === 'removed' ? '−' : ' ';
      const textNode = node('code'); textNode.append(highlight(text || ' '));
      line.append(node('span', 'td-line-number', String(oldNumber)), node('span', 'td-line-number', String(newNumber)), node('span', 'td-diff-sign', sign), textNode); code.append(line);
    }
    diffContent.replaceChildren(title, hunk, code);
  }
  DIFFS.forEach((entry, index) => {
    const button = node('button', 'td-diff-file'); button.type = 'button';
    const glyph = node('span'); glyph.innerHTML = icons('file', 16);
    button.append(glyph, node('span', 'td-diff-file-name', entry.path), node('span', 'td-added-count', '+' + entry.added));
    if (entry.removed) button.append(node('span', 'td-removed-count', '−' + entry.removed));
    button.addEventListener('click', () => showDiff(index)); diffButtons.push(button); diffFiles.append(button);
  });
  showDiff(0);

  const gitPane = panes.get('git');
  const gitBar = node('div', 'td-detail-bar');
  const branchGlyph = node('span', 'td-tree-icon'); branchGlyph.innerHTML = icons('git', 16);
  gitBar.append(branchGlyph, node('span', 'td-git-current', 'fix/auth-redirect'), iconButton('refresh', '刷新提交记录', () => onToast('提交记录已是最新示例')));
  const gitList = node('div', 'td-git-list'); gitList.setAttribute('aria-label', '提交记录');
  const gitDetail = node('div', 'td-git-detail');
  gitPane.append(gitBar, gitList, gitDetail);
  const commitButtons = [];
  function showCommit(index) {
    commitButtons.forEach((button, i) => { button.classList.toggle('is-active', index === i); button.setAttribute('aria-pressed', String(index === i)); });
    const commit = COMMITS[index];
    const heading = node('div', 'td-git-detail-heading');
    heading.append(node('span', '', commit.title), node('code', 'td-muted', commit.hash));
    const meta = node('div', 'td-git-meta', commit.author + ' · ' + commit.time);
    const description = node('p', 'td-git-description', commit.body);
    const files = node('div', 'td-commit-files');
    for (const path of commit.files) {
      const button = node('button', 'td-commit-file'); button.type = 'button';
      button.innerHTML = icons('file', 15); button.append(node('span', '', path));
      button.addEventListener('click', () => { openFile(path); select('files'); }); files.append(button);
    }
    gitDetail.replaceChildren(heading, meta, description, files);
  }
  COMMITS.forEach((commit, index) => {
    const button = node('button', 'td-commit'); button.type = 'button';
    const graph = node('span', 'td-commit-graph' + (commit.lane ? ' is-branch' : '') + (commit.merge ? ' is-merge' : ''));
    graph.setAttribute('aria-hidden', 'true'); graph.append(node('i', 'td-graph-line'), node('i', 'td-graph-dot'));
    const details = node('span', 'td-commit-text');
    details.append(node('span', 'td-commit-title', commit.title), node('span', 'td-commit-meta', commit.hash + ' · ' + commit.author + ' · ' + commit.time));
    if (commit.branch) details.append(node('span', 'td-branch-label', commit.branch));
    button.append(graph, details); button.addEventListener('click', () => showCommit(index));
    commitButtons.push(button); gitList.append(button);
  });
  showCommit(0);

  function select(kind) {
    const normalized = ({ file: 'files', 'file-tree': 'files', 'file-explore': 'files', 'git-graph': 'git' })[kind] || kind;
    if (!panes.has(normalized)) return;
    activeKind = normalized;
    for (const [key, pane] of panes) {
      const selected = key === normalized; pane.hidden = !selected;
      const button = buttons.get(key); button.classList.toggle('is-active', selected);
      button.setAttribute('aria-selected', String(selected)); button.tabIndex = selected ? 0 : -1;
    }
  }
  function setFocused(value, compact = false) {
    focused = Boolean(value); element.classList.toggle('is-focused', focused);
    element.classList.toggle('is-compact', Boolean(compact));
    focusButton.innerHTML = icons(compact ? 'arrow-left' : focused ? 'collapse' : 'expand', 18);
    focusButton.title = compact ? '返回对话' : focused ? '恢复左右分屏' : '放大工具区';
    focusButton.setAttribute('aria-label', focusButton.title);
    if (compact) focusButton.removeAttribute('aria-pressed');
    else focusButton.setAttribute('aria-pressed', String(focused));
  }
  select(activeKind); setFocused(false);
  function backToFileList() {
    if (activeKind !== 'files' || element.clientWidth > 440 || fileLayout.dataset.view !== 'preview') return false;
    fileLayout.dataset.view = 'list'; return true;
  }
  return { element, select, setFocused, getActiveKind: () => activeKind, back: backToFileList };
}
