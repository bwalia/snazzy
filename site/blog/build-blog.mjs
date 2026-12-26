#!/usr/bin/env node
// Blog sidebar + archive generator for site/blog (no dependencies, Node 18+).
//
//   node site/blog/build-blog.mjs
//
// For every post (site/blog/*.html except index.html) it reads the
// <script type="application/json" id="post-meta"> block, gives each h2/h3 a
// stable id, and fills the sidebar (On this page, Blog archive, Recent weeks,
// Full archive, Related) between the <!-- blog-sidebar:start/end --> markers.
// It then rewrites site/blog/archive/** (all / year / month / week pages) and
// site/blog/posts.json. Safe to run again: unchanged input gives unchanged output.
// See site/blog/README.md.
import { readFileSync, writeFileSync, readdirSync, rmSync, mkdirSync } from 'node:fs';
import { basename, dirname, join, posix, relative, resolve, sep } from 'node:path';
import { fileURLToPath } from 'node:url';

const BLOG_DIR = dirname(fileURLToPath(import.meta.url));

const SITE = {
  name: 'Snazzy Pro',
  siteUrl: 'https://www.snazzy.pro',
  root: '..', // site root, relative to this folder
  blogPath: '/blog/',
  blogIndex: '/blog/', // where "Blog" in archive breadcrumbs points
  links: 'relative', // GitHub Pages; the rest of the site uses relative links too
  dirIndex: true, // the host serves folder/index.html for folder/
  exclude: ['index.html'],
  titleTemplate: '%s · Snazzy Pro',
  css: '/assets/blog-sidebar.css',
  js: '/assets/blog-sidebar.js',
  pageSize: 10,
  // Words in every title (the brand): never a reason to call two posts related.
  ignoreWords: ['snazzy', 'pro'],
  // Post container that becomes the left column; the mobile TOC goes after the date line.
  article: { start: '<main class="doc">', end: '</main>', mobileTocAfter: /<p class="updated">[\s\S]*?<\/p>/, tocExcludeClass: null },
  // Archive pages reuse blog/index.html's head, header and footer around their own <main>.
  archive: { template: 'index.html', start: '<main class="doc">', end: '</main>', open: '<main class="doc bs-archive-main">', close: '</main>' },
  blogIndexFile: 'index.html',
  indexLinkBefore: /\n<\/main>/,
  indexLink: (href) => `\n  <p class="cta-doc"><a class="btn secondary" href="${href}">View full archive →</a></p>\n  `,
  // Used only when a post has no post-meta block yet: the visible date line.
  deriveDate: (html) => parseHumanDate((/<p class="updated">([^<]*)<\/p>/.exec(html) || [])[1]),
  deriveCategories: () => [],
  // Site pages offered under "Related" when a keyword matches the post's categories/tags/title.
  relatedPages: [
    { keywords: ['interviews', 'interview prep', 'recruiting'], href: '/prep.html', title: 'Interview Prep: free prep kits' },
    { keywords: ['tours'], href: '/tours.html', title: 'Tours: watch Snazzy Pro at work' },
    { keywords: ['going live', 'streaming', 'live room'], href: '/#live', title: 'Live classroom and streaming' },
    { keywords: ['ai agent'], href: '/#agent', title: 'The AI agent' },
    { keywords: ['apple devices', 'ipad', 'apple watch'], href: '/download.html', title: 'Download Snazzy Pro' },
  ],
};
const SITE_ROOT = resolve(BLOG_DIR, SITE.root);

// ---------------------------------------------------------------------------
// Engine (site-agnostic). Everything above this line is site configuration.
// ---------------------------------------------------------------------------

const MONTHS = ['January', 'February', 'March', 'April', 'May', 'June', 'July',
  'August', 'September', 'October', 'November', 'December'];
const MON = MONTHS.map((m) => m.slice(0, 3));
const STOP = new Set(('the and for with your you our how what why when where who are can its it\'s from into '
  + 'that this than then them they their there was were will not but all any out one two use using get '
  + 'new more most need needs know about over under every each per via let run runs does did has have had').split(' '));

const MARK = {
  layoutOpen: '<div class="bs-layout" data-blog-layout>',
  layoutClose: '</div><!-- /blog-layout -->',
  sidebarStart: '<!-- blog-sidebar:start -->',
  sidebarEnd: '<!-- blog-sidebar:end -->',
  tocStart: '<!-- blog-toc-mobile:start -->',
  tocEnd: '<!-- blog-toc-mobile:end -->',
  indexStart: '<!-- blog-archive-link:start -->',
  indexEnd: '<!-- blog-archive-link:end -->',
};

