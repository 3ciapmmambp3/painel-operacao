-- ════════════════════════════════════════════════════════════════════════
-- 259_srai_grupamento_por_area_municipio.sql
--   AJUSTE: a coluna GRUPAMENTO do Controle (e o filtro de grupamento) deve
--   mostrar o grupamento da ÁREA ONDE O AUTO FOI LAVRADO (pelo município de
--   fiscalização), NÃO a lotação dos militares.
--
--   Motivo: militares em APOIO a outro grupamento lavram autos na área do
--   grupamento apoiado. Ex.: militares lotados no "1 GP / 4 PEL" lavraram um
--   auto na área do "4 GP / 4 PEL" → a coluna deve mostrar 4 GP / 4 PEL.
--
--   Como: resolve o grupamento pelo município (g.municipio) via
--     public.vw_municipio_grupamento (mesma fonte das demandas/MC),
--     normalizando a grafia com mc_muni_norm / mc_muni_canon (db/165).
--     Fallback: se o município não mapear, usa a lotação (g.grupamentos)[1]
--     como antes (nunca fica vazio).
--
--   • Coluna/export/gaveta: campo 'grupamento' passa a ser o da ÁREA.
--   • FILTRO de grupamento (v_grup): casa pelo grupamento EXIBIDO (área),
--     por número de GP/PEL (igual db/258) — "o que você vê é o que filtra".
--   • ESCOPO (eh_minha/eh_equipe/eh_pelotao): INALTERADO — continua pela
--     matrícula e pela LOTAÇÃO dos militares (quem lavrou continua vendo o
--     seu auto, mesmo em apoio).
--   • SRAI (_srai_do_ato): inalterado — já resolve o Pelotão por
--     grupamento→município; o Pelotão da área e o da lotação coincidem no
--     apoio dentro do mesmo Pelotão.
--
--   Idempotente. Substitui o srai_ai_listar da db/258.
--   Depende de: db/00 (vw_municipio_grupamento), db/165 (mc_muni_norm/canon),
--               db/255 (_eh_do_grupamento), db/256 (_eh_do_pelotao).
-- ════════════════════════════════════════════════════════════════════════

