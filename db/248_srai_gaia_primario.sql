-- ════════════════════════════════════════════════════════════════════════
-- 248_srai_gaia_primario.sql — SRAI com o GAIA como fonte principal
--
-- A lista de autos de infração passa a nascer de gaia_atos (todos os autos
-- oficiais da 3ª Cia). O preenchimento do SRAI (código/datas de postagem e
-- cientificação, situação do processo, penalidade, obs, anexo) vai para uma
-- tabela nova POR num_ai (srai_auto_dados), persistindo mesmo sem relatório.
-- O relatório de serviço (srai_autos) entra só como complemento (comandante,
-- data do relatório), casado por nº do auto.
--
-- Escopo: gestor (SRAI/Cmt/Admin) vê todos; demais só os seus (matrícula em
-- gaia_atos.militares) ou da equipe (GP em gaia_atos.grupamentos).
-- Depende de: 04, 232 (_srai_pode), 242/247 (gaia_atos). Idempotente.
-- ════════════════════════════════════════════════════════════════════════

create table if not exists public.srai_auto_dados (
  num_ai                  text primary key,
  tipo_cientificacao      text,
  codigo_postagem         text,
  data_postagem           date,
  data_cientificacao      date,
  data_envio_mp           date,
  situacao                text,          -- situação do processo (Aguardando Cient., PECMA, …)
  penalidade_advertencia  text,
  obs                     text,
  anexo_link              text,
  anexo_nome              text,
  preenchido_por_matricula text,
  preenchido_por_nome     text,
  preenchido_em           timestamptz,
  notificado_em           timestamptz,
  updated_at              timestamptz not null default now()
);
alter table public.srai_auto_dados enable row level security;
drop policy if exists sad_sel on public.srai_auto_dados;
create policy sad_sel on public.srai_auto_dados for select using (true);

-- ── RPC: listar (GAIA primário + relatório + preenchimento) ──
create or replace function public.srai_ai_listar(p_token uuid, p_filtros jsonb default '{}'::jsonb)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_me record; v_rows jsonb; v_tot int:=0; v_conc int:=0; v_pend int:=0;
  v_grup text := nullif(p_filtros->>'grupamento','');
  v_ano  int  := nullif(p_filtros->>'ano','')::int;
  v_mes  int  := nullif(p_filtros->>'mes','')::int;
  v_busca text := nullif(btrim(p_filtros->>'busca'),'');
  v_status text := nullif(p_filtros->>'status','');
  v_gestor boolean; v_mat text; v_meu_gp int;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  v_gestor := public._srai_pode(v_me.nivel_acesso, v_me.funcao);
  v_mat    := nullif(btrim(coalesce(v_me.matricula,'')),'');
  v_meu_gp := (regexp_match(coalesce(v_me.grupamento_id,''), '(\d+)\D*GP', 'i'))[1]::int;

  with base as (
    select g.num_ai, g.num_ai as id, g.num_ai as numero_auto,
           coalesce(g.numero_reds, rel.numero_reds) as numero_reds,
           g.num_ato_fisc, g.num_ato_fisc as numero_ato, g.municipio,
           g.data_abertura, g.data_abertura as data_relatorio,
           g.fiscalizado, g.doc_fiscalizado, g.situacao_fiscalizacao, g.descricao_infracao,
           g.valor_multa_simples_ufemg, g.valor_multa_diaria_ufemg, g.valor_advertencia_ufemg,
           g.bem_apreendido, g.agenda, g.bioma, g.tipo_demanda, g.nome_operacao, g.codigo_ai,
           case when nullif(btrim(g.bem_apreendido),'') is not null then 'Sim' else 'Não' end as bens_apreendidos,
           g.bem_apreendido as bens_descricao,
           g.militares, g.grupamentos, (g.grupamentos)[1] as grupamento,
           d.tipo_cientificacao, d.codigo_postagem, d.data_postagem, d.data_cientificacao,
           d.data_envio_mp, d.situacao, d.penalidade_advertencia, d.obs, d.anexo_link, d.anexo_nome,
           d.preenchido_por_nome, d.preenchido_em, d.notificado_em,
           rel.comandante, rel.origem_militar, rel.data_relatorio as data_relatorio_rel,
           ( v_mat is not null and g.militares @> jsonb_build_array(jsonb_build_object('matricula', v_mat)) ) as eh_minha,
           ( v_meu_gp is not null and exists (
               select 1 from unnest(g.grupamentos) gg
                where (regexp_match(gg, '(\d+)\D*GP', 'i'))[1]::int = v_meu_gp ) ) as eh_equipe,
           case when d.data_postagem is not null and d.data_cientificacao is not null
                then 'concluido' else 'pendente' end as status
      from public.gaia_atos g
      left join public.srai_auto_dados d on d.num_ai = g.num_ai
      left join lateral (
          select s.comandante, s.origem_militar, s.data_relatorio, s.numero_reds
            from public.srai_autos s
           where nullif(regexp_replace(coalesce(s.numero_auto,''),'\D','','g'),'')
               = nullif(regexp_replace(coalesce(g.num_ai,''),'\D','','g'),'')
           order by s.data_relatorio desc nulls last limit 1 ) rel on true
     where (v_grup  is null or exists (select 1 from unnest(g.grupamentos) gg where gg ilike '%'||v_grup||'%'))
       and (v_ano   is null or extract(year  from g.data_abertura) = v_ano)
       and (v_mes   is null or extract(month from g.data_abertura) = v_mes)
       and (v_busca is null or g.num_ai ilike '%'||v_busca||'%'
            or coalesce(g.numero_reds,'') ilike '%'||v_busca||'%'
            or coalesce(g.num_ato_fisc,'') ilike '%'||v_busca||'%'
            or coalesce(g.fiscalizado,'') ilike '%'||v_busca||'%'
            or g.militares::text ilike '%'||v_busca||'%')
  ),
  vis as ( select * from base where v_gestor or eh_minha or eh_equipe )
  select
    coalesce(jsonb_agg(to_jsonb(t) order by t.data_abertura desc nulls last, t.num_ai)
             filter (where v_status is null or t.status = v_status), '[]'::jsonb),
    count(*)::int,
    (count(*) filter (where t.status =  'concluido'))::int,
    (count(*) filter (where t.status <> 'concluido'))::int
  into v_rows, v_tot, v_conc, v_pend
  from vis t;

  return jsonb_build_object('ok', true, 'gestor', v_gestor, 'rows', v_rows,
    'kpis', jsonb_build_object('total', v_tot, 'concluidos', v_conc, 'pendentes', v_pend));
