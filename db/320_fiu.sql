-- ══════════════════════════════════════════════════════════════════════
--  db/320 — FIU · Ficha de Ingresso na Unidade (Agência de Inteligência / P2)
--  Data: 2026-12-30
--
--  Cada militar envia sua FIU por DUAS vias (o painel aceita as duas):
--    • 'digital' — preenche o formulário no Painel e gera o PDF p/ assinar;
--                  os campos ficam em `dados` (jsonb).
--    • 'manual'  — baixa o modelo, preenche à mão, digitaliza e ANEXA.
--                  o arquivo vai pro Drive da INTELIGÊNCIA (si.8ciamamb,
--                  subpasta 'fiu'); aqui guardamos só o link/id.
--
--  Vigência ANUAL: EM DIA se a última ficha tem < 365 dias; senão VENCIDA;
--  PENDENTE se nunca enviou.
--
--  Gestão (listar/conferir/baixar/marcar físico): P2, P1 e Cmt Cia (+Admin).
--  Cada militar vê/gerencia só a PRÓPRIA ficha.
--
--  Carimbos na ficha: conferência da P2 (quem+quando), recebimento da via
--  física (quem+quando) e último download do anexo pela P2 (quem+quando+contagem).
--
--  Depende de 04_sessoes_e_militares_seguranca.sql (_sessao_militar),
--  102_efetivo.sql (_efetivo_pode, _posto_rank) e 278 (_eh_inteligencia).
--  Idempotente.
-- ══════════════════════════════════════════════════════════════════════

create table if not exists public.fiu_fichas (
  id                 uuid primary key default gen_random_uuid(),
  militar_id         uuid not null references public.militares(id) on delete cascade,
  origem             text not null default 'digital',   -- 'digital' | 'manual'
  dados              jsonb,                              -- campos do formulário (via digital)
  anexo_nome         text,
  anexo_drive_id     text,
  anexo_link         text,
  data_envio         timestamptz not null default now(),
  enviado_por_matricula text,
  enviado_por_nome      text,
  -- carimbo de conferência da P2
  conferido_em          timestamptz,
  conferido_por_matricula text,
  conferido_por_nome      text,
  -- recebimento da via física
  fisico_em             timestamptz,
  fisico_por_matricula  text,
  fisico_por_nome       text,
  -- último download do anexo pela P2
  download_em           timestamptz,
  download_por_matricula text,
  download_por_nome      text,
  downloads             int not null default 0,
  criado_em             timestamptz not null default now()
);
create index if not exists idx_fiu_militar on public.fiu_fichas(militar_id, data_envio desc);

-- ─── Quem gerencia a FIU: Admin, P2 (Intel), Aux P1 ou Cmt Cia ──────────
create or replace function public._pode_gerir_fiu(p_nivel text, p_funcao text)
returns boolean language sql immutable as $$
  select coalesce(p_nivel,'') in ('admin_geral','admin')
    or public._eh_inteligencia(p_funcao)                                      -- P2 (Cmt SI / Agente Intel / Aux P2)
    or (coalesce(p_funcao,'') ~* 'aux' and coalesce(p_funcao,'') ~* '\yp\s*1\y')               -- Aux P1
    or (coalesce(p_funcao,'') ~* '(cmt|comandante)' and coalesce(p_funcao,'') ~* '\ycia\y');   -- Cmt Cia
$$;

-- ─── Minha FIU (qualquer militar logado): dados de prefill + situação ───
create or replace function public.fiu_minha(p_token uuid)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_me record; v_m record; v_atual public.fiu_fichas; v_status text; v_hist jsonb;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão expirada. Faça login novamente.'; end if;

  select * into v_m from public.militares where id = v_me.id;

  select * into v_atual from public.fiu_fichas
    where militar_id = v_me.id order by data_envio desc limit 1;

  if v_atual.id is null then v_status := 'PENDENTE';
  elsif v_atual.data_envio >= now() - interval '365 days' then v_status := 'EM DIA';
  else v_status := 'VENCIDA'; end if;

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
      'grupamento_id', v_m.grupamento_id,
      'data_nascimento', v_m.data_nascimento,
      'telefone', coalesce(v_m.telefone_pessoal1, v_m.telefone_pessoal2, v_m.telefone_funcional),
      'end_logradouro', v_m.end_res_logradouro, 'end_numero', v_m.end_res_numero,
      'end_bairro', v_m.end_res_bairro, 'end_cidade', v_m.end_res_cidade
    ),
    'status', v_status,
    'atual', case when v_atual.id is null then null else to_jsonb(v_atual) end,
    'historico', v_hist
  );
