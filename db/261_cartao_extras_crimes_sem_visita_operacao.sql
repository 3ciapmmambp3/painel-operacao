-- ════════════════════════════════════════════════════════════════════════
-- 261_cartao_extras_crimes_sem_visita_operacao.sql
--   Revisa o RPC cartao_extras_pendentes (db/260): agora VISITAS e OPERAÇÕES
--   são AMBAS derivadas dos CRIMES (Análise Criminal), e NÃO do calendário
--   public.operacoes (que passou a incluir operações da Ordem de Serviço — não
--   é o que se quer aqui).
--
--   Fonte única: bd_crimes com vítima (IMV/CVPE/CVPA/IF), na ÁREA do grupamento
--   (município → vw_municipio_grupamento.gp_responsavel ∈ p_gprs), fato nos
--   últimos p_dias. Prioridade/gravidade: IMV → CVPE → CVPA → IF.
--
--     • VISITAS pendentes  = crime SEM visita vinculada
--                            (numero_reds ausente em bd_visitas.bo_referencia[]).
--     • OPERAÇÕES pendentes = crime SEM operação vinculada
--                            (numero_reds ausente em bd_operacoes.rat_referencia[]).
--       (Correlação Op × Crime: "Vincular RAT" alimenta rat_referencia[].)
--
--   Cada item devolve {reds, municipio, data_fato, natureza, ind, dias}, onde
--   'dias' = dias desde o fato (selo "X dias sem visita/operação"). Um mesmo
--   crime pode aparecer nos DOIS (sem visita E sem operação) — são ações
--   distintas.
--
--   Mantém a MESMA assinatura (uuid, text[], text, int) da db/260. p_grupamento
--   deixa de ser usado (não há mais o cálculo por relatório). Idempotente.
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
           case when b.data_fato::text ~ '^\d{4}-\d{2}-\d{2}'
                     then (left(b.data_fato::text,10))::date
                when b.data_fato::text ~ '^\d{2}/\d{2}/\d{4}'
                     then to_date(left(b.data_fato::text,10),'DD/MM/YYYY')
                else null end as dfato,
           coalesce(b.imv_total,0)  as imv,  coalesce(b.icvpe_total,0) as cvpe,
           coalesce(b.icvpa_total,0) as cvpa, coalesce(b.ifzr,0)        as ifz
      from public.bd_crimes b
      join public.vw_municipio_grupamento v
        on upper(btrim(v.municipio)) = upper(btrim(b.municipio))
     where (coalesce(b.imv_total,0)>0 or coalesce(b.icvpe_total,0)>0
            or coalesce(b.icvpa_total,0)>0 or coalesce(b.ifzr,0)>0)
       and coalesce(array_length(p_gprs,1),0) > 0
       and v.gp_responsavel = any(p_gprs)
  ),
  elig as (
    select c.numero_reds, c.municipio, c.descr_natureza_principal, c.dfato,
           case when c.imv>0 then 1 when c.cvpe>0 then 2 when c.cvpa>0 then 3 else 4 end as prio,
           case when c.imv>0 then 'IMV' when c.cvpe>0 then 'CVPE'
                when c.cvpa>0 then 'CVPA' else 'IF' end as ind,
           not exists (
             select 1 from public.bd_visitas bv,
                    unnest(coalesce(bv.bo_referencia, '{}'::text[])) ref
              where regexp_replace(ref,'\D','','g') = regexp_replace(c.numero_reds,'\D','','g')
           ) as sem_visita,
           not exists (
             select 1 from public.bd_operacoes bo,
                    unnest(coalesce(bo.rat_referencia, '{}'::text[])) ref
              where regexp_replace(ref,'\D','','g') = regexp_replace(c.numero_reds,'\D','','g')
           ) as sem_operacao
      from crimes c
     where c.dfato is not null
       and c.dfato >= (current_date - p_dias)
  )
  select
    coalesce(jsonb_agg(jsonb_build_object(
      'reds', numero_reds, 'municipio', municipio, 'data_fato', dfato,
      'natureza', descr_natureza_principal, 'ind', ind, 'dias', (current_date - dfato)
    ) order by prio, dfato asc) filter (where sem_visita), '[]'::jsonb),
    coalesce(jsonb_agg(jsonb_build_object(
      'reds', numero_reds, 'municipio', municipio, 'data_fato', dfato,
      'natureza', descr_natureza_principal, 'ind', ind, 'dias', (current_date - dfato)
    ) order by prio, dfato asc) filter (where sem_operacao), '[]'::jsonb)
  into v_visitas, v_operacoes
  from elig;

  return jsonb_build_object('ok', true, 'visitas', v_visitas, 'operacoes', v_operacoes);
end $$;

grant execute on function public.cartao_extras_pendentes(uuid, text[], text, int) to anon;

notify pgrst, 'reload schema';
