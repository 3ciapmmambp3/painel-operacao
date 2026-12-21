-- ════════════════════════════════════════════════════════════════════════
-- 306_srai_eh_pelotao_apoio_por_municipio.sql
--   FIX (bug): autos de APOIO (apoio_externo) não apareciam para o Aux de
--   Pelotão da ÁREA, mesmo o servidor os incluindo na visão.
--
--   CAUSA: o flag por linha `eh_pelotao` era calculado SÓ pelo grupamento do
--   MILITAR (g.grupamentos). Num auto de apoio o militar é de outra Cia
--   (ex.: 4ª Cia / 3º Pel), então `eh_pelotao=false`. O front (srai.html)
--   filtra os chips "Minhas + pelotão" / "Do pelotão" por esse flag → escondia
--   o auto, embora a visão do servidor já o incluísse (regra de apoio).
--
--   CORREÇÃO: `eh_pelotao` passa a ser TRUE também quando o auto é de apoio e o
--   MUNICÍPIO é do pelotão do militar (mesma regra `_eh_do_pelotao` já usada na
--   visão, aplicada ao grupamento do município via vw_municipio_grupamento).
--   Ex.: Teófilo Otoni (4º Pel) → Aux do 4º Pel vê o auto lavrado por militar
--   de outra Cia naquele município.
--
--   Só o cálculo do `eh_pelotao` muda; todo o resto é idêntico à db/275.
--   Idempotente. Substitui o srai_ai_listar da db/275.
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
           g.data_abertura, g.data_ai,
           coalesce(g.data_ai, g.data_abertura) as data_relatorio,
           g.fiscalizado, g.doc_fiscalizado, g.situacao_fiscalizacao, g.descricao_infracao,
           g.valor_multa_simples_ufemg, g.valor_multa_diaria_ufemg, g.valor_advertencia_ufemg,
           g.bem_apreendido, g.agenda, g.bioma, g.tipo_demanda, g.nome_operacao, g.codigo_ai,
           coalesce(g.apoio_externo,false) as apoio_externo, g.unidade_responsavel,
           case when nullif(btrim(g.bem_apreendido),'') is not null then 'Sim' else 'Não' end as bens_apreendidos,
           g.bem_apreendido as bens_descricao,
           g.militares, g.grupamentos,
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
           -- eh_pelotao: lotação do militar (pelotão do viewer) OU — para autos de
           -- APOIO — o MUNICÍPIO do auto ser do pelotão do viewer (área).
           ( ( v_pel_scope and public._eh_do_pelotao(g.grupamentos, v_me.grupamento_id) )
             or ( coalesce(g.apoio_externo,false)
                  and public._eh_do_pelotao(
                        array[ coalesce(
                          ( select v2.grupamento_completo
                              from public.vw_municipio_grupamento v2
                             where public.mc_muni_norm(v2.municipio_upper) = public.mc_muni_canon(g.municipio)
                             limit 1 ),
                          (g.grupamentos)[1] ) ],
                        v_me.grupamento_id) ) ) as eh_pelotao,
           case when coalesce(d.data_cientificacao, nullif(g.raw->>'data_cientificacao','')::date) is not null
                then 'concluido' else 'pendente' end as status
      from public.gaia_atos g
      left join public.srai_auto_dados d on d.num_ai = g.num_ai
      left join rel r on r.k = nullif(regexp_replace(coalesce(g.num_ai,''),'\D','','g'),'')
     where (v_ano   is null or extract(year  from coalesce(g.data_ai, g.data_abertura)) = v_ano)
       and (v_mes   is null or extract(month from coalesce(g.data_ai, g.data_abertura)) = v_mes)
       and (v_busca is null or g.num_ai ilike '%'||v_busca||'%'
            or coalesce(g.numero_reds,'') ilike '%'||v_busca||'%'
            or coalesce(g.num_ato_fisc,'') ilike '%'||v_busca||'%'
            or coalesce(g.fiscalizado,'') ilike '%'||v_busca||'%'
            or coalesce(g.doc_fiscalizado,'') ilike '%'||v_busca||'%'
            or g.militares::text ilike '%'||v_busca||'%')
  ),
  vis as (
    select * from base
     where (v_ve_tudo or eh_minha or eh_equipe or eh_pelotao
            or (apoio_externo and public._eh_do_pelotao(array[grupamento], v_me.grupamento_id)))
       and (v_grup is null
            or (case when v_grup_tem_gp
                     then public._eh_do_grupamento(array[grupamento], v_grup)
                     else public._eh_do_pelotao(array[grupamento], v_grup)
                end))
  )
  select
    coalesce(jsonb_agg(to_jsonb(t) order by t.data_relatorio desc nulls last, t.num_ai)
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
