-- ════════════════════════════════════════════════════════════════════════
-- 288_gdo_cpe_schema.sql — Dashboard de Desempenho Operacional (GDO/CPE 2026)
--
-- Base de dados dos 8 indicadores do Caderno Metodológico CPE 2026 do BPM MAmb
-- (as 7 Cias). Alimentada DIARIAMENTE pelo robô BISP (extrair_bisp.py →
-- enviar_supabase.py), que recarrega o ano corrente inteiro.
--
--   gdo_reds        grão 01  (1 linha por REDS)                 PK numero_ocorrencia
--   gdo_envolvidos  grão 02  (envolvidos presos)               PK (reds, numero_envolvido)
--   gdo_veiculos    grão 03                                    PK (reds, numero_veiculo)
--   gdo_animais     grão 04                                    PK (reds, numero_animal)
--   gdo_materiais   grão 05                                    PK (reds, numero_material)
--   gdo_operacoes   grão 06  (RAT GDO Rural → IPR)             PK numero_rat
--   gdo_metas       metas administráveis (indicador × cia × ano)
--   gdo_criterios   critérios administráveis (naturezas, prisões, exclusões…)
--
-- ARQUITETURA ETL: o BISP entrega só o grão cru; TODO critério/contabilização
-- vive aqui (gdo_criterios) e na função de indicadores (289). Nada hard-coded.
--
-- ESCRITA dos grãos: robô via service_role (bypassa RLS) — recarrega por ano
--   (delete where ano=<ano> + insert). LEITURA: qualquer sessão (RLS select true).
-- ESCRITA de metas/critérios: admin_geral (RPC security definer).
--
-- Depende de: 04 (_sessao_militar). Idempotente.
-- ════════════════════════════════════════════════════════════════════════

-- ─────────────────────────── GRÃO 01 · REDS ───────────────────────────
create table if not exists public.gdo_reds (
  numero_ocorrencia              text primary key,
  data_hora_fato                 timestamptz,
  ano                            int,
  mes                            int,
  ind_estado                     text,
  codigo_tipo_ocorrencia         text,
  nome_tipo_relatorio            text,
  eh_ambiental                   int,
  natureza_principal_codigo      text,
  natureza_principal_descricao   text,
  natureza_principal_consumado   text,
  natureza_secundaria1_codigo    text,
  natureza_secundaria1_descricao text,
  natureza_secundaria1_ind_consumado text,
  natureza_secundaria2_codigo    text,
  natureza_secundaria2_descricao text,
  natureza_secundaria2_ind_consumado text,
  natureza_secundaria3_codigo    text,
  natureza_secundaria3_descricao text,
  natureza_secundaria3_ind_consumado text,
  ind_tco                        text,
  ind_tco_cao_gato               text,
  codigo_municipio               int,
  nome_municipio                 text,
  loc_urbano_rural               text,
  numero_latitude                numeric,
  numero_longitude               numeric,
  unidade_responsavel_registro_nome text,
  cia                            text,
  fracao_registro                text,
  carregado_em                   timestamptz not null default now()
);
create index if not exists idx_gdo_reds_ano_cia on public.gdo_reds (ano, cia);
create index if not exists idx_gdo_reds_nat on public.gdo_reds (natureza_principal_codigo);

-- ─────────────────────────── GRÃO 02 · ENVOLVIDOS (presos) ───────────────
create table if not exists public.gdo_envolvidos (
  numero_ocorrencia              text not null,
  numero_envolvido               text not null,
  id_tipo_prisao_apreensao       numeric,
  tipo_prisao_apreensao_codigo   text,
  tipo_prisao_apreensao_descricao text,
  id_envolvimento                numeric,
  envolvimento_codigo            text,
  envolvimento_descricao         text,
  ind_mandado_prisao             text,
  ind_mandado_prisao_atual       text,
  ind_militar_policial           text,
  ind_militar_policial_servico   text,
  natureza_ocorrencia_codigo     text,
  natureza_ocorrencia_descricao  text,
  ind_consumado                  text,
  codigo_sexo                    text,
  valor_idade_aparente           numeric,
  ano                            int,
  carregado_em                   timestamptz not null default now(),
  primary key (numero_ocorrencia, numero_envolvido)
);
create index if not exists idx_gdo_env_reds on public.gdo_envolvidos (numero_ocorrencia);
create index if not exists idx_gdo_env_ano on public.gdo_envolvidos (ano);

