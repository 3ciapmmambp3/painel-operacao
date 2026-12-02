-- ════════════════════════════════════════════════════════════════════════
-- 233_srai_campos_anexo_import.sql — SRAI: campos do relatório + anexo + import
--
-- Ajustes pedidos (2026-12-01):
--  1) Tipo de Cientificação (Imediata/Posterior) e Bens Apreendidos passam a ser
--     preenchidos pelo MILITAR no Relatório de Serviço → o gatilho capta e a SRAI
--     só EXIBE (não pergunta mais o tipo).
--  2) Anexo do "arquivo de postagem" pelo Aux do SRAI → vai p/ Supabase Storage
--     (bucket anexos), o painel guarda só o LINK (nada de arquivo no banco). O
--     militar baixa pelo aviso do Meu Dia p/ concluir no GAIA/ecossistemas.
--  3) Importação do histórico da planilha do Google (srai_importar) — registros
--     "órfãos" (sem relatório de origem), para não perder as informações antigas.
--
-- Depende de: 232_srai_autos.sql. Idempotente. Rodar no SQL Editor (depois do 232).
-- ════════════════════════════════════════════════════════════════════════

/* ─── 1) Colunas novas ───────────────────────────────────────────────── */
alter table public.srai_autos add column if not exists bens_apreendidos text;  -- 'Sim' | 'Não'
alter table public.srai_autos add column if not exists bens_descricao   text;
alter table public.srai_autos add column if not exists anexo_link        text;  -- URL assinada durável (Storage)
alter table public.srai_autos add column if not exists anexo_path        text;  -- caminho no bucket (p/ regerar/remover)
alter table public.srai_autos add column if not exists origem            text;  -- 'relatorio' (gatilho) | 'planilha' (import)
alter table public.srai_autos add column if not exists nr_pm             text;  -- Nº PM (import)
alter table public.srai_autos add column if not exists origem_militar    text;  -- Posto/Nome do militar (import)

-- Import idempotente: 1 linha por numero_auto entre os registros SEM relatório.
create unique index if not exists uq_srai_import
  on public.srai_autos (numero_auto) where relatorio_id is null;


/* ─── 2) Gatilho: captar Tipo de Cientificação + Bens do relatório ───── */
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
      tipo_cientificacao, bens_apreendidos, bens_descricao, origem
    ) values (
      p_rel, p_item, p_categoria, v_num, coalesce(v_data_a, v_rel.data),
      v_reds, v_ato, v_rel.fracao_atuacao, v_rel.data,
      v_rel.comandante, v_rel.motorista, v_rel.patrulheiros, v_rel.equipe,
      nullif(v_tipo,''), nullif(v_bens,''), nullif(v_bens_d,''), 'relatorio'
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
      tipo_cientificacao = coalesce(excluded.tipo_cientificacao, public.srai_autos.tipo_cientificacao),
      bens_apreendidos   = coalesce(excluded.bens_apreendidos,   public.srai_autos.bens_apreendidos),
      bens_descricao     = coalesce(excluded.bens_descricao,     public.srai_autos.bens_descricao),
      atualizado_em      = now();
  end loop;
end $$;


/* ─── 3) Listagem: devolve também bens + anexo + origem ──────────────── */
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
           s.tipo_cientificacao, s.bens_apreendidos, s.bens_descricao,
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


/* ─── 4) Preenchimento SRAI: código/datas + ANEXO (tipo vem do relatório) ─ */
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
    codigo_postagem    = nullif(p_dados->>'codigo_postagem',''),
    data_postagem      = public._srai_data(p_dados->>'data_postagem'),
    data_cientificacao = public._srai_data(p_dados->>'data_cientificacao'),
    data_envio_mp      = public._srai_data(p_dados->>'data_envio_mp'),
    numero_ato         = coalesce(nullif(p_dados->>'numero_ato',''), numero_ato),
    obs                = nullif(p_dados->>'obs',''),
    -- anexo (opcional): só o LINK/metadados; o arquivo fica no Storage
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
      'codigo_postagem',    v_after.codigo_postagem,
      'data_postagem',      v_after.data_postagem,
      'data_cientificacao', v_after.data_cientificacao,
      'data_envio_mp',      v_after.data_envio_mp,
      'anexo',              v_after.anexo_nome),
    v_me.matricula, coalesce(v_me.nome_guerra, v_me.nome_completo));

  return jsonb_build_object('ok', true, 'notificado', v_notif,
    'status', case when v_after.data_postagem is not null and v_after.data_cientificacao is not null
                   then 'concluido' else 'pendente' end);
