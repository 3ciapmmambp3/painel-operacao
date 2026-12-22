-- ════════════════════════════════════════════════════════════════════════
-- 311_gdo_filhas_coluna_mes.sql
--   Adiciona a coluna `mes` (int 1-12) às 5 tabelas-filhas do GDO, para que a
--   ATUALIZAÇÃO possa recarregar POR MÊS (DELETE WHERE ano=X AND mes=M) em vez
--   de apagar/reinserir o ANO INTEIRO — método que sobrecarregava o Supabase
--   (gdo_reds tem ~132k linhas; o DELETE+reINSERT de tudo derrubava em 521/522).
--   • Backfill: puxa o mês do gdo_reds (tabela-pai) por numero_ocorrencia.
--   • Índice (ano, mes) p/ o DELETE por mês ficar rápido.
--   Idempotente. Casa com extrair_bisp.py --mes e enviar_supabase.py (--mes/pasta).
-- ════════════════════════════════════════════════════════════════════════

-- 1) coluna mes nas filhas
alter table public.gdo_envolvidos add column if not exists mes int;
alter table public.gdo_veiculos   add column if not exists mes int;
alter table public.gdo_animais    add column if not exists mes int;
alter table public.gdo_materiais  add column if not exists mes int;
alter table public.gdo_armas      add column if not exists mes int;

-- 2) backfill do mes a partir do gdo_reds (pai), por numero_ocorrencia
update public.gdo_envolvidos c set mes = r.mes
  from public.gdo_reds r
 where r.numero_ocorrencia = c.numero_ocorrencia and c.mes is null;
update public.gdo_veiculos c set mes = r.mes
  from public.gdo_reds r
 where r.numero_ocorrencia = c.numero_ocorrencia and c.mes is null;
update public.gdo_animais c set mes = r.mes
  from public.gdo_reds r
 where r.numero_ocorrencia = c.numero_ocorrencia and c.mes is null;
update public.gdo_materiais c set mes = r.mes
  from public.gdo_reds r
 where r.numero_ocorrencia = c.numero_ocorrencia and c.mes is null;
update public.gdo_armas c set mes = r.mes
  from public.gdo_reds r
 where r.numero_ocorrencia = c.numero_ocorrencia and c.mes is null;

-- 3) índice (ano, mes) p/ acelerar o DELETE por mês
create index if not exists idx_gdo_envolvidos_ano_mes on public.gdo_envolvidos(ano, mes);
create index if not exists idx_gdo_veiculos_ano_mes   on public.gdo_veiculos(ano, mes);
create index if not exists idx_gdo_animais_ano_mes    on public.gdo_animais(ano, mes);
create index if not exists idx_gdo_materiais_ano_mes  on public.gdo_materiais(ano, mes);
create index if not exists idx_gdo_armas_ano_mes      on public.gdo_armas(ano, mes);

-- ════════════════════════════════════════════════════════════════════════
-- Conferência (opcional): quantas filhas ficaram sem mes (devem ser ~0)
--   select 'envolvidos' t, count(*) sem_mes from public.gdo_envolvidos where mes is null
--   union all select 'veiculos',  count(*) from public.gdo_veiculos  where mes is null
--   union all select 'animais',   count(*) from public.gdo_animais   where mes is null
--   union all select 'materiais', count(*) from public.gdo_materiais where mes is null
--   union all select 'armas',     count(*) from public.gdo_armas     where mes is null;
-- ════════════════════════════════════════════════════════════════════════
