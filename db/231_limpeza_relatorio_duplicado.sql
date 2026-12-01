-- ════════════════════════════════════════════════════════════════════════
-- 231_limpeza_relatorio_duplicado.sql — limpeza pontual (NÃO é migração)
--
-- Inativa (soft-delete) o relatório de serviço DUPLICADO gerado por reenvio
-- antes do fix de idempotência (db/230). Mesmo padrão de relatorio_excluir:
-- ativo=false + carimbo de auditoria. relatorio_meus / relatorio_completo
-- filtram ativo=true, então some das listas mas o registro fica preservado
-- (reversível: set ativo=true desfaz).
--
-- Caso tratado: os dois IDs abaixo são o MESMO relatório lançado duas vezes.
-- Rodar PASSO 1, decidir qual é o original, e no PASSO 2 inativar o reenvio.
--
-- Depende de: 18_relatorios.sql, 43_relatorio_excluir.sql (colunas de auditoria).
-- Rodar MANUALMENTE no SQL Editor, com atenção (edita dado de produção).
-- ════════════════════════════════════════════════════════════════════════

-- ── PASSO 1: comparar os dois e decidir qual MANTER ─────────────────────
-- O mais antigo (criado_em menor) costuma ser o verdadeiro (disparou as baixas
-- de demanda e alimentou a planilha). Confira qtd_itens e sheet_id.
select
  r.id,
  r.criado_em,
  r.criado_por_nome,
  r.data,
  r.fracao_atuacao,
  r.inicio_turno,
  r.fim_turno,
  r.sheet_id,
  r.client_id,
  r.ativo,
  (select count(*) from public.relatorio_itens i where i.relatorio_id = r.id) as qtd_itens
from public.relatorios r
where r.id in (
  'ef268e60-2416-42e3-84e8-1cda52bd3699',
  'f733cb54-bd6c-45bf-9c01-ee868cd3ff61'
)
order by r.criado_em;


-- ── PASSO 2: inativar o DUPLICADO (o reenvio) ───────────────────────────
-- Troque <ID_A_REMOVER> pelo UUID escolhido no PASSO 1 (o que NÃO fica).
-- 'and ativo = true' torna idempotente; 'returning' deve trazer 1 linha.
update public.relatorios
   set ativo = false,
       excluido_em = now(),
       excluido_por_matricula = 'CASTRO',            -- ajuste p/ sua matrícula/identificação
       excluido_por_nome      = 'Limpeza duplicata',
       motivo_exclusao        = 'Duplicata por reenvio (save lento) — mantido o relatório original. Ver db/230.'
 where id = '<ID_A_REMOVER>'
   and ativo = true
returning id, criado_em, criado_por_nome, data, fracao_atuacao, ativo;

-- ════════════════════════════════════════════════════════════════════════
-- FIM. Desfazer, se precisar: update public.relatorios set ativo=true,
--   excluido_em=null, excluido_por_matricula=null, excluido_por_nome=null,
--   motivo_exclusao=null where id='<ID>';
-- ════════════════════════════════════════════════════════════════════════
