-- ════════════════════════════════════════════════════════════════════════
--  CARTÃO PROGRAMA — demandas já vinculadas a algum cartão (p/ o "Puxar pendente")
--
--  Ao puxar as pendentes do painel, é útil saber se a demanda JÁ foi colocada
--  em OUTRO cartão (já salvo) e com qual status de atendimento — pra evitar
--  relançar sem querer e pra dar continuidade. Este RPC varre os cartões
--  ativos e devolve, por demanda (chave "tipo:numero" da origem), o cartão
--  mais relevante e o atendida daquela demanda nas respostas.
--
--  Prioridade por chave: um cartão com atendida='TOTAL' vence (a demanda já
--  foi resolvida em algum lugar); senão, o cartão mais recente (data_empenho).
--
--  A informação é não-sensível (só número do cartão + status). O listamento
--  real das pendentes já usa o anon key com RLS; aqui validamos a sessão só
--  por higiene e devolvemos vazio se não houver.
--
--  Depende de: 127 (cartoes_programa, demandas/respostas jsonb). Idempotente.
-- ════════════════════════════════════════════════════════════════════════

create or replace function public.cartao_demandas_vinculadas(p_token uuid)
returns table(chave text, cartao_numero text, cartao_id uuid, ano int, atendida text, data_empenho date)
language plpgsql security definer set search_path = public as $$
declare v_me record;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then return; end if;

  return query
  select distinct on (k.chave)
    k.chave, k.numero, k.id, k.ano, k.atendida, k.data_empenho
  from (
    select
      (d->'origem'->>'tipo') || ':' || (d->'origem'->>'numero') as chave,
      c.numero,
      c.id,
      c.ano,
      coalesce(c.respostas -> (d->>'ordem') ->> 'atendida', '') as atendida,
      c.data_empenho
    from public.cartoes_programa c
    cross join lateral jsonb_array_elements(c.demandas) d
    where c.ativo
      and coalesce(d->'origem'->>'numero','') <> ''
      and coalesce(d->'origem'->>'tipo','')   <> ''
  ) k
  order by k.chave,
           (k.atendida = 'TOTAL') desc,     -- resolvida vence
           k.data_empenho desc nulls last;  -- senão, a mais recente
end;
$$;

grant execute on function public.cartao_demandas_vinculadas(uuid) to anon;
