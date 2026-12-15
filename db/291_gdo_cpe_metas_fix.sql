-- ════════════════════════════════════════════════════════════════════════
-- 291_gdo_cpe_metas_fix.sql — tabela de METAS dedicada do Dashboard GDO/CPE
--
-- ⚠️ CORREÇÃO: o db/288 definiu as metas do CPE como `gdo_metas` (indicador,
-- cia, ano, valor), MAS já existia uma tabela `gdo_metas` de OUTRO módulo
-- (metas mensais por GP do GDO Rural — usada em admin.html/painel.html/
-- primeiro-acesso.html, colunas gp_responsavel/gp_chave/meta_anual/meta_jan…).
-- Como 288 usa `create table if not exists`, a tabela do CPE NUNCA foi criada e
-- as metas nunca apareceram no gdo.html. Aqui criamos uma tabela com nome
-- próprio — `gdo_metas_cpe` — e repontamos as RPCs do dashboard para ela.
-- A `gdo_metas` antiga fica intacta.
--
-- Regra da meta no painel (gdo.html): "Todas as Cias" usa a linha cia='BPM'
-- (meta pactuada do BPM); subconjunto de Cias soma as metas daquelas Cias.
--
-- Depende de: 04 (_sessao_militar), 288 (gdo_criterios/grãos). Idempotente.
-- ════════════════════════════════════════════════════════════════════════

-- ─────────────────────── tabela dedicada ───────────────────────
create table if not exists public.gdo_metas_cpe (
  indicador    text not null,      -- MP|TD|VRAP|IPR|PAC|VCA|OAA|CAM
  cia          text not null,      -- '1 CIA PM MAMB'… '7 CIA PM MAMB' | 'BPM'
  ano          int  not null,
  valor        numeric not null default 0,
  updated_at   timestamptz not null default now(),
  updated_by   text,
  primary key (indicador, cia, ano)
);

alter table public.gdo_metas_cpe enable row level security;
drop policy if exists gdo_metas_cpe_sel on public.gdo_metas_cpe;
create policy gdo_metas_cpe_sel on public.gdo_metas_cpe for select using (true);
grant select on public.gdo_metas_cpe to anon;

-- ─────────────────────── RPC: salvar meta (admin_geral) ───────────────────────
create or replace function public.gdo_meta_salvar(p_token uuid, p_indicador text, p_cia text, p_ano int, p_valor numeric)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_me record;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  if coalesce(v_me.nivel_acesso,'') <> 'admin_geral' then raise exception 'Só admin_geral edita metas.'; end if;
  insert into public.gdo_metas_cpe (indicador, cia, ano, valor, updated_at, updated_by)
    values (upper(btrim(p_indicador)), btrim(p_cia), p_ano, coalesce(p_valor,0), now(), v_me.matricula)
  on conflict (indicador, cia, ano) do update set valor=excluded.valor, updated_at=now(), updated_by=excluded.updated_by;
  return jsonb_build_object('ok',true);
end $$;
grant execute on function public.gdo_meta_salvar(uuid, text, text, int, numeric) to anon;

