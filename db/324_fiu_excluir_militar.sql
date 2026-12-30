-- ══════════════════════════════════════════════════════════════════════
--  db/324 — FIU · excluir TODAS as fichas de um militar (reset ao original)
--
--  Como fiu_enviar insere uma nova linha a cada envio, um militar pode
--  acumular várias fichas (reenvios). Para "voltar ao estado original"
--  (PENDENTE) e reenviar, apagamos todas as fichas daquele militar de uma
--  vez — e não só a última (fiu_excluir, que remove 1 ficha).
--
--  Permissão: o próprio militar (sua FIU) ou a gestão (P2 / P1 / Cmt Cia).
--  Rodar DEPOIS do db/320. Idempotente.
-- ══════════════════════════════════════════════════════════════════════

create or replace function public.fiu_excluir_militar(p_token uuid, p_militar_id uuid)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_me record; v_alvo uuid; v_n int;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão expirada. Faça login novamente.'; end if;

  v_alvo := coalesce(p_militar_id, v_me.id);
  if v_alvo <> v_me.id and not public._pode_gerir_fiu(v_me.nivel_acesso, v_me.funcao) then
    raise exception 'Sem permissão para excluir a FIU deste militar.';
  end if;

  delete from public.fiu_fichas where militar_id = v_alvo;
  get diagnostics v_n = row_count;
  return jsonb_build_object('ok', true, 'removidas', v_n);
end;
$$;

grant execute on function public.fiu_excluir_militar(uuid, uuid) to anon;

notify pgrst, 'reload schema';
