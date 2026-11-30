-- ══════════════════════════════════════════════════════════════════════
--  228_backup_log.sql — Carimbo de "backup automático realizado"
--  Rodar no Supabase (SQL Editor). Idempotente.
--
--  O GitHub Action (repo privado 3ciapmmambp3/painel-backups) insere 1 linha
--  aqui ao terminar cada backup. O Meu Dia (src/inicio.html) lê a última
--  linha e mostra "✅ Backup automático feito em DD/MM" (ou ⚠️ se atrasar).
--
--  Escrita: feita pela conexão postgres do Action (bypassa RLS). Leitura:
--  anon (select). Não precisa de função/insert para anon.
-- ══════════════════════════════════════════════════════════════════════

create table if not exists public.backup_log (
  id            bigint generated always as identity primary key,
  feito_em      timestamptz not null default now(),
  destino       text,                    -- 'github' | 'github+drive'
  tamanho_bytes bigint,                   -- tamanho do .sql.gz
  ok            boolean not null default true,
  detalhe       jsonb   not null default '{}'::jsonb
);

create index if not exists idx_backup_log_feito on public.backup_log (feito_em desc);

alter table public.backup_log enable row level security;

drop policy if exists backup_log_sel on public.backup_log;
create policy backup_log_sel on public.backup_log
  for select to anon using (true);

-- (sem policy de insert: o Action grava pela conexão postgres, que ignora RLS)
