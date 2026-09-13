const CATEGORIES = [
  { id: 'connections', title: 'SSH 连接', subtitle: '远程机器与工作目录', icon: 'server' },
  { id: 'credentials', title: '密钥与密码', subtitle: '连接使用的登录凭据', icon: 'key' },
  { id: 'accounts', title: '模型账号', subtitle: '模型服务与默认模型', icon: 'terminal' },
  { id: 'appearance', title: '外观', subtitle: '主题与终端字体', icon: 'type' }
];

const FONTS = [
  { id: 'jetbrains-mono', name: 'JetBrains Mono', family: 'NervletMono, ui-monospace, monospace', note: '清晰、易于分辨' },
  { id: 'fira-code', name: 'Fira Code', family: 'NervletFira, "SFMono-Regular", monospace', note: '圆润、紧凑' },
  { id: 'hack', name: 'Hack', family: 'NervletHack, Menlo, monospace', note: '经典等宽' },
  { id: 'system-mono', name: '系统等宽', family: 'ui-monospace, "SFMono-Regular", Menlo, monospace', note: '使用本机等宽字体' }
];

let settingsInstance = 0;

/** A local, disposable prototype. No SSH, model service or credential storage is used. */
export function createSettings({ icons = () => '', onClose = () => {}, onToast = () => {}, onPreferences = () => {}, onCreateProject } = {}) {
  const instance = ++settingsInstance;
  let serial = 0;
  let viewport = 960;
  let openedOnce = false;
  let category = 'connections';
  let compactScreen = 'master';
  let preferences = { theme: 'dark', fontId: 'jetbrains-mono', fontSize: 14 };
  const categoryScroll = new Map();

  function el(tag, className = '', text = '') {
    const element = document.createElement(tag);
    if (className) element.className = className;
    if (text) element.textContent = text;
    return element;
  }
  function icon(name, size = 18) {
    const element = el('span', 'settings-icon');
    element.setAttribute('aria-hidden', 'true');
    // Only the caller's trusted icon function returns HTML. User-entered values use textContent.
    element.innerHTML = icons(name, size);
    return element;
  }
  function button(label, action, { iconName = '', className = '', iconOnly = false } = {}) {
    const control = el('button', `settings-button ${className}`.trim());
    control.type = 'button';
    if (iconName) control.append(icon(iconName));
    if (!iconOnly) control.append(el('span', '', label));
    control.setAttribute('aria-label', label);
    if (iconOnly) { control.classList.add('settings-icon-button'); control.title = label; }
    control.addEventListener('click', action);
    return control;
  }
  function toast(message) { onToast(message); }
  function requestClose() { close(); onClose(); }

  const element = el('section', 'settings-page');
  element.hidden = true;
  element.setAttribute('aria-label', '设置');
  const master = el('aside', 'settings-master');
  const masterHeader = el('div', 'settings-master-header');
  masterHeader.append(button('返回工作区', requestClose, { iconName: 'arrow-left', iconOnly: true }), el('h1', '', '设置'));
  const nav = el('nav', 'settings-categories');
  nav.setAttribute('aria-label', '设置分类');
  const categoryButtons = new Map();
  for (const item of CATEGORIES) {
    const control = button(item.title, () => selectCategory(item.id), { className: 'settings-category' });
    control.replaceChildren(icon(item.icon));
    const labels = el('span', 'settings-category-labels');
    labels.append(el('span', 'settings-category-title', item.title), el('span', 'settings-category-subtitle', item.subtitle));
    control.append(labels, icon('chevron-right', 16));
    control.dataset.category = item.id;
    categoryButtons.set(item.id, control); nav.append(control);
  }
  const masterNote = el('p', 'settings-master-note', '示例配置仅用于本次原型体验。');
  master.append(masterHeader, nav, masterNote);

  const detail = el('section', 'settings-detail');
  const detailHeader = el('header', 'settings-detail-header');
  const backButton = button('返回设置', goBack, { iconName: 'chevron-left', iconOnly: true });
  const detailTitle = el('h2');
  const localBadge = el('span', 'settings-prototype-badge', '原型');
  detailHeader.append(backButton, detailTitle, localBadge);
  const detailScroll = el('div', 'settings-detail-scroll');
  detail.append(detailHeader, detailScroll);
  element.append(master, detail);

  function field(definition, value, onInput) {
    const wrapper = el('div', 'settings-field');
    const id = `settings-${instance}-field-${++serial}`;
    const label = el('label', 'settings-field-label', definition.label);
    label.htmlFor = id;
    const input = el(definition.options ? 'select' : 'input', 'settings-input');
    input.id = id; input.name = definition.key;
    if (definition.options) {
      for (const option of definition.options) {
        const item = el('option', '', option.label); item.value = option.value; input.append(item);
      }
    } else {
      input.type = definition.type || 'text';
      input.placeholder = definition.placeholder || '';
      input.autocomplete = 'off';
      input.spellcheck = false;
      if (definition.maxLength) input.maxLength = definition.maxLength;
      if (definition.type === 'number') { input.min = '1'; input.max = '65535'; input.step = '1'; }
    }
    input.value = value ?? '';
    if (definition.disabled) input.disabled = true;
    input.addEventListener('input', () => onInput(input.value));
    input.addEventListener('change', () => onInput(input.value));
    wrapper.append(label, input);
    if (definition.hint) {
      const hint = el('p', 'settings-field-hint', definition.hint); hint.id = id + '-hint';
      input.setAttribute('aria-describedby', hint.id); wrapper.append(hint);
    }
    return { element: wrapper, input };
  }

  function createCollection(config) {
    let records = config.records.map(record => ({ ...record }));
    const drafts = new Map();
    let currentId = '';
    let mode = 'list';
    let deleting = false;
    const root = el('div', 'settings-content');
    const list = el('div', 'settings-collection');
    const editor = el('div', 'settings-editor');
    const form = el('form', 'settings-form');
    const error = el('p', 'settings-error'); error.setAttribute('role', 'alert'); error.hidden = true;
    const draftLabel = el('span', 'settings-draft-label', '未保存'); draftLabel.hidden = true;
    const save = button('保存示例', () => {}, { className: 'settings-primary' }); save.type = 'submit';
    const createProject = button('创建项目', () => {
      const record = savedRecord();
      if (record && !dirty() && config.onCreate) config.onCreate({ ...record });
    }, { className: 'settings-create-project' });
    createProject.hidden = true;
    const reset = button('还原修改', () => {
      const saved = records.find(record => record.id === currentId);
      drafts.set(currentId, { ...(saved || config.empty), id: currentId }); renderEditor();
    });
    const remove = button('删除示例', () => { deleting = true; updateDeletion(); }, { className: 'settings-delete-link' });
    const deletion = el('div', 'settings-inline-confirm'); deletion.hidden = true;
    deletion.append(el('p', '', '删除此示例？只影响本次原型体验。'));
    const deleteActions = el('div', 'settings-inline-actions');
    deleteActions.append(button('保留', () => { deleting = false; updateDeletion(); }), button('删除示例', () => {
      records = records.filter(record => record.id !== currentId); drafts.delete(currentId); deleting = false;
      mode = 'list'; renderList(); root.replaceChildren(list); routeChanged(); toast('已删除示例，仅影响本次体验');
    }, { className: 'settings-danger' }));
    deletion.append(deleteActions);
    const actions = el('div', 'settings-form-actions');
    actions.append(save, reset, createProject, draftLabel);
    const editorFooter = el('div', 'settings-editor-footer'); editorFooter.append(remove, deletion);
    editor.append(form, editorFooter);

    function savedRecord() { return records.find(record => record.id === currentId); }
    function dirty() {
      const saved = savedRecord(), draft = drafts.get(currentId);
      return !!draft && (!saved || config.fields.some(item => draft[item.key] !== saved[item.key]));
    }
    function updateDirty() {
      const changed = dirty();
      draftLabel.hidden = !changed; reset.disabled = !changed;
      createProject.hidden = !config.onCreate || !savedRecord();
      createProject.disabled = changed;
      createProject.title = changed ? '先保存修改，再创建项目' : '使用此连接创建项目';
    }
    function updateDeletion() { deletion.hidden = !deleting; remove.hidden = deleting || !savedRecord(); }
    function renderEditor() {
      const draft = drafts.get(currentId);
      form.replaceChildren();
      const intro = el('div', 'settings-editor-intro');
      const leading = el('span', 'settings-record-icon'); leading.append(icon(config.icon));
      intro.append(leading, el('p', '', config.editorDescription));
      form.append(intro);
      const fields = el('div', 'settings-fields');
      for (const definition of config.fields) {
        const control = field(definition, draft[definition.key], value => {
          draft[definition.key] = value;
          error.hidden = true; updateDirty();
        });
        if (definition.half) control.element.classList.add('settings-field-half');
        fields.append(control.element);
      }
      error.hidden = true;
      form.append(fields, error, actions);
      if (config.note) form.append(el('p', 'settings-form-note', config.note));
      updateDirty(); updateDeletion();
    }
    function openRecord(id) {
      currentId = id; deleting = false;
      if (!drafts.has(id)) drafts.set(id, { ...records.find(record => record.id === id) });
      mode = 'editor'; compactScreen = 'detail'; renderEditor(); root.replaceChildren(editor); routeChanged(); detailScroll.scrollTop = 0;
    }
    function addRecord() {
      // Return to the unfinished new record instead of generating a second empty draft.
      const unfinished = [...drafts.keys()].find(id => !records.some(record => record.id === id));
      const id = unfinished || `prototype-${config.id}-${++serial}`;
      if (!drafts.has(id)) drafts.set(id, { ...config.empty, id });
      openRecord(id);
    }
    function renderList() {
      list.replaceChildren();
      const toolbar = el('div', 'settings-section-toolbar');
      toolbar.append(el('p', 'settings-list-count', `${records.length} ${config.unit}`),
        button(config.addLabel, addRecord, { iconName: 'plus', className: 'settings-primary' }));
      list.append(toolbar, el('p', 'settings-section-description', config.description));
      const items = el('div', 'settings-records');
      for (const record of records) {
        const control = button(record.name, () => openRecord(record.id), { className: 'settings-record' });
        control.replaceChildren();
        const leading = el('span', 'settings-record-icon'); leading.append(icon(config.icon, 20));
        const labels = el('span', 'settings-record-labels');
        const title = el('span', 'settings-record-title');
        title.append(el('span', '', record.name), el('span', 'settings-record-status', config.status));
        labels.append(title, el('span', 'settings-record-description', config.summary(record)));
        if (drafts.has(record.id) && config.fields.some(item => drafts.get(record.id)[item.key] !== record[item.key])) {
          labels.append(el('span', 'settings-record-draft', '有未保存的修改'));
        }
        control.append(leading, labels, icon('chevron-right', 16));
        control.dataset.record = record.id; items.append(control);
      }
      if (!records.length) {
        const empty = el('div', 'settings-empty'); empty.append(icon(config.icon, 28), el('p', '', config.emptyLabel)); items.append(empty);
      }
      const unfinished = [...drafts.keys()].find(id => !records.some(record => record.id === id));
      if (unfinished) {
        items.append(button('继续未保存的示例', () => openRecord(unfinished), { iconName: 'chevron-right', className: 'settings-resume' }));
      }
      list.append(items);
    }
    form.addEventListener('submit', event => {
      event.preventDefault();
      const draft = drafts.get(currentId);
      const message = config.validate(draft);
      if (message) { error.textContent = message; error.hidden = false; return; }
      const record = { ...draft, name: draft.name.trim() };
      const existing = records.findIndex(item => item.id === currentId);
      if (existing >= 0) records[existing] = record; else records.push(record);
      // Keep the live draft object used by the input handlers after saving.
      Object.assign(draft, record);
      form.elements.namedItem('name').value = record.name;
      updateDirty(); updateDeletion(); renderList(); routeChanged();
      toast(config.savedMessage);
    });
    renderList(); root.append(list);
    return {
      element: root,
      openNew: addRecord,
      getRecords: () => records.map(record => ({ ...record })),
      title: () => mode === 'editor' ? (savedRecord() ? config.editTitle : config.newTitle) : config.title,
      canBack: () => mode === 'editor',
      back() {
        if (deleting) { deleting = false; updateDeletion(); return; }
        mode = 'list'; renderList(); root.replaceChildren(list); routeChanged(); detailScroll.scrollTop = 0;
      }
    };
  }

  const connections = createCollection({
    id: 'connections', title: 'SSH 连接', editTitle: '编辑连接', newTitle: '添加连接', icon: 'server', unit: '台机器',
    addLabel: '添加连接', emptyLabel: '添加一台示例机器，体验连接管理。', status: '未连接',
    description: '连接独立管理，在项目中选择机器与工作目录。',
    editorDescription: '为机器起一个容易辨认的名字。项目可引用这条连接。',
    note: '这里仅编辑示例资料，不会连接服务器，也不采集密码或私钥。',
    savedMessage: '已保存示例连接（仅本次体验），未发起 SSH 连接',
    onCreate: typeof onCreateProject === 'function' ? record => onCreateProject(publicConnection(record)) : undefined,
    summary: record => `${record.username}@${record.hostname} · ${record.port}`,
    empty: { name: '', hostname: '', port: '22', username: 'dev', directory: '~/projects', auth: 'key' },
    records: [
      { id: 'prototype-mac-mini', name: 'Mac mini', hostname: 'mac-mini.local', port: '22', username: 'dev', directory: '~/projects', auth: 'key' },
      { id: 'prototype-build-server', name: 'Build server', hostname: 'build.example.net', port: '22', username: 'dev', directory: '/workspace', auth: 'key' }
    ],
    fields: [
      { key: 'name', label: '连接名称', placeholder: '例如：我的 Mac mini', maxLength: 80 },
      { key: 'hostname', label: '主机地址', placeholder: 'hostname 或 IP 地址', maxLength: 253 },
      { key: 'username', label: '用户名', placeholder: 'dev', maxLength: 64, half: true },
      { key: 'port', label: '端口', type: 'number', half: true },
      { key: 'auth', label: '认证方式', options: [{ value: 'key', label: 'SSH 密钥（示例）' }, { value: 'password', label: '密码（示例）' }] },
      { key: 'directory', label: '默认目录', placeholder: '~/projects', maxLength: 1024, hint: '创建项目时仍可选择其他目录。' }
    ],
    validate(record) {
      if (!record.name.trim()) return '请填写连接名称。';
      if (!record.hostname.trim() || /\s/.test(record.hostname.trim())) return '请填写不含空格的主机地址。';
      if (!record.username.trim()) return '请填写用户名。';
      if (!/^\d+$/.test(record.port) || Number(record.port) < 1 || Number(record.port) > 65535) return '端口应为 1–65535 的整数。';
      return '';
    }
  });

  const credentials = createCollection({
    id: 'credentials', title: '密钥与密码', editTitle: '凭据资料', newTitle: '添加示例凭据', icon: 'key', unit: '项凭据',
    addLabel: '添加示例', emptyLabel: '示例凭据会出现在这里。', status: '示例',
    description: '凭据集中管理，连接只保存对凭据的引用。',
    editorDescription: '此页演示凭据的命名和分类。原型不生成、不读取真实密钥。',
    note: '实际版本的密钥生成、加密保存和解锁流程在手机端完成。',
    savedMessage: '已保存凭据名称示例，未生成或保存密钥',
    summary: record => record.kind === 'key' ? 'Ed25519 · SSH 密钥示例' : '密码凭据示例',
    empty: { name: '', kind: 'key' },
    records: [{ id: 'prototype-development-key', name: '开发密钥', kind: 'key' }, { id: 'prototype-deploy-password', name: '部署密码', kind: 'password' }],
    fields: [
      { key: 'name', label: '凭据名称', placeholder: '例如：开发密钥', maxLength: 80 },
      { key: 'kind', label: '凭据类型', options: [{ value: 'key', label: 'SSH 密钥' }, { value: 'password', label: '密码' }] },
      { key: 'secret', label: '密钥 / 密码', disabled: true, placeholder: '原型不采集真实凭据', hint: '只需体验名称与类型的管理方式。' }
    ],
    validate: record => record.name.trim() ? '' : '请填写凭据名称。'
  });

  const accounts = createCollection({
    id: 'accounts', title: '模型账号', editTitle: '模型账号资料', newTitle: '添加模型账号', icon: 'terminal', unit: '个账号',
    addLabel: '添加账号', emptyLabel: '添加示例账号，体验模型配置。', status: '未验证',
    description: '账号由手机统一管理，会话中选择要使用的账号。',
    editorDescription: '设置服务与模型名称。账号选择和 Agent 内核相互独立。',
    note: '此处不会请求模型服务。实际密钥与账号验证不在原型中执行。',
    savedMessage: '已保存模型账号示例，未调用模型服务',
    summary: record => `${record.provider === 'anthropic' ? 'Anthropic' : record.provider === 'openai' ? 'OpenAI' : '兼容服务'} · ${record.model || '未指定模型'}`,
    empty: { name: '', provider: 'anthropic', model: '', baseUrl: '' },
    records: [{ id: 'prototype-personal-model', name: '个人开发账号', provider: 'anthropic', model: '默认模型（示例）', baseUrl: '' }],
    fields: [
      { key: 'name', label: '账号名称', placeholder: '例如：个人开发账号', maxLength: 80 },
      { key: 'provider', label: '模型服务', options: [{ value: 'anthropic', label: 'Anthropic' }, { value: 'openai', label: 'OpenAI' }, { value: 'compatible', label: 'OpenAI 兼容服务' }] },
      { key: 'model', label: '模型名称', placeholder: '填写模型 ID（此处仅为示例）', maxLength: 200 },
      { key: 'baseUrl', label: '自定义服务地址', placeholder: '留空使用服务默认地址', maxLength: 2048 },
      { key: 'apiKey', label: 'API Key', disabled: true, placeholder: '原型不采集 API Key' }
    ],
    validate: record => record.name.trim() ? '' : '请填写账号名称。'
  });

  function createAppearance() {
    const root = el('div', 'settings-content settings-appearance');
    const themeGroup = el('section', 'settings-preference-group');
    themeGroup.append(el('h3', '', '主题'));
    const themes = el('div', 'settings-theme-options');
    const themeButtons = new Map();
    for (const choice of [{ id: 'system', name: '跟随系统', icon: 'settings' }, { id: 'light', name: '浅色', icon: 'sun' }, { id: 'dark', name: '深色', icon: 'moon' }]) {
      const control = button(choice.name, () => updatePreferences({ theme: choice.id }), { iconName: choice.icon, className: 'settings-choice' });
      control.dataset.theme = choice.id; themeButtons.set(choice.id, control); themes.append(control);
    }
    themeGroup.append(themes, el('p', 'settings-field-hint', '切换后立即预览整个工作区。'));
    const fontGroup = el('section', 'settings-preference-group');
    fontGroup.append(el('h3', '', '终端字体'));
    const fontOptions = el('div', 'settings-font-options');
    const fontButtons = new Map();
    for (const font of FONTS) {
      const control = button(font.name, () => updatePreferences({ fontId: font.id }), { className: 'settings-font-choice' });
      control.replaceChildren();
      const labels = el('span', 'settings-font-labels');
      labels.append(el('span', 'settings-font-name', font.name), el('span', 'settings-font-note', font.note));
      const sample = el('code', '', '0O 1lI'); sample.style.fontFamily = font.family;
      const mark = icon('check', 16); mark.classList.add('settings-choice-check');
      control.append(labels, sample, mark); control.dataset.font = font.id;
      fontButtons.set(font.id, control); fontOptions.append(control);
    }
    fontGroup.append(fontOptions);
    const sizeRow = el('div', 'settings-size-row');
    const sizeText = el('span', 'settings-size-value'); sizeText.setAttribute('aria-live', 'polite');
    const decrease = button('减小字号', () => updatePreferences({ fontSize: preferences.fontSize - 1 }), { iconOnly: true }); decrease.textContent = '−';
    const increase = button('增大字号', () => updatePreferences({ fontSize: preferences.fontSize + 1 }), { iconOnly: true }); increase.textContent = '+';
    const stepper = el('div', 'settings-stepper'); stepper.append(decrease, sizeText, increase);
    sizeRow.append(el('span', '', '字号'), stepper); fontGroup.append(sizeRow);
    const preview = el('section', 'settings-terminal-preview');
    const previewHeader = el('div', 'settings-preview-header');
    previewHeader.append(icon('terminal', 16), el('span', '', '终端排版预览'));
    const sample = el('pre', 'settings-preview-code');
    sample.textContent = '$ cd ~/projects\n$ git status --short\n M src/main.ts\n\nconst ready = true;\n0O  1lI  {} [] ()  => !=\n终端中文 · Terminal';
    preview.append(previewHeader, sample);
    const foot = el('div', 'settings-appearance-footer');
    foot.append(el('p', 'settings-field-hint', '三款内置字体包含 Nerd 图标，系统等宽使用本机字体。'),
      button('恢复默认', () => updatePreferences({ theme: 'dark', fontId: 'jetbrains-mono', fontSize: 14 })));
    root.append(themeGroup, fontGroup, preview, foot);
    function refresh() {
      for (const [id, control] of themeButtons) {
        control.classList.toggle('is-selected', id === preferences.theme); control.setAttribute('aria-pressed', String(id === preferences.theme));
      }
      for (const [id, control] of fontButtons) {
        control.classList.toggle('is-selected', id === preferences.fontId); control.setAttribute('aria-pressed', String(id === preferences.fontId));
      }
      sizeText.textContent = `${preferences.fontSize} px`;
      decrease.disabled = preferences.fontSize <= 12; increase.disabled = preferences.fontSize >= 22;
      const font = FONTS.find(item => item.id === preferences.fontId) || FONTS[0];
      sample.style.fontFamily = font.family; sample.style.fontSize = preferences.fontSize + 'px';
    }
    refresh();
    return { element: root, title: () => '外观', canBack: () => false, back() {}, refresh };
  }
  const appearance = createAppearance();
  const sections = { connections, credentials, accounts, appearance };

  function updatePreferences(patch) {
    const next = { ...preferences, ...patch };
    next.fontSize = Math.max(12, Math.min(22, Math.round(next.fontSize)));
    try { onPreferences({ ...next }); }
    catch { toast('外观预览未能切换，请重试'); return; }
    preferences = next; appearance.refresh();
  }
  function routeChanged() {
    const section = sections[category];
    detailTitle.textContent = section.title();
    backButton.hidden = viewport >= 680 && !section.canBack();
    const label = section.canBack() ? `返回${CATEGORIES.find(item => item.id === category).title}` : '返回设置';
    backButton.setAttribute('aria-label', label); backButton.title = label;
    element.dataset.layout = viewport >= 680 ? 'split' : 'compact';
    element.dataset.screen = compactScreen;
    element.dataset.category = category;
    master.hidden = viewport < 680 && compactScreen === 'detail';
    detail.hidden = viewport < 680 && compactScreen === 'master';
    for (const [id, control] of categoryButtons) {
      control.classList.toggle('is-selected', id === category);
      if (id === category) control.setAttribute('aria-current', 'page'); else control.removeAttribute('aria-current');
    }
  }
  function selectCategory(id) {
    if (!sections[id]) return;
    categoryScroll.set(category, detailScroll.scrollTop);
    category = id; compactScreen = 'detail';
    detailScroll.replaceChildren(sections[id].element);
    detailScroll.scrollTop = categoryScroll.get(id) || 0;
    routeChanged();
  }
  function goBack() {
    if (sections[category].canBack()) { sections[category].back(); return; }
    if (viewport < 680 && compactScreen === 'detail') {
      compactScreen = 'master'; routeChanged(); return;
    }
    requestClose();
  }
  function open(initialCategory = 'connections') {
    const explicitCategory = arguments.length > 0;
    element.hidden = false;
    if (explicitCategory && sections[initialCategory]) selectCategory(initialCategory);
    else if (!openedOnce) {
      category = 'connections'; compactScreen = 'master'; detailScroll.replaceChildren(connections.element);
    }
    openedOnce = true; routeChanged();
  }
  function close() { element.hidden = true; }
  function openNewConnection() { open('connections'); connections.openNew(); }
  function publicConnection(record) {
    // Explicit metadata whitelist. Callers cannot mutate records or receive credential fields.
    return { id: record.id, name: record.name, hostname: record.hostname, username: record.username,
      port: Number(record.port), directory: record.directory, auth: record.auth };
  }
  function getConnections() { return connections.getRecords().map(publicConnection); }
  function setViewport(width) {
    if (Number.isFinite(width) && width > 0) viewport = width;
    // Width changes only affect visibility. Forms, selections and scroll DOM are retained.
    routeChanged();
  }
  element.addEventListener('keydown', event => {
    if (event.key === 'Escape') { event.preventDefault(); event.stopPropagation(); goBack(); }
  });
  detailScroll.append(connections.element);
  routeChanged();
  return { element, open, close, setViewport, openNewConnection, getConnections, back: goBack };
}