// ---- small helpers -------------------------------------------------------

const ENT = { amp: '&', lt: '<', gt: '>', quot: '"', apos: "'", nbsp: ' ', rsquo: '’', lsquo: '‘',
  rdquo: '”', ldquo: '“', mdash: '—', ndash: '–', middot: '·', pound: '£',
  hellip: '…', rarr: '→', larr: '←', copy: '©', euro: '€', times: '×' };
export const decode = (s) => s.replace(/&(#x?[0-9a-f]+|[a-z]+);/gi, (m, e) => {
  if (e[0] === '#') return String.fromCodePoint(e[1].toLowerCase() === 'x' ? parseInt(e.slice(2), 16) : parseInt(e.slice(1), 10));
  return ENT[e.toLowerCase()] ?? m;
});
export const esc = (s) => String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
const text = (html) => decode(html.replace(/<[^>]*>/g, '')).replace(/\s+/g, ' ').trim();
export function slugify(s) {
  return s.normalize('NFKD').replace(/[̀-ͯ]/g, '').toLowerCase()
    .replace(/&/g, ' and ').replace(/[^a-z0-9]+/g, '-').replace(/^-+|-+$/g, '') || 'section';
}
const pad = (n) => String(n).padStart(2, '0');
const parseISO = (iso) => new Date(`${iso}T00:00:00Z`);
const isoOf = (d) => `${d.getUTCFullYear()}-${pad(d.getUTCMonth() + 1)}-${pad(d.getUTCDate())}`;
export const fmtLong = (iso) => { const d = parseISO(iso); return `${d.getUTCDate()} ${MONTHS[d.getUTCMonth()]} ${d.getUTCFullYear()}`; };
export const fmtShort = (iso) => { const d = parseISO(iso); return `${d.getUTCDate()} ${MON[d.getUTCMonth()]} ${d.getUTCFullYear()}`; };
const monthLabel = (y, m) => `${MONTHS[m - 1]} ${y}`;
const plural = (n, w) => `${n} ${w}${n === 1 ? '' : 's'}`;

/** Monday (UTC) of the week containing an ISO date, as an ISO date. */
export function weekStart(iso) {
  const d = parseISO(iso);
  d.setUTCDate(d.getUTCDate() - ((d.getUTCDay() + 6) % 7));
  return isoOf(d);
}

/** Parse "14 October 2026" / "14 Oct 2026" into an ISO date, or null. */
export function parseHumanDate(s) {
  const m = /(\d{1,2})(?:st|nd|rd|th)?\s+([A-Za-z]{3,9})\.?,?\s+(\d{4})/.exec(s || '');
  if (!m) return null;
  const mi = MONTHS.findIndex((x) => x.toLowerCase().startsWith(m[2].toLowerCase().slice(0, 3)));
  return mi < 0 ? null : `${m[3]}-${pad(mi + 1)}-${pad(+m[1])}`;
}

// ---- archive model -------------------------------------------------------

/** { years: [{ year, count, months: [{ year, month, count }] }] } newest first. */
export function buildArchiveTree(posts) {
  const years = new Map();
  for (const p of posts) {
    const y = +p.date.slice(0, 4); const m = +p.date.slice(5, 7);
    if (!years.has(y)) years.set(y, { year: y, count: 0, months: new Map() });
    const Y = years.get(y); Y.count++;
    Y.months.set(m, (Y.months.get(m) || 0) + 1);
  }
  return [...years.values()].sort((a, b) => b.year - a.year).map((Y) => ({
    year: Y.year, count: Y.count,
    months: [...Y.months].sort((a, b) => b[0] - a[0]).map(([month, count]) => ({ year: Y.year, month, count })),
  }));
}

/** Weeks (Monday start) that contain posts, newest first: [{ start, count }]. */
export function allWeeks(posts) {
  const w = new Map();
  for (const p of posts) { const s = weekStart(p.date); w.set(s, (w.get(s) || 0) + 1); }
  return [...w].sort((a, b) => (a[0] < b[0] ? 1 : -1)).map(([start, count]) => ({ start, count }));
}
export const recentWeeks = (posts, n = 4) => allWeeks(posts).slice(0, n);

