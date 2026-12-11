-- ══════════════════════════════════════════════════════════════════════
--  db/266 — Minha Agenda: "Começar a me lembrar em" (lembrar todo dia até o prazo)
--  Data: 2026-12-11
--
--  Problema: um item com prazo (ex.: curso a concluir até 30/12) só avisava
--  NO dia do prazo — tarde demais pra quem precisa começar antes. Agora o item
--  ganha um campo OPCIONAL "lembrar_de": a partir dessa data, o celular passa a
--  notificar TODO DIA até o prazo. Continua sendo UMA tarefa só (uma conclusão);
--  ao concluir/excluir, todos os lembretes diários somem da Google Agenda.
--
--  Como funciona SEM o militar reinstalar o Apps Script:
--   • o feed (agenda_sync_feed) EXPANDE 1 item em 1 ocorrência por dia,
--     de max(lembrar_de, hoje) até o prazo, cada uma com id próprio "uuid#data";
--   • o script do Google já cria/atualiza/apaga eventos por id (tag painelAgendaId),
--     então cada dia vira um evento que notifica, e os que saem do feed são apagados.
--   • Item SEM lembrar_de → 1 ocorrência no prazo (id = uuid puro), idêntico a antes.
--
--  Recria agenda_pessoal_salvar + minhas_tarefas_listar (base db/213) e
--  agenda_sync_feed (base db/212). Idempotente. Horário sempre em BRT.
-- ══════════════════════════════════════════════════════════════════════

alter table public.agenda_pessoal add column if not exists lembrar_de timestamptz;

-- ── agenda_pessoal_salvar: grava também lembrar_de (base: db/213) ──
create or replace function public.agenda_pessoal_salvar(p_token uuid, p_dados jsonb)
returns public.agenda_pessoal
language plpgsql security definer set search_path = public as $$
declare
  v_me record; v_row public.agenda_pessoal;
  v_id uuid := nullif(p_dados->>'id','')::uuid;
  v_status text := coalesce(nullif(p_dados->>'status',''), 'pendente');
  v_compart jsonb;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão expirada. Faça login novamente.'; end if;
  if coalesce(p_dados->>'titulo','') = '' then raise exception 'Informe o título da tarefa.'; end if;

  select coalesce(jsonb_agg(distinct jsonb_build_object(
           'matricula', e->>'matricula',
           'matricula_clean', lpad(regexp_replace(coalesce(e->>'matricula',''),'\D','','g'),7,'0'),
           'nome', e->>'nome')), '[]'::jsonb)
    into v_compart
  from jsonb_array_elements(coalesce(p_dados->'compartilhado_com','[]'::jsonb)) e
  where coalesce(e->>'matricula','') <> ''
    and lpad(regexp_replace(coalesce(e->>'matricula',''),'\D','','g'),7,'0') <> v_me.matricula_clean;

  if v_id is null then
    insert into public.agenda_pessoal (
      militar_id, militar_matricula, titulo, status, prioridade, prazo,
      lembrar_de, data_conclusao, observacao, tipo, compartilhado_com)
    values (
      v_me.id, v_me.matricula, p_dados->>'titulo', v_status,
      coalesce(nullif(p_dados->>'prioridade',''),'media'),
      nullif(p_dados->>'prazo','')::timestamptz,
      nullif(p_dados->>'lembrar_de','')::timestamptz,
      case when v_status='concluida' then now() else null end,
      nullif(p_dados->>'observacao',''),
      coalesce(nullif(p_dados->>'tipo',''),'lembrete'),
      v_compart)
    returning * into v_row;
  else
    update public.agenda_pessoal set
      titulo     = coalesce(nullif(p_dados->>'titulo',''), titulo),
      status     = v_status,
      prioridade = coalesce(nullif(p_dados->>'prioridade',''), prioridade),
      prazo      = case when p_dados ? 'prazo' then nullif(p_dados->>'prazo','')::timestamptz else prazo end,
      lembrar_de = case when p_dados ? 'lembrar_de' then nullif(p_dados->>'lembrar_de','')::timestamptz else lembrar_de end,
      data_conclusao = case when v_status='concluida' then coalesce(data_conclusao, now()) else null end,
      observacao = case when p_dados ? 'observacao' then nullif(p_dados->>'observacao','') else observacao end,
      tipo       = coalesce(nullif(p_dados->>'tipo',''), tipo),
      compartilhado_com = case when (p_dados ? 'compartilhado_com') and militar_id = v_me.id
                               then v_compart else compartilhado_com end
    where id = v_id
      and ( militar_id = v_me.id
            or exists (select 1 from jsonb_array_elements(coalesce(compartilhado_com,'[]'::jsonb)) e
                        where e->>'matricula_clean' = v_me.matricula_clean) )
    returning * into v_row;
    if v_row.id is null then raise exception 'Tarefa não encontrada ou sem permissão.'; end if;
  end if;
  return v_row;
end;
$$;

