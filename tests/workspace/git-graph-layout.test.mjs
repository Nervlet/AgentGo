import test from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';

const models = loadEts('entry/src/main/ets/features/workspace/model/RemoteWorkspaceModels.ets');
const layout = loadEts('entry/src/main/ets/features/workspace/model/GitGraphLayout.ets', {
  './RemoteWorkspaceModels': models
});
const plain = value => JSON.parse(JSON.stringify(value));
const commit = (hash, ...parents) => ({ hash, parents, author: 'Test', timestamp: 0, refs: '', subject: hash });
const signature = edge => [edge.from, edge.to, edge.upper, edge.colorIndex];
const boundary = edges => [...new Set(edges.map(edge => edge.to + ':' + edge.colorIndex))].sort();

// Verify both drawing continuity and the actual parent represented by every
// lower edge. A pretty drawing alone can hide a wrong merge or missing parent.
function verifyTopology(commits) {
  const rows = models.buildGitGraph(commits);
  let tracks = new Map();
  rows.forEach((row, index) => {
    assert.equal(row.commit, commits[index]);
    const upper = row.edges.filter(edge => edge.upper);
    const lower = row.edges.filter(edge => !edge.upper);
    assert.equal(upper.length, tracks.size, 'only existing ancestry enters from above');
    for (const edge of upper) {
      const track = tracks.get(edge.from);
      assert.ok(track, 'no fabricated incoming line for a new tip');
      assert.equal(edge.to, edge.from);
      assert.equal(edge.colorIndex, track.colorIndex);
      if (edge.to === row.lane) assert.equal(track.hash, row.commit.hash);
    }
    const incoming = [...tracks].find(([, track]) => track.hash === row.commit.hash);
    if (incoming) {
      assert.equal(row.lane, incoming[0]);
      assert.equal(row.colorIndex, incoming[1].colorIndex);
    } else {
      assert.equal(upper.some(edge => edge.to === row.lane), false);
    }
    const after = new Map();
    const outgoing = lower.filter(edge => edge.from === row.lane);
    const parents = [...new Set(row.commit.parents.filter(hash => hash && hash !== row.commit.hash))];
    assert.equal(outgoing.length, parents.length, 'one outgoing edge per distinct real parent');
    for (const [column, track] of tracks) {
      if (column === row.lane) continue;
      const continuation = lower.filter(edge => edge.from === column);
      assert.equal(continuation.length, 1);
      assert.deepEqual(signature(continuation[0]), [column, column, false, track.colorIndex]);
      after.set(column, track);
    }
    outgoing.forEach((edge, parentIndex) => {
      const hash = parents[parentIndex];
      const existing = after.get(edge.to);
      if (existing) {
        assert.equal(existing.hash, hash, 'convergence only joins the same ancestor');
        assert.equal(existing.colorIndex, edge.colorIndex);
      } else after.set(edge.to, { hash, colorIndex: edge.colorIndex });
    });
    assert.equal(new Set([...after.values()].map(track => track.hash)).size, after.size, 'shared ancestors reuse a track');
    assert.equal(new Set([...after.values()].map(track => track.colorIndex)).size, after.size, 'live tracks keep distinct color identities');
    for (const edge of row.edges) {
      assert.ok(edge.from >= 0 && edge.from < row.lanes);
      assert.ok(edge.to >= 0 && edge.to < row.lanes);
      assert.ok(Number.isInteger(edge.colorIndex) && edge.colorIndex >= 0);
    }
    if (index + 1 < rows.length) {
      const next = rows[index + 1].edges.filter(edge => edge.upper);
      assert.deepEqual(boundary(lower), [...new Set(next.map(edge => edge.from + ':' + edge.colorIndex))].sort(), 'row boundary positions and colors match');
    }
    tracks = after;
  });
  return rows;
}

test('linear history starts at its tip and ends at the actual root', () => {
  const rows = verifyTopology([commit('tip', 'middle'), commit('middle', 'root'), commit('root')]);
  assert.deepEqual(plain(rows.map(row => [row.lane, row.lanes, row.colorIndex])), [[0, 1, 0], [0, 1, 0], [0, 1, 0]]);
  assert.equal(rows[0].edges.some(edge => edge.upper), false);
  assert.equal(rows[2].edges.some(edge => !edge.upper), false);
  assert.equal(layout.gitGraphWidth(rows), 28);
});

test('disconnected roots reuse a column without fabricating ancestry or reusing a color', () => {
  const rows = verifyTopology([commit('one'), commit('two'), commit('three')]);
  assert.deepEqual(plain(rows.map(row => row.lane)), [0, 0, 0]);
  assert.deepEqual(plain(rows.map(row => row.colorIndex)), [0, 1, 2]);
  assert.ok(rows.every(row => row.edges.length === 0));
});