-- ─────────────────────── RPC: listar metas+critérios ───────────────────────
create or replace function public.gdo_cfg_listar(p_token uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_me record; v_metas jsonb; v_crit jsonb;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  select coalesce(jsonb_agg(to_jsonb(m)),'[]'::jsonb) into v_metas from public.gdo_metas_cpe m;
  select coalesce(jsonb_agg(to_jsonb(c)),'[]'::jsonb) into v_crit  from public.gdo_criterios c;
  return jsonb_build_object('ok',true,'metas',v_metas,'criterios',v_crit);
end $$;
grant execute on function public.gdo_cfg_listar(uuid) to anon;

-- ─────────────────────── RPC: indicadores (4-arg, metas de gdo_metas_cpe) ───────────────────────
drop function if exists public.gdo_indicadores(uuid, int);
create or replace function public.gdo_indicadores(
  p_token uuid, p_ano int, p_mes_ini int default 1, p_mes_fim int default 12)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_me record;
  v_amb text[]; v_mp text[]; v_td text[]; v_oaa_nat text[]; v_oaa_tipo text[]; v_oaa_orig text[];
  v_cam_cat text[]; v_cam_pat text[]; v_ipr_nat text[]; v_ipr_efic text[]; v_vrap_rf text[];
  v_pac_autor text; v_vca_sit text; v_oaa_sit text; v_cam_sit text;
  v_vrap_rec text; v_vrap_adsit text; v_vrap_admot text; v_vrap_rfind text;
  v_ipr_zona text; v_ipr_tempo numeric; v_ipr_mil numeric; v_ipr_vtr numeric; v_ipr_pess numeric; v_ipr_veic numeric;
  v_mi int; v_mf int; v_linhas jsonb; v_metas jsonb; v_cfg jsonb;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  v_mi := greatest(1, coalesce(p_mes_ini,1)); v_mf := least(12, coalesce(p_mes_fim,12));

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

  with reds as (
    select numero_ocorrencia, cia, eh_ambiental,
      (natureza_principal_codigo = any(v_mp)  or natureza_secundaria1_codigo = any(v_mp)
       or natureza_secundaria2_codigo = any(v_mp) or natureza_secundaria3_codigo = any(v_mp)) as has_mp,
      (natureza_principal_codigo = any(v_td)  or natureza_secundaria1_codigo = any(v_td)
       or natureza_secundaria2_codigo = any(v_td) or natureza_secundaria3_codigo = any(v_td)) as has_td,
      (natureza_principal_codigo = any(v_amb) or natureza_secundaria1_codigo = any(v_amb)
       or natureza_secundaria2_codigo = any(v_amb) or natureza_secundaria3_codigo = any(v_amb)) as has_amb,
      (natureza_principal_codigo = any(v_oaa_nat) or natureza_secundaria1_codigo = any(v_oaa_nat)
       or natureza_secundaria2_codigo = any(v_oaa_nat) or natureza_secundaria3_codigo = any(v_oaa_nat)) as has_oaa
    from gdo_reds where ano = p_ano and mes between v_mi and v_mf
  ),
  tot as (
    select r.cia, 'MP'::text as indicador, count(*)::numeric as valor
      from gdo_envolvidos e join reds r on r.numero_ocorrencia = e.numero_ocorrencia
      where r.has_mp group by r.cia
    union all
    select r.cia, 'TD', count(distinct e.numero_ocorrencia)
      from gdo_envolvidos e join reds r on r.numero_ocorrencia = e.numero_ocorrencia
      where r.has_td group by r.cia
    union all
    select r.cia, 'VRAP', count(*)
      from gdo_veiculos ve join reds r on r.numero_ocorrencia = ve.numero_ocorrencia
      where exists (select 1 from gdo_envolvidos e where e.numero_ocorrencia = ve.numero_ocorrencia)
        and ( ve.situacao_placa_descricao = v_vrap_rec
           or (ve.situacao_placa_descricao = v_vrap_adsit and ve.motivo_apreensao_descricao = v_vrap_admot)
           or (ve.situacao_placa_descricao = any(v_vrap_rf) and ve.ind_recuperado = v_vrap_rfind) )
      group by r.cia
    union all
    select r.cia, 'PAC', count(*)
      from gdo_envolvidos e join reds r on r.numero_ocorrencia = e.numero_ocorrencia
      where e.envolvimento_codigo = v_pac_autor and r.has_amb group by r.cia
    union all
    select r.cia, 'VCA', count(*)
      from gdo_veiculos ve join reds r on r.numero_ocorrencia = ve.numero_ocorrencia
      where ve.situacao_placa_descricao = v_vca_sit and r.eh_ambiental = 1 and r.has_amb
      group by r.cia
    union all
    select r.cia, 'OAA', count(distinct a.numero_ocorrencia)
      from gdo_animais a join reds r on r.numero_ocorrencia = a.numero_ocorrencia
      where a.descricao_situacao = v_oaa_sit
        and a.descricao_tipo_animal = any(v_oaa_tipo)
        and a.descricao_origem_animal = any(v_oaa_orig)
        and r.eh_ambiental = 1 and r.has_oaa
      group by r.cia
    union all
    select r.cia, 'CAM', count(distinct m.numero_ocorrencia)
      from gdo_materiais m join reds r on r.numero_ocorrencia = m.numero_ocorrencia
      where m.situacao_descricao = v_cam_sit
        and m.descricao_categoria = any(v_cam_cat)
        and r.eh_ambiental = 1
        and not (upper(coalesce(m.tipo_objeto_descricao,'')) like any(v_cam_pat))
      group by r.cia
    union all
    select o.cia, 'IPR', count(*)
      from gdo_operacoes o
      where o.ano = p_ano and o.mes between v_mi and v_mf
        and lower(o.situacao_zona) = lower(v_ipr_zona)
        and o.natureza_codigo = any(v_ipr_nat)
        and coalesce(o.tempo_min,0) >= v_ipr_tempo
        and coalesce(o.militares,0) >= v_ipr_mil
        and coalesce(o.viaturas,0) >= v_ipr_vtr
        and ( not (o.natureza_codigo = any(v_ipr_efic))
              or (coalesce(o.pessoas_abordadas,0) >= v_ipr_pess and coalesce(o.veiculos_fiscalizados,0) >= v_ipr_veic) )
      group by o.cia
  )
  select coalesce(jsonb_agg(jsonb_build_object('cia',cia,'indicador',indicador,'valor',valor)
                            order by indicador, cia), '[]'::jsonb)
    into v_linhas from tot where cia is not null;

  select coalesce(jsonb_agg(to_jsonb(m)),'[]'::jsonb) into v_metas
    from gdo_metas_cpe m where m.ano = p_ano;

  return jsonb_build_object('ok',true,'ano',p_ano,'mes_ini',v_mi,'mes_fim',v_mf,'linhas',v_linhas,'metas',v_metas);
end $$;
grant execute on function public.gdo_indicadores(uuid, int, int, int) to anon;

-- ─────────────────────── SEED metas 2026 (planilha Metas_2026_MAmb_ATUALIZADA.xlsx) ───────────────────────
-- Por Cia + linha 'BPM' (meta pactuada do BPM). As metas por Cia NÃO somam o
-- total do BPM — é a distribuição do comando; o 'BPM' é a meta oficial do todo.
insert into public.gdo_metas_cpe (indicador, cia, ano, valor) values
('IPR','1 CIA PM MAMB',2026,2259),
('IPR','2 CIA PM MAMB',2026,2010),
('IPR','3 CIA PM MAMB',2026,3004),
('IPR','4 CIA PM MAMB',2026,1539),
('IPR','5 CIA PM MAMB',2026,1804),
('IPR','6 CIA PM MAMB',2026,1169),
('IPR','7 CIA PM MAMB',2026,990),
('IPR','BPM',2026,12775),
('MP','1 CIA PM MAMB',2026,14),
('MP','2 CIA PM MAMB',2026,1),
('MP','3 CIA PM MAMB',2026,10),
('MP','4 CIA PM MAMB',2026,3),
('MP','5 CIA PM MAMB',2026,11),
('MP','6 CIA PM MAMB',2026,17),
('MP','7 CIA PM MAMB',2026,4),
('MP','BPM',2026,399),
('TD','1 CIA PM MAMB',2026,49),
('TD','2 CIA PM MAMB',2026,36),
('TD','3 CIA PM MAMB',2026,41),
('TD','4 CIA PM MAMB',2026,9),
('TD','5 CIA PM MAMB',2026,24),
('TD','6 CIA PM MAMB',2026,79),
('TD','7 CIA PM MAMB',2026,22),
('TD','BPM',2026,102),
('VRAP','1 CIA PM MAMB',2026,2),
('VRAP','2 CIA PM MAMB',2026,19),
('VRAP','3 CIA PM MAMB',2026,7),
('VRAP','4 CIA PM MAMB',2026,11),
('VRAP','5 CIA PM MAMB',2026,29),
('VRAP','6 CIA PM MAMB',2026,22),
('VRAP','7 CIA PM MAMB',2026,6),
('VRAP','BPM',2026,217),
('PAC','1 CIA PM MAMB',2026,317),
('PAC','2 CIA PM MAMB',2026,294),
('PAC','3 CIA PM MAMB',2026,419),
('PAC','4 CIA PM MAMB',2026,253),
('PAC','5 CIA PM MAMB',2026,287),
('PAC','6 CIA PM MAMB',2026,153),
('PAC','7 CIA PM MAMB',2026,189),
('PAC','BPM',2026,2933),
('VCA','1 CIA PM MAMB',2026,19),
('VCA','2 CIA PM MAMB',2026,82),
('VCA','3 CIA PM MAMB',2026,24),
('VCA','4 CIA PM MAMB',2026,9),
('VCA','5 CIA PM MAMB',2026,11),
('VCA','6 CIA PM MAMB',2026,7),
('VCA','7 CIA PM MAMB',2026,6),
('VCA','BPM',2026,506),
('OAA','1 CIA PM MAMB',2026,352),
('OAA','2 CIA PM MAMB',2026,135),
('OAA','3 CIA PM MAMB',2026,272),
('OAA','4 CIA PM MAMB',2026,152),
('OAA','5 CIA PM MAMB',2026,122),
('OAA','6 CIA PM MAMB',2026,74),
('OAA','7 CIA PM MAMB',2026,49),
('OAA','BPM',2026,1885),
('CAM','1 CIA PM MAMB',2026,549),
('CAM','2 CIA PM MAMB',2026,1551),
('CAM','3 CIA PM MAMB',2026,1072),
('CAM','4 CIA PM MAMB',2026,251),
('CAM','5 CIA PM MAMB',2026,403),
('CAM','6 CIA PM MAMB',2026,208),
('CAM','7 CIA PM MAMB',2026,653),
('CAM','BPM',2026,5510)
on conflict (indicador, cia, ano) do update set valor=excluded.valor, updated_at=now();

notify pgrst, 'reload schema';