create or replace function public.srai_ai_listar(p_token uuid, p_filtros jsonb default '{}'::jsonb)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_me record; v_rows jsonb; v_tot int:=0; v_conc int:=0; v_pend int:=0;
  v_grup text := nullif(p_filtros->>'grupamento','');
  v_ano  int  := nullif(p_filtros->>'ano','')::int;
  v_mes  int  := nullif(p_filtros->>'mes','')::int;
  v_busca text := nullif(btrim(p_filtros->>'busca'),'');
  v_status text := nullif(p_filtros->>'status','');
  v_gestor boolean; v_mat text; v_pel_scope boolean; v_cmt_pel boolean; v_ve_tudo boolean;
  v_grup_tem_gp boolean := (coalesce(v_grup,'') ~* '(\d+)\s*º?\s*GP');
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  perform set_config('statement_timeout', '55000', true);
  v_gestor := public._srai_pode(v_me.nivel_acesso, v_me.funcao);
  v_mat    := nullif(btrim(coalesce(v_me.matricula,'')),'');
  v_cmt_pel := ( coalesce(v_me.funcao,'') ~* '(cmt|comandante)'
                 and coalesce(v_me.funcao,'') ~* 'pel' );
  v_pel_scope := ( lower(coalesce(v_me.nivel_acesso,'')) = 'admin_pelotao' and not v_cmt_pel );
  v_ve_tudo := ( v_gestor or v_cmt_pel );

  with rel as (
    select distinct on (k) k, comandante, origem_militar, data_relatorio
      from (
        select nullif(regexp_replace(coalesce(numero_auto,''),'\D','','g'),'') as k,
               comandante, origem_militar, data_relatorio
          from public.srai_autos
      ) z
     where k is not null
     order by k, data_relatorio desc nulls last
  ),
  base as (
    select g.num_ai, g.num_ai as id, g.num_ai as numero_auto,
           coalesce(g.numero_reds, '') as numero_reds,
           g.num_ato_fisc, g.num_ato_fisc as numero_ato, g.municipio,
           g.data_abertura, g.data_abertura as data_relatorio,
           g.fiscalizado, g.doc_fiscalizado, g.situacao_fiscalizacao, g.descricao_infracao,
           g.valor_multa_simples_ufemg, g.valor_multa_diaria_ufemg, g.valor_advertencia_ufemg,
           g.bem_apreendido, g.agenda, g.bioma, g.tipo_demanda, g.nome_operacao, g.codigo_ai,
           case when nullif(btrim(g.bem_apreendido),'') is not null then 'Sim' else 'Não' end as bens_apreendidos,
           g.bem_apreendido as bens_descricao,
           g.militares, g.grupamentos,
           -- GRUPAMENTO EXIBIDO = área do município (onde o auto foi lavrado);
           -- fallback p/ a lotação do 1º militar quando o município não mapear.
           coalesce(
             ( select v.grupamento_completo
                 from public.vw_municipio_grupamento v
                where public.mc_muni_norm(v.municipio_upper) = public.mc_muni_canon(g.municipio)
                limit 1 ),
             (g.grupamentos)[1]
           ) as grupamento,
           public._srai_do_ato(g.grupamentos, g.municipio) as srai,
           coalesce(d.tipo_cientificacao, g.raw->>'tipo_cientificacao') as tipo_cientificacao,
           coalesce(d.codigo_postagem, nullif(g.raw->>'codigo_postagem','')) as codigo_postagem,
           coalesce(d.data_postagem, nullif(g.raw->>'data_postagem','')::date) as data_postagem,
           coalesce(d.data_cientificacao, nullif(g.raw->>'data_cientificacao','')::date) as data_cientificacao,
           g.raw->>'status_cientificacao' as status_cientificacao_gaia,
           d.data_envio_mp, d.situacao, d.penalidade_advertencia, d.obs, d.anexo_link, d.anexo_nome,
           d.preenchido_por_nome, d.preenchido_em, d.notificado_em,
           r.comandante, r.origem_militar, r.data_relatorio as data_relatorio_rel,
           ( v_mat is not null and g.militares @> jsonb_build_array(jsonb_build_object('matricula', v_mat)) ) as eh_minha,
           public._eh_do_grupamento(g.grupamentos, v_me.grupamento_id) as eh_equipe,
           ( v_pel_scope and public._eh_do_pelotao(g.grupamentos, v_me.grupamento_id) ) as eh_pelotao,
           case when coalesce(d.data_cientificacao, nullif(g.raw->>'data_cientificacao','')::date) is not null
                then 'concluido' else 'pendente' end as status
      from public.gaia_atos g
      left join public.srai_auto_dados d on d.num_ai = g.num_ai
      left join rel r on r.k = nullif(regexp_replace(coalesce(g.num_ai,''),'\D','','g'),'')
     where (v_ano   is null or extract(year  from g.data_abertura) = v_ano)
       and (v_mes   is null or extract(month from g.data_abertura) = v_mes)
       and (v_busca is null or g.num_ai ilike '%'||v_busca||'%'
            or coalesce(g.numero_reds,'') ilike '%'||v_busca||'%'
            or coalesce(g.num_ato_fisc,'') ilike '%'||v_busca||'%'
            or coalesce(g.fiscalizado,'') ilike '%'||v_busca||'%'
            or coalesce(g.doc_fiscalizado,'') ilike '%'||v_busca||'%'
            or g.militares::text ilike '%'||v_busca||'%')
  ),
  vis as (
    select * from base
     where (v_ve_tudo or eh_minha or eh_equipe or eh_pelotao)
       -- FILTRO de grupamento casa pelo grupamento EXIBIDO (área), por número.
       and (v_grup is null
            or (case when v_grup_tem_gp
                     then public._eh_do_grupamento(array[grupamento], v_grup)   -- GP+PEL
                     else public._eh_do_pelotao(array[grupamento], v_grup)      -- só PEL
                end))
  )
  select
    coalesce(jsonb_agg(to_jsonb(t) order by t.data_abertura desc nulls last, t.num_ai)
             filter (where v_status is null or t.status = v_status), '[]'::jsonb),
    count(*)::int,
    (count(*) filter (where t.status =  'concluido'))::int,
    (count(*) filter (where t.status <> 'concluido'))::int
  into v_rows, v_tot, v_conc, v_pend
  from vis t;

  return jsonb_build_object('ok', true, 'gestor', v_gestor, 've_tudo', v_ve_tudo, 'rows', v_rows,
    'kpis', jsonb_build_object('total', v_tot, 'concluidos', v_conc, 'pendentes', v_pend));
end $$;
grant execute on function public.srai_ai_listar(uuid, jsonb) to anon;

notify pgrst, 'reload schema';
