-- ════════════════════════════════════════════════════════════════════════
-- 304_gdo_apreensoes_prisao_amb.sql
-- gdo_apreensoes_painel: além de atualizado_em (db/302), acrescenta o
-- indicador PRISOES_AMB = prisões (pessoas presas) em ocorrência de NATUREZA
-- AMBIENTAL (gdo_reds.eh_ambiental = 1). É SUBCONJUNTO de PRISOES (todas).
-- Obs: conta TODOS os presos em ocorrência ambiental (mais amplo que o PAC do
-- Painel GDO, que conta só o AUTOR). Supera o db/302. Idempotente.
-- ════════════════════════════════════════════════════════════════════════

create or replace function public.gdo_apreensoes_painel(p_token uuid, p_ano int)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_me record; v_ano int; v_linhas jsonb; v_upd timestamptz;
  v_armas text[] := array[
    '%ARMA DE FOGO%','%PISTOLA%','%REVOLVER%','%ESPINGARDA%','%CARABINA%',
    '%FUZIL%','%MUNICA%','%MUNIÇÃO%','%MUNICAO%','%CARTUCHO%','%CALIBRE%'];
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  v_ano := coalesce(p_ano, extract(year from now())::int);

  select max(carregado_em) into v_upd from gdo_reds where ano::int = v_ano;

  with reds as (
    select numero_ocorrencia, cia, ind_tco, coalesce(eh_ambiental,0) as eh_ambiental,
      nullif(mes::text,'')::int as mes,
      nullif(substring(unidade_responsavel_registro_nome from '(\d+)\s*PEL'),'')::int as pel,
      nullif(substring(unidade_responsavel_registro_nome from '(\d+)\s*GP'),'')::int  as gp
    from gdo_reds
    where ano::int = v_ano
      and nullif(substring(cia from '(\d+)'),'') is not null
  ),
  tot as (
    -- Prisões (pessoas presas) — TODAS
    select r.cia, r.pel, r.gp, r.mes, 'PRISOES'::text as indicador, count(*)::numeric as valor
      from gdo_envolvidos e join reds r on r.numero_ocorrencia = e.numero_ocorrencia
      where e.tipo_prisao_apreensao_codigo in ('0100','0200','0300','0400','0600','0700')
      group by r.cia, r.pel, r.gp, r.mes
    union all
    -- Prisões em ocorrência de natureza AMBIENTAL (subconjunto de PRISOES)
    select r.cia, r.pel, r.gp, r.mes, 'PRISOES_AMB', count(*)::numeric
      from gdo_envolvidos e join reds r on r.numero_ocorrencia = e.numero_ocorrencia
      where e.tipo_prisao_apreensao_codigo in ('0100','0200','0300','0400','0600','0700')
        and r.eh_ambiental = 1
      group by r.cia, r.pel, r.gp, r.mes
    union all
    -- Armas de fogo / munição apreendidas (itens)
    select r.cia, r.pel, r.gp, r.mes, 'ARMAS', count(*)::numeric
      from gdo_materiais m join reds r on r.numero_ocorrencia = m.numero_ocorrencia
      where m.situacao_descricao = 'APREENDIDO'
        and upper(coalesce(m.tipo_objeto_descricao,'')) like any(v_armas)
      group by r.cia, r.pel, r.gp, r.mes
    union all
    -- Veículos apreendidos
    select r.cia, r.pel, r.gp, r.mes, 'VEICULOS', count(*)::numeric
      from gdo_veiculos ve join reds r on r.numero_ocorrencia = ve.numero_ocorrencia
      where ve.situacao_placa_descricao = 'APREENDIDO'
      group by r.cia, r.pel, r.gp, r.mes
    union all
    -- Materiais apreendidos (itens)
    select r.cia, r.pel, r.gp, r.mes, 'MATERIAIS', count(*)::numeric
      from gdo_materiais m join reds r on r.numero_ocorrencia = m.numero_ocorrencia
      where m.situacao_descricao = 'APREENDIDO'
      group by r.cia, r.pel, r.gp, r.mes
    union all
    -- Semoventes apreendidos/recolhidos (soma de quantidade; fallback 1)
    select r.cia, r.pel, r.gp, r.mes, 'SEMOV',
           sum(case when btrim(coalesce(a.quantidade_animal::text,'')) ~ '^[0-9]+(\.[0-9]+)?$'
                    then floor(btrim(a.quantidade_animal::text)::numeric) else 1 end)::numeric
      from gdo_animais a join reds r on r.numero_ocorrencia = a.numero_ocorrencia
      where a.descricao_situacao in ('APREENDIDO','RECOLHIDO')
      group by r.cia, r.pel, r.gp, r.mes
    union all
    -- TCO (ocorrências distintas com TCO)
    select r.cia, r.pel, r.gp, r.mes, 'TCO', count(distinct r.numero_ocorrencia)::numeric
      from reds r
      where r.ind_tco = 'S'
      group by r.cia, r.pel, r.gp, r.mes
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'cia',cia,'pel',pel,'gp',gp,'mes',mes,'indicador',indicador,'valor',valor)
           order by indicador, cia, pel, gp, mes), '[]'::jsonb)
    into v_linhas
    from tot
   where cia is not null and mes between 1 and 12 and valor > 0;

  return jsonb_build_object('ok',true,'ano',v_ano,'atualizado_em',v_upd,'linhas',v_linhas);
end $$;

grant execute on function public.gdo_apreensoes_painel(uuid, int) to anon;
notify pgrst, 'reload schema';
