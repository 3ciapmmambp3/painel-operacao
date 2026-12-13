-- ════════════════════════════════════════════════════════════════════════
-- 278_carometro_inteligencia.sql
--   SIGILO DA P2 no Carômetro (db/277).
--   Militares da Seção de Inteligência (P2) NÃO podem ficar visíveis para
--   todos. Passam a aparecer SOMENTE para:
--     • o Comando  — Admin Geral e Cmt da Cia; e
--     • a própria Inteligência — Cmt SI, Aux P2, Agente de Inteligência;
--     • a própria pessoa (sempre se vê).
--   Importante: Cmt de Pelotão, SRAI e Aux P1/P3/P4/P5 — mesmo vendo a Cia
--   inteira — NÃO veem a P2.
--   Reciprocamente, quem é do Comando/Inteligência enxerga TODA a Seção de
--   Inteligência, mesmo que esses militares estejam fora do seu grupamento
--   (a P2 costuma ter grupamento 'ADM', sem GP/PEL).
--
--   Detecção (por função): contém 'Inteligência' OU 'P2' OU 'SI'.
--   Conferida com o Aux P1 (lista revisada: Agente de Inteligência e Cmt SI).
--   Depende de: 277 (carometro_listar). Idempotente. Rodar no SQL Editor.
-- ════════════════════════════════════════════════════════════════════════

-- ── Detector: a FUNÇÃO é da Seção de Inteligência (P2)? ───────────────────
create or replace function public._eh_inteligencia(p_funcao text)
returns boolean language sql immutable as $$
  select coalesce(p_funcao,'') ~* 'intelig'        -- "Agente de Inteligência", "Inteligência"
      or coalesce(p_funcao,'') ~* '\yp\s*2\y'       -- "Aux P2", "P 2"
      or coalesce(p_funcao,'') ~* '\ysi\y';         -- "Cmt SI", "SI"
$$;
grant execute on function public._eh_inteligencia(text) to anon;

-- ── carometro_listar: + regra de sigilo da P2 ────────────────────────────
create or replace function public.carometro_listar(p_token uuid, p_filtros jsonb default '{}'::jsonb)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_me record; v_rows jsonb;
  v_ve_cia boolean; v_cmt_pel boolean; v_aux_pel boolean; v_ve_intel boolean;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada. Faça login novamente.'; end if;
  perform set_config('statement_timeout', '30000', true);

  v_cmt_pel  := ( coalesce(v_me.funcao,'') ~* '(cmt|comandante)' and coalesce(v_me.funcao,'') ~* 'pel' );
  v_ve_cia   := public._carometro_ve_cia(v_me.nivel_acesso, v_me.funcao);
  v_aux_pel  := ( lower(coalesce(v_me.nivel_acesso,'')) = 'admin_pelotao' and not v_cmt_pel );
  -- Quem pode ver a P2: Comando (Admin Geral / Cmt Cia) ou a própria Inteligência.
  v_ve_intel := ( lower(coalesce(v_me.nivel_acesso,'')) = 'admin_geral'
               or ( coalesce(v_me.funcao,'') ~* '(cmt|comandante)' and coalesce(v_me.funcao,'') ~* '\ycia\y' )
               or public._eh_inteligencia(v_me.funcao) );

  select coalesce(
           jsonb_agg(to_jsonb(t) order by t.rank_posto, t.ultima_promocao nulls last, t.nome_completo),
           '[]'::jsonb)
    into v_rows
  from (
    select m.id, m.matricula, m.matricula_clean, m.posto_graduacao,
           m.nome_completo, m.nome_guerra, m.funcao, m.grupamento_id,
           coalesce(m.situacao_efetivo,'ATIVO') as situacao_efetivo,
           m.nome_unidade, m.nome_unidade_principal, m.nome_rpm,
           m.tipo_atividade, m.ultima_promocao,
           f.drive_id,
           public._posto_rank(m.posto_graduacao) as rank_posto
      from public.militares m
      left join public.efetivo_fotos f on f.matricula_clean = m.matricula_clean
     where m.ativo = true
       and m.matricula_clean not in ('0000001','0000002','0000003','0000004')
       and (
             -- escopo-base de visão E, se o militar for da P2, só quem pode ver Inteligência
             (
               ( v_ve_cia
                 or m.id = v_me.id
                 or ( v_aux_pel and public._eh_do_pelotao(array[m.grupamento_id], v_me.grupamento_id) )
                 or public._eh_do_grupamento(array[m.grupamento_id], v_me.grupamento_id) )
               and ( not public._eh_inteligencia(m.funcao) or v_ve_intel or m.id = v_me.id )
             )
             -- Comando/Inteligência veem TODA a Seção de Inteligência (mesmo fora do escopo)
             or ( v_ve_intel and public._eh_inteligencia(m.funcao) )
             -- a própria pessoa sempre se vê
             or m.id = v_me.id
       )
  ) t;

  return jsonb_build_object(
    'ok', true,
    've_cia', v_ve_cia,
    'aux_pel', v_aux_pel,
    've_intel', v_ve_intel,
    'eu', jsonb_build_object('id', v_me.id, 'nome_guerra', v_me.nome_guerra, 'grupamento_id', v_me.grupamento_id),
    'rows', v_rows
  );
end $$;
grant execute on function public.carometro_listar(uuid, jsonb) to anon;

notify pgrst, 'reload schema';