-- ─────────────────────────── GRÃO 03 · VEÍCULOS ───────────────────────────
create table if not exists public.gdo_veiculos (
  numero_ocorrencia              text not null,
  numero_veiculo                 text not null,
  numero_envolvido               text,
  situacao_placa_codigo          text,
  situacao_placa_descricao       text,
  motivo_apreensao_codigo        text,
  motivo_apreensao_descricao     text,
  ind_recuperado                 text,
  ind_recuperado_removido        text,
  ind_veiculo_removido           text,
  ind_roubo_furto                text,
  ind_sinalizacao_roubo_furto    text,
  ind_ordem_judicial_apreensao   text,
  tipo_veiculo_descricao         text,
  categoria_veiculo_descricao    text,
  especie_veiculo_descricao      text,
  marca_modelo_descricao         text,
  cor_veiculo_descricao          text,
  numero_placa                   text,
  ano_fabricacao                 text,
  ano                            int,
  carregado_em                   timestamptz not null default now(),
  primary key (numero_ocorrencia, numero_veiculo)
);
create index if not exists idx_gdo_vei_reds on public.gdo_veiculos (numero_ocorrencia);
create index if not exists idx_gdo_vei_ano on public.gdo_veiculos (ano);

-- ─────────────────────────── GRÃO 04 · ANIMAIS ───────────────────────────
create table if not exists public.gdo_animais (
  numero_ocorrencia              text not null,
  numero_animal                  text not null,
  numero_envolvido               text,
  id_tipo_animal                 numeric,
  codigo_tipo_animal             text,
  descricao_tipo_animal          text,
  id_origem_animal               numeric,
  codigo_origem_animal           text,
  descricao_origem_animal        text,
  id_situacao                    numeric,
  codigo_situacao                text,
  descricao_situacao             text,
  codigo_situacao_envolvido      text,
  descricao_situacao_envolvido   text,
  ind_ameacado_extincao          text,
  ind_vivo                       text,
  quantidade_animal              numeric,
  ano                            int,
  carregado_em                   timestamptz not null default now(),
  primary key (numero_ocorrencia, numero_animal)
);
create index if not exists idx_gdo_ani_reds on public.gdo_animais (numero_ocorrencia);
create index if not exists idx_gdo_ani_ano on public.gdo_animais (ano);

-- ─────────────────────────── GRÃO 05 · MATERIAIS ───────────────────────────
create table if not exists public.gdo_materiais (
  numero_ocorrencia              text not null,
  numero_material                text not null,
  numero_envolvido               text,
  codigo_categoria               text,
  descricao_categoria            text,
  situacao_codigo                text,
  situacao_descricao             text,
  tipo_objeto_codigo             text,
  tipo_objeto_descricao          text,
  motivo_apreencao_codigo        text,
  motivo_apreencao_descricao     text,
  quantidade_material            numeric,
  unidade_medida_codigo          text,
  unidade_medida_descricao       text,
  cor                            text,
  marca                          text,
  modelo                         text,
  valor_material                 numeric,
  ano                            int,
  carregado_em                   timestamptz not null default now(),
  primary key (numero_ocorrencia, numero_material)
);
create index if not exists idx_gdo_mat_reds on public.gdo_materiais (numero_ocorrencia);
create index if not exists idx_gdo_mat_ano on public.gdo_materiais (ano);

