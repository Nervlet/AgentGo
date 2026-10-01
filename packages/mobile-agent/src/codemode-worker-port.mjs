// Adapt only Pi's worker entry to a browser Worker. Model code still runs in
// QuickJS/WASM, never in the WebView's JavaScript realm or this worker's realm.
export let workerData;
let listener;
export const parentPort = {
  postMessage: value => globalThis.postMessage(value),
  on: (name, callback) => { if (name === 'message') listener = callback; }
};
export const ready = new Promise(resolve => {
  globalThis.onmessage = event => {
    if (!workerData) { workerData = event.data; resolve(); }
    else listener?.(event.data);
  };
});
