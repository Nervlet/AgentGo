import MarkdownIt from 'markdown-it';
import sanitizeHtml from 'sanitize-html';
import GithubSlugger from 'github-slugger';

export const DOCUMENT_ORIGIN = 'https://workspace-document.agentgo.invalid';
const markdown = new MarkdownIt({ html: true, linkify: true, maxNesting: 24 });
markdown.renderer.rules.heading_open = (tokens, index, options, env, renderer) => {
  const content = tokens[index + 1]?.children?.map(token => token.type.endsWith('break') ? ' ' : token.content).join('') ?? '';
  tokens[index].attrSet('id', env.slugger.slug(content));
  return renderer.renderToken(tokens, index, options);
};

const control = /[\u0000-\u001f\u007f\\]/u;
const httpLink = /^https?:\/\/[^\s/@?#]+(?::\d+)?(?:[/?#]|$)/i;
const bitmap = /\.(?:png|jpe?g|gif|webp|bmp)$/i;
const alignment = /^(?:left|center|right)$/;
const decode = value => { try { return decodeURIComponent(value); } catch { return ''; } };

function relativeTarget(reference, documentPath) {
  if (!reference || reference.length > 4096 || control.test(reference)) return null;
  const hash = reference.indexOf('#');
  const name = hash < 0 ? reference : reference.slice(0, hash);
  const anchor = hash < 0 ? '' : decode(reference.slice(hash + 1));
  if (anchor.length > 512 || control.test(anchor) || (hash >= 0 && !anchor && hash < reference.length - 1)) return null;
  if (!name) return { path: documentPath, anchor };
  if (name.includes('?')) return null;
  const decoded = decode(name);
  if (!decoded || decoded.startsWith('/') || decoded.includes(':') || control.test(decoded)) return null;
  const parts = documentPath.split('/').slice(0, -1);
  for (const part of decoded.split('/')) {
    if (!part || part === '.') continue;
    if (part === '..') { if (!parts.length) return null; parts.pop(); }
    else parts.push(part);
  }
  return parts.length ? { path: parts.join('/'), anchor } : null;
}

function alignAttributes(attrs) {
  const align = attrs.align?.toLowerCase() || /^text-align:\s*(left|center|right);?$/.exec(attrs.style ?? '')?.[1];
  return alignment.test(align) ? { align } : {};
}
const dimension = value => /^[1-9]\d{0,3}$/.test(value ?? '') && Number(value) <= 4096 ? value : undefined;
const escapeText = text => markdown.utils.escapeHtml(text);
const styles = `
:root{font-size:14px;color-scheme:light dark;--bg:#fff;--fg:#202228;--muted:#535963;--link:#3159b6;--edge:#d8dce3;--surface:#f1f3f6}
@media(prefers-color-scheme:dark){:root{--bg:#17181b;--fg:#eeeef1;--muted:#afb4bf;--link:#98b7ff;--edge:#373a40;--surface:#24262b}}
*{box-sizing:border-box}html{background:var(--bg);color:var(--fg)}
body{margin:0 auto;padding:12px clamp(12px,2.5vw,24px) 24px;max-width:1040px;font:1rem/1.55 system-ui,sans-serif;overflow-wrap:anywhere}
main>:first-child{margin-top:0}h1,h2,h3,h4,h5,h6{line-height:1.3;margin:1.1em 0 .45em;scroll-margin:12px}
h1,h2{border-bottom:1px solid var(--edge);padding-bottom:.25em}p,ul,ol,blockquote,pre,details,table{margin:.7em 0}
a{color:var(--link)}blockquote{border-inline-start:3px solid var(--edge);padding-inline-start:.85em;color:var(--muted)}
code,kbd,pre{font-family:monospace}code,kbd{background:var(--surface);padding:.1em .25em;border-radius:4px}
pre{overflow-x:auto;background:var(--surface);padding:12px;border-radius:8px;overflow-wrap:normal}pre code{padding:0}
img{max-width:100%;height:auto;vertical-align:middle}table{display:block;max-width:100%;overflow:auto;border-collapse:collapse}
th,td{padding:.4em .65em;border:1px solid var(--edge);min-width:3em}th{background:var(--surface)}hr{border:0;border-top:1px solid var(--edge)}
details{border:1px solid var(--edge);border-radius:8px;padding:.35em .75em}summary{cursor:pointer;font-weight:600}
`;

/** Web documents opt into sanitized HTML. This never changes the native chat parser. */
export function renderWorkspaceMarkdown(source, documentPath, id) {
  if (!/^[A-Za-z0-9_-]{1,80}$/.test(id)) throw new TypeError('Invalid document identity');
  const address = `${DOCUMENT_ORIGIN}/document/${id}`;
  const links = [], images = [];
  const imageIndices = new Map();
  const heading = (tagName, attrs) => ({ tagName, attribs: { ...alignAttributes(attrs), ...(attrs.id ? { id: attrs.id.slice(0, 512) } : {}) } });
  const transformTags = {
    h1: heading, h2: heading, h3: heading, h4: heading, h5: heading, h6: heading, th: heading, td: heading,
    a(tagName, attrs) {
      const href = attrs.href ?? '';
      const url = href.length <= 8192 && httpLink.test(href) && !/\s/.test(href) && !control.test(href) ? href : '';
      const target = url ? { url, path: '', anchor: '' } : relativeTarget(href, documentPath);
      if (!target) return { tagName: 'span', attribs: {} };
      if (!url && target.path === documentPath) return { tagName, attribs: { href: '#' + encodeURIComponent(target.anchor) } };
      if (links.length >= 512) return { tagName: 'span', attribs: {} };
      const index = links.push({ url, path: '', anchor: '', ...target }) - 1;
      return { tagName, attribs: { href: `${address}/link/${index}` } };
    },
    img(tagName, attrs) {
      const target = relativeTarget(attrs.src ?? '', documentPath);
      if (!target || target.anchor || !bitmap.test(target.path)) return { tagName: 'span', attribs: {}, text: attrs.alt ?? '' };
      let index = imageIndices.get(target.path);
      if (index === undefined) {
        if (images.length >= 12) return { tagName: 'span', attribs: {}, text: attrs.alt ?? '' };
        index = images.push(target.path) - 1; imageIndices.set(target.path, index);
      }
      const width = dimension(attrs.width);
      const height = dimension(attrs.height);
      return { tagName, attribs: { src: `${address}/image/${index}`, alt: attrs.alt ?? '', loading: 'lazy',
        ...(width ? { width } : {}), ...(height ? { height } : {}) } };
    }
  };
  const safe = source.length > 256000 ? `<pre>${escapeText(source)}</pre>` : sanitizeHtml(markdown.render(source, { slugger: new GithubSlugger() }), {
    allowedTags: ['h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'p', 'div', 'span', 'strong', 'b', 'em', 'i', 's', 'del', 'br', 'hr', 'blockquote',
      'ul', 'ol', 'li', 'table', 'thead', 'tbody', 'tr', 'th', 'td', 'pre', 'code', 'kbd', 'sub', 'sup', 'a', 'img', 'details', 'summary'],
    allowedAttributes: { '*': ['id', 'align'], a: ['href'], img: ['src', 'alt', 'width', 'height', 'loading'],
      ol: ['start'], details: ['open'], th: ['colspan', 'rowspan'], td: ['colspan', 'rowspan'] },
    allowedSchemes: ['https'], allowProtocolRelative: false, parseStyleAttributes: false,
    nonTextTags: ['script', 'style', 'textarea', 'option', 'iframe', 'object', 'svg', 'math', 'template', 'noscript'], transformTags
  });
  const html = '<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">' +
    '<meta name="referrer" content="no-referrer"><meta http-equiv="Content-Security-Policy" content="' +
    `default-src 'none'; img-src ${address}/image/; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">` +
    `<style>${styles}</style></head><body><main>${safe}</main></body></html>`;
  return { address, html, links, images };
}
