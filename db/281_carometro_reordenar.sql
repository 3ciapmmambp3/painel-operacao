-- ════════════════════════════════════════════════════════════════════════
-- 281_carometro_reordenar.sql
--   Carômetro:
--     • carometro_listar passa a devolver antiguidade_posto/turma (almanaque),
--       os TOTAIS da Cia (frações = grupamentos, pelotões) e pode_ordenar;
--       e ORDENA por antiguidade (antiguidade_ordem → posto → ORD.ANT → promoção).
--     • carometro_reordenar(p_token, p_ids): arrastar no carômetro grava a
--       antiguidade (antiguidade_ordem, 1..N global — o MESMO campo da aba
--       Efetivo, db/111). PRESERVA a posição dos militares que a pessoa NÃO vê
--       (ex.: a P2, oculta ao Aux P1): os ocultos ficam ancorados na posição
--       global atual e os visíveis entram, na ordem enviada, nos espaços livres.
--       Restrito a quem gere o efetivo (_efetivo_pode = Aux P1 / Admin / Comando).
--   Depende de: 279 (carometro_listar), 111 (_efetivo_pode via 102), 280
--   (antiguidade_posto/turma). Idempotente. Rodar no SQL Editor.
-- ════════════════════════════════════════════════════════════════════════

-- Regra de antiguidade: no MESMO posto, a ativa (QPPM) é sempre mais antiga que
-- o QPR/QOR (reserva reconvocada). 0 = ativa (vem antes), 1 = reserva reconvocada.
create or replace function public._quadro_reserva(p_situacao text, p_posto text default '')
returns int language sql immutable as $$
  select case when coalesce(p_situacao,'') ~* '(recond|reconv|reserv)'
           or coalesce(p_posto,'')    ~* '\y(qpr|qor)\y'
         then 1 else 0 end;
$$;
grant execute on function public._quadro_reserva(text, text) to anon;

create or replace function public.carometro_listar(p_token uuid, p_filtros jsonb default '{}'::jsonb)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_me record; v_rows jsonb;
  v_ve_cia boolean; v_cmt_pel boolean; v_aux_pel boolean; v_ve_intel boolean; v_pode boolean;
  v_fracoes int; v_pelotoes int;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada. Faça login novamente.'; end if;
  perform set_config('statement_timeout', '30000', true);

  v_cmt_pel  := ( coalesce(v_me.funcao,'') ~* '(cmt|comandante)' and coalesce(v_me.funcao,'') ~* 'pel' );
  v_ve_cia   := public._carometro_ve_cia(v_me.nivel_acesso, v_me.funcao);
  v_aux_pel  := ( lower(coalesce(v_me.nivel_acesso,'')) = 'admin_pelotao' and not v_cmt_pel );
  v_ve_intel := ( lower(coalesce(v_me.nivel_acesso,'')) = 'admin_geral'
               or ( coalesce(v_me.funcao,'') ~* '(cmt|comandante)' and coalesce(v_me.funcao,'') ~* '\ycia\y' )
               or public._eh_inteligencia(v_me.funcao) );
  v_pode     := public._efetivo_pode(v_me.nivel_acesso, v_me.funcao);

  -- Totais da Companhia (independe do escopo): frações (grupamentos) e pelotões.
  select count(distinct grupamento_id) filter (where grupamento_id ~* 'GP'),
         count(distinct (regexp_match(grupamento_id, '(\d+)\s*º?\s*PEL', 'i'))[1]) filter (where grupamento_id ~* 'PEL')
    into v_fracoes, v_pelotoes
    from public.militares
   where ativo = true and matricula_clean not in ('0000001','0000002','0000003','0000004');

  select coalesce(
           jsonb_agg(to_jsonb(t) order by t.ord_antig, t.rank_posto, t.qpr_rank, t.antiguidade_posto nulls last,
                                           t.ultima_promocao nulls last, t.matricula_clean),
           '[]'::jsonb)
    into v_rows
  from (
    select m.id, m.matricula, m.matricula_clean, m.posto_graduacao,
           m.nome_completo, m.nome_guerra, m.funcao, m.grupamento_id,
           coalesce(m.situacao_efetivo,'ATIVO') as situacao_efetivo,
           m.nome_unidade, m.nome_unidade_principal, m.nome_rpm,
           m.tipo_atividade, m.ultima_promocao, m.classificacao_curso, m.antiguidade_ordem,
           m.antiguidade_posto, m.antiguidade_turma,
           m.email, m.email_funcional, m.email_pessoal,
           m.telefone_funcional, m.telefone_pessoal1,
           case when m.data_nascimento is not null
                then extract(year from age(m.data_nascimento))::int end as idade,
           f.drive_id,
           coalesce(m.antiguidade_ordem, 999999) as ord_antig,
           public._posto_rank(m.posto_graduacao) as rank_posto,
           public._quadro_reserva(m.situacao_efetivo, m.posto_graduacao) as qpr_rank
      from public.militares m
      left join public.efetivo_fotos f on f.matricula_clean = m.matricula_clean
     where m.ativo = true
       and m.matricula_clean not in ('0000001','0000002','0000003','0000004')
       and (
             (
               ( v_ve_cia
                 or m.id = v_me.id
                 or ( v_aux_pel and public._eh_do_pelotao(array[m.grupamento_id], v_me.grupamento_id) )
                 or public._eh_do_grupamento(array[m.grupamento_id], v_me.grupamento_id) )
               and ( not public._eh_inteligencia(m.funcao) or v_ve_intel or m.id = v_me.id )
             )
             or ( v_ve_intel and public._eh_inteligencia(m.funcao) )
             or m.id = v_me.id
       )
  ) t;

  return jsonb_build_object(
    'ok', true,
    've_cia', v_ve_cia, 'aux_pel', v_aux_pel, 've_intel', v_ve_intel,
    'pode_ordenar', v_pode,
    'cia', jsonb_build_object('fracoes', coalesce(v_fracoes,0), 'pelotoes', coalesce(v_pelotoes,0)),
    'eu', jsonb_build_object('id', v_me.id, 'nome_guerra', v_me.nome_guerra, 'grupamento_id', v_me.grupamento_id),
    'rows', v_rows
  );