/** Light stem so "interviews" / "interviewing" / "interview" match. */
const stem = (t) => (t.length > 5 && t.endsWith('ing') ? t.slice(0, -3) : t.length > 3 && t.endsWith('s') && !t.endsWith('ss') ? t.slice(0, -1) : t);
const IGNORE = new Set((SITE.ignoreWords || []).map((w) => w.toLowerCase()));
export const tokens = (s) => new Set(String(s).toLowerCase().split(/[^a-z0-9]+/)
  .filter((t) => t.length > 2 && !STOP.has(t) && !IGNORE.has(t)).map(stem));
const labelsOf = (p) => new Set([...p.categories, ...p.tags].map((t) => t.toLowerCase()));

/**
 * Score other posts: shared categories/tags x3, shared title/keyword words x1 (stemmed,
 * brand words ignored), recency breaks ties. Score 0 is dropped (never pad with unrelated
 * posts); the current post is excluded.
 */
export function relatedPosts(current, posts, n = 5) {
  const cl = labelsOf(current);
  const words = (p) => tokens(`${p.title} ${(p.keywords || []).join(' ')}`);
  const ct = words(current);
  return posts.filter((p) => p.slug !== current.slug).map((p) => {
    let score = 0;
    for (const l of labelsOf(p)) if (cl.has(l)) score += 3;
    for (const t of words(p)) if (ct.has(t)) score += 1;
    return { post: p, score };
  }).filter((r) => r.score > 0)
    .sort((a, b) => b.score - a.score || (a.post.date < b.post.date ? 1 : a.post.date > b.post.date ? -1 : 0))
    .slice(0, n).map((r) => r.post);
}

/** Site pages from SITE.relatedPages whose keywords match the post's labels or title. */
function relatedPages(current) {
  const labels = labelsOf(current);
  const title = ` ${current.title.toLowerCase().replace(/[^a-z0-9]+/g, ' ')} `;
  return (SITE.relatedPages || []).filter((pg) => pg.keywords.some((k) => {
    const kw = k.toLowerCase();
    return labels.has(kw) || title.includes(` ${kw.replace(/[^a-z0-9]+/g, ' ').trim()} `);
  })).slice(0, 3);
}

/** Give every h2/h3 in `html` a stable id (existing ids kept), return { html, toc }. */
export function slugifyHeadings(html, takenIds, excludeClass) {
  const toc = [];
  const out = html.replace(/<(h[23])(\s[^>]*)?>([\s\S]*?)<\/\1>/gi, (whole, tag, attrs = '', inner, offset) => {
    const label = text(inner);
    let id = (/\sid="([^"]*)"/.exec(attrs) || [])[1];
    if (!id) {
      const base = slugify(label); id = base;
      for (let i = 2; takenIds.has(id); i++) id = `${base}-${i}`;
      takenIds.add(id);
      attrs = `${attrs} id="${id}"`;
    }
    if (!(excludeClass && insideClass(html, offset, excludeClass)) && label) {
      toc.push({ level: +tag[1], id, text: label });
    }
    return `<${tag}${attrs}>${inner}</${tag}>`;
  });
  return { html: out, toc };
}
const extractToc = (html, excludeClass) => slugifyHeadings(html, new Set(), excludeClass).toc;
export { extractToc };

/** True if position `at` lies inside an element (div/section/aside) whose class list contains `cls`. */
function insideClass(html, at, cls) {
  const before = html.slice(0, at);
  const re = new RegExp(`<(div|section|aside)\\b[^>]*class="[^"]*\\b${cls}\\b[^"]*"`, 'gi');
  let m, last = null;
  while ((m = re.exec(before))) last = m;
  if (!last) return false;
  const tag = last[1].toLowerCase();
  const span = before.slice(last.index + last[0].length);
  const opens = (span.match(new RegExp(`<${tag}\\b`, 'gi')) || []).length;
  const closes = (span.match(new RegExp(`</${tag}>`, 'gi')) || []).length;
  return closes <= opens;
}

// ---- paths and links -----------------------------------------------------

const BLOG = SITE.blogPath; // e.g. "/blog/"
const sitePathOf = (file) => '/' + relative(SITE_ROOT, file).split(sep).join('/');
const archivePath = (...parts) => `${BLOG}archive/${parts.length ? parts.join('/') + '/' : ''}`;
const yearPath = (y) => archivePath(String(y));
const monthPath = (y, m) => archivePath(String(y), pad(m));
const weekPath = (start) => archivePath('week', start);
const pagePath = (base, n) => (n <= 1 ? base : `${base}page/${n}/`);

