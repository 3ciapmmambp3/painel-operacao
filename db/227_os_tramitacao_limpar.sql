-- ══════════════════════════════════════════════════════════════════════
--  227 · Controle de OS — limpar repetições do histórico de tramitação
--
--  Durante testes (reencaminhar várias vezes) o os_tramitacao acumula linhas
--  repetidas da mesma etapa. Esta RPC mantém, por etapa, APENAS a linha mais
--  ANTIGA (primeira ocorrência real) e apaga as repetições de uma OS.
--  Restrito a Aux P3 / Admin Geral / Cmt Cia (_pode_gerenciar_os_paf).
--  Idempotente. Depende de db/207/210/224.
-- ══════════════════════════════════════════════════════════════════════

create or replace function public.os_tramitacao_limpar(p_token uuid, p_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_me record; v_antes int; v_depois int;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  if not public._pode_gerenciar_os_paf(v_me.nivel_acesso, v_me.funcao) then
    raise exception 'Sem permissão.'; end if;

  select count(*) into v_antes from public.os_tramitacao where os_id = p_id;

  -- mantém, por etapa, só a PRIMEIRA ocorrência (menor criado_em; desempate por id)
  delete from public.os_tramitacao t
   where t.os_id = p_id
     and t.id not in (
       select distinct on (etapa) id
         from public.os_tramitacao
        where os_id = p_id
        order by etapa, criado_em asc, id asc
     );

  select count(*) into v_depois from public.os_tramitacao where os_id = p_id;
  return jsonb_build_object('ok', true, 'removidas', v_antes - v_depois, 'restantes', v_depois);
end $$;
grant execute on function public.os_tramitacao_limpar(uuid, uuid) to anon, authenticated;

notify pgrst, 'reload schema';
