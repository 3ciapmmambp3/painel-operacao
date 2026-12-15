-- ════════════════════════════════════════════════════════════════════════
-- 293_gdo_quadro_mensal.sql — Quadro MENSAL (estilo Power BI do batalhão)
--
-- gdo_quadro_mensal(token, ano) → jsonb {
--   ok, ano,
--   gav:  [{cia, indicador, mes, valor}]   -- 8 indicadores GDO por Cia e mês
--   poe:  [{cia, natureza, mes, valor}]    -- operações por natureza/Cia/mês (POE)
--   metas:[{indicador, cia, ano, valor}]   -- metas CPE por Cia (gdo_metas_cpe)
-- }
-- O front pivota indicador × mês, soma pelas Cias ativas, calcula SOMA/%/resto.
-- Mesma lógica validada do 290, agrupando também por MÊS.
-- POE: as naturezas de operação (Y02002, Y12001, Y12013…) só aparecem quando o
-- robô do BISP as extrair p/ gdo_operacoes; por ora vem vazio (quadro POE zerado).
--
-- Depende de: 04, 288, 291 (gdo_metas_cpe). Idempotente.
-- ════════════════════════════════════════════════════════════════════════

create or replace function public.gdo_quadro_mensal(p_token uuid, p_ano int)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_me record;
  v_amb text[]; v_mp text[]; v_td text[]; v_oaa_nat text[]; v_oaa_tipo text[]; v_oaa_orig text[];
  v_cam_cat text[]; v_cam_pat text[]; v_ipr_nat text[]; v_ipr_efic text[]; v_vrap_rf text[];
  v_pac_autor text; v_vca_sit text; v_oaa_sit text; v_cam_sit text;
  v_vrap_rec text; v_vrap_adsit text; v_vrap_admot text; v_vrap_rfind text;
  v_ipr_zona text; v_ipr_tempo numeric; v_ipr_mil numeric; v_ipr_vtr numeric; v_ipr_pess numeric; v_ipr_veic numeric;
  v_gav jsonb; v_poe jsonb; v_metas jsonb; v_cfg jsonb;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;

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

  -- ── GAV: 8 indicadores por Cia × mês ──
  with reds as (
    select numero_ocorrencia, cia, mes, eh_ambiental,
      (natureza_principal_codigo = any(v_mp)  or natureza_secundaria1_codigo = any(v_mp)
       or natureza_secundaria2_codigo = any(v_mp) or natureza_secundaria3_codigo = any(v_mp)) as has_mp,
      (natureza_principal_codigo = any(v_td)  or natureza_secundaria1_codigo = any(v_td)
       or natureza_secundaria2_codigo = any(v_td) or natureza_secundaria3_codigo = any(v_td)) as has_td,
      (natureza_principal_codigo = any(v_amb) or natureza_secundaria1_codigo = any(v_amb)
       or natureza_secundaria2_codigo = any(v_amb) or natureza_secundaria3_codigo = any(v_amb)) as has_amb,
      (natureza_principal_codigo = any(v_oaa_nat) or natureza_secundaria1_codigo = any(v_oaa_nat)
       or natureza_secundaria2_codigo = any(v_oaa_nat) or natureza_secundaria3_codigo = any(v_oaa_nat)) as has_oaa
    from gdo_reds where ano = p_ano
  ),
  tot as (
    select r.cia, 'MP'::text as indicador, r.mes, count(*)::numeric as valor
      from gdo_envolvidos e join reds r on r.numero_ocorrencia = e.numero_ocorrencia
      where r.has_mp group by r.cia, r.mes
    union all
    select r.cia, 'TD', r.mes, count(distinct e.numero_ocorrencia)
      from gdo_envolvidos e join reds r on r.numero_ocorrencia = e.numero_ocorrencia
      where r.has_td group by r.cia, r.mes
    union all
    select r.cia, 'VRAP', r.mes, count(*)
      from gdo_veiculos ve join reds r on r.numero_ocorrencia = ve.numero_ocorrencia
      where exists (select 1 from gdo_envolvidos e where e.numero_ocorrencia = ve.numero_ocorrencia)
        and ( ve.situacao_placa_descricao = v_vrap_rec
           or (ve.situacao_placa_descricao = v_vrap_adsit and ve.motivo_apreensao_descricao = v_vrap_admot)
           or (ve.situacao_placa_descricao = any(v_vrap_rf) and ve.ind_recuperado = v_vrap_rfind) )
      group by r.cia, r.mes
    union all
    select r.cia, 'PAC', r.mes, count(*)
      from gdo_envolvidos e join reds r on r.numero_ocorrencia = e.numero_ocorrencia
      where e.envolvimento_codigo = v_pac_autor and r.has_amb group by r.cia, r.mes
    union all
    select r.cia, 'VCA', r.mes, count(*)
      from gdo_veiculos ve join reds r on r.numero_ocorrencia = ve.numero_ocorrencia
      where ve.situacao_placa_descricao = v_vca_sit and r.eh_ambiental = 1 and r.has_amb
      group by r.cia, r.mes
    union all
    select r.cia, 'OAA', r.mes, count(distinct a.numero_ocorrencia)
      from gdo_animais a join reds r on r.numero_ocorrencia = a.numero_ocorrencia
      where a.descricao_situacao = v_oaa_sit
        and a.descricao_tipo_animal = any(v_oaa_tipo)
        and a.descricao_origem_animal = any(v_oaa_orig)
        and r.eh_ambiental = 1 and r.has_oaa
      group by r.cia, r.mes
    union all
    select r.cia, 'CAM', r.mes, count(distinct m.numero_ocorrencia)
      from gdo_materiais m join reds r on r.numero_ocorrencia = m.numero_ocorrencia
      where m.situacao_descricao = v_cam_sit
        and m.descricao_categoria = any(v_cam_cat)
        and r.eh_ambiental = 1
        and not (upper(coalesce(m.tipo_objeto_descricao,'')) like any(v_cam_pat))
      group by r.cia, r.mes
    union all
    select o.cia, 'IPR', o.mes, count(*)
      from gdo_operacoes o
      where o.ano = p_ano
        and lower(o.situacao_zona) = lower(v_ipr_zona)
        and o.natureza_codigo = any(v_ipr_nat)
        and coalesce(o.tempo_min,0) >= v_ipr_tempo
        and coalesce(o.militares,0) >= v_ipr_mil
        and coalesce(o.viaturas,0) >= v_ipr_vtr
        and ( not (o.natureza_codigo = any(v_ipr_efic))
              or (coalesce(o.pessoas_abordadas,0) >= v_ipr_pess and coalesce(o.veiculos_fiscalizados,0) >= v_ipr_veic) )
      group by o.cia, o.mes
  )
  select coalesce(jsonb_agg(jsonb_build_object('cia',cia,'indicador',indicador,'mes',mes,'valor',valor)), '[]'::jsonb)
    into v_gav from tot where cia is not null and mes between 1 and 12;

  -- ── POE: operações por natureza × Cia × mês (vazio enquanto só houver Y07xxx) ──
  select coalesce(jsonb_agg(jsonb_build_object('cia',cia,'natureza',natureza_codigo,'mes',mes,'valor',valor)), '[]'::jsonb)
    into v_poe
  from (
    select cia, natureza_codigo, mes, count(*)::numeric as valor
      from gdo_operacoes where ano = p_ano and cia is not null and mes between 1 and 12
      group by cia, natureza_codigo, mes
  ) p;

  select coalesce(jsonb_agg(to_jsonb(m)),'[]'::jsonb) into v_metas
    from gdo_metas_cpe m where m.ano = p_ano;

  return jsonb_build_object('ok',true,'ano',p_ano,'gav',v_gav,'poe',v_poe,'metas',v_metas);
end $$;

grant execute on function public.gdo_quadro_mensal(uuid, int) to anon;
notify pgrst, 'reload schema';
