// Testes de integração simples: sobem o servidor de verdade e chamam o /health.
const { test } = require('node:test');
const assert = require('node:assert');
const { spawn } = require('node:child_process');
const path = require('node:path');

const SERVER = path.join(__dirname, '..', 'src', 'server.js');

async function startServer(t, port, extraEnv = {}) {
  const child = spawn('node', [SERVER], {
    env: { ...process.env, PORT: String(port), ...extraEnv },
    stdio: 'ignore',
  });
  t.after(() => child.kill());
  for (let i = 0; i < 50; i++) {
    try {
      return await fetch(`http://127.0.0.1:${port}/health`);
    } catch {
      await new Promise((resolve) => setTimeout(resolve, 100));
    }
  }
  throw new Error('servidor não subiu');
}

test('GET /health responde 200', async (t) => {
  const res = await startServer(t, 3901);
  assert.strictEqual(res.status, 200);
});

test('FAIL_HEALTHCHECK=true faz o /health responder 500', async (t) => {
  const res = await startServer(t, 3902, { FAIL_HEALTHCHECK: 'true' });
  assert.strictEqual(res.status, 500);
});
