import { compileArkUIController } from '../helpers/arkui-controller.mjs';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { loadEts, runEts } from '../helpers/ets-loader.mjs';
import { agentAccountModel } from '../helpers/agent-account-model.mjs';
import { conversationListModel, localizedConversationModels, frameModel, conversationPresentation, presentationModel as presentation } from '../helpers/conversation-list-model.mjs';

export const navigation = loadEts('entry/src/main/ets/features/chat/model/ConversationNavigation.ets',
  { '../../../shared/model/ClockTime': loadEts('entry/src/main/ets/shared/model/ClockTime.ets') });
export const pickerPresentation = loadEts('entry/src/main/ets/features/chat/model/ModelPickerPresentation.ets', { '../../../core/agent/AgentAccount': agentAccountModel });
export const sources = new Map();
export function compileController(name) {
  const source = readFileSync(new URL('../../entry/src/main/ets/features/chat/components/' + name + '.ets', import.meta.url), 'utf8');
  sources.set(name, source);
  return compileArkUIController(source, name);
}
export const paneCode = compileController('ConversationPane');
export const navigatorCode = compileController('ConversationNavigator');
export const pickerCode = compileController('ModelPickerCard');
export const sessionControlCode = compileController('ConversationSessionControl');
export const plain = value => JSON.parse(JSON.stringify(value));
export const TouchType = { Down: 0, Up: 1, Move: 2, Cancel: 3 };
export const ScrollSource = { DRAG: 0, FLING: 1, EDGE_EFFECT: 2, OTHER_USER_INPUT: 3, SCROLL_BAR: 4, SCROLL_BAR_FLING: 5, SCROLLER: 6, SCROLLER_ANIMATION: 7 };
export const ScrollState = { Idle: 0, Scroll: 1, Fling: 2 };


export function task(id = 'first', rounds = 5) {
  return { id, status: 'idle', draft: '', messages: Array.from({ length: rounds }, (_, index) => [
    { id: id + '-user-' + index, role: 'user', text: 'Question ' + index, time: '10:00' },
    { id: id + '-assistant-' + index, role: 'assistant', text: 'Answer ' + index, content: [{ type: 'text', text: 'Answer ' + index }], status: 'completed', time: '10:01' }
  ]).flat() };
}