end $$;

grant execute on function public.srai_ai_listar(uuid, jsonb) to anon;

-- ── RPC: salvar o preenchimento do SRAI por num_ai (gate _srai_pode) ──
create or replace function public.srai_ai_salvar(p_token uuid, p_num_ai text, p_dados jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_me record; v_key text;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  if not public._srai_pode(v_me.nivel_acesso, v_me.funcao) then
    raise exception 'Sem permissão (seção SRAI).'; end if;
  v_key := nullif(btrim(p_num_ai),'');
  if v_key is null then raise exception 'Nº do auto ausente.'; end if;
  if not exists (select 1 from public.gaia_atos where num_ai = v_key) then
    raise exception 'Auto não encontrado no GAIA.'; end if;

  insert into public.srai_auto_dados (
    num_ai, tipo_cientificacao, codigo_postagem, data_postagem, data_cientificacao,
    data_envio_mp, situacao, penalidade_advertencia, obs, anexo_link, anexo_nome,
    preenchido_por_matricula, preenchido_por_nome, preenchido_em, updated_at
  ) values (
    v_key, nullif(p_dados->>'tipo_cientificacao',''), nullif(p_dados->>'codigo_postagem',''),
    nullif(p_dados->>'data_postagem','')::date, nullif(p_dados->>'data_cientificacao','')::date,
    nullif(p_dados->>'data_envio_mp','')::date, nullif(p_dados->>'situacao',''),
    nullif(p_dados->>'penalidade_advertencia',''), nullif(p_dados->>'obs',''),
    nullif(p_dados->>'anexo_link',''), nullif(p_dados->>'anexo_nome',''),
    v_me.matricula, coalesce(v_me.nome_guerra, v_me.nome_completo), now(), now()
  )
  on conflict (num_ai) do update set
    tipo_cientificacao=excluded.tipo_cientificacao, codigo_postagem=excluded.codigo_postagem,
    data_postagem=excluded.data_postagem, data_cientificacao=excluded.data_cientificacao,
    data_envio_mp=excluded.data_envio_mp, situacao=excluded.situacao,
    penalidade_advertencia=excluded.penalidade_advertencia, obs=excluded.obs,
    anexo_link=coalesce(excluded.anexo_link, public.srai_auto_dados.anexo_link),
    anexo_nome=coalesce(excluded.anexo_nome, public.srai_auto_dados.anexo_nome),
    preenchido_por_matricula=excluded.preenchido_por_matricula,
    preenchido_por_nome=excluded.preenchido_por_nome, preenchido_em=now(), updated_at=now();

  return jsonb_build_object('ok', true);
end $$;

grant execute on function public.srai_ai_salvar(uuid, text, jsonb) to anon;

notify pgrst, 'reload schema';
