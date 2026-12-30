-- ══════════════════════════════════════════════════════════════════════
--  db/323 — FIU · carimbos de recebimento com POSTO/GRADUAÇÃO e Nº PM
--           de quem confere (P2) e de quem recebe a via física.
--
--  Antes guardávamos só nome + matrícula. Agora o carimbo também registra
--  o posto/graduação, para identificar melhor o responsável. A matrícula
--  (Nº PM) já existia nas colunas; passa a ser devolvida pelo fiu_listar.
--
--  Rodar DEPOIS do db/320 e db/321. Idempotente — substitui
--  fiu_conferir / fiu_fisico / fiu_listar.
-- ══════════════════════════════════════════════════════════════════════

alter table public.fiu_fichas add column if not exists conferido_por_posto text;
alter table public.fiu_fichas add column if not exists fisico_por_posto    text;

-- ─── Conferência da P2: agora carimba também o posto/graduação ─────────
create or replace function public.fiu_conferir(p_token uuid, p_ficha_id uuid, p_ok boolean default true)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_me record;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão expirada. Faça login novamente.'; end if;
  if not public._pode_gerir_fiu(v_me.nivel_acesso, v_me.funcao) then
    raise exception 'Conferência restrita à P2, P1 e Cmt Cia.';
  end if;
  if p_ok then
    update public.fiu_fichas
       set conferido_em = now(), conferido_por_matricula = v_me.matricula,
           conferido_por_nome = v_me.nome_completo, conferido_por_posto = v_me.posto_graduacao
     where id = p_ficha_id;
  else
    update public.fiu_fichas
       set conferido_em = null, conferido_por_matricula = null,
           conferido_por_nome = null, conferido_por_posto = null
     where id = p_ficha_id;
  end if;
  return jsonb_build_object('ok', true);
end;
$$;

-- ─── Recebimento da via física: agora carimba também o posto/graduação ─
create or replace function public.fiu_fisico(p_token uuid, p_ficha_id uuid, p_recebido boolean default true)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_me record;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão expirada. Faça login novamente.'; end if;
  if not public._pode_gerir_fiu(v_me.nivel_acesso, v_me.funcao) then
    raise exception 'Ação restrita à P2, P1 e Cmt Cia.';
  end if;
  if p_recebido then
    update public.fiu_fichas
       set fisico_em = now(), fisico_por_matricula = v_me.matricula,
           fisico_por_nome = v_me.nome_completo, fisico_por_posto = v_me.posto_graduacao
     where id = p_ficha_id;
  else
    update public.fiu_fichas
       set fisico_em = null, fisico_por_matricula = null,
           fisico_por_nome = null, fisico_por_posto = null
     where id = p_ficha_id;
  end if;
  return jsonb_build_object('ok', true);
end;
$$;

-- ─── fiu_listar (db/321 + posto/matrícula de quem conferiu/recebeu) ────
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

  select coalesce(jsonb_agg(to_jsonb(t) order by t.grupamento_id nulls last, t.rank_posto, t.nome_completo), '[]'::jsonb)
    into v_out
  from (
    select m.id as militar_id, m.posto_graduacao, m.nome_completo, m.nome_guerra,
           m.matricula, m.grupamento_id, m.funcao,
           public._posto_rank(m.posto_graduacao) as rank_posto,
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
  ) t;

  return v_out;
end;
$$;

grant execute on function public.fiu_conferir(uuid, uuid, boolean)       to anon;
grant execute on function public.fiu_fisico(uuid, uuid, boolean)         to anon;
grant execute on function public.fiu_listar(uuid)                        to anon;

notify pgrst, 'reload schema';