/** Link from the page at site path `from` to site path `to` (relative or root-relative per SITE.links). */
function link(from, to) {
  let [path, hash = ''] = to.split('#');
  if (path.endsWith('/') && !SITE.dirIndex) path += 'index.html';
  if (SITE.links === 'root') return path + (hash ? `#${hash}` : '');
  const fromDir = from.endsWith('/') ? from : posix.dirname(from) + '/';
  let rel = posix.relative(fromDir, path) || '.';
  if (path.endsWith('/') && rel !== '.') rel += '/';
  if (rel === '.') rel = './';
  return rel + (hash ? `#${hash}` : '');
}

// ---- post metadata -------------------------------------------------------

const META_RE = /<script type="application\/json" id="post-meta">([\s\S]*?)<\/script>/;

function readMeta(file, html) {
  const m = META_RE.exec(html);
  if (m) return { meta: JSON.parse(m[1]), html, added: false };
  // Derive from what the page already shows; never invent a date.
  const date = SITE.deriveDate ? SITE.deriveDate(html) : null;
  if (!date) {
    throw new Error(`${relative(BLOG_DIR, file)}: no <script type="application/json" id="post-meta"> and no visible date to derive one from. `
      + 'Add the post-meta block (see README) with at least "title" and "date" (YYYY-MM-DD).');
  }
  const h1 = /<h1[^>]*>([\s\S]*?)<\/h1>/i.exec(html);
  const desc = /<meta name="description" content="([^"]*)"/i.exec(html);
  const meta = {
    title: h1 ? text(h1[1]) : basename(file, '.html'),
    date,
    categories: SITE.deriveCategories ? SITE.deriveCategories(html) : [],
    tags: [],
    summary: desc ? decode(desc[1]) : '',
  };
  const block = `<script type="application/json" id="post-meta">\n${JSON.stringify(meta, null, 2)}\n</script>\n`;
  return { meta, html: html.replace('</head>', `${block}</head>`), added: true };
}

// ---- rendering -----------------------------------------------------------

const count = (n, what) => `<span class="bs-count" aria-label="${esc(plural(n, what))}">${n}</span>`;

function tocList(toc) {
  return `<ul class="bs-toc-list">${toc.map((h) => `<li class="bs-toc-h${h.level}"><a href="#${esc(h.id)}">${esc(h.text)}</a></li>`).join('')}</ul>`;
}

function archiveSection(from, posts, tree, current) {
  const weeks = Object.fromEntries(allWeeks(posts).map((w) => [w.start, w.count]));
  const months = {};
  for (const Y of tree) for (const M of Y.months) months[`${M.year}-${pad(M.month)}`] = M.count;
  const openYear = current?.year ?? tree[0]?.year;
  const years = tree.map((Y) => {
    const id = `bs-year-${Y.year}`;
    const open = Y.year === openYear;
    const yCur = current?.kind === 'year' && current.year === Y.year ? ' aria-current="page"' : '';
    const ms = Y.months.map((M) => {
      const isCur = current && current.year === M.year && current.month === M.month;
      const cur = isCur ? (current.kind === 'month' ? ' aria-current="page"' : ' aria-current="true"') : '';
      return `<li${isCur ? ' class="is-current"' : ''}><a href="${link(from, monthPath(M.year, M.month))}"${cur}>${monthLabel(M.year, M.month)}</a>${count(M.count, 'post')}</li>`;
    }).join('');
    return `<li class="bs-year"><div class="bs-row"><button type="button" class="bs-toggle" aria-expanded="${open}" aria-controls="${id}">`
      + `<span class="bs-sr">Show months in ${Y.year}</span></button><a href="${link(from, yearPath(Y.year))}"${yCur}>${Y.year}</a>${count(Y.count, 'post')}</div>`
      + `<ul class="bs-months" id="${id}"${open ? '' : ' hidden'}>${ms}</ul></li>`;
  }).join('');
  const data = JSON.stringify({ weeks, months });
  return `<nav class="bs-section bs-archive" aria-label="Blog archive">`
    + `<h2 class="bs-heading">Blog archive</h2>`
    + `<ul class="bs-now" data-bs-now data-archive="${esc(link(from, archivePath()).replace(/index\.html$/, ''))}" data-dir-index="${SITE.dirIndex ? 1 : 0}" hidden></ul>`
    + `<script type="application/json" class="bs-counts">${data}</script>`
    + `<ul class="bs-years">${years}</ul></nav>`;
}

