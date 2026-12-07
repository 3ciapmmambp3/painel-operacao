-- ════════════════════════════════════════════════════════════════════════
-- 235_srai_situacao_processo.sql
--
-- Novo campo gerido pelo SRAI: SITUAÇÃO DO PROCESSO (acompanhamento), como a
-- coluna de status da planilha do Google. Valores usados: Aguardando
-- Cientificação, Cientificado, Defesa Tempestiva, PECMA, Advertência
-- Regularizada, Cancelado (texto livre — o front oferece a lista).
--
-- O SRAI atualiza no drawer (srai_salvar). Também vem na importação da planilha.
--
-- Depende de: 232, 233, 234. Idempotente. Rodar no SQL Editor (depois do 234).
-- ════════════════════════════════════════════════════════════════════════

alter table public.srai_autos add column if not exists situacao text;


/* ─── Listagem: devolve também situacao ──────────────────────────────── */
create or replace function public.srai_listar(p_token uuid, p_filtros jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_me     record;
  v_rows   jsonb;
  v_status text := nullif(p_filtros->>'status','');
  v_grup   text := nullif(p_filtros->>'grupamento','');
  v_ano    int  := nullif(p_filtros->>'ano','')::int;
  v_mes    int  := nullif(p_filtros->>'mes','')::int;
  v_busca  text := nullif(btrim(p_filtros->>'busca'),'');
  v_tot    int; v_pend int; v_conc int;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  if not public._srai_pode(v_me.nivel_acesso, v_me.funcao) then
    raise exception 'Sem permissão (seção SRAI).'; end if;

  select count(*),
         count(*) filter (where data_postagem is not null and data_cientificacao is not null),
         count(*) filter (where not (data_postagem is not null and data_cientificacao is not null))
    into v_tot, v_conc, v_pend
    from public.srai_autos s
   where (v_grup  is null or s.grupamento ilike '%'||v_grup||'%')
     and (v_ano   is null or extract(year  from s.data_relatorio) = v_ano)
     and (v_mes   is null or extract(month from s.data_relatorio) = v_mes)
     and (v_busca is null or s.numero_auto ilike '%'||v_busca||'%'
          or coalesce(s.numero_reds,'') ilike '%'||v_busca||'%'
          or coalesce(s.numero_ato,'')  ilike '%'||v_busca||'%');

  select coalesce(jsonb_agg(to_jsonb(t) order by t.data_relatorio desc nulls last, t.numero_auto), '[]'::jsonb)
    into v_rows
  from (
    select s.id, s.relatorio_id, s.categoria, s.numero_auto, s.data_auto,
           s.numero_reds, s.numero_ato, s.grupamento, s.data_relatorio,
           s.comandante, s.motorista, s.patrulheiros, s.equipe,
           s.tipo_cientificacao, s.bens_apreendidos, s.bens_descricao, s.penalidade_advertencia,
           s.situacao,
           s.codigo_postagem, s.data_postagem, s.data_cientificacao, s.data_envio_mp, s.obs,
           s.anexo_link, s.anexo_nome, s.origem, s.nr_pm, s.origem_militar,
           s.preenchido_por_nome, s.preenchido_em, s.notificado_em,
           case when s.data_postagem is not null and s.data_cientificacao is not null
                then 'concluido' else 'pendente' end as status
      from public.srai_autos s
     where (v_grup  is null or s.grupamento ilike '%'||v_grup||'%')
       and (v_ano   is null or extract(year  from s.data_relatorio) = v_ano)
       and (v_mes   is null or extract(month from s.data_relatorio) = v_mes)
       and (v_busca is null or s.numero_auto ilike '%'||v_busca||'%'
            or coalesce(s.numero_reds,'') ilike '%'||v_busca||'%'
            or coalesce(s.numero_ato,'')  ilike '%'||v_busca||'%')
  ) t
  where (v_status is null or t.status = v_status);

  return jsonb_build_object('ok', true,
    'rows', v_rows,
    'kpis', jsonb_build_object('total', v_tot, 'pendentes', v_pend, 'concluidos', v_conc));
end $$;
grant execute on function public.srai_listar(uuid, jsonb) to anon;


/* ─── srai_salvar: aceita situacao ───────────────────────────────────── */
create or replace function public.srai_salvar(p_token uuid, p_id uuid, p_dados jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_me record; v_before record; v_after record; v_notif boolean := false;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  if not public._srai_pode(v_me.nivel_acesso, v_me.funcao) then
    raise exception 'Sem permissão (seção SRAI).'; end if;

  select * into v_before from public.srai_autos where id = p_id;
  if v_before.id is null then raise exception 'Registro não encontrado.'; end if;

  update public.srai_autos set
    tipo_cientificacao     = nullif(p_dados->>'tipo_cientificacao',''),
    penalidade_advertencia = nullif(p_dados->>'penalidade_advertencia',''),
    bens_apreendidos       = nullif(p_dados->>'bens_apreendidos',''),
    bens_descricao         = nullif(p_dados->>'bens_descricao',''),
    situacao               = nullif(p_dados->>'situacao',''),
    codigo_postagem    = nullif(p_dados->>'codigo_postagem',''),
    data_postagem      = public._srai_data(p_dados->>'data_postagem'),
    data_cientificacao = public._srai_data(p_dados->>'data_cientificacao'),
    data_envio_mp      = public._srai_data(p_dados->>'data_envio_mp'),
    numero_ato         = coalesce(nullif(p_dados->>'numero_ato',''), numero_ato),
    obs                = nullif(p_dados->>'obs',''),
    anexo_link         = coalesce(nullif(p_dados->>'anexo_link',''), anexo_link),
    anexo_path         = coalesce(nullif(p_dados->>'anexo_path',''), anexo_path),
    anexo_nome         = coalesce(nullif(p_dados->>'anexo_nome',''), anexo_nome),
    preenchido_por_matricula = v_me.matricula,
    preenchido_por_nome      = coalesce(v_me.nome_guerra, v_me.nome_completo),
    preenchido_em            = now(),
    atualizado_em            = now()
  where id = p_id
  returning * into v_after;

  if v_after.data_postagem is not null
     and v_after.data_cientificacao is not null
     and v_after.notificado_em is null then
    update public.srai_autos set notificado_em = now() where id = p_id;
    v_notif := true;
  end if;

  insert into public.srai_autos_log (srai_auto_id, acao, dados, por_matricula, por_nome)
  values (p_id, case when v_notif then 'preenchido+notificado' else 'preenchido' end,
    jsonb_build_object(
      'situacao',           v_after.situacao,
      'tipo_cientificacao', v_after.tipo_cientificacao,
      'penalidade',         v_after.penalidade_advertencia,
      'codigo_postagem',    v_after.codigo_postagem,
      'data_postagem',      v_after.data_postagem,
      'data_cientificacao', v_after.data_cientificacao),
    v_me.matricula, coalesce(v_me.nome_guerra, v_me.nome_completo));

  return jsonb_build_object('ok', true, 'notificado', v_notif,
    'status', case when v_after.data_postagem is not null and v_after.data_cientificacao is not null
                   then 'concluido' else 'pendente' end);
end $$;
grant execute on function public.srai_salvar(uuid, uuid, jsonb) to anon;


/* ─── srai_importar: traz também a situacao (coluna de status da planilha) ─ */
create or replace function public.srai_importar(p_token uuid, p_linhas jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_me  record;
  v_ln  jsonb;
  v_num text;
  v_ins int := 0; v_skip int := 0;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  if not public._srai_pode(v_me.nivel_acesso, v_me.funcao) then
    raise exception 'Sem permissão (seção SRAI).'; end if;

  for v_ln in select * from jsonb_array_elements(coalesce(p_linhas,'[]'::jsonb)) loop
    v_num := btrim(coalesce(v_ln->>'numero_auto',''));
    if v_num = '' then v_skip := v_skip + 1; continue; end if;

    insert into public.srai_autos (
      relatorio_id, numero_auto, data_auto, data_relatorio, numero_reds,
      grupamento, nr_pm, origem_militar, tipo_cientificacao, situacao,
      codigo_postagem, data_postagem, data_cientificacao, data_envio_mp,
      origem, preenchido_por_matricula, preenchido_por_nome, preenchido_em
    ) values (
      null, v_num,
      public._srai_data(v_ln->>'data_auto'), public._srai_data(v_ln->>'data_auto'),
      nullif(v_ln->>'numero_reds',''),
      nullif(v_ln->>'grupamento',''), nullif(v_ln->>'nr_pm',''), nullif(v_ln->>'origem_militar',''),
      nullif(v_ln->>'tipo_cientificacao',''), nullif(v_ln->>'situacao',''),
      nullif(v_ln->>'codigo_postagem',''),
      public._srai_data(v_ln->>'data_postagem'),
      public._srai_data(v_ln->>'data_cientificacao'),
      public._srai_data(v_ln->>'data_envio_mp'),
      'planilha', v_me.matricula, coalesce(v_me.nome_guerra, v_me.nome_completo), now()
    )
    on conflict (numero_auto) where relatorio_id is null do update set
      data_auto          = coalesce(excluded.data_auto, public.srai_autos.data_auto),
      data_relatorio     = coalesce(excluded.data_relatorio, public.srai_autos.data_relatorio),
      numero_reds        = coalesce(excluded.numero_reds, public.srai_autos.numero_reds),
      grupamento         = coalesce(excluded.grupamento, public.srai_autos.grupamento),
      nr_pm              = coalesce(excluded.nr_pm, public.srai_autos.nr_pm),
      origem_militar     = coalesce(excluded.origem_militar, public.srai_autos.origem_militar),
      tipo_cientificacao = coalesce(excluded.tipo_cientificacao, public.srai_autos.tipo_cientificacao),
      situacao           = coalesce(excluded.situacao, public.srai_autos.situacao),
      codigo_postagem    = coalesce(excluded.codigo_postagem, public.srai_autos.codigo_postagem),
      data_postagem      = coalesce(excluded.data_postagem, public.srai_autos.data_postagem),
      data_cientificacao = coalesce(excluded.data_cientificacao, public.srai_autos.data_cientificacao),
      data_envio_mp      = coalesce(excluded.data_envio_mp, public.srai_autos.data_envio_mp),
      atualizado_em      = now();

    if found then v_ins := v_ins + 1; end if;
  end loop;

  return jsonb_build_object('ok', true, 'processados', v_ins, 'ignorados', v_skip,
    'total_autos', (select count(*) from public.srai_autos));
end $$;
grant execute on function public.srai_importar(uuid, jsonb) to anon;

-- ════════════════════════════════════════════════════════════════════════
-- FIM. Ordem no SQL Editor: depois do 234.
-- ════════════════════════════════════════════════════════════════════════
