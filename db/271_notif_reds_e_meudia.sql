-- ════════════════════════════════════════════════════════════════════════
-- 271_notif_reds_e_meudia.sql — Auto de Notificação: REDS por ato + Meu Dia
--
--   1) REDS: o número do REDS NÃO vem na aba "Auto de notificação" — está na
--      aba "Anexo" (NUMERACAO_DOCUMENTO), já importada para gaia_fiscalizacoes
--      e gaia_atos por NUM_ATO_FISC. Então srai_notif_listar passa a CRUZAR por
--      num_ato_fisc e usar o REDS de lá (sem precisar reimportar nada).
--
--   2) MEU DIA: srai_notif_avisos_get — avisa o militar RESPONSÁVEL (ou da
--      equipe do ato) das notificações pendentes, A PARTIR DE 5 DIAS ANTES do
--      prazo de regularização (os 30 dias) e enquanto não comprovadas. Vencidas
--      (passou o prazo de comprovação) ficam destacadas (→ lavrar AI).
--
--   Etapa C (parte 1). A integração visual com a Minha Agenda vem a seguir.
--   Recria srai_notif_listar (base db/268). Idempotente.
-- ════════════════════════════════════════════════════════════════════════

-- ── LISTAR (agora com REDS cruzado por num_ato_fisc) ─────────────────────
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

-- ── MEU DIA: avisos de notificação para o responsável/equipe ─────────────
--   Mostra notificações NÃO comprovadas em que o militar é o responsável pela
--   lavratura OU está na equipe do ato, começando 5 dias antes do prazo de
--   regularização (prazo_reg − 5) e seguindo enquanto não comprovado. Some
--   quando comprovado.
create or replace function public.srai_notif_avisos_get(p_token uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_me record; v_mat text; v_total int:=0; v_venc int:=0; v_teasers jsonb:='[]'::jsonb;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then return jsonb_build_object('tem', false); end if;
  v_mat := nullif(regexp_replace(coalesce(v_me.matricula,''),'\D','','g'),'');
  if v_mat is null then return jsonb_build_object('tem', false); end if;

  with mine as (
    select n.num_notificacao, n.num_ato_fisc, n.municipio, n.descricao_not,
           n.prazo_reg, n.prazo_comp, n.local_apresentacao,
           (n.prazo_comp is not null and n.prazo_comp < current_date) as vencido
      from public.gaia_notificacoes n
      left join public.srai_notif_dados d on d.num_notificacao = n.num_notificacao
     where coalesce(d.comprovado,false) = false
       and ( n.responsavel_matricula = v_mat
             or n.militares @> jsonb_build_array(jsonb_build_object('matricula', v_me.matricula)) )
       and n.prazo_reg is not null
       and current_date >= n.prazo_reg - 5
  )
  select count(*)::int, count(*) filter (where vencido)::int,
         coalesce(jsonb_agg(jsonb_build_object(
           'num_notificacao', num_notificacao, 'num_ato_fisc', num_ato_fisc,
           'municipio', municipio, 'descricao', descricao_not,
           'local_apresentacao', local_apresentacao,
           'prazo_comp', prazo_comp, 'vencido', vencido
         ) order by prazo_comp asc) filter (where rn <= 5), '[]'::jsonb)
    into v_total, v_venc, v_teasers
  from (select m.*, row_number() over (order by m.prazo_comp asc) rn from mine m) q;

  if v_total = 0 then return jsonb_build_object('tem', false); end if;
  return jsonb_build_object('tem', true, 'total', v_total, 'vencidos', v_venc, 'teasers', v_teasers);
end $$;
grant execute on function public.srai_notif_avisos_get(uuid) to anon;

notify pgrst, 'reload schema';
