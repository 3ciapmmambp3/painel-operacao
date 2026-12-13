-- ════════════════════════════════════════════════════════════════════════
-- 268_gaia_notificacoes_etapaA.sql — Auto de Notificação (Etapa A: dados + RPCs)
--
--   Fonte: GAIA, aba "Auto de Notificação" (espelha o Auto de Infração).
--   Chave: NUM_NOTIFICACAO (+ NUM_ATO_FISC p/ cruzar). Colunas da aba:
--     I PRAZO_REG · J PRAZO_COMP · K LOCAL_APRESENTACAO_COMPROVACAO ·
--     L DESCRICAO_NOT · M LOCAL_LAVRATURA (município) · N RESPONSAVEL_LAVRATURA.
--
--   A notificação é de responsabilidade do militar que lavrou (acompanhar e,
--   se não cumprida, lavrar o AI). Qualquer militar que esteja no LOCAL de
--   apresentação pode registrar que a documentação foi apresentada e anexar os
--   documentos — para o lavrador (mesmo de folga/férias) e o SRAI acompanharem.
--
--   Cria: tabelas gaia_notificacoes (espelho GAIA) e srai_notif_dados
--   (acompanhamento: comprovação + anexos); RPCs gaia_notif_importar,
--   srai_notif_listar, srai_notif_comprovar. Idempotente.
--   Depende de: _sessao_militar, _srai_pode, _eh_do_grupamento, _eh_do_pelotao,
--   vw_municipio_grupamento, mc_muni_norm/mc_muni_canon (já existentes).
-- ════════════════════════════════════════════════════════════════════════

create table if not exists public.gaia_notificacoes (
  num_notificacao        text primary key,
  num_ato_fisc           text,
  numero_reds            text,
  fiscalizado            text,
  doc_fiscalizado        text,
  municipio              text,
  data_notificacao       date,
  prazo_reg              date,       -- PRAZO_REG  (col I)
  prazo_comp             date,       -- PRAZO_COMP (col J)
  local_apresentacao     text,       -- LOCAL_APRESENTACAO_COMPROVACAO (col K)
  descricao_not          text,       -- DESCRICAO_NOT (col L)
  local_lavratura        text,       -- LOCAL_LAVRATURA (col M)
  responsavel_lavratura  text,       -- RESPONSAVEL_LAVRATURA (col N)
  responsavel_matricula  text,       -- resolvido pelo efetivo (p/ escopo Meu Dia)
  militares              jsonb default '[]'::jsonb,
  grupamentos            text[] default '{}',
  raw                    jsonb default '{}'::jsonb,
  importado_por          text,
  importado_em           timestamptz default now(),
  updated_at             timestamptz default now()
);
create index if not exists idx_gaia_notif_ato      on public.gaia_notificacoes (num_ato_fisc);
create index if not exists idx_gaia_notif_prazocomp on public.gaia_notificacoes (prazo_comp);
alter table public.gaia_notificacoes enable row level security;
drop policy if exists gnot_sel on public.gaia_notificacoes;
create policy gnot_sel on public.gaia_notificacoes for select using (true);

-- Acompanhamento (comprovação apresentada + anexos). Um registro por notificação.
create table if not exists public.srai_notif_dados (
  num_notificacao          text primary key,
  comprovado               boolean default false,
  data_comprovacao         date,
  comprovado_por_matricula text,
  comprovado_por_nome      text,
  anexos                   jsonb default '[]'::jsonb,   -- [{nome, link}]
  obs                      text,
  virou_ai                 boolean default false,       -- não cumprida → lavrado AI
  num_ai_gerado            text,
  atualizado_por_matricula text,
  atualizado_por_nome      text,
  atualizado_em            timestamptz,
  notificado_em            timestamptz,                  -- carimbo p/ aviso do Meu Dia (dedupe)
  updated_at               timestamptz default now()
);
alter table public.srai_notif_dados enable row level security;
drop policy if exists snd_sel on public.srai_notif_dados;
create policy snd_sel on public.srai_notif_dados for select using (true);