-- ─────────────────────────── GRÃO 06 · OPERAÇÕES (IPR) ───────────────────
create table if not exists public.gdo_operacoes (
  numero_rat                     text primary key,
  data_hora_fato                 timestamptz,
  ano                            int,
  mes                            int,
  natureza_codigo                text,
  natureza_descricao             text,
  codigo_municipio               int,
  nome_municipio                 text,
  numero_latitude                numeric,
  numero_longitude               numeric,
  unidade_responsavel_registro_nome text,
  cia                            text,
  fracao_registro                text,
  situacao_zona                  text,
  geo_cia                        text,
  geo_ueop                       text,
  data_hora_final                timestamptz,
  tempo_min                      int,
  militares                      int,
  viaturas                       int,
  pessoas_abordadas              numeric,
  veiculos_fiscalizados          numeric,
  carregado_em                   timestamptz not null default now()
);
create index if not exists idx_gdo_op_ano_cia on public.gdo_operacoes (ano, cia);
create index if not exists idx_gdo_op_nat on public.gdo_operacoes (natureza_codigo);

-- ─────────────────────────── METAS (administráveis) ───────────────────────
-- indicador: MP|TD|VRAP|IPR|PAC|VCA|OAA|CAM ; cia: '1 CIA PM MAMB'… ou 'BPM'
-- ⚠️ NOME gdo_metas_cpe (não gdo_metas): já existe uma gdo_metas de outro módulo (ver db/291).
create table if not exists public.gdo_metas_cpe (
  indicador    text not null,
  cia          text not null,
  ano          int  not null,
  valor        numeric not null default 0,
  updated_at   timestamptz not null default now(),
  updated_by   text,
  primary key (indicador, cia, ano)
);

-- ─────────────────────────── CRITÉRIOS (administráveis) ───────────────────
-- Cada linha = um parâmetro do Caderno. Config em jsonb; a função de
-- indicadores (289) lê daqui. NADA hard-coded.
create table if not exists public.gdo_criterios (
  chave        text primary key,
  descricao    text,
  config       jsonb not null default '{}'::jsonb,
  updated_at   timestamptz not null default now(),
  updated_by   text
);

-- ── seed dos critérios aprovados (CRITERIOS.md / validação exata) — só insere se faltar ──
insert into public.gdo_criterios (chave, descricao, config) values
 ('prisao_valida',
  'Tipos de prisão/apreensão que contam como prisão (todos menos SEM PRISÃO=5). Já aplicado na extração do grão 02.',
  '{"ids":[1,2,3,4,6,7]}'::jsonb),
 ('naturezas_ambientais',
  'Naturezas ambientais (AMB) usadas em PAC e VCA',
  '{"codigos":["L30054","L30055","L30056","L30060","L30061","L30062","L30063","L30064","L30065","L30066","L30067","L30068","L30069","L30169","L30999","M30029","M30030","M30031","M30032","M30033","M30034","M30035","M30999","N30038","N30039","N30040","N30041","N30042","N30044","N30045","N30046","N30048","N30049","N30050","N30051","N30052","N30138","N30999","K12020"]}'::jsonb),
 ('mp',
  'MP (Mandados de Prisão) — nº de envolvidos presos em REDS cuja natureza (principal ou secundária) está na lista',
  '{"naturezas":["A08000","Y10003"]}'::jsonb),
 ('td',
  'TD (Tráfico de Drogas) — nº de REDS distintos com preso cuja natureza está na lista',
  '{"naturezas":["I04033"]}'::jsonb),
 ('vrap',
  'VRAP — nº de veículos recuperados em REDS com preso. 3 situações.',
  '{"recuperado":"RECUPERADO","adulteracao_situacao":"APREENDIDO","adulteracao_motivo":"POR ADULTERACAO / CLONAGEM DE PLACA","roubo_furto":["ROUBADO","FURTADO"],"roubo_furto_ind_recuperado":"S"}'::jsonb),
 ('pac',
  'PAC — nº de autores presos (envolvimento AUTOR) em REDS com natureza ambiental (AMB)',
  '{"envolvimento_autor":"0100"}'::jsonb),
 ('vca',
  'VCA — nº de veículos APREENDIDOS em REDS ambiental com natureza ambiental (AMB)',
  '{"situacao":"APREENDIDO"}'::jsonb),
 ('oaa',
  'OAA — nº de REDS ambientais (natureza na lista) com animal apreendido de tipo/origem válidos',
  '{"naturezas":["M30029","M30030","M30031","M30032"],"situacao":"APREENDIDO","tipos":["AVES","MAMIFEROS","REPTEIS","ANFIBIOS"],"origens":["FAUNA SILVESTRE","FAUNA EXOTICA","DOMESTICO"]}'::jsonb),
 ('cam',
  'CAM — nº de REDS ambientais com material ambiental apreendido, excluindo objetos cujas descrições contenham as palavras-chave',
  '{"situacao":"APREENDIDO","categorias":["Material Ambiental","Documento Ambiental"],"excluir_palavras":["GAIOLA","VIVEIRO","ANIMAL","AVES","PASSARO","REBANHO","BOVINO","ARMA DE FOGO","CARTUCHO","MUNICA","VEICULO","MOTOCICL"]}'::jsonb),
 ('ipr',
  'IPR — nº de RATs de operação GDO Rural válidos (rural + eficiência; eficácia só p/ Y07001/Y07002)',
  '{"naturezas":["Y07001","Y07002","Y07014"],"eficacia":["Y07001","Y07002"],"zona_rural":"Rural","tempo_min":30,"militares_min":2,"viaturas_min":1,"pessoas_min":2,"veiculos_min":1}'::jsonb)
