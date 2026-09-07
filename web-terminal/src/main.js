import { Terminal } from '@xterm/xterm';
import { FitAddon } from '@xterm/addon-fit';
import { WebLinksAddon } from '@xterm/addon-web-links';
import { Unicode11Addon } from '@xterm/addon-unicode11';
import '@xterm/xterm/css/xterm.css';
import './terminal.css';

const darkTheme = {
  background: '#101114',
  foreground: '#ECEDEF',
  cursor: '#D7D9DF',
  cursorAccent: '#0B101B',
  selectionBackground: '#285B8F99',
  black: '#1B2433',
  red: '#FF6B78',
  green: '#52E6C4',
  yellow: '#F5C26B',
  blue: '#66A3FF',
  magenta: '#C99AFF',
  cyan: '#6DD6E8',
  white: '#DCE5F2',
  brightBlack: '#617089',
  brightRed: '#FF8791',
  brightGreen: '#70F0D2',
  brightYellow: '#FFD58A',
  brightBlue: '#84B6FF',
  brightMagenta: '#DAB5FF',
  brightCyan: '#8BE5F2',
  brightWhite: '#FFFFFF'
};

const lightTheme = {
  background: '#FFFFFF',
  foreground: '#263244',
  cursor: '#078F77',
  cursorAccent: '#FFFFFF',
  selectionBackground: '#77B8E955',
  black: '#253043',
  red: '#C93C4C',
  green: '#078F77',
  yellow: '#A86A00',
  blue: '#246BCE',
  magenta: '#8A4DB5',
  cyan: '#087C8A',
  white: '#D7DFEA',
  brightBlack: '#758299',
  brightRed: '#E15361',
  brightGreen: '#0AA889',
  brightYellow: '#C98200',
  brightBlue: '#3E80DF',
  brightMagenta: '#A363CD',
  brightCyan: '#1595A3',
  brightWhite: '#FFFFFF'
};

const colorScheme = window.matchMedia('(prefers-color-scheme: dark)');

function setColorMode(colorMode) {
  const isDark = colorMode === 'dark';
  document.documentElement.dataset.colorMode = isDark ? 'dark' : 'light';
  terminal.options.theme = isDark ? darkTheme : lightTheme;
}

const terminal = new Terminal({
  // Required by the Unicode width provider; the bridge only exposes our terminalApi below.
  allowProposedApi: true,
  allowTransparency: false,
  convertEol: false,
  cursorBlink: true,
  cursorStyle: 'bar',
  // xterm sizes every cell from the font metrics; proportional UI fonts stretch ASCII spacing.
  fontFamily: '"Noto Sans Mono", monospace',
  fontSize: 14,
  fontWeight: '400',
  fontWeightBold: '600',
  lineHeight: 1.18,
  scrollback: 10000,
  smoothScrollDuration: 80,
  theme: colorScheme.matches ? darkTheme : lightTheme
});

// Match modern shells: emoji such as the prompt's globe occupy two cells.
terminal.loadAddon(new Unicode11Addon());
terminal.unicode.activeVersion = '11';

const fitAddon = new FitAddon();
terminal.loadAddon(fitAddon);
terminal.loadAddon(new WebLinksAddon((event, uri) => {
  event.preventDefault();
  window.nativeBridge?.openLink?.(uri);
}));
terminal.open(document.getElementById('terminal'));

let lastColumns = 0;
let lastRows = 0;

function fitAndNotify() {
  fitAddon.fit();
  if (terminal.cols !== lastColumns || terminal.rows !== lastRows) {
    lastColumns = terminal.cols;
    lastRows = terminal.rows;
    window.nativeBridge?.resize?.(terminal.cols, terminal.rows);
  }
}

window.terminalApi = {
  writeBase64(encoded) {
    const bytes = Uint8Array.from(atob(encoded), c => c.charCodeAt(0));
    terminal.write(bytes);
  },
  reset() { terminal.reset(); },
  write(data) {
    terminal.write(data);
  },
  writeln(data) {
    terminal.writeln(data);
  },
  clear() {
    terminal.clear();
  },
  focus() {
    terminal.focus();
  },
  fit() {
    fitAndNotify();
  },
  setTheme(theme) {
    terminal.options.theme = theme;
  },
  setColorMode(colorMode) {
    setColorMode(colorMode);
  }
};

terminal.onData((data) => {
  window.nativeBridge?.sendInput?.(data);
});

new ResizeObserver(() => fitAndNotify()).observe(document.body);

requestAnimationFrame(() => {
  fitAndNotify();

  window.nativeBridge?.terminalReady?.();
});
