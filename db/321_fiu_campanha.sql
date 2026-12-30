-- ══════════════════════════════════════════════════════════════════════
--  db/321 — FIU · campanha de preenchimento (prazo início/fim), igual à
--           atualização cadastral da P1 (db/175). O Aux P2 abre uma janela
--           com data de INÍCIO e FIM; durante ela, quem não enviou a FIU
--           fica PENDENTE; passado o fim (ou campanha fechada) → VENCIDA;
--           quem enviou NESTA campanha → EM DIA.
--
--  Sem campanha aberta, cai na regra anual (última FIU < 365 dias).
--
--  Rodar DEPOIS do db/320. Idempotente — substitui fiu_enviar/minha/listar.
-- ══════════════════════════════════════════════════════════════════════

alter table public.fiu_fichas add column if not exists campanha_id uuid;

create table if not exists public.fiu_campanha (
  id          uuid primary key default gen_random_uuid(),
  inicio      date not null,
  fim         date not null,
  aberta      boolean not null default true,
  mensagem    text,
  criada_por  uuid,
  criada_em   timestamptz not null default now(),
  fechada_em  timestamptz
);

-- Campanha vigente (a aberta mais recente; senão a última criada). Interna.
create or replace function public._fiu_campanha_vigente()
returns public.fiu_campanha language sql stable security definer set search_path = public as $$
  select * from public.fiu_campanha
   order by aberta desc, criada_em desc
   limit 1;
$$;

-- ─── Abrir janela de preenchimento (Aux P2 / P1 / Cmt Cia / Admin) ──────
create or replace function public.fiu_campanha_abrir(p_token uuid, p_inicio date, p_fim date, p_mensagem text default null)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_me record; v_id uuid;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão expirada. Faça login novamente.'; end if;
  if not public._pode_gerir_fiu(v_me.nivel_acesso, v_me.funcao) then
    raise exception 'Abrir período restrito à P2, P1 e Cmt Cia.';
  end if;
  if p_inicio is null or p_fim is null then raise exception 'Informe início e fim do período.'; end if;
  if p_fim < p_inicio then raise exception 'O fim não pode ser antes do início.'; end if;
  update public.fiu_campanha set aberta = false, fechada_em = now() where aberta = true;
  insert into public.fiu_campanha (inicio, fim, mensagem, criada_por)
    values (p_inicio, p_fim, nullif(btrim(p_mensagem),''), v_me.id)
    returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id);
end;
$$;

create or replace function public.fiu_campanha_fechar(p_token uuid)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_me record;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão expirada. Faça login novamente.'; end if;
  if not public._pode_gerir_fiu(v_me.nivel_acesso, v_me.funcao) then
    raise exception 'Fechar período restrito à P2, P1 e Cmt Cia.';
  end if;
  update public.fiu_campanha set aberta = false, fechada_em = now() where aberta = true;
  return jsonb_build_object('ok', true);
end;
$$;

-- Campanha atual (para o painel de controle). Devolve null se nunca houve.
create or replace function public.fiu_campanha_atual(p_token uuid)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_me record; c public.fiu_campanha;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão expirada. Faça login novamente.'; end if;
  c := public._fiu_campanha_vigente();
  if c.id is null then return null; end if;
  return jsonb_build_object('id', c.id, 'inicio', c.inicio, 'fim', c.fim, 'aberta', c.aberta,
    'mensagem', c.mensagem, 'criada_em', c.criada_em,
    'dentro_prazo', (c.aberta and current_date between c.inicio and c.fim));
end;
$$;

