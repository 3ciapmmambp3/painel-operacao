-- ════════════════════════════════════════════════════════════════════════
-- 242_gaia_atos.sql — GAIA / Fiscalização: atos importados do export do GAIA
--
-- Fonte: planilha "relatorio-unificado" exportada do GAIA (login). O painel
-- importa (upload), FILTRA no cliente para os Servidores da 3ª Cia (casando
-- com o efetivo) e grava aqui só o que é da Cia, com os militares casados.
-- O dashboard (gaia-fiscalizacao.html) lê daqui.
--
-- Permissão: mesmo gate do SRAI (_srai_pode): admin_geral, função ~ SRAI ou
-- Cmt da Cia. Depende de: 04_sessoes_e_militares_seguranca.sql, 232 (_srai_pode).
-- Idempotente. Rodar no SQL Editor.
-- ════════════════════════════════════════════════════════════════════════

create table if not exists public.gaia_atos (
  id                        uuid primary key default gen_random_uuid(),
  num_ai                    text not null unique,     -- Nº do Auto de Infração (chave)
  af_vinculado              text,                     -- Auto de Fiscalização vinculado
  num_ato_fisc              text,                     -- Nº do Ato de Fiscalização
  municipio                 text,
  data_abertura             date,
  fiscalizado               text,                     -- autuado
  doc_fiscalizado           text,                     -- CPF/CNPJ
  nome_envolvido            text,
  cpf_envolvido             text,
  descricao_infracao        text,
  codigo_ai                 text,
  descricao_codigo          text,
  valor_multa_simples_ufemg numeric,
  valor_multa_diaria_ufemg  numeric,
  valor_advertencia_ufemg   numeric,
  agenda                    text,
  bioma                     text,
  porte                     text,
  latitude                  numeric,
  longitude                 numeric,
  status_af                 text,
  status_ai                 text,
  situacao_fiscalizacao     text,                     -- Concluído | Em Andamento
  tipo_demanda              text,
  demandante                text,
  operacao_vinculada        text,
  nome_operacao             text,
  servidores                text,                     -- cru: "FULANO | BELTRANO"
  militares                 jsonb not null default '[]'::jsonb,  -- casados c/ efetivo: [{matricula,nome,grupamento_id}]
  grupamentos               text[] not null default '{}',        -- grupamento_id dos militares casados
  bem_apreendido            text,
  valoracao_bem             text,
  raw                       jsonb not null default '{}'::jsonb,
  importado_por             text,
  importado_em              timestamptz not null default now(),
  updated_at                timestamptz not null default now()
);
create index if not exists idx_gaia_data on public.gaia_atos (data_abertura);
create index if not exists idx_gaia_sit  on public.gaia_atos (situacao_fiscalizacao);
create index if not exists idx_gaia_mil  on public.gaia_atos using gin (militares);

