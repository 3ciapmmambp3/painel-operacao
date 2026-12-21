-- ════════════════════════════════════════════════════════════════════════
-- 303_gdo_indicadores_cia_af.sql
-- Acrescenta 2 indicadores de ACOMPANHAMENTO (sem meta) ao Painel GDO
-- (gdo_indicadores_v2 → gdo.html), completando a lista oficial de 10:
--
--   CIA = Crimes e Infrações Ambientais — nº de REDS distintos cuja natureza
--         (principal ou secundária) está na lista 'naturezas_ambientais'
--         (reusa o mesmo has_amb de PAC/VCA/CAM).
--   AF  = Arma de Fogo — nº de armas de fogo APREENDIDAS (itens de
--         gdo_materiais), excluindo munição/cartucho (critério 'af').
--
-- Resto IDÊNTICO ao db/295. Idempotente.
-- ════════════════════════════════════════════════════════════════════════

-- ── critério administrável do AF (só insere se faltar) ──
insert into public.gdo_criterios (chave, descricao, config) values
 ('af',
  'AF (Arma de Fogo) — nº de itens de arma de fogo APREENDIDOS, excluindo munição/cartucho/calibre',
  '{"situacao":"APREENDIDO","palavras":["ARMA DE FOGO","PISTOLA","REVOLVER","REVÓLVER","ESPINGARDA","CARABINA","FUZIL","GARRUCHA","RIFLE","SUBMETRALHADORA","METRALHADORA"],"excluir":["MUNICA","MUNIÇÃO","MUNICAO","CARTUCHO","CALIBRE","ESPOLETA","PROJETIL","PROJÉTIL","ESTOJO","POLVORA","PÓLVORA","SIMULACRO","AIRSOFT","PRESSAO","PRESSÃO","ARMA BRANCA"]}'::jsonb)
on conflict (chave) do nothing;

