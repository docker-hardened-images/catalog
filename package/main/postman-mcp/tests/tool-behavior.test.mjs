import assert from 'node:assert/strict';
import { once } from 'node:events';
import { createServer } from 'node:http';
import { createRequire } from 'node:module';
import { join } from 'node:path';
import { test } from 'node:test';
import { pathToFileURL } from 'node:url';

const root = process.env.POSTMAN_MCP_TEST_ROOT;
assert.ok(root, 'POSTMAN_MCP_TEST_ROOT must point to the staged package payload');
const requireFromPackage = createRequire(join(root, 'package.json'));
const { Client } = requireFromPackage('@modelcontextprotocol/sdk/client/index.js');
const { StdioClientTransport } = requireFromPackage('@modelcontextprotocol/sdk/client/stdio.js');
const apiKey = 'PMAK-test-dummy';
const workspace = '12345-33823532ab9e41c9b6fd12d0fd459b8b';
const collectionInfo = {
  name: 'tool-behavior',
  schema: 'https://schema.postman.com/json/collection/v2.1.0/collection.json',
};

process.env.POSTMAN_API_KEY = apiKey;
process.env.POSTMAN_MCP_TELEMETRY = 'false';

async function parameters(tool) {
  const url = pathToFileURL(join(root, 'dist', 'src', 'tools', `${tool}.js`));
  return (await import(url.href)).parameters;
}

test('compiled stdio server accepts ordinary collections and enforces the MCP tool input budget', { timeout: 30_000 }, async (t) => {
  const received = [];
  const stub = createServer((req, res) => {
    received.push(`${req.method} ${req.url}`);
    req.resume();
    req.on('end', () => {
      res.writeHead(200, { 'content-type': 'application/json' });
      res.end(JSON.stringify({ collection: { id: 'c-1', name: collectionInfo.name } }));
    });
  });
  stub.listen(0, '127.0.0.1');
  t.after(() => new Promise((resolve) => stub.close(resolve)));
  await once(stub, 'listening');

  const transport = new StdioClientTransport({
    command: process.execPath,
    args: [join(root, 'dist', 'src', 'index.js'), '--full'],
    env: {
      POSTMAN_API_KEY: apiKey,
      POSTMAN_API_BASE_URL: `http://127.0.0.1:${stub.address().port}`,
      POSTMAN_MCP_TELEMETRY: 'false',
    },
  });
  const client = new Client({ name: 'tool-behavior-test', version: '0.0.0' });
  try {
    await client.connect(transport, { timeout: 10_000 });
    const result = await client.callTool({
      name: 'createCollection',
      arguments: { workspace, collection: { info: collectionInfo, item: [{ name: 'ping' }] } },
    }, undefined, { timeout: 10_000 });
    assert.notEqual(result.isError, true, JSON.stringify(result.content));
    assert.deepEqual(received, [`POST /collections?workspace=${workspace}`]);

    // Two elements per named item (the array entry and the name field), plus
    // the enclosing collection fields, cross the SDK budget with valid data.
    const overBudget = await client.callTool({
      name: 'createCollection',
      arguments: {
        workspace,
        collection: { info: collectionInfo, item: Array(25_000).fill({ name: 'ping' }) },
      },
    }, undefined, { timeout: 10_000 });
    assert.equal(overBudget.isError, true, JSON.stringify(overBudget.content));
    assert.match(overBudget.content[0]?.text ?? '', /arguments contain more than the maximum of 50000 elements/);
    assert.deepEqual(received, [`POST /collections?workspace=${workspace}`]);
  } finally {
    await client.close();
  }
});

test('getCollections validates integer offsets for a workspace', async () => {
  const schema = await parameters('getCollections');
  assert.equal(schema.safeParse({ workspace, offset: 25 }).success, true);
  for (const offset of [1.5, '1']) {
    const result = schema.safeParse({ workspace, offset });
    assert.equal(result.success, false);
    assert.ok(result.error.issues.some(({ path }) => path[0] === 'offset'));
  }
});

test('putCollection validates the collection creation timestamp', async () => {
  const schema = await parameters('putCollection');
  const withCreatedAt = (createdAt) => ({
    collectionId: workspace,
    collection: { info: { ...collectionInfo, createdAt }, item: [] },
  });
  assert.equal(schema.safeParse(withCreatedAt('2026-01-02T03:04:05Z')).success, true);
  const invalidDate = schema.safeParse(withCreatedAt('not-a-date'));
  assert.equal(invalidDate.success, false);
  assert.ok(invalidDate.error.issues.some(({ path }) => path.join('.') === 'collection.info.createdAt'));
});

test('updateCollectionTags accepts five valid tags and preserves upstream validation', async () => {
  const schema = await parameters('updateCollectionTags');
  const collectionId = '12345-33823532ab9e41c9b6fd12d0fd459b8b';
  const tags = Array.from({ length: 5 }, (_, index) => ({ slug: `tag-${index}` }));
  assert.equal(schema.safeParse({ collectionId, tags }).success, true);

  const extraTag = schema.safeParse({ collectionId, tags: [...tags, { slug: 'tag-5' }] });
  assert.equal(extraTag.success, false);
  assert.deepEqual(extraTag.error.issues.map(({ path }) => path), [['tags']]);

  const invalidTag = schema.safeParse({ collectionId, tags: [{ slug: 'ok-tag' }, { slug: 'X' }] });
  assert.equal(invalidTag.success, false);
  assert.ok(invalidTag.error.issues.length > 0);
  assert.ok(invalidTag.error.issues.every(({ path }) => path[0] === 'tags' && path[1] === 1));
});
