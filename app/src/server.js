// App de exemplo do curso: um contador de visitas.
// Sem DATABASE_URL, guarda as visitas em memória (somem ao reiniciar o container).
// Com DATABASE_URL, guarda no Postgres (sobrevivem ao reinício, se houver volume).
const http = require('node:http');
const os = require('node:os');
const { Pool } = require('pg');

const PORT = Number(process.env.PORT) || 3000;
const APP_NAME = process.env.APP_NAME || 'learn-docker';
const pool = process.env.DATABASE_URL
  ? new Pool({ connectionString: process.env.DATABASE_URL })
  : null;

let memoryVisits = 0;

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

async function initDatabase(retries = 10) {
  if (!pool) return;
  for (let attempt = 1; attempt <= retries; attempt++) {
    try {
      await pool.query(
        'CREATE TABLE IF NOT EXISTS visits (id SERIAL PRIMARY KEY, at TIMESTAMPTZ NOT NULL DEFAULT now())'
      );
      console.log('Banco pronto');
      return;
    } catch (error) {
      console.log(`Banco indisponível (tentativa ${attempt}/${retries}): ${error.message}`);
      await sleep(1000 * attempt);
    }
  }
  throw new Error('Não foi possível conectar ao banco');
}

async function registerVisit() {
  if (!pool) return ++memoryVisits;
  await pool.query('INSERT INTO visits DEFAULT VALUES');
  const { rows } = await pool.query('SELECT count(*)::int AS total FROM visits');
  return rows[0].total;
}

function sendJson(res, status, body) {
  res.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8' });
  res.end(JSON.stringify(body, null, 2));
}

const server = http.createServer(async (req, res) => {
  try {
    if (req.url === '/health') {
      if (pool) await pool.query('SELECT 1');
      return sendJson(res, 200, { status: 'ok' });
    }

    if (req.url === '/') {
      const visits = await registerVisit();
      return sendJson(res, 200, {
        app: APP_NAME,
        message: 'Olá do container! 🐳',
        hostname: os.hostname(),
        storage: pool ? 'postgres' : 'memory',
        visits,
      });
    }

    return sendJson(res, 404, { error: 'not found' });
  } catch (error) {
    console.error(error);
    return sendJson(res, 500, { error: 'internal error' });
  }
});

function shutdown(signal) {
  console.log(`${signal} recebido, encerrando...`);
  server.close(async () => {
    if (pool) await pool.end();
    process.exit(0);
  });
}

process.on('SIGTERM', () => shutdown('SIGTERM'));
process.on('SIGINT', () => shutdown('SIGINT'));

initDatabase()
  .then(() => {
    server.listen(PORT, () => console.log(`Ouvindo na porta ${PORT}`));
  })
  .catch((error) => {
    console.error(error.message);
    process.exit(1);
  });