create or replace function public.gdo_indicadores_v2(
  p_token uuid, p_data_ini date, p_data_fim date)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_me record;
  v_amb text[]; v_mp text[]; v_td text[]; v_oaa_nat text[]; v_oaa_tipo text[]; v_oaa_orig text[];
  v_cam_cat text[]; v_cam_pat text[]; v_ipr_nat text[]; v_ipr_efic text[]; v_vrap_rf text[];
  v_pac_autor text; v_vca_sit text; v_oaa_sit text; v_cam_sit text;
  v_vrap_rec text; v_vrap_adsit text; v_vrap_admot text; v_vrap_rfind text;
  v_ipr_zona text; v_ipr_tempo numeric; v_ipr_mil numeric; v_ipr_vtr numeric; v_ipr_pess numeric; v_ipr_veic numeric;
  v_af_sit text; v_af_pal text[]; v_af_exc text[];
  v_cfg jsonb; v_di date; v_df date; v_ano int; v_linhas jsonb; v_metas jsonb; v_metas_gp jsonb;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  v_di := coalesce(p_data_ini, date_trunc('year', now())::date);
  v_df := coalesce(p_data_fim, now()::date);
  if v_df < v_di then v_df := v_di; end if;
  v_ano := extract(year from v_df)::int;

  v_amb      := array(select jsonb_array_elements_text(config->'codigos')  from gdo_criterios where chave='naturezas_ambientais');
  v_mp       := array(select jsonb_array_elements_text(config->'naturezas') from gdo_criterios where chave='mp');
  v_td       := array(select jsonb_array_elements_text(config->'naturezas') from gdo_criterios where chave='td');
  v_oaa_nat  := array(select jsonb_array_elements_text(config->'naturezas') from gdo_criterios where chave='oaa');
  v_oaa_tipo := array(select jsonb_array_elements_text(config->'tipos')     from gdo_criterios where chave='oaa');
  v_oaa_orig := array(select jsonb_array_elements_text(config->'origens')   from gdo_criterios where chave='oaa');
  v_cam_cat  := array(select jsonb_array_elements_text(config->'categorias')from gdo_criterios where chave='cam');
  v_ipr_nat  := array(select jsonb_array_elements_text(config->'naturezas') from gdo_criterios where chave='ipr');
  v_ipr_efic := array(select jsonb_array_elements_text(config->'eficacia')  from gdo_criterios where chave='ipr');
  v_cam_pat  := array(select '%'||upper(e)||'%' from (select jsonb_array_elements_text(config->'excluir_palavras') e from gdo_criterios where chave='cam') s);

  select config into v_cfg from gdo_criterios where chave='pac';  v_pac_autor := v_cfg->>'envolvimento_autor';
  select config into v_cfg from gdo_criterios where chave='vca';  v_vca_sit   := v_cfg->>'situacao';
  select config into v_cfg from gdo_criterios where chave='oaa';  v_oaa_sit   := v_cfg->>'situacao';
  select config into v_cfg from gdo_criterios where chave='cam';  v_cam_sit   := v_cfg->>'situacao';
  select config into v_cfg from gdo_criterios where chave='vrap';
  v_vrap_rec:=v_cfg->>'recuperado'; v_vrap_adsit:=v_cfg->>'adulteracao_situacao';
  v_vrap_admot:=v_cfg->>'adulteracao_motivo'; v_vrap_rfind:=v_cfg->>'roubo_furto_ind_recuperado';
  v_vrap_rf := array(select jsonb_array_elements_text(v_cfg->'roubo_furto'));
  select config into v_cfg from gdo_criterios where chave='ipr';
  v_ipr_zona:=v_cfg->>'zona_rural';
  v_ipr_tempo:=(v_cfg->>'tempo_min')::numeric; v_ipr_mil:=(v_cfg->>'militares_min')::numeric;
  v_ipr_vtr:=(v_cfg->>'viaturas_min')::numeric; v_ipr_pess:=(v_cfg->>'pessoas_min')::numeric;
  v_ipr_veic:=(v_cfg->>'veiculos_min')::numeric;
  select config into v_cfg from gdo_criterios where chave='af';
  v_af_sit := v_cfg->>'situacao';
  v_af_pal := array(select '%'||upper(e)||'%' from jsonb_array_elements_text(v_cfg->'palavras') e);
  v_af_exc := array(select '%'||upper(e)||'%' from jsonb_array_elements_text(v_cfg->'excluir') e);

  with reds as (
    select numero_ocorrencia, cia, eh_ambiental,
      nullif(substring(cia from '(\d+)'),'')::int as cia_num,
      nullif(substring(unidade_responsavel_registro_nome from '(\d+)\s*PEL'),'')::int as pel,
      nullif(substring(unidade_responsavel_registro_nome from '(\d+)\s*GP'),'')::int  as gp,
      (natureza_principal_codigo = any(v_mp)  or natureza_secundaria1_codigo = any(v_mp)
       or natureza_secundaria2_codigo = any(v_mp) or natureza_secundaria3_codigo = any(v_mp)) as has_mp,
      (natureza_principal_codigo = any(v_td)  or natureza_secundaria1_codigo = any(v_td)
       or natureza_secundaria2_codigo = any(v_td) or natureza_secundaria3_codigo = any(v_td)) as has_td,
      (natureza_principal_codigo = any(v_amb) or natureza_secundaria1_codigo = any(v_amb)
       or natureza_secundaria2_codigo = any(v_amb) or natureza_secundaria3_codigo = any(v_amb)) as has_amb,
      (natureza_principal_codigo = any(v_oaa_nat) or natureza_secundaria1_codigo = any(v_oaa_nat)
       or natureza_secundaria2_codigo = any(v_oaa_nat) or natureza_secundaria3_codigo = any(v_oaa_nat)) as has_oaa
    from gdo_reds
    where data_hora_fato::date between v_di and v_df
      and nullif(substring(cia from '(\d+)'),'') is not null
  ),
  tot as (
    select r.cia, r.pel, r.gp, 'MP'::text as indicador, count(*)::numeric as valor
      from gdo_envolvidos e join reds r on r.numero_ocorrencia = e.numero_ocorrencia
      where r.has_mp group by r.cia, r.pel, r.gp
    union all
    select r.cia, r.pel, r.gp, 'TD', count(distinct e.numero_ocorrencia)
      from gdo_envolvidos e join reds r on r.numero_ocorrencia = e.numero_ocorrencia
      where r.has_td group by r.cia, r.pel, r.gp
    union all
    select r.cia, r.pel, r.gp, 'VRAP', count(*)
      from gdo_veiculos ve join reds r on r.numero_ocorrencia = ve.numero_ocorrencia
      where exists (select 1 from gdo_envolvidos e where e.numero_ocorrencia = ve.numero_ocorrencia)
        and ( ve.situacao_placa_descricao = v_vrap_rec
           or (ve.situacao_placa_descricao = v_vrap_adsit and ve.motivo_apreensao_descricao = v_vrap_admot)
           or (ve.situacao_placa_descricao = any(v_vrap_rf) and ve.ind_recuperado = v_vrap_rfind) )
      group by r.cia, r.pel, r.gp
    union all
    select r.cia, r.pel, r.gp, 'PAC', count(*)
      from gdo_envolvidos e join reds r on r.numero_ocorrencia = e.numero_ocorrencia
      where e.envolvimento_codigo = v_pac_autor and r.has_amb group by r.cia, r.pel, r.gp
    union all
    select r.cia, r.pel, r.gp, 'VCA', count(*)
      from gdo_veiculos ve join reds r on r.numero_ocorrencia = ve.numero_ocorrencia
      where ve.situacao_placa_descricao = v_vca_sit and r.eh_ambiental = 1 and r.has_amb
      group by r.cia, r.pel, r.gp
    union all
    select r.cia, r.pel, r.gp, 'OAA', count(distinct a.numero_ocorrencia)
      from gdo_animais a join reds r on r.numero_ocorrencia = a.numero_ocorrencia
      where a.descricao_situacao = v_oaa_sit
        and a.descricao_tipo_animal = any(v_oaa_tipo)
        and a.descricao_origem_animal = any(v_oaa_orig)
        and r.eh_ambiental = 1 and r.has_oaa
      group by r.cia, r.pel, r.gp
    union all
    select r.cia, r.pel, r.gp, 'CAM', count(distinct m.numero_ocorrencia)
      from gdo_materiais m join reds r on r.numero_ocorrencia = m.numero_ocorrencia
      where m.situacao_descricao = v_cam_sit
        and m.descricao_categoria = any(v_cam_cat)
        and r.eh_ambiental = 1
        and not (upper(coalesce(m.tipo_objeto_descricao,'')) like any(v_cam_pat))
      group by r.cia, r.pel, r.gp
    union all
    -- CIA — Crimes e Infrações Ambientais: nº de REDS distintos de natureza ambiental
    select r.cia, r.pel, r.gp, 'CIA', count(*)::numeric
      from reds r where r.has_amb
      group by r.cia, r.pel, r.gp
    union all
    -- AF — Arma de Fogo: nº de armas de fogo apreendidas (itens), excluindo munição
    select r.cia, r.pel, r.gp, 'AF', count(*)::numeric
      from gdo_materiais m join reds r on r.numero_ocorrencia = m.numero_ocorrencia
      where m.situacao_descricao = v_af_sit
        and upper(coalesce(m.tipo_objeto_descricao,'')) like any(v_af_pal)
        and not (upper(coalesce(m.tipo_objeto_descricao,'')) like any(v_af_exc))
      group by r.cia, r.pel, r.gp
    union all
    select o.cia,
           nullif(substring(o.unidade_responsavel_registro_nome from '(\d+)\s*PEL'),'')::int as pel,
           nullif(substring(o.unidade_responsavel_registro_nome from '(\d+)\s*GP'),'')::int  as gp,
           'IPR', count(*)
      from gdo_operacoes o
      where o.data_hora_fato::date between v_di and v_df
        and nullif(substring(o.cia from '(\d+)'),'') is not null
        and lower(o.situacao_zona) = lower(v_ipr_zona)
        and o.natureza_codigo = any(v_ipr_nat)
        and coalesce(o.tempo_min,0) >= v_ipr_tempo
        and coalesce(o.militares,0) >= v_ipr_mil
        and coalesce(o.viaturas,0) >= v_ipr_vtr
        and ( not (o.natureza_codigo = any(v_ipr_efic))
              or (coalesce(o.pessoas_abordadas,0) >= v_ipr_pess and coalesce(o.veiculos_fiscalizados,0) >= v_ipr_veic) )
      group by o.cia,
           nullif(substring(o.unidade_responsavel_registro_nome from '(\d+)\s*PEL'),'')::int,
           nullif(substring(o.unidade_responsavel_registro_nome from '(\d+)\s*GP'),'')::int
  )
  select coalesce(jsonb_agg(jsonb_build_object('cia',cia,'pel',pel,'gp',gp,'indicador',indicador,'valor',valor)
                            order by indicador, cia, pel, gp), '[]'::jsonb)
    into v_linhas from tot where cia is not null;

  select coalesce(jsonb_agg(to_jsonb(m)),'[]'::jsonb) into v_metas
    from gdo_metas_cpe m where m.ano = v_ano;
  select coalesce(jsonb_agg(to_jsonb(g)),'[]'::jsonb) into v_metas_gp
    from gdo_metas_cpe_gp g where g.ano = v_ano;

  return jsonb_build_object('ok',true,
    'data_ini',v_di,'data_fim',v_df,'ano',v_ano,
    'linhas',v_linhas,'metas',v_metas,'metas_gp',v_metas_gp);
end $$;

grant execute on function public.gdo_indicadores_v2(uuid, date, date) to anon;
notify pgrst, 'reload schema';