end $$;
grant execute on function public.srai_salvar(uuid, uuid, jsonb) to anon;


/* ─── 5) Aviso no Meu Dia: inclui o LINK do anexo p/ o militar baixar ── */
create or replace function public.srai_avisos_get(p_token uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_me      record;
  v_janela  timestamptz := now() - interval '30 days';
  v_total   int := 0;
  v_teasers jsonb := '[]'::jsonb;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then return jsonb_build_object('tem', false); end if;

  select count(*)::int into v_total
    from public.srai_autos s
   where s.notificado_em is not null and s.notificado_em >= v_janela
     and ( position(v_me.matricula in coalesce(s.comandante,''))   > 0
        or position(v_me.matricula in coalesce(s.motorista,''))    > 0
        or position(v_me.matricula in coalesce(s.patrulheiros,'')) > 0 );

  if v_total = 0 then return jsonb_build_object('tem', false); end if;

  select coalesce(jsonb_agg(jsonb_build_object(
           'numero_auto',        numero_auto,
           'numero_ato',         numero_ato,
           'reds',               numero_reds,
           'grupamento',         grupamento,
           'data_cientificacao', data_cientificacao,
           'anexo_link',         anexo_link,
           'anexo_nome',         anexo_nome
         ) order by notificado_em desc), '[]'::jsonb)
    into v_teasers
  from (
    select * from public.srai_autos s
     where s.notificado_em is not null and s.notificado_em >= v_janela
       and ( position(v_me.matricula in coalesce(s.comandante,''))   > 0
          or position(v_me.matricula in coalesce(s.motorista,''))    > 0
          or position(v_me.matricula in coalesce(s.patrulheiros,'')) > 0 )
     order by notificado_em desc
     limit 5
  ) q;

  return jsonb_build_object('tem', true, 'total', v_total, 'teasers', v_teasers);
end $$;
grant execute on function public.srai_avisos_get(uuid) to anon;


/* ─── 6) Importação do histórico da planilha do Google ───────────────── */
-- p_linhas = [ { nr_pm, origem_militar, grupamento, numero_auto, data_auto(dd/mm/aaaa),
--                numero_reds, tipo_cientificacao, codigo_postagem, data_postagem,
--                data_cientificacao, data_envio_mp }, ... ]
-- Registros SEM relatório de origem (relatorio_id NULL). Idempotente por numero_auto
-- (uq_srai_import). NÃO notifica (histórico já concluído).
create or replace function public.srai_importar(p_token uuid, p_linhas jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_me  record;
  v_ln  jsonb;
  v_num text;
  v_ins int := 0; v_upd int := 0; v_skip int := 0;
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
      grupamento, nr_pm, origem_militar, tipo_cientificacao,
      codigo_postagem, data_postagem, data_cientificacao, data_envio_mp,
      origem, preenchido_por_matricula, preenchido_por_nome, preenchido_em
    ) values (
      null, v_num,
      public._srai_data(v_ln->>'data_auto'), public._srai_data(v_ln->>'data_auto'),
      nullif(v_ln->>'numero_reds',''),
      nullif(v_ln->>'grupamento',''), nullif(v_ln->>'nr_pm',''), nullif(v_ln->>'origem_militar',''),
      nullif(v_ln->>'tipo_cientificacao',''),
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
      codigo_postagem    = coalesce(excluded.codigo_postagem, public.srai_autos.codigo_postagem),
      data_postagem      = coalesce(excluded.data_postagem, public.srai_autos.data_postagem),
      data_cientificacao = coalesce(excluded.data_cientificacao, public.srai_autos.data_cientificacao),
      data_envio_mp      = coalesce(excluded.data_envio_mp, public.srai_autos.data_envio_mp),
      atualizado_em      = now();

    if found then
      -- xmax=0 heurística não é confiável aqui; contamos insert+update juntos como processados
      v_ins := v_ins + 1;
    end if;
  end loop;

  return jsonb_build_object('ok', true, 'processados', v_ins, 'ignorados', v_skip,
    'total_autos', (select count(*) from public.srai_autos));
end $$;
grant execute on function public.srai_importar(uuid, jsonb) to anon;

-- ════════════════════════════════════════════════════════════════════════
-- FIM. Ordem no SQL Editor: depois do 232.
-- ════════════════════════════════════════════════════════════════════════