-- ─── fiu_enviar (db/320 + carimba a campanha vigente) ──────────────────
create or replace function public.fiu_enviar(p_token uuid, p_dados jsonb)
returns public.fiu_fichas
language plpgsql security definer set search_path = public as $$
declare v_me record; v_alvo uuid; v_row public.fiu_fichas; v_camp public.fiu_campanha;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão expirada. Faça login novamente.'; end if;

  v_alvo := nullif(p_dados->>'militar_id','')::uuid;
  if v_alvo is null or v_alvo = v_me.id then
    v_alvo := v_me.id;
  elsif not public._pode_gerir_fiu(v_me.nivel_acesso, v_me.funcao) then
    raise exception 'Você só pode enviar a sua própria FIU.';
  end if;

  v_camp := public._fiu_campanha_vigente();

  insert into public.fiu_fichas
    (militar_id, origem, dados, anexo_nome, anexo_drive_id, anexo_link,
     enviado_por_matricula, enviado_por_nome, campanha_id)
  values (
    v_alvo,
    coalesce(nullif(p_dados->>'origem',''),'digital'),
    case when p_dados ? 'dados' and jsonb_typeof(p_dados->'dados')='object' then p_dados->'dados' else null end,
    nullif(p_dados->>'anexo_nome',''), nullif(p_dados->>'anexo_drive_id',''), nullif(p_dados->>'anexo_link',''),
    v_me.matricula, v_me.nome_completo,
    case when v_camp.id is not null and v_camp.aberta then v_camp.id else null end
  ) returning * into v_row;

  return v_row;
end;
$$;

-- ─── fiu_minha (db/320 + situação pela campanha + payload da janela) ────
create or replace function public.fiu_minha(p_token uuid)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_me record; v_m record; v_atual public.fiu_fichas; v_camp public.fiu_campanha; v_status text; v_hist jsonb;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão expirada. Faça login novamente.'; end if;

  select * into v_m from public.militares where id = v_me.id;
  select * into v_atual from public.fiu_fichas where militar_id = v_me.id order by data_envio desc limit 1;
  v_camp := public._fiu_campanha_vigente();

  if v_camp.id is not null then
    if v_atual.id is not null and (v_atual.campanha_id = v_camp.id or v_atual.data_envio >= v_camp.inicio::timestamptz) then
      v_status := 'EM DIA';
    elsif v_camp.aberta and current_date <= v_camp.fim then
      v_status := 'PENDENTE';
    else
      v_status := 'VENCIDA';
    end if;
  else
    if v_atual.id is null then v_status := 'PENDENTE';
    elsif v_atual.data_envio >= now() - interval '365 days' then v_status := 'EM DIA';
    else v_status := 'VENCIDA'; end if;
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
           'id', f.id, 'origem', f.origem, 'data_envio', f.data_envio,
           'anexo_link', f.anexo_link, 'tem_dados', (f.dados is not null),
           'conferido_em', f.conferido_em, 'fisico_em', f.fisico_em
         ) order by f.data_envio desc), '[]'::jsonb)
    into v_hist from public.fiu_fichas f where f.militar_id = v_me.id;

  return jsonb_build_object(
    'me', jsonb_build_object(
      'militar_id', v_m.id, 'nome_completo', v_m.nome_completo,
      'posto_graduacao', v_m.posto_graduacao, 'matricula', v_m.matricula,
      'grupamento_id', v_m.grupamento_id, 'data_nascimento', v_m.data_nascimento,
      'telefone', coalesce(v_m.telefone_pessoal1, v_m.telefone_pessoal2, v_m.telefone_funcional),
      'end_logradouro', v_m.end_res_logradouro, 'end_numero', v_m.end_res_numero,
      'end_bairro', v_m.end_res_bairro, 'end_cidade', v_m.end_res_cidade
    ),
    'status', v_status,
    'campanha', case when v_camp.id is null then null else jsonb_build_object(
      'inicio', v_camp.inicio, 'fim', v_camp.fim, 'aberta', v_camp.aberta, 'mensagem', v_camp.mensagem,
      'dentro_prazo', (v_camp.aberta and current_date between v_camp.inicio and v_camp.fim)) end,
    'atual', case when v_atual.id is null then null else to_jsonb(v_atual) end,
    'historico', v_hist
  );
end;
$$;

-- ─── fiu_listar (db/320 + situação pela campanha) ──────────────────────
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
           f.conferido_em, f.conferido_por_nome, f.fisico_em, f.fisico_por_nome,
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

grant execute on function public._fiu_campanha_vigente()                 to anon;
grant execute on function public.fiu_campanha_abrir(uuid, date, date, text) to anon;
grant execute on function public.fiu_campanha_fechar(uuid)               to anon;
grant execute on function public.fiu_campanha_atual(uuid)                to anon;
grant execute on function public.fiu_enviar(uuid, jsonb)                 to anon;
grant execute on function public.fiu_minha(uuid)                         to anon;
grant execute on function public.fiu_listar(uuid)                        to anon;

notify pgrst, 'reload schema';
