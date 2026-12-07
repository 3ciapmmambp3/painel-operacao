-- ════════════════════════════════════════════════════════════════════════
-- 232_srai_autos.sql — SRAI · Controle de Autos de Infração
--
-- Substitui o fluxo "Formulário Google → planilha → preenchimento manual" por
-- um processo integrado ao painel. O Auto de Infração JÁ é capturado no
-- Relatório de Serviço (relatorio_itens.dados["Nº Auto de Infração"]); aqui:
--
--   • srai_autos       — 1 linha por Auto de Infração, VINCULADA ao relatório
--                        de origem. As colunas de ORIGEM são um espelho do
--                        relatório (não duplicam a edição: são preenchidas por
--                        trigger). As colunas do SRAI (código/datas de postagem
--                        e cientificação) são preenchidas pelo Aux do SRAI.
--   • srai_autos_log   — histórico de quem preencheu o quê e quando.
--
-- GERAÇÃO AUTOMÁTICA: um trigger AFTER INSERT em relatorio_itens cria/atualiza
--   a linha em srai_autos sempre que um item com Auto de Infração é gravado
--   (criar OU editar relatório). O upsert por (relatorio_id, numero_auto) NUNCA
--   sobrescreve os campos já preenchidos pelo SRAI (só o espelho da origem).
--
-- NOTIFICAÇÃO: quando o Aux do SRAI completa Data da Postagem + Data da
--   Cientificação, srai_salvar carimba notificado_em UMA vez (dedupe) e o card
--   "🔔 Avisos para você" (Meu Dia) passa a mostrar o aviso SÓ para os militares
--   do relatório de origem (mesmo casamento do relatorio_meus).
--
-- PERMISSÃO: função contém "SRAI" (Admin › Usuários), admin_geral ou Cmt Cia.
--
-- Depende de: 04_sessoes_e_militares_seguranca.sql, 18_relatorios.sql.
-- Idempotente. Rodar no SQL Editor (depois do 18).
-- ════════════════════════════════════════════════════════════════════════

/* ─── 1) Tabelas ─────────────────────────────────────────────────────── */
create table if not exists public.srai_autos (
  id                       uuid primary key default gen_random_uuid(),
  -- vínculo com o relatório de origem --------------------------------------
  relatorio_id             uuid references public.relatorios(id) on delete cascade,
  relatorio_item_id        uuid,
  categoria                text,
  -- ORIGEM (espelho do relatório; mantido pelo trigger) --------------------
  numero_auto              text not null,
  data_auto                date,
  numero_reds              text,
  numero_ato               text,          -- Ato de Fiscalização pendente no GAIA
  grupamento               text,
  data_relatorio           date,
  comandante               text,
  motorista                text,
  patrulheiros             text,
  equipe                   text,
  -- SRAI (preenchido na seção) --------------------------------------------
  tipo_cientificacao       text,          -- 'Oficio' | 'Espontanea' | 'Edital'
  codigo_postagem          text,
  data_postagem            date,
  data_cientificacao       date,
  data_envio_mp            date,
  obs                      text,
  -- anexo: SÓ metadados (conteúdo vai por e-mail; FASE 2) ------------------
  anexo_nome               text,
  anexo_email_status       text,
  anexo_encaminhado_em     timestamptz,
  -- controle --------------------------------------------------------------
  preenchido_por_matricula text,
  preenchido_por_nome      text,
  preenchido_em            timestamptz,
  notificado_em            timestamptz,   -- carimbo único (dedupe da notificação)
  criado_em                timestamptz not null default now(),
  atualizado_em            timestamptz not null default now(),
  unique (relatorio_id, numero_auto)
);
create index if not exists idx_srai_rel     on public.srai_autos (relatorio_id);
create index if not exists idx_srai_numauto  on public.srai_autos (numero_auto);
create index if not exists idx_srai_datarel  on public.srai_autos (data_relatorio);
create index if not exists idx_srai_notif    on public.srai_autos (notificado_em);

