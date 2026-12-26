// node --test site/blog/build-blog.test.mjs
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { allWeeks, buildArchiveTree, parseHumanDate, recentWeeks, relatedPosts, slugifyHeadings, weekStart } from './build-blog.mjs';

const post = (slug, title, date, extra = {}) => ({ slug, file: `${slug}.html`, title, date, categories: [], tags: [], ...extra });
const posts = [
  post('a', 'Kubeflow and Argo CD', '2025-07-21'),
  post('b', 'Fair first-round interviews', '2026-10-13', { tags: ['recruiting'] }),
  post('c', 'Interviewing engineers', '2026-11-04', { tags: ['recruiting'] }),
  post('d', 'How to go live on YouTube from your Mac', '2026-10-14'),
  post('e', 'Where to go live: a quick guide', '2026-10-15'),
];

test('weekStart is the Monday (UTC) of the week', () => {
  assert.equal(weekStart('2026-12-14'), '2026-12-14'); // Monday
  assert.equal(weekStart('2026-12-20'), '2026-12-14'); // Sunday
  assert.equal(weekStart('2026-11-04'), '2026-11-02'); // Wednesday
  assert.equal(weekStart('2026-01-01'), '2025-12-29'); // crosses the year
});

test('buildArchiveTree: years and months newest first with counts', () => {
  const tree = buildArchiveTree(posts);
  assert.deepEqual(tree.map((y) => [y.year, y.count]), [[2026, 4], [2025, 1]]);
  assert.deepEqual(tree[0].months.map((m) => [m.month, m.count]), [[11, 1], [10, 3]]);
});

test('allWeeks / recentWeeks: only weeks with posts, newest first', () => {
  assert.deepEqual(allWeeks(posts).map((w) => [w.start, w.count]), [['2026-11-02', 1], ['2026-10-12', 3], ['2025-07-21', 1]]);
  assert.deepEqual(recentWeeks(posts, 2).map((w) => w.start), ['2026-11-02', '2026-10-12']);
});

test('relatedPosts: tags x3, stemmed title words x1, zero dropped, self excluded, brand ignored', () => {
  assert.deepEqual(relatedPosts(posts[1], posts).map((p) => p.slug), ['c']); // tag + interview(s/ing)
  assert.deepEqual(relatedPosts(posts[3], posts).map((p) => p.slug), ['e']); // "live"
  assert.deepEqual(relatedPosts(posts[0], posts), []);
  const brand = [post('x', 'Snazzy Pro on Mac', '2026-10-08'), post('y', 'The Snazzy Pro watch remote', '2026-10-08')];
  assert.deepEqual(relatedPosts(brand[0], brand), []);
});

test('slugifyHeadings: stable ids, de-duplicated, existing ids kept', () => {
  const taken = new Set(['keep']);
  const { html, toc } = slugifyHeadings('<h2>What&#39;s new</h2><h3 class="x">A &amp; B</h3><h2>What&#39;s new</h2><h2 id="keep">Kept</h2><h4>no</h4>', taken);
  assert.deepEqual(toc.map((t) => [t.level, t.id]), [[2, 'what-s-new'], [3, 'a-and-b'], [2, 'what-s-new-2'], [2, 'keep']]);
  assert.match(html, /<h3 class="x" id="a-and-b">/);
  assert.equal(toc[0].text, "What's new");
});

test('parseHumanDate reads the visible date line', () => {
  assert.equal(parseHumanDate('14 October 2026'), '2026-10-14');
  assert.equal(parseHumanDate('8 Oct 2026'), '2026-10-08');
  assert.equal(parseHumanDate('soon'), null);
});