end;
$$;

-- ─── Enviar/atualizar uma FIU ──────────────────────────────────────────
--  Por padrão é a PRÓPRIA ficha (militar resolvido pelo token). A P2/P1/Cmt
--  pode lançar por outro informando p_dados->>'militar_id'.
create or replace function public.fiu_enviar(p_token uuid, p_dados jsonb)
returns public.fiu_fichas
language plpgsql security definer set search_path = public as $$
declare v_me record; v_alvo uuid; v_row public.fiu_fichas;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão expirada. Faça login novamente.'; end if;

  v_alvo := nullif(p_dados->>'militar_id','')::uuid;
  if v_alvo is null or v_alvo = v_me.id then
    v_alvo := v_me.id;                                  -- própria ficha
  elsif not public._pode_gerir_fiu(v_me.nivel_acesso, v_me.funcao) then
    raise exception 'Você só pode enviar a sua própria FIU.';
  end if;

  insert into public.fiu_fichas
    (militar_id, origem, dados, anexo_nome, anexo_drive_id, anexo_link,
     enviado_por_matricula, enviado_por_nome)
  values (
    v_alvo,
    coalesce(nullif(p_dados->>'origem',''),'digital'),
    case when p_dados ? 'dados' and jsonb_typeof(p_dados->'dados')='object' then p_dados->'dados' else null end,
    nullif(p_dados->>'anexo_nome',''), nullif(p_dados->>'anexo_drive_id',''), nullif(p_dados->>'anexo_link',''),
    v_me.matricula, v_me.nome_completo
  ) returning * into v_row;

  return v_row;
end;
$$;

-- ─── Listar para gestão (P2 / P1 / Cmt Cia): 1 linha por militar ativo ──
create or replace function public.fiu_listar(p_token uuid)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_me record; v_out jsonb;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão expirada. Faça login novamente.'; end if;
  if not public._pode_gerir_fiu(v_me.nivel_acesso, v_me.funcao) then
    raise exception 'Controle de FIU restrito à P2, P1 e Cmt Cia.';
  end if;

  select coalesce(jsonb_agg(to_jsonb(t) order by t.grupamento_id nulls last, t.rank_posto, t.nome_completo), '[]'::jsonb)
    into v_out
  from (
    select m.id as militar_id, m.posto_graduacao, m.nome_completo, m.nome_guerra,
           m.matricula, m.grupamento_id, m.funcao,
           public._posto_rank(m.posto_graduacao) as rank_posto,
           f.id as ficha_id, f.origem, f.data_envio, (f.dados is not null) as tem_dados,
           f.anexo_link, f.anexo_drive_id, f.anexo_nome,
           f.enviado_por_nome,
           f.conferido_em, f.conferido_por_nome,
           f.fisico_em, f.fisico_por_nome,
           f.download_em, f.download_por_nome, f.downloads,
           case
             when f.id is null then 'PENDENTE'
             when f.data_envio >= now() - interval '365 days' then 'EM DIA'
             else 'VENCIDA'
           end as status
      from public.militares m
      left join lateral (
        select * from public.fiu_fichas ff
         where ff.militar_id = m.id order by ff.data_envio desc limit 1
      ) f on true
     where m.ativo = true
       and m.matricula_clean not in ('0000001','0000002','0000003','0000004')
  ) t;

  return v_out;
end;
$$;