function weeksSection(from, posts, current) {
  const ws = recentWeeks(posts, 4);
  if (!ws.length) return '';
  return `<nav class="bs-section bs-weeks" aria-label="Recent weeks"><h2 class="bs-heading">Recent weeks</h2><ul>`
    + ws.map((w) => {
      const cur = current?.kind === 'week' && current.week === w.start ? ' aria-current="page"' : '';
      return `<li><a href="${link(from, weekPath(w.start))}"${cur}>Week of ${fmtShort(w.start)}</a>${count(w.count, 'post')}</li>`;
    }).join('') + '</ul></nav>';
}

function fullSection(from, current) {
  const cur = current?.kind === 'all' ? ' aria-current="page"' : '';
  return `<div class="bs-section bs-full"><a class="bs-full-link" href="${link(from, archivePath())}"${cur}>View full archive <span aria-hidden="true">→</span></a></div>`;
}

function relatedSection(from, post, posts) {
  const rp = relatedPosts(post, posts, 5);
  const pg = relatedPages(post);
  if (!rp.length && !pg.length) return '';
  return `<nav class="bs-section bs-related" aria-label="Related links"><h2 class="bs-heading">Related</h2><ul>`
    + rp.map((p) => `<li><a href="${link(from, BLOG + p.file)}">${esc(p.title)}</a><time datetime="${p.date}">${fmtShort(p.date)}</time></li>`).join('')
    + pg.map((g) => `<li class="bs-related-page"><a href="${link(from, g.href)}">${esc(g.title)}</a></li>`).join('')
    + '</ul></nav>';
}

function sidebar(from, posts, tree, { post, current }) {
  const toc = post && post.toc.length >= 2
    ? `<nav class="bs-section bs-toc" aria-label="On this page"><h2 class="bs-heading">On this page</h2>${tocList(post.toc)}</nav>` : '';
  return `<aside class="bs-sidebar" aria-label="Blog sidebar">${toc}${archiveSection(from, posts, tree, current)}`
    + `${weeksSection(from, posts, current)}${fullSection(from, current)}${post ? relatedSection(from, post, posts) : ''}</aside>`;
}

function mobileToc(post) {
  if (post.toc.length < 2) return '';
  return `<details class="bs-toc-mobile"><summary>On this page</summary><nav aria-label="On this page (summary)">${tocList(post.toc)}</nav></details>`;
}

// ---- page surgery --------------------------------------------------------

function between(html, start, end, content) {
  const a = html.indexOf(start); const b = html.indexOf(end, a);
  if (a < 0 || b < 0) throw new Error(`markers ${start} / ${end} not found`);
  return html.slice(0, a + start.length) + content + html.slice(b);
}

function ensureAssets(html, from) {
  const css = `<link rel="stylesheet" href="${link(from, SITE.css)}" data-blog-sidebar>`;
  const js = `<script src="${link(from, SITE.js)}" defer data-blog-sidebar></script>`;
  html = html.replace(/<link rel="stylesheet" href="[^"]*" data-blog-sidebar>\n?/g, '').replace(/<script src="[^"]*" defer data-blog-sidebar><\/script>\n?/g, '');
  return html.replace('</head>', `${css}\n</head>`).replace(/<\/body>(?![\s\S]*<\/body>)/, `${js}\n</body>`);
}

/** Wrap the article container in the two-column layout (once) and fill the sidebar + mobile TOC. */
function applyToPost(html, post, posts, tree) {
  const from = BLOG + post.file;
  if (!html.includes(MARK.layoutOpen)) {
    const a = html.indexOf(SITE.article.start);
    if (a < 0) throw new Error(`${post.file}: article start ${SITE.article.start} not found`);
    const b = html.indexOf(SITE.article.end, a);
    if (b < 0) throw new Error(`${post.file}: article end ${SITE.article.end} not found`);
    const e = b + SITE.article.end.length;
    html = html.slice(0, a) + MARK.layoutOpen + '\n' + html.slice(a, e)
      + `\n${MARK.sidebarStart}${MARK.sidebarEnd}\n${MARK.layoutClose}` + html.slice(e);
  }
  if (!html.includes(MARK.tocStart)) {
    const a = html.indexOf(MARK.layoutOpen);
    const m = SITE.article.mobileTocAfter.exec(html.slice(a));
    if (!m) throw new Error(`${post.file}: mobile TOC anchor ${SITE.article.mobileTocAfter} not found`);
    const at = a + m.index + m[0].length;
    html = `${html.slice(0, at)}\n${MARK.tocStart}${MARK.tocEnd}${html.slice(at)}`;
  }
  html = between(html, MARK.tocStart, MARK.tocEnd, mobileToc(post));
  html = between(html, MARK.sidebarStart, MARK.sidebarEnd, sidebar(from, posts, tree, {
    post, current: { kind: 'post', year: +post.date.slice(0, 4), month: +post.date.slice(5, 7) },
  }));
  return ensureAssets(html, from);
}

