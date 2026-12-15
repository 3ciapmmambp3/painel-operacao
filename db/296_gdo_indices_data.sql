-- db/296 — índices para acelerar o filtro por data do gdo_indicadores_v2
-- O RPC filtra por data_hora_fato::date between X and Y. Um índice de EXPRESSÃO
-- sobre (data_hora_fato::date) permite que o Postgres use o índice direto,
-- sem precisar alterar a função.

create index if not exists gdo_reds_data_dia      on public.gdo_reds      ((data_hora_fato::date));
create index if not exists gdo_operacoes_data_dia on public.gdo_operacoes ((data_hora_fato::date));

-- joins por número de ocorrência (envolvidos/veículos/animais/materiais)
create index if not exists gdo_envolvidos_oco  on public.gdo_envolvidos  (numero_ocorrencia);
create index if not exists gdo_veiculos_oco     on public.gdo_veiculos     (numero_ocorrencia);
create index if not exists gdo_animais_oco      on public.gdo_animais      (numero_ocorrencia);
create index if not exists gdo_materiais_oco    on public.gdo_materiais    (numero_ocorrencia);

analyze public.gdo_reds;
analyze public.gdo_operacoes;
