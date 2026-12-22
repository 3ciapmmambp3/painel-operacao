-- ════════════════════════════════════════════════════════════════════════
-- 312_bd_crimes_mamb_indice_ano_mes.sql
--   Índice (ano_fato, mes_numerico) na bd_crimes_mamb (~27k linhas) para o
--   DELETE por mês da CARGA MENSAL do pipeline Criminal ficar rápido.
--   Casa com enviar_crimes_mamb.py --mes (DELETE ano_fato+mes_numerico).
--   A tabela já tem as colunas ano_fato e mes_numerico — sem ALTER. Idempotente.
-- ════════════════════════════════════════════════════════════════════════

create index if not exists idx_bd_crimes_mamb_ano_mes
  on public.bd_crimes_mamb(ano_fato, mes_numerico);
