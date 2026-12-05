/** xterm keeps its selection in the buffer, not in the DOM or the IME textarea. */
export function bindTerminalClipboard(terminal, root, { active, generation, bridge }) {
  const doc = root.ownerDocument;

  function domSelection() {
    const selection = doc.getSelection?.();
    if (!selection || selection.isCollapsed || !selection.anchorNode || !selection.focusNode) return;
    if (root.contains(selection.anchorNode) && root.contains(selection.focusNode)) return selection;
  }

  function refresh() {
    bridge()?.terminalSelectionChanged?.(active() && (terminal.hasSelection() || !!domSelection()), generation());
  }

  function copy() {
    const native = bridge();
    if (!active() || typeof native?.copyTerminalSelection !== 'function') return false;
    const text = terminal.hasSelection() ? terminal.getSelection() : domSelection()?.toString();
    if (!text) return false;
    // Invoke on the proxy object: ArkWeb proxy methods need their receiver.
    native.copyTerminalSelection(text, generation());
    return true;
  }

  terminal.onSelectionChange(refresh);
  doc.addEventListener('selectionchange', refresh);
  root.addEventListener('copy', event => {
    if (event.isTrusted && copy()) {
      event.preventDefault();
      event.stopImmediatePropagation();
    }
  }, true);
  terminal.attachCustomKeyEventHandler(event => {
    if (event.type !== 'keydown' || event.isComposing || event.altKey ||
      event.key.toLowerCase() !== 'c' || event.ctrlKey === event.metaKey) return true;
    // With no selection, Ctrl+C stays xterm's normal interrupt (ETX).
    if (!copy()) return true;
    event.preventDefault();
    return false;
  });

  return { refresh, copy };
}
