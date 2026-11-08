/** App-private Mihomo outbound runtime. All operations run outside the UI thread. */
declare const networkProxy: {
  normalize(content: string): Promise<string>;
  start(configJson: string): Promise<string>;
  stop(): Promise<string>;
  status(): Promise<string>;
  selectNode(name: string): Promise<string>;
  testNode(name: string, url: string): Promise<string>;
};
export default networkProxy;