/** Article region (between the layout wrapper or SITE.article.start/end) for heading ids. */
function withArticleRegion(html, fn) {
  const a = html.indexOf(SITE.article.start);
  const b = html.indexOf(SITE.article.end, a);
  if (a < 0 || b < 0) throw new Error('article region not found');
  const region = html.slice(a, b);
  return html.slice(0, a) + fn(region) + html.slice(b);
}

// ---- archive pages -------------------------------------------------------

let TEMPLATE = null;
function template() {
  if (TEMPLATE) return TEMPLATE;
  const file = join(BLOG_DIR, SITE.archive.template);
  let html = readFileSync(file, 'utf8');
  let a, e;
  if (html.includes(MARK.layoutOpen)) {
    a = html.indexOf(MARK.layoutOpen);
    e = html.indexOf(MARK.layoutClose, a) + MARK.layoutClose.length;
  } else {
    a = html.indexOf(SITE.archive.start);
    e = html.indexOf(SITE.archive.end, a) + SITE.archive.end.length;
  }
  if (a < 0 || e < a) throw new Error(`archive template ${SITE.archive.template}: content region not found`);
  html = html.replace(META_RE, '').replace(/<script type="application\/ld\+json">[\s\S]*?<\/script>\s*/g, '');
  TEMPLATE = { before: html.slice(0, a), after: html.slice(e), from: sitePathOf(file) };
  return TEMPLATE;
}

/** Re-point relative href/src values of template chrome from the template's location to `to`. */
function rebase(html, from, to) {
  if (SITE.links === 'root' || posix.dirname(from) === posix.dirname(to)) return html;
  return html.replace(/\b(href|src)="([^"]*)"/g, (m, attr, val) => {
    if (!val || /^([a-z][a-z0-9+.-]*:|\/|#|\{)/i.test(val)) return m;
    const u = new URL(val, `http://x${from}`);
    const fromDir = posix.dirname(to) + '/';
    let rel = posix.relative(fromDir, u.pathname);
    if (u.pathname.endsWith('/')) rel = rel ? `${rel}/` : './';
    return `${attr}="${rel || './'}${u.search}${u.hash}"`;
  });
}