-- ── minhas_tarefas_listar: devolve lembrar_de nos itens pessoais (base: db/213) ──
create or replace function public.minhas_tarefas_listar(p_token uuid)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_me record; v_atrib jsonb; v_pess jsonb; v_arq jsonb;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão expirada. Faça login novamente.'; end if;

  select coalesce(jsonb_agg(t order by t_prazo nulls last, t_created), '[]'::jsonb)
    into v_atrib
  from (
    select jsonb_build_object(
             'id', a.id, 'origem', 'secao', 'secao', a.secao, 'titulo', a.titulo,
             'status', a.status, 'prioridade', a.prioridade, 'prazo', a.prazo,
             'descricao', a.descricao, 'observacao', a.observacao,
             'historico', a.historico) as t,
           a.prazo as t_prazo, a.created_at as t_created
    from public.agenda_secao a
    where a.status <> 'concluida'
      and regexp_replace(coalesce(a.responsavel_matricula,''), '\D', '', 'g') = v_me.matricula_clean
  ) s;

  select coalesce(jsonb_agg(t order by t_conc, t_prazo nulls last, t_created), '[]'::jsonb)
    into v_pess
  from (
    select jsonb_build_object(
             'id', p.id, 'origem', 'pessoal', 'titulo', p.titulo, 'status', p.status,
             'tipo', coalesce(p.tipo,'lembrete'),
             'prioridade', p.prioridade, 'prazo', p.prazo, 'lembrar_de', p.lembrar_de,
             'observacao', p.observacao,
             'data_conclusao', p.data_conclusao,
             'historico', coalesce(p.historico,'[]'::jsonb),
             'compartilhado_com', coalesce(p.compartilhado_com,'[]'::jsonb),
             'sou_dono', (p.militar_id = v_me.id),
             'criador_matricula', p.militar_matricula,
             'criador_nome', mo.nome_completo) as t,
           (p.status='concluida') as t_conc, p.prazo as t_prazo, p.created_at as t_created
    from public.agenda_pessoal p
    left join public.militares mo on mo.id = p.militar_id
    where p.status <> 'arquivada'
      and ( p.militar_id = v_me.id
            or exists (select 1 from jsonb_array_elements(coalesce(p.compartilhado_com,'[]'::jsonb)) e
                        where e->>'matricula_clean' = v_me.matricula_clean) )
  ) s;

  select coalesce(jsonb_agg(t order by t_arch desc nulls last, t_created desc), '[]'::jsonb)
    into v_arq
  from (
    select jsonb_build_object(
             'id', p.id, 'origem', 'pessoal', 'titulo', p.titulo, 'status', p.status,
             'tipo', coalesce(p.tipo,'lembrete'),
             'prioridade', p.prioridade, 'prazo', p.prazo, 'lembrar_de', p.lembrar_de,
             'observacao', p.observacao,
             'data_conclusao', p.data_conclusao,
             'historico', coalesce(p.historico,'[]'::jsonb),
             'compartilhado_com', coalesce(p.compartilhado_com,'[]'::jsonb),
             'sou_dono', (p.militar_id = v_me.id),
             'criador_matricula', p.militar_matricula,
             'criador_nome', mo.nome_completo) as t,
           coalesce(p.data_conclusao, p.created_at) as t_arch, p.created_at as t_created
    from public.agenda_pessoal p
    left join public.militares mo on mo.id = p.militar_id
    where p.status = 'arquivada'
      and ( p.militar_id = v_me.id
            or exists (select 1 from jsonb_array_elements(coalesce(p.compartilhado_com,'[]'::jsonb)) e
                        where e->>'matricula_clean' = v_me.matricula_clean) )
  ) s;

  return jsonb_build_object('atribuidas', v_atrib, 'pessoais', v_pess, 'arquivadas', v_arq);
end;
$$;

-- ── agenda_sync_feed: EXPANDE em 1 ocorrência/dia quando há lembrar_de (base: db/212) ──
create or replace function public.agenda_sync_feed(p_sync uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_mid uuid; v_out jsonb;
begin
  if p_sync is null then return '[]'::jsonb; end if;
  select id into v_mid from public.militares
    where agenda_sync_token = p_sync and ativo = true;
  if v_mid is null then return '[]'::jsonb; end if;

  with src as (
    select a.id, a.titulo, a.prazo, a.observacao, a.prioridade, a.status, a.lembrar_de,
           (a.prazo      at time zone 'America/Sao_Paulo') as prazo_loc,
           (a.lembrar_de at time zone 'America/Sao_Paulo') as lembrar_loc,
           (now()        at time zone 'America/Sao_Paulo') as now_loc
    from public.agenda_pessoal a
    where a.militar_id = v_mid
      and a.prazo is not null
      and a.status in ('pendente','em_andamento')
      and a.prazo >= now() - interval '7 days'
  ),
  occ as (
    -- caso simples (igual a antes): sem lembrar_de, lembrar_de>=prazo, ou prazo já vencido
    select s.id::text as oid, s.titulo, s.prazo as inicio,
           s.observacao, s.prioridade, s.status, s.prazo as ord
    from src s
    where s.lembrar_de is null or s.lembrar_de >= s.prazo or s.prazo < now()

    union all

    -- caso "lembrar todo dia": uma ocorrência por dia, de max(lembrar_de, hoje, prazo-61d) até o prazo
    select s.id::text || '#' || to_char(g.d::date,'YYYY-MM-DD') as oid,
           s.titulo,
           ((g.d::date + s.prazo_loc::time) at time zone 'America/Sao_Paulo') as inicio,
           s.observacao, s.prioridade, s.status,
           ((g.d::date + s.prazo_loc::time) at time zone 'America/Sao_Paulo') as ord
    from src s
    cross join lateral generate_series(
           greatest( s.lembrar_loc::date, s.now_loc::date, s.prazo_loc::date - 61 ),
           s.prazo_loc::date,
           interval '1 day'
         ) as g(d)
    where s.lembrar_de is not null and s.lembrar_de < s.prazo and s.prazo >= now()
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'id',         oid,
           'titulo',     titulo,
           'inicio',     inicio,
           'observacao', coalesce(observacao,''),
           'prioridade', prioridade,
           'status',     status
         ) order by ord), '[]'::jsonb)
    into v_out
  from occ;

  return v_out;
end $$;

grant execute on function public.agenda_pessoal_salvar(uuid, jsonb) to anon;
grant execute on function public.minhas_tarefas_listar(uuid)        to anon;
grant execute on function public.agenda_sync_feed(uuid)             to anon, authenticated;
