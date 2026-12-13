-- ════════════════════════════════════════════════════════════════════════
-- 272_notif_minha_agenda.sql — Auto de Notificação na Minha Agenda (Etapa C 2/2)
--
--   Lança as notificações pendentes do militar (responsável pela lavratura OU
--   da equipe do ato) na Minha Agenda, SEM criar linhas físicas — tudo virtual,
--   some sozinho quando comprovado:
--
--   • minhas_tarefas_listar: nova categoria "notificacoes" (1 card por
--     notificação, com prazo de regularização e de comprovação).
--   • agenda_sync_feed: lembrete DIÁRIO de (prazo_reg − 5) até prazo_comp, para
--     o celular (Google Agenda) — mesma mecânica do "lembrar todo dia".
--
--   Recria minhas_tarefas_listar + agenda_sync_feed (base db/266). Idempotente.
-- ════════════════════════════════════════════════════════════════════════

-- ── minhas_tarefas_listar: + categoria "notificacoes" ───────────────────
create or replace function public.minhas_tarefas_listar(p_token uuid)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_me record; v_atrib jsonb; v_pess jsonb; v_arq jsonb; v_notif jsonb; v_mat text;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão expirada. Faça login novamente.'; end if;
  v_mat := nullif(regexp_replace(coalesce(v_me.matricula,''),'\D','','g'),'');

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

  -- ── Notificações pendentes do militar (responsável OU equipe), virtuais ──
  select coalesce(jsonb_agg(t order by t_prazo nulls last, t_key), '[]'::jsonb)
    into v_notif
  from (
    select jsonb_build_object(
             'id', 'notif:'||n.num_notificacao, 'origem', 'notificacao',
             'num_notificacao', n.num_notificacao, 'num_ato_fisc', n.num_ato_fisc,
             'numero_reds', coalesce(nullif(n.numero_reds,''), nullif(f.numero_reds,'')),
             'municipio', n.municipio, 'descricao', n.descricao_not,
             'local_apresentacao', n.local_apresentacao,
             'prazo_reg', n.prazo_reg, 'prazo_comp', n.prazo_comp,
             'responsavel', n.responsavel_lavratura,
             'vencido', (n.prazo_comp is not null and n.prazo_comp < current_date),
             'status', 'pendente') as t,
           n.prazo_comp as t_prazo, n.num_notificacao as t_key
    from public.gaia_notificacoes n
    left join public.srai_notif_dados d on d.num_notificacao = n.num_notificacao
    left join public.gaia_fiscalizacoes f on f.num_ato_fisc = n.num_ato_fisc
    where coalesce(d.comprovado,false) = false
      and n.prazo_comp is not null
      and ( (v_mat is not null and n.responsavel_matricula = v_mat)
            or n.militares @> jsonb_build_array(jsonb_build_object('matricula', v_me.matricula)) )
  ) s;

  return jsonb_build_object('atribuidas', v_atrib, 'pessoais', v_pess,
                            'arquivadas', v_arq, 'notificacoes', v_notif);
end;
$$;

-- ── agenda_sync_feed: + lembrete diário das notificações (base db/266) ──
create or replace function public.agenda_sync_feed(p_sync uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_mid uuid; v_mat text; v_matraw text; v_out jsonb;
begin
  if p_sync is null then return '[]'::jsonb; end if;
  select id, nullif(regexp_replace(coalesce(matricula,''),'\D','','g'),''), matricula
    into v_mid, v_mat, v_matraw
    from public.militares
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
    select s.id::text as oid, s.titulo, s.prazo as inicio,
           s.observacao, s.prioridade, s.status, s.prazo as ord
    from src s
    where s.lembrar_de is null or s.lembrar_de >= s.prazo or s.prazo < now()

    union all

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
  ),
  -- ── Notificações: 1 ocorrência/dia de (prazo_reg − 5) até prazo_comp ──
  notif as (
    select n.num_notificacao, n.num_ato_fisc, n.municipio, n.local_apresentacao,
           n.descricao_not, n.prazo_reg, n.prazo_comp
      from public.gaia_notificacoes n
      left join public.srai_notif_dados d on d.num_notificacao = n.num_notificacao
     where coalesce(d.comprovado,false) = false
       and n.prazo_reg is not null and n.prazo_comp is not null
       and ( (v_mat is not null and n.responsavel_matricula = v_mat)
             or n.militares @> jsonb_build_array(jsonb_build_object('matricula', v_matraw)) )
  ),
  notif_occ as (
    select 'notif:' || nt.num_notificacao || '#' || to_char(g.d::date,'YYYY-MM-DD') as oid,
           'Auto de Notificação ' || nt.num_notificacao ||
             case when nt.prazo_comp < current_date then ' — VENCIDA (lavrar AI)' else ' — comprovar' end as titulo,
           ((g.d::date + time '09:00') at time zone 'America/Sao_Paulo') as inicio,
           (coalesce(nullif(nt.descricao_not,'')||'. ','')
             || case when nullif(nt.local_apresentacao,'') is not null then 'Apresentar em: '||nt.local_apresentacao||'. ' else '' end
             || 'Regularização até '||to_char(nt.prazo_reg,'DD/MM/YYYY')
             || '; comprovação até '||to_char(nt.prazo_comp,'DD/MM/YYYY')||'.') as observacao,
           'alta' as prioridade, 'pendente' as status,
           ((g.d::date + time '09:00') at time zone 'America/Sao_Paulo') as ord
    from notif nt
    cross join lateral generate_series(
           greatest( nt.prazo_reg - 5, (now() at time zone 'America/Sao_Paulo')::date ),
           nt.prazo_comp,
           interval '1 day'
         ) as g(d)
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
  from ( select oid, titulo, inicio, observacao, prioridade, status, ord from occ
         union all
         select oid, titulo, inicio, observacao, prioridade, status, ord from notif_occ ) u;

  return v_out;
end $$;

grant execute on function public.minhas_tarefas_listar(uuid) to anon;
grant execute on function public.agenda_sync_feed(uuid)      to anon, authenticated;

notify pgrst, 'reload schema';
