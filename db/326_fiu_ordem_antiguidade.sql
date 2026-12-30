-- ══════════════════════════════════════════════════════════════════════
--  db/326 — FIU · lista na MESMA ordem do Efetivo (P1): por antiguidade.
--
--  O Controle de FIU passa a ordenar igual ao efetivo_listar (db/222/317):
--    order by ord_antig, rank_posto, ultima_promocao nulls last, matricula_clean
--  onde ord_antig = coalesce(antiguidade_ordem, 999999).
--
--  Substitui fiu_listar (db/325) só na ordenação + campos de ordenação.
--  Rodar DEPOIS do db/325. Idempotente.
-- ══════════════════════════════════════════════════════════════════════

create or replace function public.fiu_listar(p_token uuid)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_me record; v_out jsonb; v_camp public.fiu_campanha;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão expirada. Faça login novamente.'; end if;
  if not public._pode_gerir_fiu(v_me.nivel_acesso, v_me.funcao) then
    raise exception 'Controle de FIU restrito à P2, P1 e Cmt Cia.';
  end if;
  v_camp := public._fiu_campanha_vigente();

  select coalesce(jsonb_agg(to_jsonb(t) order by t.ord_antig, t.rank_posto, t.ultima_promocao nulls last, t.matricula_clean), '[]'::jsonb)
    into v_out
  from (
    select m.id as militar_id, m.posto_graduacao, m.nome_completo, m.nome_guerra,
           m.matricula, m.matricula_clean, m.grupamento_id, m.funcao,
           public._posto_rank(m.posto_graduacao) as rank_posto,
           coalesce(m.antiguidade_ordem, 999999) as ord_antig, m.ultima_promocao,
           f.id as ficha_id, f.origem, f.data_envio, (f.dados is not null) as tem_dados,
           f.anexo_link, f.anexo_drive_id, f.anexo_nome, f.enviado_por_nome,
           f.conferido_em, f.conferido_por_nome, f.conferido_por_posto, f.conferido_por_matricula,
           f.fisico_em, f.fisico_por_nome, f.fisico_por_posto, f.fisico_por_matricula,
           f.download_em, f.download_por_nome, f.downloads,
           case
             when v_camp.id is not null then
               case
                 when f.id is not null and (f.campanha_id = v_camp.id or f.data_envio >= v_camp.inicio::timestamptz) then 'EM DIA'
                 when v_camp.aberta and current_date <= v_camp.fim then 'PENDENTE'
                 else 'VENCIDA'
               end
             when f.id is null then 'PENDENTE'
             when f.data_envio >= now() - interval '365 days' then 'EM DIA'
             else 'VENCIDA'
           end as status
      from public.militares m
      left join lateral (
        select * from public.fiu_fichas ff where ff.militar_id = m.id order by ff.data_envio desc limit 1
      ) f on true
     where m.ativo = true
       and m.matricula_clean not in ('0000001','0000002','0000003','0000004')
       and coalesce(m.categoria,'militar') <> 'colaborador'
  ) t;

  return v_out;
end;
$$;

grant execute on function public.fiu_listar(uuid) to anon;

notify pgrst, 'reload schema';
