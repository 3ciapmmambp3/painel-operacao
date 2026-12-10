-- ════════════════════════════════════════════════════════════════════════
-- 260_cartao_extras_pendentes.sql
--   Novo RPC p/ o "📥 Puxar pendente do painel" (Cartão Programa):
--     1) VISITAS pendentes — vítimas de crime (IMV/CVPE/CVPA/IF) na ÁREA do
--        grupamento que ainda NÃO receberam visita tranquilizadora.
--     2) dias_sem_operacao — há quantos dias o grupamento não realiza uma
--        operação (último Relatório de Serviço com item de Operação).
--
--   VISITAS:
--     • Elegível = bd_crimes com vítima (imv_total>0 OU icvpe_total>0 OU
--       icvpa_total>0 OU ifzr>0). Prioridade/gravidade: IMV → CVPE → CVPA → IF.
--     • Área = município do crime → vw_municipio_grupamento.gp_responsavel,
--       casando com a lista p_gprs (mesma lista gp_responsavel que o cartão já
--       usa p/ denúncias/módulos, inclui frações compartilhadas).
--     • "Sem visita" = o numero_reds do crime NÃO aparece em nenhum
--       bd_visitas.bo_referencia[] (o array que o vínculo RAT/BOS alimenta).
--     • Janela: fato nos últimos p_dias (default 90). data_fato é tolerante a
--       date OU texto (DD/MM/AAAA ou AAAA-MM-DD).
--     • Ordena por prioridade e depois pelo MAIS ANTIGO (mais dias esperando).
--       Devolve 'dias' = dias desde o fato (selo "X dias sem visita").
--
--   dias_sem_operacao (selo "X dias sem operação"):
--     • max(relatorios.data) dos relatórios ATIVOS do grupamento (casa por
--       nº de GP/PEL do p_grupamento) que tenham ao menos 1 item
--       categoria ~ 'opera' (Operação). dias = hoje − essa data. NULL se nunca.
--
--   Idempotente. Depende de: 00 (view), 04 (_sessao_militar), 16 (relatorios?
--   na verdade 18), 181 (bd_visitas.bo_referencia), 218 (bd_crimes cols).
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
  v_visitas jsonb := '[]'::jsonb;
  v_dias_sem_op int := null;
  v_tem_gp boolean := (coalesce(p_grupamento,'') ~* '(\d+)\s*º?\s*GP');
  v_pg_gp  text := (regexp_match(coalesce(p_grupamento,''), '(\d+)\s*º?\s*GP',  'i'))[1];
  v_pg_pel text := (regexp_match(coalesce(p_grupamento,''), '(\d+)\s*º?\s*PEL', 'i'))[1];
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  perform set_config('statement_timeout', '55000', true);

  -- ── 1) VISITAS pendentes ───────────────────────────────────────────────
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
       and coalesce(array_length(p_gprs,1),0) > 0   -- sem área = sem visitas (segurança)
       and v.gp_responsavel = any(p_gprs)
  ),
  filt as (
    select c.numero_reds, c.municipio, c.descr_natureza_principal, c.dfato,
           case when c.imv>0 then 1 when c.cvpe>0 then 2 when c.cvpa>0 then 3 else 4 end as prio,
           case when c.imv>0 then 'IMV' when c.cvpe>0 then 'CVPE'
                when c.cvpa>0 then 'CVPA' else 'IF' end as ind
      from crimes c
     where c.dfato is not null
       and c.dfato >= (current_date - p_dias)
       and not exists (
             select 1
               from public.bd_visitas bv,
                    unnest(coalesce(bv.bo_referencia, '{}'::text[])) ref
              where regexp_replace(ref,'\D','','g')
                  = regexp_replace(c.numero_reds,'\D','','g')
           )
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'reds',      numero_reds,
           'municipio', municipio,
           'data_fato', dfato,
           'natureza',  descr_natureza_principal,
           'ind',       ind,
           'dias',      (current_date - dfato)
         ) order by prio, dfato asc), '[]'::jsonb)
    into v_visitas
  from filt;

  -- ── 2) dias desde a última OPERAÇÃO realizada no grupamento ─────────────
  select (current_date - max(r.data))::int
    into v_dias_sem_op
    from public.relatorios r
   where coalesce(r.ativo,true) = true
     and r.data is not null
     and exists (select 1 from public.relatorio_itens i
                  where i.relatorio_id = r.id and i.categoria ilike '%opera%')
     and ( case when v_tem_gp
                then (regexp_match(coalesce(r.fracao_atuacao,''),'(\d+)\s*º?\s*GP','i'))[1]  is not distinct from v_pg_gp
                 and (regexp_match(coalesce(r.fracao_atuacao,''),'(\d+)\s*º?\s*PEL','i'))[1] is not distinct from v_pg_pel
                else (regexp_match(coalesce(r.fracao_atuacao,''),'(\d+)\s*º?\s*PEL','i'))[1] is not distinct from v_pg_pel
           end );

  return jsonb_build_object('ok', true, 'visitas', v_visitas, 'dias_sem_operacao', v_dias_sem_op);
end $$;

grant execute on function public.cartao_extras_pendentes(uuid, text[], text, int) to anon;

notify pgrst, 'reload schema';
