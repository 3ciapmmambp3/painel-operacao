-- ════════════════════════════════════════════════════════════════════════
-- 270_cartao_visita_pog_reds.sql
--   Cartão programa: além da DATA da visita do POG (db/269), devolve também o
--   REDS do POG (bd_visitas_pog.numero_bos), para o texto do cartão ficar:
--   "…VISITA já realizada pelo POG conforme REDS nº XXX-XXXXXXXXX-XXX em DD/MM…".
--
--   Base: db/269. Só muda a parte das visitas do POG: carrega numero_bos e
--   devolve 'pog' (data DD/MM/AAAA) e 'pog_reds' (nº do BOS) da visita do POG
--   mais recente que casa por coordenada ≤200 m OU por bo_referencia, data ≥ a
--   do crime. O POG continua NÃO zerando a pendência. Mesma assinatura. Idempotente.
-- ════════════════════════════════════════════════════════════════════════

create or replace function public.cartao_extras_pendentes(
  p_token uuid,
  p_gprs text[] default '{}'::text[],
  p_grupamento text default '',
  p_dias int default 90
) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_me record;
  v_visitas   jsonb := '[]'::jsonb;
  v_operacoes jsonb := '[]'::jsonb;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  perform set_config('statement_timeout', '55000', true);

  with
  -- ── visitas sanitizadas (coord + validade + data) ──
  vis as (
    select
      regexp_replace(coalesce(bv.numero_bos,''),'\D','','g') as bo_dig,
      upper(btrim(coalesce(bv.codigo_natureza,''))) as nat,
      coalesce(bv.bo_referencia, '{}'::text[]) as refs,
      coalesce((regexp_match(coalesce(bv.opr_tempo_total_minutos::text,''),'\d+'))[1]::int,0) as minutos,
      case when bv.data_fato::text ~ '^\d{4}-\d{2}-\d{2}' then (left(bv.data_fato::text,10))::date
           when bv.data_fato::text ~ '^\d{2}/\d{2}/\d{4}' then to_date(left(bv.data_fato::text,10),'DD/MM/YYYY')
           else null end as dfato,
      nla.v as la, nlo.v as lo
    from public.bd_visitas bv,
      lateral (select nullif(regexp_replace(regexp_replace(coalesce(bv.latitude::text,''), ',', '.', 'g'),'[^0-9.\-]','','g'),'') as s) rla,
      lateral (select nullif(regexp_replace(regexp_replace(coalesce(bv.longitude::text,''),',', '.', 'g'),'[^0-9.\-]','','g'),'') as s) rlo,
      lateral (select case when rla.s ~ '^-?\d+(\.\d+)?$' then rla.s::float8 else null end as v) nla,
      lateral (select case when rlo.s ~ '^-?\d+(\.\d+)?$' then rlo.s::float8 else null end as v) nlo
    where upper(btrim(coalesce(bv.codigo_natureza,''))) in ('A20028','A20001')
  ),
  vis_ok as (
    select bo_dig, nat, refs, dfato, (minutos >= 1) as valida,
      case when la between -35 and 6 and lo between -75 and -28 then la
           when lo between -35 and 6 and la between -75 and -28 then lo else null end as lat_s,
      case when la between -35 and 6 and lo between -75 and -28 then lo
           when lo between -35 and 6 and la between -75 and -28 then la else null end as lng_s
    from vis
  ),
  -- ── visitas do POG (bd_visitas_pog) — manuais; coord + ref + data + REDS ──
  vpog as (
    select
      btrim(coalesce(bp.numero_bos,'')) as reds,
      coalesce(bp.bo_referencia, '{}'::text[]) as refs,
      case when bp.data_fato::text ~ '^\d{4}-\d{2}-\d{2}' then (left(bp.data_fato::text,10))::date
           when bp.data_fato::text ~ '^\d{2}/\d{2}/\d{4}' then to_date(left(bp.data_fato::text,10),'DD/MM/YYYY')
           else null end as dfato,
      nla.v as la, nlo.v as lo
    from public.bd_visitas_pog bp,
      lateral (select nullif(regexp_replace(regexp_replace(coalesce(bp.latitude::text,''), ',', '.', 'g'),'[^0-9.\-]','','g'),'') as s) rla,
      lateral (select nullif(regexp_replace(regexp_replace(coalesce(bp.longitude::text,''),',', '.', 'g'),'[^0-9.\-]','','g'),'') as s) rlo,
      lateral (select case when rla.s ~ '^-?\d+(\.\d+)?$' then rla.s::float8 else null end as v) nla,
      lateral (select case when rlo.s ~ '^-?\d+(\.\d+)?$' then rlo.s::float8 else null end as v) nlo
  ),
  vpog_ok as (
    select reds, refs, dfato,
      case when la between -35 and 6 and lo between -75 and -28 then la
           when lo between -35 and 6 and la between -75 and -28 then lo else null end as lat_s,
      case when la between -35 and 6 and lo between -75 and -28 then lo
           when lo between -35 and 6 and la between -75 and -28 then la else null end as lng_s
    from vpog
  ),
  -- ── operações sanitizadas (coord + validade GDO + data) ──
  ops as (
    select
      upper(btrim(coalesce(bo.codigo_natureza_principal,''))) as nat,
      coalesce(bo.rat_referencia, '{}'::text[]) as refs,
      coalesce((regexp_match(coalesce(bo.opr_tempo_total_minutos::text,''),'\d+'))[1]::int,0) as tempo,
      (select count(*)::int from regexp_matches(coalesce(bo.efetivos,''),'numeroPolicia:','g')) as militares,
      (select count(*)::int from regexp_matches(coalesce(bo.viaturas::text,''),'prefixo:','g')) as viaturas,
      coalesce((regexp_match(coalesce(bo.produtividade,''),'idIndicador:15/[^|]*quantidade:(\d+)'))[1]::int,0) as pessoas,
      coalesce((regexp_match(coalesce(bo.produtividade,''),'idIndicador:18/[^|]*quantidade:(\d+)'))[1]::int,0) as veiculos,
      case when bo.data_fato::text ~ '^\d{4}-\d{2}-\d{2}' then (left(bo.data_fato::text,10))::date
           when bo.data_fato::text ~ '^\d{2}/\d{2}/\d{4}' then to_date(left(bo.data_fato::text,10),'DD/MM/YYYY')
           else null end as dfato,
      nla.v as la, nlo.v as lo
    from public.bd_operacoes bo,
      lateral (select nullif(regexp_replace(regexp_replace(coalesce(bo.latitude::text,''), ',', '.', 'g'),'[^0-9.\-]','','g'),'') as s) rla,
      lateral (select nullif(regexp_replace(regexp_replace(coalesce(bo.longitude::text,''),',', '.', 'g'),'[^0-9.\-]','','g'),'') as s) rlo,
      lateral (select case when rla.s ~ '^-?\d+(\.\d+)?$' then rla.s::float8 else null end as v) nla,
      lateral (select case when rlo.s ~ '^-?\d+(\.\d+)?$' then rlo.s::float8 else null end as v) nlo
    where upper(btrim(coalesce(bo.codigo_natureza_principal,''))) like 'Y07%'
  ),
  ops_ok as (
    select nat, refs, dfato,
      ( nat in ('Y07001','Y07002','Y07014') and tempo >= 30 and militares >= 2 and viaturas >= 1
        and ( nat not in ('Y07001','Y07002') or (pessoas >= 2 and veiculos >= 1) ) ) as valida,
      case when la between -35 and 6 and lo between -75 and -28 then la
           when lo between -35 and 6 and la between -75 and -28 then lo else null end as lat_s,
      case when la between -35 and 6 and lo between -75 and -28 then lo
           when lo between -35 and 6 and la between -75 and -28 then la else null end as lng_s
    from ops
  ),
  -- ── crimes (coord sanitizada) ──
  crimes as (
    select b.numero_reds, b.municipio, b.descr_natureza_principal,
           case when nla.v between -35 and 6 and nlo.v between -75 and -28 then nla.v
                when nlo.v between -35 and 6 and nla.v between -75 and -28 then nlo.v else null end as lat,
           case when nla.v between -35 and 6 and nlo.v between -75 and -28 then nlo.v
                when nlo.v between -35 and 6 and nla.v between -75 and -28 then nla.v else null end as lng,
           case when b.data_fato::text ~ '^\d{4}-\d{2}-\d{2}' then (left(b.data_fato::text,10))::date
                when b.data_fato::text ~ '^\d{2}/\d{2}/\d{4}' then to_date(left(b.data_fato::text,10),'DD/MM/YYYY')
                else null end as dfato,
           coalesce((regexp_match(coalesce(b.imv_total::text,''),  '\d+'))[1]::int, 0) as imv,
           coalesce((regexp_match(coalesce(b.icvpe_total::text,''), '\d+'))[1]::int, 0) as cvpe,
           coalesce((regexp_match(coalesce(b.icvpa_total::text,''), '\d+'))[1]::int, 0) as cvpa,
           coalesce((regexp_match(coalesce(b.ifzr::text,''),        '\d+'))[1]::int, 0) as ifz
      from public.bd_crimes b
      join public.vw_municipio_grupamento v
        on upper(btrim(v.municipio)) = upper(btrim(b.municipio)),
      lateral (select nullif(regexp_replace(regexp_replace(coalesce(b.latitude::text,''), ',', '.', 'g'),'[^0-9.\-]','','g'),'') as s) rla,
      lateral (select nullif(regexp_replace(regexp_replace(coalesce(b.longitude::text,''),',', '.', 'g'),'[^0-9.\-]','','g'),'') as s) rlo,
      lateral (select case when rla.s ~ '^-?\d+(\.\d+)?$' then rla.s::float8 else null end as v) nla,
      lateral (select case when rlo.s ~ '^-?\d+(\.\d+)?$' then rlo.s::float8 else null end as v) nlo
     where coalesce(array_length(p_gprs,1),0) > 0
       and v.gp_responsavel = any(p_gprs)
  ),
  elig as (
    select c.numero_reds, c.municipio, c.descr_natureza_principal, c.dfato,
           c.lat, c.lng, c.imv, c.cvpe, c.cvpa, c.ifz,
           -- VISITA pendente: sem vínculo por bo_referencia E sem visita própria a ≤200 m
           (c.imv=0 and (c.cvpe>0 or c.cvpa>0 or c.ifz>0)
            and not exists (
              select 1 from vis_ok v, unnest(v.refs) ref
               where regexp_replace(ref,'\D','','g') = regexp_replace(c.numero_reds,'\D','','g')
            )
            and not exists (
              select 1 from vis_ok v
               where v.valida and v.lat_s is not null and c.lat is not null
                 and v.nat = (case when (c.cvpe>0 or c.cvpa>0) then 'A20001' else 'A20028' end)
                 and abs(v.lat_s - c.lat) < 0.003 and abs(v.lng_s - c.lng) < 0.003
                 and public._dist_km(c.lat, c.lng, v.lat_s, v.lng_s) <= 0.2
                 and (v.dfato is null or c.dfato is null or v.dfato >= c.dfato)
            )) as pend_visita,
           -- POG já visitou? (não zera a pendência; devolve data e REDS do mais recente)
           ( select to_char(p.dfato,'DD/MM/YYYY') from vpog_ok p
              where ( ( p.lat_s is not null and c.lat is not null
                        and abs(p.lat_s - c.lat) < 0.003 and abs(p.lng_s - c.lng) < 0.003
                        and public._dist_km(c.lat, c.lng, p.lat_s, p.lng_s) <= 0.2 )
                      or exists ( select 1 from unnest(p.refs) ref
                                   where regexp_replace(ref,'\D','','g') = regexp_replace(c.numero_reds,'\D','','g') ) )
                and (p.dfato is null or c.dfato is null or p.dfato >= c.dfato)
              order by p.dfato desc nulls last limit 1
           ) as pog_data,
           ( select nullif(p.reds,'') from vpog_ok p
              where ( ( p.lat_s is not null and c.lat is not null
                        and abs(p.lat_s - c.lat) < 0.003 and abs(p.lng_s - c.lng) < 0.003
                        and public._dist_km(c.lat, c.lng, p.lat_s, p.lng_s) <= 0.2 )
                      or exists ( select 1 from unnest(p.refs) ref
                                   where regexp_replace(ref,'\D','','g') = regexp_replace(c.numero_reds,'\D','','g') ) )
                and (p.dfato is null or c.dfato is null or p.dfato >= c.dfato)
              order by p.dfato desc nulls last limit 1
           ) as pog_reds,
           -- OPERAÇÃO pendente: sem vínculo por rat_referencia E sem operação válida a ≤200 m
           ((c.imv>0 or c.cvpe>0 or c.cvpa>0 or c.ifz>0)
            and not exists (
              select 1 from ops_ok o, unnest(o.refs) ref
               where regexp_replace(ref,'\D','','g') = regexp_replace(c.numero_reds,'\D','','g')
            )
            and not exists (
              select 1 from ops_ok o
               where o.valida and o.lat_s is not null and c.lat is not null
                 and abs(o.lat_s - c.lat) < 0.003 and abs(o.lng_s - c.lng) < 0.003
                 and public._dist_km(c.lat, c.lng, o.lat_s, o.lng_s) <= 0.2
                 and (o.dfato is null or c.dfato is null or o.dfato >= c.dfato)
            )) as pend_operacao
      from crimes c
     where c.dfato is not null
       and c.dfato >= (current_date - p_dias)
       and (c.imv>0 or c.cvpe>0 or c.cvpa>0 or c.ifz>0)
  )
  select
    coalesce(jsonb_agg(jsonb_build_object(
      'reds', numero_reds, 'municipio', municipio, 'data_fato', dfato,
      'natureza', descr_natureza_principal, 'lat', lat, 'lng', lng,
      'ind', case when cvpe>0 then 'CVPE' when cvpa>0 then 'CVPA' else 'IF' end,
      'cod', case when (cvpe>0 or cvpa>0) then 'A20001 - Visita Tranquilizadora (Morte Violenta/Pessoa)'
                  else 'A20028 - Visita Tranquilizadora (Furto)' end,
      'pog', pog_data, 'pog_reds', pog_reds,
      'dias', (current_date - dfato)
    ) order by (case when cvpe>0 then 1 when cvpa>0 then 2 else 3 end), dfato asc)
      filter (where pend_visita), '[]'::jsonb),
    coalesce(jsonb_agg(jsonb_build_object(
      'reds', numero_reds, 'municipio', municipio, 'data_fato', dfato,
      'natureza', descr_natureza_principal, 'lat', lat, 'lng', lng,
      'ind', case when imv>0 then 'IMV' when cvpe>0 then 'CVPE' when cvpa>0 then 'CVPA' else 'IF' end,
      'dias', (current_date - dfato)
    ) order by (case when imv>0 then 1 when cvpe>0 then 2 when cvpa>0 then 3 else 4 end), dfato asc)
      filter (where pend_operacao), '[]'::jsonb)
  into v_visitas, v_operacoes
  from elig;

  return jsonb_build_object('ok', true, 'visitas', v_visitas, 'operacoes', v_operacoes);
end $$;

grant execute on function public.cartao_extras_pendentes(uuid, text[], text, int) to anon;

notify pgrst, 'reload schema';
