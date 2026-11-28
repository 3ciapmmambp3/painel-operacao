-- ══════════════════════════════════════════════════════════════════════
--  224 · Gestão de Cadastros da P3 — acesso do CMT CIA (+ Aux P3)
--
--  Os cadastros da P3 (Operações, Campos & Quesitos, PAF, FAPI) e o Controle
--  de OS eram restritos ao Admin Geral (OS: +Aux P3). Agora um helper único
--  _pode_cadastro_p3 libera: Admin Geral, Aux P3 e Cmt Cia (comando da Cia).
--  As funções abaixo foram extraídas das migrações originais (15/16/26/27)
--  com APENAS a condição do gate trocada — nada mais mudou.
--  Idempotente. Rodar no Supabase.
-- ══════════════════════════════════════════════════════════════════════

create or replace function public._pode_cadastro_p3(p_nivel text, p_funcao text)
returns boolean language sql immutable as $$
  select coalesce(p_nivel,'') = 'admin_geral'
      or lower(coalesce(p_funcao,'')) like 'aux p3%'
      or (coalesce(p_funcao,'') ~* '(cmt|comandante)' and coalesce(p_funcao,'') ~* '\ycia\y');
$$;

-- Controle de OS / PAF-OS: inclui o Cmt Cia (antes: admin_geral + aux p3)
create or replace function public._pode_gerenciar_os_paf(p_nivel text, p_funcao text)
returns boolean language sql immutable as $$
  select public._pode_cadastro_p3(p_nivel, p_funcao);
$$;

-- ── operacao_quesitos_salvar (gate → _pode_cadastro_p3) ──
create or replace function public.operacao_quesitos_salvar(p_token uuid, p_quesitos jsonb)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_me record;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  if not public._pode_cadastro_p3(v_me.nivel_acesso, v_me.funcao) then
    raise exception 'Sem permissão: os quesitos de operação são geridos pelo Admin Geral.';
  end if;
  if jsonb_typeof(p_quesitos) <> 'array' then
    raise exception 'Formato inválido (esperado um array de quesitos).';
  end if;
  update public.operacao_quesitos
     set quesitos = p_quesitos, atualizado_por = v_me.matricula, atualizado_em = now()
   where id = 'default';
  return jsonb_build_object('ok', true, 'total', jsonb_array_length(p_quesitos));
end;
$$;

-- ── operacao_salvar (gate → _pode_cadastro_p3) ──
create or replace function public.operacao_salvar(p_token uuid, p_dados jsonb)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_me record; v_row public.operacoes%rowtype; v_id uuid; v_nome text;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  if not public._pode_cadastro_p3(v_me.nivel_acesso, v_me.funcao) then
    raise exception 'Sem permissão: o cadastro de operações é do Admin Geral.';
  end if;
  v_nome := nullif(trim(p_dados->>'nome'),'');
  if v_nome is null then raise exception 'Informe o nome da operação.'; end if;
  v_id := nullif(p_dados->>'id','')::uuid;

  if v_id is null then
    insert into public.operacoes (nome, inicio, final, observacao, ativo, atualizado_por)
    values (v_nome, nullif(p_dados->>'inicio','')::date, nullif(p_dados->>'final','')::date,
            nullif(p_dados->>'observacao',''), coalesce((p_dados->>'ativo')::boolean,true), v_me.matricula)
    returning * into v_row;
  else
    update public.operacoes set
      nome = v_nome,
      inicio = nullif(p_dados->>'inicio','')::date,
      final  = nullif(p_dados->>'final','')::date,
      observacao = nullif(p_dados->>'observacao',''),
      ativo = coalesce((p_dados->>'ativo')::boolean, ativo),
      atualizado_por = v_me.matricula, atualizado_em = now()
    where id = v_id
    returning * into v_row;
  end if;
  return to_jsonb(v_row);
end;
$$;

-- ── operacao_remover (gate → _pode_cadastro_p3) ──
create or replace function public.operacao_remover(p_token uuid, p_id uuid, p_hard boolean default false)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_me record;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  if not public._pode_cadastro_p3(v_me.nivel_acesso, v_me.funcao) then
    raise exception 'Sem permissão: o cadastro de operações é do Admin Geral.';
  end if;
  if coalesce(p_hard,false) then
    delete from public.operacoes where id = p_id;
    return jsonb_build_object('ok', true, 'hard', true);
  end if;
  update public.operacoes set ativo=false, atualizado_por=v_me.matricula, atualizado_em=now() where id = p_id;
  return jsonb_build_object('ok', true, 'hard', false);
end;
$$;

