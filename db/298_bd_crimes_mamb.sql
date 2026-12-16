-- ════════════════════════════════════════════════════════════════════════
-- db/298 — bd_crimes_mamb : crimes territoriais (MV/CVPE/CVPA/IF) das 7 Cias
-- do BPM MAmb, para o Monitoramento GDO Criminal (gdo-criminal.html).
--
-- Fonte: extração estadual da BISP (scripts CRIME_01..04 → 4 CSVs), transformada
-- no MESMO formato por-REDS da bd_crimes (18 colunas de indicador = contagem de
-- vítimas por sub-natureza) e com a Cia (1..7) atribuída por ponto-em-polígono
-- (KMZ ARTICULAÇÃO_CIAS_MAMB). SEM dados pessoais.
--
-- NÃO mexe na bd_crimes (3ª Cia / admin / painel). Tabela nova e isolada.
-- Recarga do ano: o uploader faz DELETE where ano_fato=<ano> + INSERT.
-- ════════════════════════════════════════════════════════════════════════

create table if not exists public.bd_crimes_mamb (
  id                    bigserial primary key,
  numero_reds           text,
  ano_fato              int,
  mes_numerico          int,
  municipio             text,
  codigo_municipio      text,
  descricao_localizacao text,          -- 'ZONA RURAL' / 'Urbana' / '' (página filtra RURAL)
  latitude              text,
  longitude             text,
  cia_mamb              int,            -- 1..7 (0 = não atribuída)
  fora_base_cga         boolean default false,
  -- Mortes Violentas (MV)
  imv_total   int default 0, imv_b01121 int default 0, imv_b01129 int default 0,
  imv_b01148  int default 0, imv_b02001 int default 0, imv_c01157 int default 0,
  imv_b01504  int default 0,
  -- Crimes Violentos Contra a Pessoa (CVPE)
  icvpe_total int default 0, icvpe_b01121 int default 0, icvpe_b01121_militar int default 0,
  icvpe_b02001 int default 0, icvpe_b01148 int default 0, icvpe_b01504 int default 0,
  -- Crimes Violentos Contra o Patrimônio (CVPA)
  icvpa_total int default 0, icvpa_c01157 int default 0, icvpa_c01158 int default 0,
  icvpa_c01159 int default 0,
  -- Furtos em ambiente rural (IF)
  ifzr        int default 0
);

create index if not exists ix_bd_crimes_mamb_ano  on public.bd_crimes_mamb (ano_fato);
create index if not exists ix_bd_crimes_mamb_cia  on public.bd_crimes_mamb (cia_mamb);
create index if not exists ix_bd_crimes_mamb_mes  on public.bd_crimes_mamb (mes_numerico);

-- leitura pública (anon, igual às demais telas) + escrita só service_role
alter table public.bd_crimes_mamb enable row level security;
drop policy if exists bd_crimes_mamb_read on public.bd_crimes_mamb;
create policy bd_crimes_mamb_read on public.bd_crimes_mamb for select using (true);
grant select on public.bd_crimes_mamb to anon, authenticated;
grant all    on public.bd_crimes_mamb to service_role;
grant usage, select on sequence public.bd_crimes_mamb_id_seq to service_role;
