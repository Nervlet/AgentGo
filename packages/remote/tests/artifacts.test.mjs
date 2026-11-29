import assert from 'node:assert/strict';
import test from 'node:test';
import { artifactImageBlock, deliverArtifact } from '../src/artifacts.mjs';

const picture = { detailRef: 'native-source:1', mimeType: 'image/png', toolName: 'browser_screenshot' };

test('artifact IDs are scoped to a turn and session, even if native image references collide', async () => {
  const first = { images: [picture], presented: new Set(), scope: 'project:first-run' };
  const list = await deliverArtifact('list_tool_artifacts', {}, first, () => assert.fail('list must not publish'));
  const args = { artifactId: list.artifacts[0].artifactId, caption: 'Scan this code', mode: 'action' };
  for (const scope of ['project:next-run', 'another-project:first-run']) {
    await assert.rejects(deliverArtifact('present_artifact', args, { ...first, scope }, () => assert.fail('foreign ID published')), /current turn/);
  }
  for (const value of ['/tmp/picture.png', 'https://example.invalid/picture.png', 'native-source:1']) {
    await assert.rejects(deliverArtifact('present_artifact', { ...args, artifactId: value }, first, () => assert.fail('arbitrary source published')), /current turn/);
  }
  await assert.rejects(deliverArtifact('present_artifact', { ...args, caption: 'line one\nline two' }, first, () => assert.fail('invalid caption')), /single-line/);
  const stored = [];
  const publish = async record => { stored.push(record); first.presented.add(record.detailRef); };
  assert.equal((await deliverArtifact('present_artifact', args, first, publish)).alreadyPresented, false);
  assert.equal((await deliverArtifact('present_artifact', args, first, publish)).alreadyPresented, true);
  assert.deepEqual(stored, [{ detailRef: picture.detailRef, mimeType: picture.mimeType, caption: args.caption, mode: 'action' }]);
  assert.deepEqual(artifactImageBlock(stored[0]), { type: 'image', detailRef: picture.detailRef, mimeType: picture.mimeType, text: args.caption, artifactMode: 'action' });
});