on conflict (chave) do nothing;

-- ─────────────────────────── RLS + grants (LEITURA) ───────────────────────
do $$ declare t text;
begin
  foreach t in array array['gdo_reds','gdo_envolvidos','gdo_veiculos','gdo_animais',
                           'gdo_materiais','gdo_operacoes','gdo_metas_cpe','gdo_criterios'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('drop policy if exists %I on public.%I', t||'_sel', t);
    execute format('create policy %I on public.%I for select using (true)', t||'_sel', t);
    execute format('grant select on public.%I to anon', t);
  end loop;
end $$;

-- ── RPC: listar metas+critérios (qualquer sessão válida) ──
create or replace function public.gdo_cfg_listar(p_token uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_me record; v_metas jsonb; v_crit jsonb;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  select coalesce(jsonb_agg(to_jsonb(m)),'[]'::jsonb) into v_metas from public.gdo_metas_cpe m;
  select coalesce(jsonb_agg(to_jsonb(c)),'[]'::jsonb) into v_crit  from public.gdo_criterios c;
  return jsonb_build_object('ok',true,'metas',v_metas,'criterios',v_crit);
end $$;

-- ── RPC: salvar meta (admin_geral) ──
create or replace function public.gdo_meta_salvar(p_token uuid, p_indicador text, p_cia text, p_ano int, p_valor numeric)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_me record;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  if coalesce(v_me.nivel_acesso,'') <> 'admin_geral' then raise exception 'Só admin_geral edita metas.'; end if;
  insert into public.gdo_metas_cpe (indicador, cia, ano, valor, updated_at, updated_by)
    values (upper(btrim(p_indicador)), btrim(p_cia), p_ano, coalesce(p_valor,0), now(), v_me.matricula)
  on conflict (indicador, cia, ano) do update set valor=excluded.valor, updated_at=now(), updated_by=excluded.updated_by;
  return jsonb_build_object('ok',true);
end $$;

-- ── RPC: salvar critério (admin_geral) ──
create or replace function public.gdo_criterio_salvar(p_token uuid, p_chave text, p_config jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_me record;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  if coalesce(v_me.nivel_acesso,'') <> 'admin_geral' then raise exception 'Só admin_geral edita critérios.'; end if;
  if jsonb_typeof(p_config) is distinct from 'object' then raise exception 'config deve ser objeto JSON.'; end if;
  update public.gdo_criterios set config=p_config, updated_at=now(), updated_by=v_me.matricula where chave=btrim(p_chave);
  if not found then raise exception 'Critério % não existe.', p_chave; end if;
  return jsonb_build_object('ok',true);
end $$;

grant execute on function public.gdo_cfg_listar(uuid) to anon;
grant execute on function public.gdo_meta_salvar(uuid, text, text, int, numeric) to anon;
grant execute on function public.gdo_criterio_salvar(uuid, text, jsonb) to anon;

notify pgrst, 'reload schema';