-- ── RPC: importar (upsert por num_ai) — já recebe só as linhas da 3ª Cia ──
-- p_linhas: array de objetos com as colunas acima (datas ISO, números já numéricos),
--   militares (array) e grupamentos (array) calculados no cliente.
create or replace function public.gaia_importar(p_token uuid, p_linhas jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_me record; r jsonb; v_ins int:=0; v_upd int:=0; v_ex boolean; v_key text;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  if not public._srai_pode(v_me.nivel_acesso, v_me.funcao) then
    raise exception 'Sem permissão (SRAI / Cmt Cia / Admin).'; end if;
  if p_linhas is null or jsonb_typeof(p_linhas)<>'array' then
    raise exception 'gaia_importar: esperado um array.'; end if;

  for r in select * from jsonb_array_elements(p_linhas) loop
    v_key := nullif(btrim(r->>'num_ai'),'');
    if v_key is null then continue; end if;
    select true into v_ex from public.gaia_atos where num_ai = v_key;

    insert into public.gaia_atos (
      num_ai, af_vinculado, num_ato_fisc, municipio, data_abertura, fiscalizado,
      doc_fiscalizado, nome_envolvido, cpf_envolvido, descricao_infracao, codigo_ai,
      descricao_codigo, valor_multa_simples_ufemg, valor_multa_diaria_ufemg,
      valor_advertencia_ufemg, agenda, bioma, porte, latitude, longitude, status_af,
      status_ai, situacao_fiscalizacao, tipo_demanda, demandante, operacao_vinculada,
      nome_operacao, servidores, militares, grupamentos, bem_apreendido, valoracao_bem,
      raw, importado_por, importado_em, updated_at
    ) values (
      v_key, nullif(btrim(r->>'af_vinculado'),''), nullif(btrim(r->>'num_ato_fisc'),''),
      nullif(btrim(r->>'municipio'),''), nullif(r->>'data_abertura','')::date,
      nullif(btrim(r->>'fiscalizado'),''), nullif(btrim(r->>'doc_fiscalizado'),''),
      nullif(btrim(r->>'nome_envolvido'),''), nullif(btrim(r->>'cpf_envolvido'),''),
      nullif(btrim(r->>'descricao_infracao'),''), nullif(btrim(r->>'codigo_ai'),''),
      nullif(btrim(r->>'descricao_codigo'),''),
      nullif(r->>'valor_multa_simples_ufemg','')::numeric,
      nullif(r->>'valor_multa_diaria_ufemg','')::numeric,
      nullif(r->>'valor_advertencia_ufemg','')::numeric,
      nullif(btrim(r->>'agenda'),''), nullif(btrim(r->>'bioma'),''), nullif(btrim(r->>'porte'),''),
      nullif(r->>'latitude','')::numeric, nullif(r->>'longitude','')::numeric,
      nullif(btrim(r->>'status_af'),''), nullif(btrim(r->>'status_ai'),''),
      nullif(btrim(r->>'situacao_fiscalizacao'),''), nullif(btrim(r->>'tipo_demanda'),''),
      nullif(btrim(r->>'demandante'),''), nullif(btrim(r->>'operacao_vinculada'),''),
      nullif(btrim(r->>'nome_operacao'),''), nullif(btrim(r->>'servidores'),''),
      coalesce(r->'militares','[]'::jsonb),
      coalesce((select array_agg(e) from jsonb_array_elements_text(coalesce(r->'grupamentos','[]'::jsonb)) e),'{}'),
      nullif(btrim(r->>'bem_apreendido'),''), nullif(btrim(r->>'valoracao_bem'),''),
      coalesce(r->'raw','{}'::jsonb), v_me.matricula, now(), now()
    )
    on conflict (num_ai) do update set
      af_vinculado=excluded.af_vinculado, num_ato_fisc=excluded.num_ato_fisc,
      municipio=excluded.municipio, data_abertura=excluded.data_abertura,
      fiscalizado=excluded.fiscalizado, doc_fiscalizado=excluded.doc_fiscalizado,
      nome_envolvido=excluded.nome_envolvido, cpf_envolvido=excluded.cpf_envolvido,
      descricao_infracao=excluded.descricao_infracao, codigo_ai=excluded.codigo_ai,
      descricao_codigo=excluded.descricao_codigo,
      valor_multa_simples_ufemg=excluded.valor_multa_simples_ufemg,
      valor_multa_diaria_ufemg=excluded.valor_multa_diaria_ufemg,
      valor_advertencia_ufemg=excluded.valor_advertencia_ufemg,
      agenda=excluded.agenda, bioma=excluded.bioma, porte=excluded.porte,
      latitude=excluded.latitude, longitude=excluded.longitude,
      status_af=excluded.status_af, status_ai=excluded.status_ai,
      situacao_fiscalizacao=excluded.situacao_fiscalizacao, tipo_demanda=excluded.tipo_demanda,
      demandante=excluded.demandante, operacao_vinculada=excluded.operacao_vinculada,
      nome_operacao=excluded.nome_operacao, servidores=excluded.servidores,
      militares=excluded.militares, grupamentos=excluded.grupamentos,
      bem_apreendido=excluded.bem_apreendido, valoracao_bem=excluded.valoracao_bem,
      raw=excluded.raw, updated_at=now();

    if coalesce(v_ex,false) then v_upd:=v_upd+1; else v_ins:=v_ins+1; end if;
    v_ex:=null;
  end loop;
  return jsonb_build_object('ok',true,'inseridos',v_ins,'atualizados',v_upd,'total',v_ins+v_upd);
end $$;

-- ── RPC: listar (já vem escopado à 3ª Cia; dashboard agrega no cliente) ──
create or replace function public.gaia_listar(p_token uuid)
returns setof public.gaia_atos language plpgsql stable security definer set search_path = public as $$
declare v_me record;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  if not public._srai_pode(v_me.nivel_acesso, v_me.funcao) then
    raise exception 'Sem permissão (SRAI / Cmt Cia / Admin).'; end if;
  return query select * from public.gaia_atos order by data_abertura desc nulls last, num_ai desc;
end $$;

alter table public.gaia_atos enable row level security;
drop policy if exists gaia_sel on public.gaia_atos;
create policy gaia_sel on public.gaia_atos for select using (true);

grant execute on function public.gaia_importar(uuid, jsonb) to anon;
grant execute on function public.gaia_listar(uuid) to anon;

notify pgrst, 'reload schema';
