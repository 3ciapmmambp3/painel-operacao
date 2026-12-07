-- ════════════════════════════════════════════════════════════════════════
-- 234_srai_penalidade_e_edicao.sql
--
-- Ajustes (2026-12-02):
--  1) Novas opções de Tipo de Cientificação (tratadas no front — texto livre aqui).
--  2) Nova pergunta no relatório: "Penalidade de Advertência?" (Sim/Não) →
--     coluna penalidade_advertencia, captada pelo gatilho.
--  3) O Aux do SRAI passa a poder EDITAR/corrigir Tipo de Cientificação,
--     Bens Apreendidos e Penalidade no drawer (srai_salvar aceita esses campos).
--     Depois que o SRAI mexe no registro (preenchido_em), uma reedição do
--     relatório NÃO sobrescreve mais esses campos (a correção do SRAI prevalece).
--
-- Depende de: 232 e 233. Idempotente. Rodar no SQL Editor (depois do 233).
-- ════════════════════════════════════════════════════════════════════════

alter table public.srai_autos add column if not exists penalidade_advertencia text;  -- 'Sim' | 'Não'


/* ─── Gatilho: capta Penalidade + protege as correções do SRAI ───────── */
create or replace function public._srai_upsert_item(
  p_rel uuid, p_item uuid, p_categoria text, p_dados jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_rel      record;
  v_auto_raw text;
  v_reds     text;
  v_ato      text;
  v_tipo     text;
  v_bens     text;
  v_bens_d   text;
  v_pen      text;
  v_data_a   date;
  v_num      text;
begin
  v_auto_raw := public._srai_pick(p_dados, 'auto de infra');
  if coalesce(btrim(v_auto_raw),'') = '' then return; end if;

  select data, fracao_atuacao, comandante, motorista, patrulheiros, equipe
    into v_rel
    from public.relatorios where id = p_rel;

  v_reds   := public._srai_pick(p_dados, 'reds');
  v_ato    := public._srai_pick(p_dados, 'ato de fiscal');
  v_tipo   := public._srai_pick(p_dados, 'tipo de cientific');
  v_bens   := public._srai_pick(p_dados, 'houve bens');
  v_bens_d := public._srai_pick(p_dados, 'quais bens');
  v_pen    := public._srai_pick(p_dados, 'penalidade');
  v_data_a := public._srai_data(public._srai_pick(p_dados, 'data.*auto'));

  for v_num in
    select btrim(x)
      from regexp_split_to_table(
             regexp_replace(v_auto_raw, '\s*\(\s*\d+\s*autos?\s*\)\s*$', '', 'i'),
             '\s*,\s*') as x
     where btrim(x) <> ''
  loop
    insert into public.srai_autos (
      relatorio_id, relatorio_item_id, categoria, numero_auto, data_auto,
      numero_reds, numero_ato, grupamento, data_relatorio,
      comandante, motorista, patrulheiros, equipe,
      tipo_cientificacao, bens_apreendidos, bens_descricao, penalidade_advertencia, origem
    ) values (
      p_rel, p_item, p_categoria, v_num, coalesce(v_data_a, v_rel.data),
      v_reds, v_ato, v_rel.fracao_atuacao, v_rel.data,
      v_rel.comandante, v_rel.motorista, v_rel.patrulheiros, v_rel.equipe,
      nullif(v_tipo,''), nullif(v_bens,''), nullif(v_bens_d,''), nullif(v_pen,''), 'relatorio'
    )
    on conflict (relatorio_id, numero_auto) do update set
      relatorio_item_id  = excluded.relatorio_item_id,
      categoria          = excluded.categoria,
      data_auto          = coalesce(excluded.data_auto, public.srai_autos.data_auto),
      numero_reds        = coalesce(excluded.numero_reds, public.srai_autos.numero_reds),
      numero_ato         = coalesce(excluded.numero_ato,  public.srai_autos.numero_ato),
      grupamento         = excluded.grupamento,
      data_relatorio     = excluded.data_relatorio,
      comandante         = excluded.comandante,
      motorista          = excluded.motorista,
      patrulheiros       = excluded.patrulheiros,
      equipe             = excluded.equipe,
      -- Tipo/Bens/Penalidade: enquanto a SRAI não tocou (preenchido_em null), o
      -- relatório pode preencher/atualizar; depois, a correção do SRAI prevalece.
      tipo_cientificacao = case when public.srai_autos.preenchido_em is not null
                                then public.srai_autos.tipo_cientificacao
                                else coalesce(excluded.tipo_cientificacao, public.srai_autos.tipo_cientificacao) end,
      bens_apreendidos   = case when public.srai_autos.preenchido_em is not null
                                then public.srai_autos.bens_apreendidos
                                else coalesce(excluded.bens_apreendidos, public.srai_autos.bens_apreendidos) end,
      bens_descricao     = case when public.srai_autos.preenchido_em is not null
                                then public.srai_autos.bens_descricao
                                else coalesce(excluded.bens_descricao, public.srai_autos.bens_descricao) end,
      penalidade_advertencia = case when public.srai_autos.preenchido_em is not null
                                then public.srai_autos.penalidade_advertencia
                                else coalesce(excluded.penalidade_advertencia, public.srai_autos.penalidade_advertencia) end,
      atualizado_em      = now();
  end loop;
end $$;


/* ─── Listagem: devolve também penalidade_advertencia ────────────────── */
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


/* ─── srai_salvar: SRAI pode corrigir Tipo/Bens/Penalidade + anexo ───── */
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
    -- a SRAI pode acrescentar/corrigir estes (vieram do relatório, mas são editáveis aqui)
    tipo_cientificacao     = nullif(p_dados->>'tipo_cientificacao',''),
    penalidade_advertencia = nullif(p_dados->>'penalidade_advertencia',''),
    bens_apreendidos       = nullif(p_dados->>'bens_apreendidos',''),
    bens_descricao         = nullif(p_dados->>'bens_descricao',''),
    -- postagem / cientificação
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
      'tipo_cientificacao', v_after.tipo_cientificacao,
      'penalidade',         v_after.penalidade_advertencia,
      'bens',               v_after.bens_apreendidos,
      'codigo_postagem',    v_after.codigo_postagem,
      'data_postagem',      v_after.data_postagem,
      'data_cientificacao', v_after.data_cientificacao,
      'anexo',              v_after.anexo_nome),
    v_me.matricula, coalesce(v_me.nome_guerra, v_me.nome_completo));

  return jsonb_build_object('ok', true, 'notificado', v_notif,
    'status', case when v_after.data_postagem is not null and v_after.data_cientificacao is not null
                   then 'concluido' else 'pendente' end);
end $$;
grant execute on function public.srai_salvar(uuid, uuid, jsonb) to anon;

-- ════════════════════════════════════════════════════════════════════════
-- FIM. Ordem no SQL Editor: depois do 233.
-- ════════════════════════════════════════════════════════════════════════