-- ── paf_fapi_salvar (gate → _pode_cadastro_p3) ──
create or replace function public.paf_fapi_salvar(p_token uuid, p_dados jsonb)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_me record; v_row public.operacoes_paf_fapi%rowtype;
  v_id uuid; v_tipo text; v_idop text; v_pel int[];
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  if not public._pode_cadastro_p3(v_me.nivel_acesso, v_me.funcao) then
    raise exception 'Sem permissão: o cadastro de PAF/FAPI é do Admin Geral.';
  end if;

  v_tipo := upper(nullif(trim(p_dados->>'tipo'),''));
  if v_tipo is null or v_tipo not in ('PAF','FAPI') then
    raise exception 'Tipo inválido (use PAF ou FAPI).';
  end if;
  v_idop := nullif(trim(p_dados->>'id_operacao'),'');
  if v_idop is null then raise exception 'Informe o ID da Operação.'; end if;

  -- pelotoes: jsonb array [1,2,3] -> int[]  (vazio se ausente)
  v_pel := coalesce(
    (select array_agg(x::int)
       from jsonb_array_elements_text(coalesce(p_dados->'pelotoes','[]'::jsonb)) as t(x)
       where x ~ '^\d+$'),
    '{}'::int[]
  );

  v_id := nullif(p_dados->>'id','')::uuid;

  if v_id is null then
    insert into public.operacoes_paf_fapi
      (tipo, id_operacao, nome, pelotoes, inicio, final, ativo, atualizado_por)
    values
      (v_tipo, v_idop, nullif(trim(p_dados->>'nome'),''), v_pel,
       nullif(p_dados->>'inicio','')::date, nullif(p_dados->>'final','')::date,
       coalesce((p_dados->>'ativo')::boolean, true), v_me.matricula)
    returning * into v_row;
  else
    update public.operacoes_paf_fapi set
      tipo = v_tipo,
      id_operacao = v_idop,
      nome = nullif(trim(p_dados->>'nome'),''),
      pelotoes = v_pel,
      inicio = nullif(p_dados->>'inicio','')::date,
      final  = nullif(p_dados->>'final','')::date,
      ativo = coalesce((p_dados->>'ativo')::boolean, ativo),
      atualizado_por = v_me.matricula, atualizado_em = now()
    where id = v_id
    returning * into v_row;
  end if;
  return to_jsonb(v_row);
end;
$$;

-- ── paf_fapi_remover (gate → _pode_cadastro_p3) ──
create or replace function public.paf_fapi_remover(p_token uuid, p_id uuid, p_hard boolean default false)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_me record;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  if not public._pode_cadastro_p3(v_me.nivel_acesso, v_me.funcao) then
    raise exception 'Sem permissão: o cadastro de PAF/FAPI é do Admin Geral.';
  end if;
  if coalesce(p_hard,false) then
    delete from public.operacoes_paf_fapi where id = p_id;
    return jsonb_build_object('ok', true, 'hard', true);
  end if;
  update public.operacoes_paf_fapi set ativo=false, atualizado_por=v_me.matricula, atualizado_em=now()
  where id = p_id;
  return jsonb_build_object('ok', true, 'hard', false);
end;
$$;

-- ── fapi_alvo_salvar (gate → _pode_cadastro_p3) ──
create or replace function public.fapi_alvo_salvar(p_token uuid, p_dados jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_me record; v_row public.fapi_alvos%rowtype; v_id uuid;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  if not public._pode_cadastro_p3(v_me.nivel_acesso, v_me.funcao) then
    raise exception 'Sem permissão: o cadastro de FAPI é do Admin Geral.';
  end if;
  v_id := nullif(p_dados->>'id','')::uuid;
  if v_id is null then
    insert into public.fapi_alvos (operacao_id, id_alvo, razao_social, cnpj, municipio, atualizado_por)
    values (nullif(p_dados->>'operacao_id','')::uuid, nullif(trim(p_dados->>'id_alvo'),''),
            nullif(trim(p_dados->>'razao_social'),''), nullif(trim(p_dados->>'cnpj'),''),
            nullif(trim(p_dados->>'municipio'),''), v_me.matricula)
    returning * into v_row;
  else
    update public.fapi_alvos set
      operacao_id = coalesce(nullif(p_dados->>'operacao_id','')::uuid, operacao_id),
      id_alvo = nullif(trim(p_dados->>'id_alvo'),''),
      razao_social = nullif(trim(p_dados->>'razao_social'),''),
      cnpj = nullif(trim(p_dados->>'cnpj'),''),
      municipio = nullif(trim(p_dados->>'municipio'),''),
      atualizado_por = v_me.matricula, atualizado_em = now()
    where id = v_id returning * into v_row;
  end if;
  return to_jsonb(v_row);
end;
$$;

-- ── fapi_alvos_importar (gate → _pode_cadastro_p3) ──
create or replace function public.fapi_alvos_importar(p_token uuid, p_operacao_id uuid, p_linhas jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_me record; v_l jsonb; v_n int := 0;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  if not public._pode_cadastro_p3(v_me.nivel_acesso, v_me.funcao) then
    raise exception 'Sem permissão: o cadastro de FAPI é do Admin Geral.';
  end if;
  if p_operacao_id is null then raise exception 'Informe a campanha (operacao_id).'; end if;
  for v_l in select * from jsonb_array_elements(coalesce(p_linhas,'[]'::jsonb)) loop
    if nullif(trim(coalesce(v_l->>'id_alvo', v_l->>'municipio','')),'') is null then continue; end if;
    insert into public.fapi_alvos (operacao_id, id_alvo, razao_social, cnpj, municipio, atualizado_por)
    values (p_operacao_id, nullif(trim(v_l->>'id_alvo'),''), nullif(trim(v_l->>'razao_social'),''),
            nullif(trim(v_l->>'cnpj'),''), nullif(trim(v_l->>'municipio'),''), v_me.matricula);
    v_n := v_n + 1;
  end loop;
  return jsonb_build_object('ok', true, 'importados', v_n);
end;
$$;

-- ── fapi_alvo_remover (gate → _pode_cadastro_p3) ──
create or replace function public.fapi_alvo_remover(p_token uuid, p_id uuid, p_hard boolean default false)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_me record;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  if not public._pode_cadastro_p3(v_me.nivel_acesso, v_me.funcao) then
    raise exception 'Sem permissão: o cadastro de FAPI é do Admin Geral.';
  end if;
  if coalesce(p_hard,false) then
    delete from public.fapi_alvos where id = p_id;
    return jsonb_build_object('ok', true, 'hard', true);
  end if;
  update public.fapi_alvos set ativo=false, atualizado_por=v_me.matricula, atualizado_em=now() where id = p_id;
  return jsonb_build_object('ok', true, 'hard', false);
end;
$$;

notify pgrst, 'reload schema';