end $$;
grant execute on function public.carometro_listar(uuid, jsonb) to anon;

-- ── Arrastar: grava antiguidade_ordem global preservando os ocultos (P2) ──
create or replace function public.carometro_reordenar(p_token uuid, p_ids uuid[])
returns void
language plpgsql security definer set search_path = public as $$
declare v_me record;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão expirada. Faça login novamente.'; end if;
  if not public._efetivo_pode(v_me.nivel_acesso, v_me.funcao) then
    raise exception 'Ordenação da antiguidade restrita ao Aux P1 / Comando.';
  end if;
  if p_ids is null or array_length(p_ids,1) is null then return; end if;

  with atual as (
    select m.id,
           row_number() over (order by coalesce(m.antiguidade_ordem,999999),
                                        public._posto_rank(m.posto_graduacao),
                                        public._quadro_reserva(m.situacao_efetivo, m.posto_graduacao),
                                        m.antiguidade_posto nulls last,
                                        m.ultima_promocao nulls last,
                                        m.matricula_clean)::int as pos
      from public.militares m
     where m.ativo = true and m.matricula_clean not in ('0000001','0000002','0000003','0000004')
  ),
  payload as (
    select id, ordinality::int as k from unnest(p_ids) with ordinality as u(id, ordinality)
  ),
  hidden as (   -- ativos que a pessoa NÃO enviou (ocultos a ela, ex.: P2) → ficam ancorados
    select a.id, a.pos from atual a where not exists (select 1 from payload p where p.id = a.id)
  ),
  vis_slots as ( -- posições livres (não ocupadas por ocultos), em ordem crescente
    select a.pos, row_number() over (order by a.pos) as slot_rank
      from atual a where not exists (select 1 from hidden h where h.id = a.id)
  ),
  vis_final as ( -- k-ésimo do payload → k-ésima posição livre
    select p.id, vs.pos as newpos
      from payload p join vis_slots vs on vs.slot_rank = p.k
  ),
  final as (
    select id, pos as newpos from hidden
    union all
    select id, newpos from vis_final
  )
  update public.militares m set antiguidade_ordem = f.newpos
    from final f where m.id = f.id;
end $$;
grant execute on function public.carometro_reordenar(uuid, uuid[]) to anon;

notify pgrst, 'reload schema';