create table if not exists public.srai_autos_log (
  id            uuid primary key default gen_random_uuid(),
  srai_auto_id  uuid references public.srai_autos(id) on delete cascade,
  acao          text,
  dados         jsonb,
  por_matricula text,
  por_nome      text,
  em            timestamptz not null default now()
);
create index if not exists idx_srai_log_auto on public.srai_autos_log (srai_auto_id);

alter table public.srai_autos     enable row level security;  -- só via RPC (security definer)
alter table public.srai_autos_log enable row level security;


/* ─── 2) Helpers ─────────────────────────────────────────────────────── */
-- quem é "do SRAI": função contém SRAI, admin_geral, ou Cmt Cia
create or replace function public._srai_pode(p_nivel text, p_funcao text)
returns boolean language sql immutable as $$
  select coalesce(p_nivel,'') = 'admin_geral'
      or coalesce(p_funcao,'') ~* 'srai'
      or (coalesce(p_funcao,'') ~* '(cmt|comandante)' and coalesce(p_funcao,'') ~* '\ycia\y');
$$;
grant execute on function public._srai_pode(text, text) to anon;

-- pega de um jsonb (label->valor) o 1º valor cuja CHAVE casa um regex
create or replace function public._srai_pick(p jsonb, p_rx text)
returns text language sql immutable as $$
  select btrim(value)
    from jsonb_each_text(coalesce(p,'{}'::jsonb))
   where key ~* p_rx and coalesce(btrim(value),'') <> ''
   order by key
   limit 1;
$$;

-- parse tolerante de data (dd/mm/aaaa ou aaaa-mm-dd)
create or replace function public._srai_data(p text)
returns date language plpgsql immutable as $$
declare s text := btrim(coalesce(p,''));
begin
  if s = '' then return null; end if;
  if s ~ '^\d{2}/\d{2}/\d{4}$' then return to_date(s,'DD/MM/YYYY'); end if;
  if s ~ '^\d{4}-\d{2}-\d{2}'  then return substring(s,1,10)::date; end if;
  begin return s::date; exception when others then return null; end;
end $$;

-- cria/atualiza as linhas de srai_autos a partir de UM item de relatório.
-- Só mexe no ESPELHO da origem; preserva o que o SRAI já preencheu.
create or replace function public._srai_upsert_item(
  p_rel uuid, p_item uuid, p_categoria text, p_dados jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_rel      record;
  v_auto_raw text;
  v_reds     text;
  v_ato      text;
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
  v_data_a := public._srai_data(public._srai_pick(p_dados, 'data.*auto'));

  -- "N/AAAA" ou "N/AAAA, M/AAAA (2 autos)" → uma linha por auto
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
      comandante, motorista, patrulheiros, equipe
    ) values (
      p_rel, p_item, p_categoria, v_num, coalesce(v_data_a, v_rel.data),
      v_reds, v_ato, v_rel.fracao_atuacao, v_rel.data,
      v_rel.comandante, v_rel.motorista, v_rel.patrulheiros, v_rel.equipe
    )
    on conflict (relatorio_id, numero_auto) do update set
      relatorio_item_id = excluded.relatorio_item_id,
      categoria         = excluded.categoria,
      data_auto         = coalesce(excluded.data_auto, public.srai_autos.data_auto),
      numero_reds       = coalesce(excluded.numero_reds, public.srai_autos.numero_reds),
      numero_ato        = coalesce(excluded.numero_ato,  public.srai_autos.numero_ato),
      grupamento        = excluded.grupamento,
      data_relatorio    = excluded.data_relatorio,
      comandante        = excluded.comandante,
      motorista         = excluded.motorista,
      patrulheiros      = excluded.patrulheiros,
      equipe            = excluded.equipe,
      atualizado_em     = now();
  end loop;
end $$;