export function harness(localeState) {
  const localModels = localeState ? localizedConversationModels(localeState) : undefined;
  const calls = { scroll: [], dismiss: 0, dispose: 0, begin: 0, cancel: 0, jump: [], selecting: false, haptics: [] };
  const timers = new Map();
  let nextTimer = 0;
  let pane;
  class Scroller {
    _offset = 0;
    limit = 2000;
    positions = new Map();
    get offset() { return this._offset; }
    set offset(value) {
      this._offset = value;
      if (pane && this === pane.messageScroller) pane.firstVisible = Math.min(pane.listData.totalCount() - 1, Math.max(0, Math.floor(value / (400 / 3))));
    }
    currentOffset() { return { xOffset: 0, yOffset: this.offset }; }
    isAtEnd() { return this.offset >= this.limit; }
    scrollTo(options) { calls.scroll.push({ kind: 'position', ...plain(options) }); this.offset = options.yOffset; }
    scrollEdge(edge) { calls.scroll.push({ kind: 'edge', edge }); this.offset = this.limit; }
    scrollToIndex(index, _smooth, align, options) {
      // The native list has one history header before the message datasource.
      index -= 1;
      calls.scroll.push({ kind: 'index', index, align });
      this.offset = align === 'end' ? this.limit : this.top(index) + (options?.extraOffset ?? 0);
    }
    scrollBy(_x, y) { calls.scroll.push({ kind: 'delta', y }); this.offset += y; }
    top(index) { return this.positions.get(index) ?? index * (400 / 3); }
    getItemRect(index) {
      index -= 1;
      const y = this.top(index) - this.offset, height = 400 / 3;
      return { x: 0, y, width: 300, height: y + height <= 0 || y >= 600 ? 0 : height };
    }
  }
  const branches = new Map();
  const intervals = new Map();
  const workspaceModel = loadEts('entry/src/main/ets/core/workspace/WorkbenchModels.ets');
  const branchRuntime = {
    hostKey: host => [host.id, host.hostname, host.credentialId].join(':'),
    open(_context, host, _id, directory) {
      const key = this.hostKey(host) + ':' + directory;
      if (!branches.has(key)) {
        const listeners = new Set();
        const handle = { connection: { state: { phase: 'idle' } }, reads: 0, listeners,
          emit(branch, rootPath = '') { listeners.forEach(fn => fn({ branch, rootPath })); },
          controller: { subscribe(fn) { listeners.add(fn); fn({ branch: '', rootPath: '' }); return () => listeners.delete(fn); },
            refreshBranch() { handle.reads++; return Promise.resolve(); } } };
        branches.set(key, handle);
      }
      return branches.get(key);
    }
  };
  const dependencies = {
    '../../../shared/model/ComponentMetrics': loadEts('entry/src/main/ets/shared/model/ComponentMetrics.ets'),
    '@kit.BasicServicesKit': { pasteboard: {} },
    '../../../core/settings/AppAppearance': loadEts('entry/src/main/ets/core/settings/AppAppearance.ets'),
    '../../../core/workspace/TaskAttachment': loadEts('entry/src/main/ets/core/workspace/TaskAttachment.ets'),
    '../../../core/workspace/WorkbenchModels': workspaceModel,
    '../../workspace/service/WorkspaceRuntime': { WorkspaceRuntime: branchRuntime },
    '../../../core/agent/AgentAccount': agentAccountModel,
    '../model/SideChat': loadEts('entry/src/main/ets/features/chat/model/SideChat.ets'),
    '../model/ConversationResources': loadEts('entry/src/main/ets/features/chat/model/ConversationResources.ets'),
    '../model/ConversationNavigation': localModels?.navigation ?? navigation,
    '../model/ConversationPresentation': localModels?.conversation ?? conversationPresentation,
    '../model/ConversationSessionPresentation': loadEts('entry/src/main/ets/features/chat/model/ConversationSessionPresentation.ets'),
    '../model/ModelPickerPresentation': pickerPresentation,
    '../model/VoiceInputWaveform': loadEts('entry/src/main/ets/features/chat/model/VoiceInputWaveform.ets'),
    '../model/MarkdownPresentation': localModels?.messages ?? presentation,
    '../model/ConversationListData': localModels?.list ?? conversationListModel(),
    '../../../shared/model/FrameUpdate': frameModel,
    '../../../shared/model/Haptics': { haptic: kind => calls.haptics.push(kind) },
    '@kit.ArkUI': { LengthMetrics: { vp: value => value } },
    '../service/ChatTextSelection': {
      ChatTextSelection: { hasSelection: () => calls.selecting, dismiss() { calls.dismiss++; calls.selecting = false; } },
      ChatTextSelectionOwner: class { dispose() { calls.dispose++; } }
    }
  };
  const globals = { ScrollAlign: { START: 'start', END: 'end' }, SliderChangeMode: { Begin: 0, Moving: 1, End: 2, Click: 3 }, Scroller, TouchType, ScrollSource, ScrollState, Edge: { Bottom: 'bottom' },
    setTimeout(callback) { const id = ++nextTimer; timers.set(id, callback); return id; },
    clearTimeout(id) { timers.delete(id); },
    setInterval(callback) { const id = ++nextTimer; intervals.set(id, callback); return id; },
    clearInterval(id) { intervals.delete(id); }
  };
  function load(code, name) {
    const exports = {};
    runEts(code, { ...globals, __testLocaleState: localeState, exports, require(name) {
      if (!(name in dependencies)) throw Error('Unexpected runtime dependency: ' + name);
      return dependencies[name];
    } });
    return new exports[name]();
  }
  const picker = load(pickerCode, 'ModelPickerCard');
  const sessionControl = load(sessionControlCode, 'ConversationSessionControl');
  pane = load(paneCode, 'ConversationPane');
  pane.getUIContext = () => ({ getHostContext: () => ({}), px2vp: value => value / 2.75,
    getMeasureUtils: () => ({ measureTextSize: options => ({ width: Array.from(options.textContent).reduce((sum, character) => sum + (character.codePointAt(0) > 255 ? 1 : 0.55), 0) * parseFloat(options.fontSize) * pane.appearance.fontSize / 14 * 2.75 }) }),
    postFrameCallback: callback => { timers.set(++nextTimer, (layout = () => {}) => {
      callback.onFrame(0); layout(); callback.onIdle(0);
    }); } });
  picker.getUIContext = pane.getUIContext;
  const rail = load(navigatorCode, 'ConversationNavigator');
  rail.trackHeight = 412;
  rail.onBegin = () => { calls.begin++; pane.beginNavigation(); };
  rail.onCancel = () => { calls.cancel++; pane.cancelNavigation(); };
  rail.onJump = id => { calls.jump.push(id); pane.jumpToAnchor(id); };
  rail.onLatest = () => pane.jumpToLatest();
  const contextExpression = sources.get('ConversationPane').match(/contextKey:\s*([^\r\n]+),\s*$/m)?.[1];
  assert.ok(contextExpression, 'production navigator must have an explicit context key');
  const contextKey = new Function('return (' + contextExpression + ')');
  assert.match(sources.get('ConversationNavigator'), /@Watch\('cancelPreview'\)\s+contextKey\b/,
    'the context watcher must cancel the gesture');
  function syncRail() {
    rail.anchors = pane.anchors;
    rail.activeIndex = pane.activeAnchor;
    rail.visibleEndIndex = pane.visibleAnchorEnd;
    rail.availableWidth = pane.historyWidth;
    const next = contextKey.call(pane);
    if (next !== rail.contextKey) { rail.contextKey = next; rail.cancelPreview(); }
  }
  function flush(layout = () => {}) {
    const pending = [...timers.entries()];
    for (const [id, callback] of pending) if (timers.delete(id)) callback(layout);
  }
  function open(next = task()) {
    pane.task = next; pane.agentRunning = next.status === 'running'; pane.onTaskChanged(); syncRail();
    return next;
  }
  function measure() {
    for (let index = 0; index < pane.listData.totalCount(); index++) {
      pane.measureRow(pane.task.id, pane.listData.getData(index).id, 400 / 3);
    }
    syncRail();
  }
  function touch(type, points) {
    let stopped = false;
    rail.touch({ type, changedTouches: points.map(([id, y]) => ({ id, y, x: 20 })), stopPropagation() { stopped = true; } });
    assert.equal(stopped, true, 'rail gestures must not become sidebar swipes');
  }
  function ready() { open(); flush(); measure(); flush(); calls.scroll.length = 0; }
  return { picker, sessionControl, pane, rail, calls, timers, branches, intervals, flush, open, measure, touch, syncRail, ready, scroller: pane.messageScroller };
}