-- ── IMPORTAR (sync GAIA → painel) ────────────────────────────────────────
create or replace function public.gaia_notif_importar(p_token uuid, p_linhas jsonb)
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
    v_key := nullif(btrim(r->>'num_notificacao'),'');
    if v_key is null then continue; end if;
    select true into v_ex from public.gaia_notificacoes where num_notificacao = v_key;

    insert into public.gaia_notificacoes (
      num_notificacao, num_ato_fisc, numero_reds, fiscalizado, doc_fiscalizado, municipio,
      data_notificacao, prazo_reg, prazo_comp, local_apresentacao, descricao_not,
      local_lavratura, responsavel_lavratura, responsavel_matricula, militares, grupamentos,
      raw, importado_por, importado_em, updated_at
    ) values (
      v_key, nullif(btrim(r->>'num_ato_fisc'),''), nullif(btrim(r->>'numero_reds'),''),
      nullif(btrim(r->>'fiscalizado'),''), nullif(btrim(r->>'doc_fiscalizado'),''),
      nullif(btrim(r->>'municipio'),''), nullif(r->>'data_notificacao','')::date,
      nullif(r->>'prazo_reg','')::date, nullif(r->>'prazo_comp','')::date,
      nullif(btrim(r->>'local_apresentacao'),''), nullif(btrim(r->>'descricao_not'),''),
      nullif(btrim(r->>'local_lavratura'),''), nullif(btrim(r->>'responsavel_lavratura'),''),
      nullif(regexp_replace(coalesce(r->>'responsavel_matricula',''),'\D','','g'),''),
      coalesce(r->'militares','[]'::jsonb),
      coalesce((select array_agg(e) from jsonb_array_elements_text(coalesce(r->'grupamentos','[]'::jsonb)) e),'{}'),
      coalesce(r->'raw','{}'::jsonb), v_me.matricula, now(), now()
    )
    on conflict (num_notificacao) do update set
      num_ato_fisc=excluded.num_ato_fisc,
      numero_reds=coalesce(excluded.numero_reds, public.gaia_notificacoes.numero_reds),
      fiscalizado=excluded.fiscalizado, doc_fiscalizado=excluded.doc_fiscalizado,
      municipio=excluded.municipio, data_notificacao=excluded.data_notificacao,
      prazo_reg=excluded.prazo_reg, prazo_comp=excluded.prazo_comp,
      local_apresentacao=excluded.local_apresentacao, descricao_not=excluded.descricao_not,
      local_lavratura=excluded.local_lavratura, responsavel_lavratura=excluded.responsavel_lavratura,
      responsavel_matricula=coalesce(excluded.responsavel_matricula, public.gaia_notificacoes.responsavel_matricula),
      militares=excluded.militares, grupamentos=excluded.grupamentos,
      raw=excluded.raw, updated_at=now();

    if coalesce(v_ex,false) then v_upd:=v_upd+1; else v_ins:=v_ins+1; end if;
    v_ex:=null;
  end loop;
  return jsonb_build_object('ok',true,'inseridos',v_ins,'atualizados',v_upd,'total',v_ins+v_upd);
end $$;
grant execute on function public.gaia_notif_importar(uuid, jsonb) to anon;

