-- ════════════════════════════════════════════════════════════════════════
-- 246_gaia_fiscalizacoes.sql — TODOS os Atos de Fiscalização da 3ª Cia (GAIA)
--
-- Enquanto gaia_atos guarda só os atos que viraram AUTO DE INFRAÇÃO, esta tabela
-- guarda TODOS os atos de fiscalização (gerando AI ou não), pela chave do Nº do
-- ATO DE FISCALIZAÇÃO (num_ato_fisc), que existe para todos. Alimentada na MESMA
-- importação do Relatório Unificado — atualizar os autos atualiza tudo de uma vez.
--
-- Leitura: qualquer sessão válida (dashboard em Emprego Operacional, todos os
-- militares). Escrita: quem atualiza (SRAI / Cmt Cia / Admin / Aux P3).
-- Depende de: 04 (_sessao_militar), 232 (_srai_pode). Idempotente.
-- ════════════════════════════════════════════════════════════════════════

create table if not exists public.gaia_fiscalizacoes (
  num_ato_fisc              text primary key,         -- Nº do Ato de Fiscalização (chave)
  num_ai                    text,                     -- Nº do AI, se gerou auto
  af_vinculado              text,
  municipio                 text,
  data_abertura             date,
  fiscalizado               text,
  doc_fiscalizado           text,
  descricao_infracao        text,
  agenda                    text,
  bioma                     text,
  porte                     text,
  latitude                  numeric,
  longitude                 numeric,
  status_af                 text,
  status_ai                 text,
  situacao_fiscalizacao     text,
  tipo_demanda              text,
  demandante                text,
  operacao_vinculada        text,
  nome_operacao             text,
  servidores                text,
  militares                 jsonb not null default '[]'::jsonb,
  grupamentos               text[] not null default '{}',
  bem_apreendido            text,
  tem_ai                    boolean not null default false,
  raw                       jsonb not null default '{}'::jsonb,
  importado_por             text,
  importado_em              timestamptz not null default now(),
  updated_at                timestamptz not null default now()
);
create index if not exists idx_gfisc_data on public.gaia_fiscalizacoes (data_abertura);
create index if not exists idx_gfisc_mil  on public.gaia_fiscalizacoes using gin (militares);
create index if not exists idx_gfisc_temai on public.gaia_fiscalizacoes (tem_ai);

-- ── RPC: importar (upsert por num_ato_fisc) ── escrita: SRAI/Cmt/Admin/P3 ──
create or replace function public.gaia_fisc_importar(p_token uuid, p_linhas jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_me record; r jsonb; v_ins int:=0; v_upd int:=0; v_ex boolean; v_key text; v_pode boolean;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  v_pode := public._srai_pode(v_me.nivel_acesso, v_me.funcao)
            or (coalesce(v_me.funcao,'') ~* '(^|[^a-z])p3([^a-z]|$)');
  if not v_pode then raise exception 'Sem permissão (SRAI / Cmt Cia / Admin / P3).'; end if;
  if p_linhas is null or jsonb_typeof(p_linhas)<>'array' then raise exception 'esperado um array.'; end if;

  for r in select * from jsonb_array_elements(p_linhas) loop
    v_key := nullif(btrim(r->>'num_ato_fisc'),'');
    if v_key is null then continue; end if;
    select true into v_ex from public.gaia_fiscalizacoes where num_ato_fisc = v_key;

    insert into public.gaia_fiscalizacoes (
      num_ato_fisc, num_ai, af_vinculado, municipio, data_abertura, fiscalizado,
      doc_fiscalizado, descricao_infracao, agenda, bioma, porte, latitude, longitude,
      status_af, status_ai, situacao_fiscalizacao, tipo_demanda, demandante,
      operacao_vinculada, nome_operacao, servidores, militares, grupamentos,
      bem_apreendido, tem_ai, raw, importado_por, importado_em, updated_at
    ) values (
      v_key, nullif(btrim(r->>'num_ai'),''), nullif(btrim(r->>'af_vinculado'),''),
      nullif(btrim(r->>'municipio'),''), nullif(r->>'data_abertura','')::date,
      nullif(btrim(r->>'fiscalizado'),''), nullif(btrim(r->>'doc_fiscalizado'),''),
      nullif(btrim(r->>'descricao_infracao'),''), nullif(btrim(r->>'agenda'),''),
      nullif(btrim(r->>'bioma'),''), nullif(btrim(r->>'porte'),''),
      nullif(r->>'latitude','')::numeric, nullif(r->>'longitude','')::numeric,
      nullif(btrim(r->>'status_af'),''), nullif(btrim(r->>'status_ai'),''),
      nullif(btrim(r->>'situacao_fiscalizacao'),''), nullif(btrim(r->>'tipo_demanda'),''),
      nullif(btrim(r->>'demandante'),''), nullif(btrim(r->>'operacao_vinculada'),''),
      nullif(btrim(r->>'nome_operacao'),''), nullif(btrim(r->>'servidores'),''),
      coalesce(r->'militares','[]'::jsonb),
      coalesce((select array_agg(e) from jsonb_array_elements_text(coalesce(r->'grupamentos','[]'::jsonb)) e),'{}'),
      nullif(btrim(r->>'bem_apreendido'),''),
      coalesce((nullif(btrim(r->>'num_ai'),'') is not null), false),
      coalesce(r->'raw','{}'::jsonb), v_me.matricula, now(), now()
    )
    on conflict (num_ato_fisc) do update set
      num_ai=excluded.num_ai, af_vinculado=excluded.af_vinculado, municipio=excluded.municipio,
      data_abertura=excluded.data_abertura, fiscalizado=excluded.fiscalizado,
      doc_fiscalizado=excluded.doc_fiscalizado, descricao_infracao=excluded.descricao_infracao,
      agenda=excluded.agenda, bioma=excluded.bioma, porte=excluded.porte,
      latitude=excluded.latitude, longitude=excluded.longitude, status_af=excluded.status_af,
      status_ai=excluded.status_ai, situacao_fiscalizacao=excluded.situacao_fiscalizacao,
      tipo_demanda=excluded.tipo_demanda, demandante=excluded.demandante,
      operacao_vinculada=excluded.operacao_vinculada, nome_operacao=excluded.nome_operacao,
      servidores=excluded.servidores, militares=excluded.militares, grupamentos=excluded.grupamentos,
      bem_apreendido=excluded.bem_apreendido, tem_ai=excluded.tem_ai, raw=excluded.raw, updated_at=now();

    if coalesce(v_ex,false) then v_upd:=v_upd+1; else v_ins:=v_ins+1; end if;
    v_ex:=null;
  end loop;
  return jsonb_build_object('ok',true,'inseridos',v_ins,'atualizados',v_upd,'total',v_ins+v_upd);
end $$;

-- ── RPC: listar (qualquer sessão válida — dashboard p/ todos) ──
create or replace function public.gaia_fisc_listar(p_token uuid)
returns setof public.gaia_fiscalizacoes language plpgsql stable security definer set search_path = public as $$
declare v_me record;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  return query select * from public.gaia_fiscalizacoes order by data_abertura desc nulls last, num_ato_fisc desc;
end $$;

alter table public.gaia_fiscalizacoes enable row level security;
drop policy if exists gfisc_sel on public.gaia_fiscalizacoes;
create policy gfisc_sel on public.gaia_fiscalizacoes for select using (true);

grant execute on function public.gaia_fisc_importar(uuid, jsonb) to anon;
grant execute on function public.gaia_fisc_listar(uuid) to anon;

notify pgrst, 'reload schema';