export function unreadPane() {
  const h = harness(), next = task('unread', 2), seen = [];
  next.unreadReplyId = next.messages.at(-1).id;
  h.pane.onReplySeen = (taskId, replyId) => seen.push([taskId, replyId]);
  h.open(next); h.flush(); h.pane.followLatest = false; h.pane.scrollViewportHeight = 600;
  const rows = Array.from({ length: h.pane.listData.totalCount() }, (_, i) => h.pane.listData.getData(i));
  const body = rows.findIndex(row => row.messageId === next.unreadReplyId && row.kind === 'markdown');
  const header = rows.findIndex(row => row.messageId === next.unreadReplyId && row.kind === 'header');
  assert.ok(body >= 0); assert.ok(header >= 0);
  return { ...h, next, seen, body, header };
}

export function indexedTask(id='indexed',rounds=60){
 const next=task(id,rounds);next.messages.forEach((message,index)=>{message.piEntryId='entry-'+index;});return next;
}

export function directory(next){
 const anchors=next.messages.map((message,messageIndex)=>({...message,messageIndex})).filter(message=>message.role==='user')
  .map(message=>({piEntryId:message.piEntryId,messageIndex:message.messageIndex,role:message.role,text:message.text,preview:'Reply',createdAt:'2026-10-01T09:00:00Z'}));
 return {revision:'r',total:anchors.length,anchors,nextOffset:anchors.length,hasMore:false};
}

export function foreground(h, active) {
  const watcher = sources.get('ConversationPane').match(/@StorageProp\('workbenchForeground'\) @Watch\('([^']+)'\)/)?.[1];
  assert.ok(watcher, 'the production foreground property must dispatch its lifecycle handler');
  h.pane.branchForeground = active; h.pane[watcher]();
}

export function visible(h, active) {
  h.pane.paneVisible = active; h.pane.onPaneVisibilityChanged();
}

export function readHistory(h, offset) {
  h.pane.userWillScroll(ScrollSource.DRAG); h.scroller.offset = offset;
  h.pane.recordUserScroll(); h.pane.scrollStopped();
}

export function diffTask(id = 'diff', count = 1) {
  return { id, status: 'idle', draft: '', messages: [
    { id: id + '-user', role: 'user', text: 'Edit files', time: '10:00' },
    { id: id + '-assistant', role: 'assistant', text: '', time: '10:01', runId: 'run', content:
      Array.from({ length: count }, (_, index) => ({ type: 'toolCall', toolCallId: 'edit-' + index, toolName: 'edit', status: 'completed',
        diff: { path: 'src/file-' + index + '.ts', patch: '@@ -1 +1 @@\n-old\n+new\n', added: 1, removed: 1, truncated: false } })) }
  ] };
}

export function expandDiff(h, next = diffTask()) {
  h.open(next); h.flush();
  const process = h.pane.displayedMessages.find(message => message.kind === 'process');
  if (!process.expanded) h.pane.toggleProcess(process);
  h.pane.beforeDisclosure(); process.items.forEach(block => { block.expanded = true; }); h.pane.contentDisclosureChanged(); h.flush();
  return process;
}

export function narrationTask(id = 'narration') {
  const source = { ...diffTask(id, 1), status: 'running' };
  source.messages[1].content.unshift({ type: 'text', text: 'Inspect configuration first.' });
  source.messages[1].content.push({ type: 'thinking', text: 'Check assumptions' });
  source.messages.push({ id: id + '-progress', role: 'assistant', text: '10 streams still fail at 23 seconds.',
    content: [{ type: 'text', text: '10 streams still fail at 23 seconds.' }], status: 'streaming', time: '10:02', runId: 'run' });
  return source;
}

export function finishNarration(source, status = 'completed') {
  return { ...source, status: 'idle', messages: source.messages.map(value => ({ ...value, status: 'completed' })).concat({
    id: source.id + '-finish', role: 'assistant', runId: 'run', status, time: '10:03',
    text: status === 'completed' ? 'Final result' : '',
    content: status === 'completed' ? [{ type: 'text', text: 'Final result' }] : [],
    ...(status === 'failed' ? { error: 'Network failure' } : {})
  }) };
}

export const mainRows = h => Array.from({ length: h.pane.listData.totalCount() }, (_, i) => h.pane.listData.getData(i));
