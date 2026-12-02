-- Entregue ao Postgres como "docker config" e executado só na primeira inicialização do volume.
CREATE TABLE IF NOT EXISTS app_info (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL
);

INSERT INTO app_info (key, value)
VALUES ('origem', 'criado pelo docker config db_init')
ON CONFLICT (key) DO NOTHING;
