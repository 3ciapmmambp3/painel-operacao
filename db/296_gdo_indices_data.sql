-- db/296 — índices para acelerar os RPCs do GDO
--   (gdo_indicadores_v2, gdo_quadro_mensal, gdo_apreensoes_painel).
--
-- NOTA: data_hora_fato é timestamptz. NÃO dá para indexar a expressão
-- (data_hora_fato::date): o cast timestamptz→date NÃO é IMMUTABLE (depende do
-- fuso da sessão) e o Postgres recusa o índice de expressão
-- (ERROR 42P17 "functions in index expression must be marked IMMUTABLE").
-- Por isso usamos índices de COLUNA (imutáveis):
--   • ano            → filtros por ano (gdo_quadro_mensal, gdo_apreensoes_painel)
--   • data_hora_fato → range de data (gdo_indicadores_v2) e ordenação
--   • numero_ocorrencia → joins com as tabelas filhas (o maior ganho)
-- Idempotente (if not exists). Pode rodar quantas vezes quiser.

create index if not exists gdo_reds_ano       on public.gdo_reds      (ano);
create index if not exists gdo_reds_data      on public.gdo_reds      (data_hora_fato);
create index if not exists gdo_operacoes_ano  on public.gdo_operacoes (ano);
create index if not exists gdo_operacoes_data on public.gdo_operacoes (data_hora_fato);

-- joins por número de ocorrência (envolvidos/veículos/animais/materiais)
create index if not exists gdo_envolvidos_oco on public.gdo_envolvidos (numero_ocorrencia);
create index if not exists gdo_veiculos_oco   on public.gdo_veiculos    (numero_ocorrencia);
create index if not exists gdo_animais_oco    on public.gdo_animais     (numero_ocorrencia);
create index if not exists gdo_materiais_oco  on public.gdo_materiais   (numero_ocorrencia);

analyze public.gdo_reds;
analyze public.gdo_operacoes;
