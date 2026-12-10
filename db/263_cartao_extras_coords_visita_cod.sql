-- ════════════════════════════════════════════════════════════════════════
-- 263_cartao_extras_coords_visita_cod.sql
--   Ajustes no cartao_extras_pendentes (db/262):
--     • Devolve LAT/LNG do crime (bd_crimes.latitude/longitude) → coordenadas.
--     • VISITAS: excluem IMV (morte violenta — vítima não é visitada). Só
--       CVPE/CVPA/IF. Prioridade CVPE → CVPA → IF. Campo 'cod' com a natureza
--       do BOS a gerar: A20001 (Morte Violenta/Pessoa) p/ CVPE/CVPA; A20028
--       (Furto) p/ IF.
--     • OPERAÇÕES: todos os crimes com vítima (IMV/CVPE/CVPA/IF) SEM operação
--       vinculada. Prioridade IMV → CVPE → CVPA → IF. A natureza da operação
--       (Y07001/Y07002/Y07014) é escolhida pelo usuário no cartão (front).
--   Um mesmo crime pode sair nas DUAS listas (sem visita E sem operação).
--   Mesma assinatura (uuid, text[], text, int). Idempotente.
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

  with crimes as (
    select b.numero_reds, b.municipio, b.descr_natureza_principal,
           b.latitude as lat, b.longitude as lng,
           case when b.data_fato::text ~ '^\d{4}-\d{2}-\d{2}'
                     then (left(b.data_fato::text,10))::date
                when b.data_fato::text ~ '^\d{2}/\d{2}/\d{4}'
                     then to_date(left(b.data_fato::text,10),'DD/MM/YYYY')
                else null end as dfato,
           coalesce((regexp_match(coalesce(b.imv_total::text,''),  '\d+'))[1]::int, 0) as imv,
           coalesce((regexp_match(coalesce(b.icvpe_total::text,''), '\d+'))[1]::int, 0) as cvpe,
           coalesce((regexp_match(coalesce(b.icvpa_total::text,''), '\d+'))[1]::int, 0) as cvpa,
           coalesce((regexp_match(coalesce(b.ifzr::text,''),        '\d+'))[1]::int, 0) as ifz
      from public.bd_crimes b
      join public.vw_municipio_grupamento v
        on upper(btrim(v.municipio)) = upper(btrim(b.municipio))
     where coalesce(array_length(p_gprs,1),0) > 0
       and v.gp_responsavel = any(p_gprs)
  ),
  elig as (
    select c.numero_reds, c.municipio, c.descr_natureza_principal, c.dfato,
           c.lat, c.lng, c.imv, c.cvpe, c.cvpa, c.ifz,
           (c.imv=0 and (c.cvpe>0 or c.cvpa>0 or c.ifz>0)
            and not exists (
              select 1 from public.bd_visitas bv,
                     unnest(coalesce(bv.bo_referencia, '{}'::text[])) ref
               where regexp_replace(ref,'\D','','g') = regexp_replace(c.numero_reds,'\D','','g')
            )) as pend_visita,
           ((c.imv>0 or c.cvpe>0 or c.cvpa>0 or c.ifz>0)
            and not exists (
              select 1 from public.bd_operacoes bo,
                     unnest(coalesce(bo.rat_referencia, '{}'::text[])) ref
               where regexp_replace(ref,'\D','','g') = regexp_replace(c.numero_reds,'\D','','g')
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