test('merge branches converge into their common ancestor without moving a passing track', () => {
  const rows = verifyTopology([commit('merge', 'main', 'feature'), commit('main', 'root'), commit('feature', 'root'), commit('root')]);
  assert.deepEqual(plain(rows.map(row => row.lane)), [0, 0, 1, 0]);
  assert.equal(rows[0].edges.filter(edge => !edge.upper).length, 2);
  assert.equal(rows[2].colorIndex, rows[0].edges.find(edge => edge.to === 1).colorIndex);
  const join = rows[2].edges.find(edge => !edge.upper && edge.from === 1);
  assert.equal(join.to, 0);
  assert.equal(join.colorIndex, rows[3].colorIndex);
  assert.equal(layout.gitGraphWidth(rows), 42);
});

test('vacated interior columns are reused while unrelated ancestry stays straight', () => {
  const rows = verifyTopology([
    commit('merge', 'a', 'b', 'c'), commit('a'), commit('new-tip', 'new-parent'),
    commit('b', 'common'), commit('c'), commit('new-parent', 'common'), commit('common')
  ]);
  assert.equal(rows[2].lane, 0);
  assert.deepEqual(plain(rows[2].edges.filter(edge => edge.upper).map(edge => edge.from)), [1, 2]);
  assert.equal(rows[3].lane, 1);
  assert.equal(rows[4].lane, 2);
  assert.equal(rows[5].lane, 0);
  assert.equal(rows[6].lane, 1);
  assert.ok(rows.every(row => row.lanes <= 3));
});

test('octopus merges and repeated convergence retain every distinct parent', () => {
  const rows = verifyTopology([
    commit('octopus', 'a', 'b', 'c', 'd'), commit('a', 'root'),
    commit('b', 'root'), commit('c', 'root'), commit('d', 'root'), commit('root')
  ]);
  assert.equal(rows[0].edges.length, 4);
  assert.equal(new Set(rows[0].edges.map(edge => edge.colorIndex)).size, 4);
  assert.equal(layout.gitGraphWidth(rows), 70);
  assert.equal(rows.at(-1).lanes, 1);
});

test('many merges into one unresolved ancestor share its track instead of inflating width', () => {
  const commits = Array.from({ length: 100 }, (_, index) => commit('m' + index, index === 99 ? 'main-root' : 'm' + (index + 1), 'shared-root'));
  commits.push(commit('main-root'), commit('shared-root'));
  const rows = verifyTopology(commits);
  assert.equal(Math.max(...rows.map(row => row.lanes)), 2);
  assert.equal(rows.at(-1).colorIndex, rows[0].edges[1].colorIndex);
});

test('missing parents remain open and every pagination prefix is geometrically stable', () => {
  const commits = [commit('m', 'a', 'b'), commit('a', 'missing'), commit('tip', 'b', 'other'), commit('b', 'root'), commit('other', 'root'), commit('root')];
  const rows = verifyTopology(commits);
  for (let count = 0; count <= commits.length; count++) {
    assert.deepEqual(plain(models.buildGitGraph(commits.slice(0, count))), plain(rows.slice(0, count)));
  }
  assert.ok(rows.at(-1).edges.some(edge => !edge.upper), 'unloaded or filtered ancestry is not reported as a root');
});

test('duplicate and empty parent records do not create duplicate branches', () => {
  const rows = verifyTopology([commit('m', 'm', 'p', '', 'p'), commit('p')]);
  assert.equal(rows[0].edges.length, 1);
});

test('deterministic generated DAGs preserve topology across holes, joins and pagination', () => {
  let seed = 0x53a97;
  const random = bound => { seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0; return seed % bound; };
  for (let sample = 0; sample < 24; sample++) {
    const commits = Array.from({ length: 45 }, (_, index) => {
      const parents = [];
      const count = index === 44 ? 0 : random(4);
      for (let n = 0; n < count; n++) parents.push('c' + (index + 1 + random(44 - index)));
      return commit('c' + index, ...parents);
    });
    const rows = verifyTopology(commits);
    const cut = 1 + random(44);
    assert.deepEqual(plain(models.buildGitGraph(commits.slice(0, cut))), plain(rows.slice(0, cut)));
  }
});

test('geometry uses a shared graph width and exact half-row endpoints at any row height', () => {
  assert.equal(layout.gitGraphNodeX(0), 14);
  assert.equal(layout.gitGraphNodeX(3), 56);
  assert.equal(layout.gitGraphWidth([]), 28);
  const upper = { from: 2, to: 2, upper: true, colorIndex: 5 };
  const lower = { from: 0, to: 2, upper: false, colorIndex: 5 };
  assert.deepEqual(plain(layout.gitGraphEdgeSegment(upper, 64)),
    { fromX: 42, fromY: 0, toX: 42, toY: 32, controlFromY: 16, controlToY: 16 });
  assert.deepEqual(plain(layout.gitGraphEdgeSegment(lower, 64)),
    { fromX: 14, fromY: 32, toX: 42, toY: 64, controlFromY: 48, controlToY: 48 });
  assert.deepEqual(plain(layout.gitGraphEdgeSegment({ ...lower, upper: true }, 80)),
    { fromX: 14, fromY: 0, toX: 42, toY: 40, controlFromY: 20, controlToY: 20 });
  assert.deepEqual(plain(layout.gitGraphEdgeSegment(lower, 88, 18, 12)),
    { fromX: 12, fromY: 44, toX: 48, toY: 88, controlFromY: 66, controlToY: 66 });
});
