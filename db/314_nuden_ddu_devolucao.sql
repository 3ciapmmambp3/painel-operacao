-- ══════════════════════════════════════════════════════════════════════
--  314_nuden_ddu_devolucao.sql
--
--  Pedido (2026-12-28): NUDEN e DDU cujo município NÃO é da 3ª Cia devem ser
--  sinalizadas para a gestão (Aux P3/NUDEN · Aux P2/DDU + Admin) CORRIGIR e
--  DEVOLVER para quem de direito.
--
--  A ação "Devolver" (na gaveta de gestão do nuden.html/ddu.html) grava
--  situacao='DEVOLVIDA' (já previsto no CHECK de db/151/152) + os campos abaixo
--  e tira a demanda da fila da equipe. O envio no sistema oficial (SISDEN/SEMAD
--  ou Plataforma DDU) continua MANUAL pelo analista.
--
--  O sync (nuden_sync/ddu_sync) NÃO rebaixa 'DEVOLVIDA' (só promove
--  PENDENTE/EM ANDAMENTO→RESPONDIDA) e NÃO escreve estas colunas no upsert →
--  a devolução persiste entre sincronizações. RLS anon update (db/151/152) já
--  cobre o PATCH direto do painel; só faltam as colunas.
--
--  Idempotente. Rodar no SQL Editor do Supabase.
-- ══════════════════════════════════════════════════════════════════════

alter table public.nuden_demandas
  add column if not exists devolvido_para          text,
  add column if not exists devolvido_motivo        text,
  add column if not exists devolvido_por_matricula text,
  add column if not exists devolvido_por_nome      text,
  add column if not exists devolvido_em            timestamptz;

alter table public.ddu_demandas
  add column if not exists devolvido_para          text,
  add column if not exists devolvido_motivo        text,
  add column if not exists devolvido_por_matricula text,
  add column if not exists devolvido_por_nome      text,
  add column if not exists devolvido_em            timestamptz;

notify pgrst, 'reload schema';

-- ══════════════════════════════════════════════════════════════════════
-- FIM.
-- ══════════════════════════════════════════════════════════════════════