-- ── LISTAR (tela SRAI + base p/ Meu Dia/Agenda) ──────────────────────────
create or replace function public.srai_notif_listar(p_token uuid, p_filtros jsonb default '{}'::jsonb)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_me record; v_rows jsonb; v_tot int:=0; v_pend int:=0; v_comp int:=0; v_venc int:=0;
  v_grup text := nullif(p_filtros->>'grupamento','');
  v_ano  int  := nullif(p_filtros->>'ano','')::int;
  v_mes  int  := nullif(p_filtros->>'mes','')::int;
  v_busca text := nullif(btrim(p_filtros->>'busca'),'');
  v_status text := nullif(p_filtros->>'status','');   -- pendente | comprovado | vencido
  v_so_minhas boolean := coalesce((p_filtros->>'so_minhas')::boolean, false);
  v_gestor boolean; v_mat text; v_ve_tudo boolean;
  v_grup_tem_gp boolean := (coalesce(v_grup,'') ~* '(\d+)\s*º?\s*GP');
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  perform set_config('statement_timeout', '55000', true);
  v_gestor := public._srai_pode(v_me.nivel_acesso, v_me.funcao);
  v_mat    := nullif(regexp_replace(coalesce(v_me.matricula,''),'\D','','g'),'');
  v_ve_tudo := v_gestor;

  with base as (
    select n.num_notificacao, n.num_notificacao as id, n.num_ato_fisc, n.numero_reds,
           n.fiscalizado, n.doc_fiscalizado, n.municipio, n.data_notificacao,
           n.prazo_reg, n.prazo_comp, n.local_apresentacao, n.descricao_not,
           n.local_lavratura, n.responsavel_lavratura, n.responsavel_matricula,
           n.militares, n.grupamentos,
           coalesce(
             ( select v.grupamento_completo from public.vw_municipio_grupamento v
                where public.mc_muni_norm(v.municipio_upper) = public.mc_muni_canon(n.municipio) limit 1 ),
             (n.grupamentos)[1]
           ) as grupamento,
           d.comprovado, d.data_comprovacao, d.comprovado_por_nome, d.anexos, d.obs,
           d.virou_ai, d.num_ai_gerado, d.atualizado_por_nome, d.atualizado_em,
           ( v_mat is not null and
             ( n.responsavel_matricula = v_mat
               or n.militares @> jsonb_build_array(jsonb_build_object('matricula', v_me.matricula)) ) ) as eh_minha,
           public._eh_do_grupamento(n.grupamentos, v_me.grupamento_id) as eh_equipe,
           case when coalesce(d.comprovado,false) then 'comprovado'
                when n.prazo_comp is not null and n.prazo_comp < current_date then 'vencido'
                else 'pendente' end as situacao
      from public.gaia_notificacoes n
      left join public.srai_notif_dados d on d.num_notificacao = n.num_notificacao
     where (v_ano   is null or extract(year  from coalesce(n.prazo_comp, n.data_notificacao)) = v_ano)
       and (v_mes   is null or extract(month from coalesce(n.prazo_comp, n.data_notificacao)) = v_mes)
       and (v_busca is null or n.num_notificacao ilike '%'||v_busca||'%'
            or coalesce(n.numero_reds,'')   ilike '%'||v_busca||'%'
            or coalesce(n.num_ato_fisc,'')  ilike '%'||v_busca||'%'
            or coalesce(n.fiscalizado,'')   ilike '%'||v_busca||'%'
            or coalesce(n.responsavel_lavratura,'') ilike '%'||v_busca||'%'
            or coalesce(n.municipio,'')      ilike '%'||v_busca||'%')
  ),
  vis as (
    select * from base
     where (v_ve_tudo or eh_minha or eh_equipe)
       and (not v_so_minhas or eh_minha)
       and (v_grup is null
            or (case when v_grup_tem_gp
                     then public._eh_do_grupamento(array[grupamento], v_grup)
                     else public._eh_do_pelotao(array[grupamento], v_grup) end))
  )
  select
    coalesce(jsonb_agg(to_jsonb(t) order by (t.situacao='vencido') desc, t.prazo_comp asc nulls last, t.num_notificacao)
             filter (where v_status is null or t.situacao = v_status), '[]'::jsonb),
    count(*)::int,
    (count(*) filter (where t.situacao='pendente'))::int,
    (count(*) filter (where t.situacao='comprovado'))::int,
    (count(*) filter (where t.situacao='vencido'))::int
  into v_rows, v_tot, v_pend, v_comp, v_venc
  from vis t;

  return jsonb_build_object('ok', true, 'gestor', v_gestor, 've_tudo', v_ve_tudo, 'rows', v_rows,
    'kpis', jsonb_build_object('total', v_tot, 'pendentes', v_pend, 'comprovados', v_comp, 'vencidos', v_venc));
