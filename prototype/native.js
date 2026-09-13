const isNative = () => document.body.classList.contains('native-preview');

export function syncNativeTheme(mode) {
  if (!isNative()) return;
  document.body.style.backgroundColor = mode === 'dark' ? '#151719' : '#fafbfa';
  try { window.NervletPreviewHost?.setDarkMode(mode === 'dark'); } catch {}
}

/** The native host exposes only preview navigation and system-bar appearance. */
export function installNativePreview({ back, icons }) {
  if (!isNative()) return;
  window.NervletPreviewNavigation = { back };
  const exit = () => { try { window.NervletPreviewHost?.exit(); } catch {} };
  const railExit = document.createElement('button');
  railExit.className = 'icon-button';
  railExit.title = '返回原工作台'; railExit.setAttribute('aria-label', '返回原工作台');
  railExit.innerHTML = icons('arrow-left'); railExit.addEventListener('click', exit);
  document.querySelector('#nav-rail').append(railExit);

  const options = document.createElement('section'); options.className = 'native-preview-options';
  const label = document.createElement('small'); label.textContent = '布局预览 · 示例数据';
  const scenario = document.createElement('button'); scenario.textContent = '体验首次使用';
  scenario.addEventListener('click', () => document.querySelector('#scenario-toggle').click());
  const leave = document.createElement('button'); leave.textContent = '返回原工作台'; leave.addEventListener('click', exit);
  options.append(label, scenario, leave); document.querySelector('#project-sidebar').append(options);
  // Native layout always follows the available Web viewport, including the keyboard.
  const resize = () => document.documentElement.style.setProperty('--preview-height', `${window.visualViewport?.height || window.innerHeight}px`);
  window.visualViewport?.addEventListener('resize', resize); window.addEventListener('resize', resize); resize();
  syncNativeTheme(document.querySelector('#app').dataset.theme);
}