function head(html, { title, description, path }) {
  const abs = SITE.siteUrl + (path.endsWith('/') && !SITE.dirIndex ? `${path}index.html` : path);
  html = html.replace(/<title>[\s\S]*?<\/title>/, `<title>${esc(SITE.titleTemplate.replace('%s', title))}</title>`)
    .replace(/(<meta name="description" content=")[^"]*(")/, `$1${esc(description)}$2`)
    .replace(/[ \t]*<meta (property|name)="(og:title|og:description|og:type|og:url|twitter:title|twitter:description)"[^>]*>\n?/g, '')
    .replace(/[ \t]*<link rel="canonical"[^>]*>\n?/g, '');
  const extra = `<link rel="canonical" href="${abs}">\n<meta property="og:type" content="website">\n`
    + `<meta property="og:title" content="${esc(title)}">\n<meta property="og:description" content="${esc(description)}">\n<meta property="og:url" content="${abs}">\n`;
  return html.replace('</head>', `${extra}</head>`);
}

function postItem(from, p) {
  const chips = [...p.categories, ...p.tags];
  return `<li class="bs-post"><h2><a href="${link(from, BLOG + p.file)}">${esc(p.title)}</a></h2>`
    + `<p class="bs-post-meta"><time datetime="${p.date}">${fmtLong(p.date)}</time></p>`
    + (chips.length ? `<ul class="bs-chips" aria-label="Topics">${chips.map((c) => `<li>${esc(c)}</li>`).join('')}</ul>` : '')
    + (p.summary ? `<p class="bs-post-summary">${esc(p.summary)}</p>` : '') + '</li>';
}

function filterNav(from, label, items) {
  if (!items.length) return '';
  return `<nav class="bs-filter" aria-label="${esc(label)}"><span class="bs-filter-label">${esc(label.replace(/^Filter by /, ''))}</span><ul>`
    + items.map((i) => `<li><a href="${link(from, i.href)}"${i.current ? ' aria-current="page"' : ''}>${esc(i.label)}${i.count != null ? ` ${count(i.count, 'post')}` : ''}</a></li>`).join('')
    + '</ul></nav>';
}

function archivePages(posts, tree) {
  const views = [{ kind: 'all', base: archivePath(), heading: 'Blog archive', posts }];
  for (const Y of tree) {
    views.push({ kind: 'year', year: Y.year, base: yearPath(Y.year), heading: `Posts from ${Y.year}`, posts: posts.filter((p) => +p.date.slice(0, 4) === Y.year) });
    for (const M of Y.months) {
      views.push({ kind: 'month', year: M.year, month: M.month, base: monthPath(M.year, M.month), heading: `Posts from ${monthLabel(M.year, M.month)}`,
        posts: posts.filter((p) => +p.date.slice(0, 4) === M.year && +p.date.slice(5, 7) === M.month) });
    }
  }
  for (const W of allWeeks(posts)) {
    const d = parseISO(W.start);
    views.push({ kind: 'week', week: W.start, year: d.getUTCFullYear(), month: d.getUTCMonth() + 1, base: weekPath(W.start),
      heading: `Week of ${fmtShort(W.start)}`, posts: posts.filter((p) => weekStart(p.date) === W.start) });
  }
  const pages = [];
  for (const v of views) {
    const n = Math.max(1, Math.ceil(v.posts.length / SITE.pageSize));
    for (let i = 1; i <= n; i++) pages.push({ ...v, page: i, pages: n, path: pagePath(v.base, i) });
  }
  return pages;
}

function renderArchive(pg, posts, tree) {
  const T = template();
  const from = pg.path + 'index.html';
  const slice = pg.posts.slice((pg.page - 1) * SITE.pageSize, pg.page * SITE.pageSize);
  const selYear = pg.kind === 'all' ? null : pg.year;
  const crumbs = [`<a href="${link(from, SITE.blogIndex)}">Blog</a>`];
  if (pg.kind !== 'all') crumbs.push(`<a href="${link(from, archivePath())}">Archive</a>`);
  if (pg.kind === 'month' || pg.kind === 'week') crumbs.push(`<a href="${link(from, yearPath(pg.year))}">${pg.year}</a>`);
  const yearItems = [{ label: 'All years', href: archivePath(), current: pg.kind === 'all' }]
    .concat(tree.map((Y) => ({ label: String(Y.year), href: yearPath(Y.year), count: Y.count, current: pg.kind === 'year' && pg.year === Y.year })));
  const monthItems = selYear ? (tree.find((Y) => Y.year === selYear)?.months || []).map((M) => ({
    label: MONTHS[M.month - 1], href: monthPath(M.year, M.month), count: M.count, current: pg.kind === 'month' && pg.month === M.month,
  })) : [];
  const weekItems = recentWeeks(posts, 4).map((W) => ({ label: `Week of ${fmtShort(W.start)}`, href: weekPath(W.start), count: W.count, current: pg.kind === 'week' && pg.week === W.start }));
  const pager = pg.pages > 1 ? `<nav class="bs-pagination" aria-label="Pagination">`
    + (pg.page > 1 ? `<a rel="prev" href="${link(from, pagePath(pg.base, pg.page - 1))}">← Newer</a>` : '<span></span>')
    + `<span>Page ${pg.page} of ${pg.pages}</span>`
    + (pg.page < pg.pages ? `<a rel="next" href="${link(from, pagePath(pg.base, pg.page + 1))}">Older →</a>` : '<span></span>') + '</nav>' : '';
  const main = `${SITE.archive.open}
<nav class="bs-crumbs" aria-label="Breadcrumb">${crumbs.join(' <span aria-hidden="true">/</span> ')}</nav>
<h1>${esc(pg.heading)}${pg.page > 1 ? ` <small>(page ${pg.page})</small>` : ''}</h1>
<p class="bs-archive-lede">${plural(pg.posts.length, 'post')}${pg.kind === 'week' ? ` published ${fmtShort(pg.week)} – ${fmtShort(isoOf(new Date(parseISO(pg.week).getTime() + 6 * 864e5)))}` : ''}.</p>
<div class="bs-filters">${filterNav(from, 'Filter by year', yearItems)}${filterNav(from, 'Filter by month', monthItems)}${filterNav(from, 'Filter by week', weekItems)}</div>
<ol class="bs-post-list">${slice.map((p) => postItem(from, p)).join('')}</ol>
${pager}
${SITE.archive.close}`;
  const current = { kind: pg.kind, year: pg.year, month: pg.kind === 'month' ? pg.month : undefined, week: pg.week };
  if (pg.kind === 'all') current.year = undefined;
  const body = `${MARK.layoutOpen}\n${main}\n${MARK.sidebarStart}${sidebar(from, posts, tree, { current })}${MARK.sidebarEnd}\n${MARK.layoutClose}`;
  const desc = `${pg.heading}: ${plural(pg.posts.length, 'post')} on the ${SITE.name} blog.`;
  const before = head(rebase(T.before, T.from, from), { title: pg.heading + (pg.page > 1 ? ` (page ${pg.page})` : ''), description: desc, path: pg.path });
  return ensureAssets(before + body + rebase(T.after, T.from, from), from);
}

// ---- main ----------------------------------------------------------------

function main() {
  const files = readdirSync(BLOG_DIR).filter((f) => f.endsWith('.html') && !(SITE.exclude || []).includes(f)).sort();
  const posts = []; const sources = new Map();
  let changed = 0;
  for (const file of files) {
    const path = join(BLOG_DIR, file);
    const original = readFileSync(path, 'utf8');
    let { meta, html } = readMeta(path, original);
    if (!/^\d{4}-\d{2}-\d{2}$/.test(meta.date || '')) throw new Error(`${file}: post-meta "date" must be YYYY-MM-DD`);
    let toc = [];
    const taken = new Set([...html.matchAll(/\sid="([^"]+)"/g)].map((m) => m[1]));
    html = withArticleRegion(html, (region) => {
      const r = slugifyHeadings(region, taken, SITE.article.tocExcludeClass);
      toc = r.toc; return r.html;
    });
    const post = {
      slug: basename(file, '.html'), file, title: meta.title, date: meta.date,
      ...(meta.updated ? { updated: meta.updated } : {}),
      categories: meta.categories || [], tags: meta.tags || [], keywords: meta.keywords || [],
      summary: meta.summary || '', toc,
    };
    posts.push(post); sources.set(file, { path, original, html });
  }
  posts.sort((a, b) => (a.date < b.date ? 1 : a.date > b.date ? -1 : a.title.localeCompare(b.title)));
  const tree = buildArchiveTree(posts);

  for (const post of posts) {
    const s = sources.get(post.file);
    const html = applyToPost(s.html, post, posts, tree);
    if (html !== s.original) { writeFileSync(s.path, html); changed++; }
  }

  if (SITE.blogIndexFile) {
    const path = join(BLOG_DIR, SITE.blogIndexFile);
    const original = readFileSync(path, 'utf8');
    let html = original;
    if (!html.includes(MARK.indexStart)) {
      const m = SITE.indexLinkBefore.exec(html);
      if (!m) throw new Error(`${SITE.blogIndexFile}: ${SITE.indexLinkBefore} not found`);
      html = `${html.slice(0, m.index)}\n  ${MARK.indexStart}${MARK.indexEnd}${html.slice(m.index)}`;
    }
    html = between(html, MARK.indexStart, MARK.indexEnd,
      SITE.indexLink(link(BLOG + SITE.blogIndexFile, archivePath())));
    if (html !== original) { writeFileSync(path, html); changed++; }
  }

  // Archive pages are fully owned by this script: rebuild the folder from scratch.
  const archiveDir = join(BLOG_DIR, 'archive');
  rmSync(archiveDir, { recursive: true, force: true });
  const pages = archivePages(posts, tree);
  for (const pg of pages) {
    const out = join(SITE_ROOT, ...pg.path.split('/').filter(Boolean), 'index.html');
    mkdirSync(dirname(out), { recursive: true });
    writeFileSync(out, renderArchive(pg, posts, tree));
  }

  const index = {
    blog: BLOG,
    archive: archivePath(),
    posts: posts.map(({ toc, keywords, ...p }) => ({ ...p, url: BLOG + p.file, headings: toc.length })),
  };
  writeFileSync(join(BLOG_DIR, 'posts.json'), JSON.stringify(index, null, 2) + '\n');
  console.log(`${posts.length} posts, ${changed} page(s) updated, ${pages.length} archive page(s), posts.json written`);
}

if (process.argv[1] && fileURLToPath(import.meta.url) === resolve(process.argv[1])) {
  try { main(); } catch (e) { console.error(`build-blog: ${e.message}`); process.exit(1); }
}