end $$;
grant execute on function public.srai_notif_listar(uuid, jsonb) to anon;

-- ── COMPROVAR (qualquer militar no local registra + anexa) ───────────────
create or replace function public.srai_notif_comprovar(p_token uuid, p_num_notificacao text, p_dados jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_me record; v_key text;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  v_key := nullif(btrim(p_num_notificacao),'');
  if v_key is null then raise exception 'Nº da notificação ausente.'; end if;
  if not exists (select 1 from public.gaia_notificacoes where num_notificacao = v_key) then
    raise exception 'Notificação não encontrada no GAIA.'; end if;

  insert into public.srai_notif_dados (
    num_notificacao, comprovado, data_comprovacao, comprovado_por_matricula, comprovado_por_nome,
    anexos, obs, virou_ai, num_ai_gerado, atualizado_por_matricula, atualizado_por_nome,
    atualizado_em, updated_at
  ) values (
    v_key,
    coalesce((p_dados->>'comprovado')::boolean, false),
    nullif(p_dados->>'data_comprovacao','')::date,
    case when coalesce((p_dados->>'comprovado')::boolean,false) then v_me.matricula else null end,
    case when coalesce((p_dados->>'comprovado')::boolean,false) then coalesce(v_me.nome_guerra, v_me.nome_completo) else null end,
    coalesce(p_dados->'anexos','[]'::jsonb),
    nullif(p_dados->>'obs',''),
    coalesce((p_dados->>'virou_ai')::boolean, false),
    nullif(btrim(p_dados->>'num_ai_gerado'),''),
    v_me.matricula, coalesce(v_me.nome_guerra, v_me.nome_completo), now(), now()
  )
  on conflict (num_notificacao) do update set
    comprovado=coalesce((p_dados->>'comprovado')::boolean, public.srai_notif_dados.comprovado),
    data_comprovacao=coalesce(nullif(p_dados->>'data_comprovacao','')::date, public.srai_notif_dados.data_comprovacao),
    comprovado_por_matricula=case when coalesce((p_dados->>'comprovado')::boolean,false)
      then coalesce(public.srai_notif_dados.comprovado_por_matricula, v_me.matricula) else public.srai_notif_dados.comprovado_por_matricula end,
    comprovado_por_nome=case when coalesce((p_dados->>'comprovado')::boolean,false)
      then coalesce(public.srai_notif_dados.comprovado_por_nome, coalesce(v_me.nome_guerra, v_me.nome_completo)) else public.srai_notif_dados.comprovado_por_nome end,
    anexos=case when p_dados ? 'anexos' then coalesce(p_dados->'anexos','[]'::jsonb) else public.srai_notif_dados.anexos end,
    obs=case when p_dados ? 'obs' then nullif(p_dados->>'obs','') else public.srai_notif_dados.obs end,
    virou_ai=coalesce((p_dados->>'virou_ai')::boolean, public.srai_notif_dados.virou_ai),
    num_ai_gerado=coalesce(nullif(btrim(p_dados->>'num_ai_gerado'),''), public.srai_notif_dados.num_ai_gerado),
    atualizado_por_matricula=v_me.matricula,
    atualizado_por_nome=coalesce(v_me.nome_guerra, v_me.nome_completo),
    atualizado_em=now(), updated_at=now();

  return jsonb_build_object('ok', true);
end $$;
grant execute on function public.srai_notif_comprovar(uuid, text, jsonb) to anon;

notify pgrst, 'reload schema';