-- ─── Ver uma ficha completa (dados do formulário) — P2 ou dono ─────────
create or replace function public.fiu_ver(p_token uuid, p_ficha_id uuid)
returns public.fiu_fichas
language plpgsql stable security definer set search_path = public as $$
declare v_me record; v_row public.fiu_fichas;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão expirada. Faça login novamente.'; end if;
  select * into v_row from public.fiu_fichas where id = p_ficha_id;
  if v_row.id is null then raise exception 'Ficha não encontrada.'; end if;
  if v_row.militar_id <> v_me.id and not public._pode_gerir_fiu(v_me.nivel_acesso, v_me.funcao) then
    raise exception 'Sem permissão para ver esta ficha.';
  end if;
  return v_row;
end;
$$;

-- ─── Carimbo: registrar download do anexo pela P2 ──────────────────────
create or replace function public.fiu_registrar_download(p_token uuid, p_ficha_id uuid)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_me record;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão expirada. Faça login novamente.'; end if;
  if not public._pode_gerir_fiu(v_me.nivel_acesso, v_me.funcao) then
    raise exception 'Ação restrita à P2, P1 e Cmt Cia.';
  end if;
  update public.fiu_fichas
     set download_em = now(), download_por_matricula = v_me.matricula,
         download_por_nome = v_me.nome_completo, downloads = downloads + 1
   where id = p_ficha_id;
  return jsonb_build_object('ok', true, 'em', now());
end;
$$;

-- ─── Carimbo de conferência da P2 (liga/desliga) ───────────────────────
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
       set conferido_em = now(), conferido_por_matricula = v_me.matricula, conferido_por_nome = v_me.nome_completo
     where id = p_ficha_id;
  else
    update public.fiu_fichas
       set conferido_em = null, conferido_por_matricula = null, conferido_por_nome = null
     where id = p_ficha_id;
  end if;
  return jsonb_build_object('ok', true);
end;
$$;

-- ─── Carimbo de recebimento da via física (liga/desliga) ───────────────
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
       set fisico_em = now(), fisico_por_matricula = v_me.matricula, fisico_por_nome = v_me.nome_completo
     where id = p_ficha_id;
  else
    update public.fiu_fichas
       set fisico_em = null, fisico_por_matricula = null, fisico_por_nome = null
     where id = p_ficha_id;
  end if;
  return jsonb_build_object('ok', true);
end;
$$;

-- ─── Excluir uma ficha (dono a própria; P2/P1/Cmt qualquer) ────────────
create or replace function public.fiu_excluir(p_token uuid, p_ficha_id uuid)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_me record; v_row public.fiu_fichas;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão expirada. Faça login novamente.'; end if;
  select * into v_row from public.fiu_fichas where id = p_ficha_id;
  if v_row.id is null then return jsonb_build_object('ok', true); end if;
  if v_row.militar_id <> v_me.id and not public._pode_gerir_fiu(v_me.nivel_acesso, v_me.funcao) then
    raise exception 'Sem permissão para excluir esta ficha.';
  end if;
  delete from public.fiu_fichas where id = p_ficha_id;
  return jsonb_build_object('ok', true);
end;
$$;

-- ─── Segurança: sem leitura direta (dados pessoais). Só pelas funções. ──
alter table public.fiu_fichas enable row level security;
-- (não criamos policy de select p/ anon: a tabela não é lida direto; as
--  funções SECURITY DEFINER acessam os dados com as devidas checagens.)

grant execute on function public._pode_gerir_fiu(text, text)             to anon;
grant execute on function public.fiu_minha(uuid)                         to anon;
grant execute on function public.fiu_enviar(uuid, jsonb)                 to anon;
grant execute on function public.fiu_listar(uuid)                        to anon;
grant execute on function public.fiu_ver(uuid, uuid)                     to anon;
grant execute on function public.fiu_registrar_download(uuid, uuid)      to anon;
grant execute on function public.fiu_conferir(uuid, uuid, boolean)       to anon;
grant execute on function public.fiu_fisico(uuid, uuid, boolean)         to anon;
grant execute on function public.fiu_excluir(uuid, uuid)                 to anon;

notify pgrst, 'reload schema';
