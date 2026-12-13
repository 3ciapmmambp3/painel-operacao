-- ════════════════════════════════════════════════════════════════════════
-- 274_notif_comprovado_em.sql — Auto de Notificação: carimbo de quem recebeu
--
--   Quando a documentação é apresentada, qualquer militar no LOCAL de
--   apresentação registra. Para o acompanhamento (lavrador/SRAI) é importante
--   saber QUEM recebeu/registrou e QUANDO (data e hora exata do lançamento).
--
--   O schema já guardava comprovado_por_matricula/nome. Falta a HORA do
--   lançamento da comprovação (atualizado_em muda a cada edição e não serve).
--   Este arquivo adiciona srai_notif_dados.comprovado_em (timestamptz), grava
--   no srai_notif_comprovar (fixado no 1º registro da comprovação) e devolve
--   no srai_notif_listar.
--
--   Recria srai_notif_comprovar (base db/268) e srai_notif_listar (base db/271,
--   preservando o cruzamento do REDS por num_ato_fisc). Idempotente.
-- ════════════════════════════════════════════════════════════════════════

alter table public.srai_notif_dados add column if not exists comprovado_em timestamptz;

-- ── COMPROVAR (+ comprovado_em) ──────────────────────────────────────────
create or replace function public.srai_notif_comprovar(p_token uuid, p_num_notificacao text, p_dados jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_me record; v_key text; v_comp boolean;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  v_key := nullif(btrim(p_num_notificacao),'');
  if v_key is null then raise exception 'Nº da notificação ausente.'; end if;
  if not exists (select 1 from public.gaia_notificacoes where num_notificacao = v_key) then
    raise exception 'Notificação não encontrada no GAIA.'; end if;
  v_comp := coalesce((p_dados->>'comprovado')::boolean, false);

  insert into public.srai_notif_dados (
    num_notificacao, comprovado, data_comprovacao, comprovado_por_matricula, comprovado_por_nome,
    comprovado_em, anexos, obs, virou_ai, num_ai_gerado, atualizado_por_matricula, atualizado_por_nome,
    atualizado_em, updated_at
  ) values (
    v_key,
    v_comp,
    nullif(p_dados->>'data_comprovacao','')::date,
    case when v_comp then v_me.matricula else null end,
    case when v_comp then coalesce(v_me.nome_guerra, v_me.nome_completo) else null end,
    case when v_comp then now() else null end,
    coalesce(p_dados->'anexos','[]'::jsonb),
    nullif(p_dados->>'obs',''),
    coalesce((p_dados->>'virou_ai')::boolean, false),
    nullif(btrim(p_dados->>'num_ai_gerado'),''),
    v_me.matricula, coalesce(v_me.nome_guerra, v_me.nome_completo), now(), now()
  )
  on conflict (num_notificacao) do update set
    comprovado=coalesce((p_dados->>'comprovado')::boolean, public.srai_notif_dados.comprovado),
    data_comprovacao=coalesce(nullif(p_dados->>'data_comprovacao','')::date, public.srai_notif_dados.data_comprovacao),
    comprovado_por_matricula=case when v_comp
      then coalesce(public.srai_notif_dados.comprovado_por_matricula, v_me.matricula) else public.srai_notif_dados.comprovado_por_matricula end,
    comprovado_por_nome=case when v_comp
      then coalesce(public.srai_notif_dados.comprovado_por_nome, coalesce(v_me.nome_guerra, v_me.nome_completo)) else public.srai_notif_dados.comprovado_por_nome end,
    comprovado_em=case when v_comp
      then coalesce(public.srai_notif_dados.comprovado_em, now()) else public.srai_notif_dados.comprovado_em end,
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

-- ── LISTAR (base db/271 + comprovado_em) ─────────────────────────────────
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
    select n.num_notificacao, n.num_notificacao as id, n.num_ato_fisc,
           -- REDS: próprio → gaia_fiscalizacoes → gaia_atos (cruzando por NUM_ATO_FISC)
           coalesce(nullif(n.numero_reds,''), nullif(f.numero_reds,''), ga.numero_reds) as numero_reds,
           n.fiscalizado, n.doc_fiscalizado, n.municipio, n.data_notificacao,
           n.prazo_reg, n.prazo_comp, n.local_apresentacao, n.descricao_not,
           n.local_lavratura, n.responsavel_lavratura, n.responsavel_matricula,
           n.militares, n.grupamentos,
           coalesce(
             ( select v.grupamento_completo from public.vw_municipio_grupamento v
                where public.mc_muni_norm(v.municipio_upper) = public.mc_muni_canon(n.municipio) limit 1 ),
             (n.grupamentos)[1]
           ) as grupamento,
           d.comprovado, d.data_comprovacao, d.comprovado_por_nome, d.comprovado_em, d.anexos, d.obs,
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
      left join public.gaia_fiscalizacoes f on f.num_ato_fisc = n.num_ato_fisc
      left join lateral (
                 select g.numero_reds from public.gaia_atos g
                  where g.num_ato_fisc = n.num_ato_fisc and nullif(g.numero_reds,'') is not null
                  limit 1 ) ga on true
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

notify pgrst, 'reload schema';
