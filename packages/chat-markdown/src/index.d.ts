export interface MarkdownRun {
  text: string;
  bold: boolean;
  italic: boolean;
  strike: boolean;
  code: boolean;
  href: string;
}
export interface MarkdownHighlight { text: string; kind: string; }
export interface MarkdownCell { runs: MarkdownRun[]; align: string; }
export interface MarkdownRow { cells: MarkdownCell[]; header: boolean; }
export interface MarkdownBlock {
  id: string;
  kind: string;
  level: number;
  indent: number;
  quote: number;
  marker: string;
  runs: MarkdownRun[];
  code: string;
  language: string;
  highlight: MarkdownHighlight[];
  rows: MarkdownRow[];
}
export function parseMarkdown(source: string): MarkdownBlock[];

export declare function highlightCode(source: string, language: string): MarkdownHighlight[];

export interface MarkdownDocumentLink { url: string; path: string; anchor: string; }
export interface MarkdownDocument { address: string; html: string; links: MarkdownDocumentLink[]; images: string[]; }
export const DOCUMENT_ORIGIN: string;
export function renderWorkspaceMarkdown(source: string, documentPath: string, id: string): MarkdownDocument;