/* ─── 3) Trigger: toda gravação de item gera/atualiza o auto no SRAI ──── */
create or replace function public._srai_trg_item()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  perform public._srai_upsert_item(NEW.relatorio_id, NEW.id, NEW.categoria, NEW.dados);
  return NEW;
end $$;

drop trigger if exists trg_srai_item on public.relatorio_itens;
create trigger trg_srai_item
  after insert on public.relatorio_itens
  for each row execute function public._srai_trg_item();


/* ─── 4) Backfill dos relatórios já existentes (Admin/SRAI) ──────────── */
create or replace function public.srai_sync(p_token uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_me record; v_n int := 0; r record;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  if not public._srai_pode(v_me.nivel_acesso, v_me.funcao) then
    raise exception 'Sem permissão (seção SRAI).'; end if;

  for r in
    select ri.relatorio_id, ri.id, ri.categoria, ri.dados
      from public.relatorio_itens ri
      join public.relatorios rl on rl.id = ri.relatorio_id and rl.ativo
     where ri.dados::text ~* 'auto de infra'
  loop
    perform public._srai_upsert_item(r.relatorio_id, r.id, r.categoria, r.dados);
    v_n := v_n + 1;
  end loop;

  return jsonb_build_object('ok', true, 'itens_processados', v_n,
    'total_autos', (select count(*) from public.srai_autos));
end $$;
grant execute on function public.srai_sync(uuid) to anon;


/* ─── 5) Listagem para a seção SRAI ──────────────────────────────────── */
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

  -- KPIs (ignoram o filtro de status; respeitam os demais)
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
           s.tipo_cientificacao, s.codigo_postagem, s.data_postagem,
           s.data_cientificacao, s.data_envio_mp, s.obs,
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


/* ─── 6) Preenchimento pelo Aux do SRAI (+ dispara notificação 1x) ───── */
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
    tipo_cientificacao = nullif(p_dados->>'tipo_cientificacao',''),
    codigo_postagem    = nullif(p_dados->>'codigo_postagem',''),
    data_postagem      = public._srai_data(p_dados->>'data_postagem'),
    data_cientificacao = public._srai_data(p_dados->>'data_cientificacao'),
    data_envio_mp      = public._srai_data(p_dados->>'data_envio_mp'),
    numero_ato         = coalesce(nullif(p_dados->>'numero_ato',''), numero_ato),
    obs                = nullif(p_dados->>'obs',''),
    preenchido_por_matricula = v_me.matricula,
    preenchido_por_nome      = coalesce(v_me.nome_guerra, v_me.nome_completo),
    preenchido_em            = now(),
    atualizado_em            = now()
  where id = p_id
  returning * into v_after;

  -- Notifica UMA vez: quando Postagem + Cientificação ficam completas.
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
      'codigo_postagem',    v_after.codigo_postagem,
      'data_postagem',      v_after.data_postagem,
      'data_cientificacao', v_after.data_cientificacao,
      'data_envio_mp',      v_after.data_envio_mp),
    v_me.matricula, coalesce(v_me.nome_guerra, v_me.nome_completo));

  return jsonb_build_object('ok', true, 'notificado', v_notif,
    'status', case when v_after.data_postagem is not null and v_after.data_cientificacao is not null
                   then 'concluido' else 'pendente' end);
end $$;
grant execute on function public.srai_salvar(uuid, uuid, jsonb) to anon;


/* ─── 7) Aviso no Meu Dia para os militares do relatório de origem ───── */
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
           'data_cientificacao', data_cientificacao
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

-- ════════════════════════════════════════════════════════════════════════
-- FIM. Ordem no SQL Editor: depois do 18_relatorios.sql.
-- Após rodar, abra a seção SRAI e clique "Sincronizar" (srai_sync) uma vez
-- para trazer os autos dos relatórios já existentes.
-- ════════════════════════════════════════════════════════════════════════
