-- ════════════════════════════════════════════════════════════════════════
--  db/229 — EXCLUIR vínculo indicado pelo Relatório de Serviço
--  (sub-aba "Vínculos pelo Relatório" em analise-criminal, tabela
--   vinculo_crime_pendente, db/181)
--  Data: 2026-12-01
--
--  CONTEXTO: a sub-aba era só leitura. Aux P3 / Admin Geral precisam poder
--  EXCLUIR uma indicação errada. Como a tabela só concede SELECT a anon
--  (escrita é toda por RPC SECURITY DEFINER), a exclusão também é por RPC.
--
--  COMPORTAMENTO (decidido com o operador):
--   - status 'pendente'/'cancelada'  → apenas apaga a linha (nada foi efetivado).
--   - status 'auto'                  → apaga a linha E DESFAZ o vínculo: remove o
--     REDS do crime do array da operação (bd_operacoes.rat_referencia) ou da
--     visita (bd_visitas.bo_referencia), casando por dígitos (imune a separador).
--     Obs.: se o MESMO REDS também tiver sido vinculado por outra via/manual,
--     ele sai junto (o operador foi avisado disso na tela).
--
--  PERMISSÃO (dupla — front esconde o botão; aqui o backend barra de novo):
--   só Admin Geral (nivel_acesso='admin_geral') ou Aux P3 (funcao casa AUX P3).
--
--  Idempotente (create or replace). Rodar no Supabase (SQL Editor).
-- ════════════════════════════════════════════════════════════════════════

create or replace function public.vinculo_crime_excluir(
  p_token uuid,
  p_id    uuid
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_nivel  text;
  v_funcao text;
  r        public.vinculo_crime_pendente;
  v_desfez boolean := false;
begin
  -- sessão + permissão (espelha _vrPodeVer do front)
  select nivel_acesso, funcao into v_nivel, v_funcao
    from public._sessao_militar(p_token);
  if v_nivel is null then
    return jsonb_build_object('ok', false, 'erro', 'Sessão expirada. Faça login novamente.');
  end if;
  if not (v_nivel = 'admin_geral'
          or upper(coalesce(v_funcao,'')) ~ 'AUX\s*P?\s*3') then
    return jsonb_build_object('ok', false, 'erro', 'Permissão insuficiente (apenas Aux P3 / Admin Geral).');
  end if;

  select * into r from public.vinculo_crime_pendente where id = p_id;
  if r.id is null then
    return jsonb_build_object('ok', false, 'erro', 'Vínculo não encontrado (já excluído?).');
  end if;

  -- Se já estava efetivado, desfaz o vínculo no crime (remove o REDS do array).
  if r.status = 'auto' then
    if r.tipo = 'op' then
      update public.bd_operacoes o set
        rat_referencia = (
          select coalesce(array_agg(x), '{}'::text[])
            from unnest(coalesce(o.rat_referencia,'{}'::text[])) x
           where regexp_replace(x,'\D','','g') <> regexp_replace(r.crime_reds,'\D','','g')
        )
      where regexp_replace(o.numero_rat,'\D','','g')
          = regexp_replace(r.numero_proprio,'\D','','g');
    else
      update public.bd_visitas b set
        bo_referencia = (
          select coalesce(array_agg(x), '{}'::text[])
            from unnest(coalesce(b.bo_referencia,'{}'::text[])) x
           where regexp_replace(x,'\D','','g') <> regexp_replace(r.crime_reds,'\D','','g')
        )
      where regexp_replace(b.numero_bos,'\D','','g')
          = regexp_replace(r.numero_proprio,'\D','','g');
    end if;
    v_desfez := true;
  end if;

  delete from public.vinculo_crime_pendente where id = p_id;

  return jsonb_build_object('ok', true, 'id', p_id, 'status_anterior', r.status, 'desfez_vinculo', v_desfez);
end; $$;

grant execute on function public.vinculo_crime_excluir(uuid, uuid) to anon;

-- ════════════════════════════════════════════════════════════════════════
-- FIM. Idempotente. Rodar no SQL Editor.
-- ════════════════════════════════════════════════════════════════════════
