-- ════════════════════════════════════════════════════════════════════════
-- 277_carometro_listar.sql
--   CARÔMETRO (P1 / Recursos Humanos) — lista o efetivo VISÍVEL ao militar
--   logado, com a foto (db/276) e os dados básicos p/ o card e o modal.
--
--   ESCOPO DE VISÃO (igual às demandas / Controle — db/255/256):
--     • "Vê a Cia inteira" (_carometro_ve_cia): Admin Geral, SRAI/Cmt Cia
--       (_srai_pode), Cmt de Pelotão (cmt/comandante + pel) e os Auxiliares
--       de seção P1..P5 (aux + p1..p5).
--     • Aux de Pelotão (nivel 'admin_pelotao' que NÃO é Cmt): vê TODO o seu
--       pelotão (casa só pelo Nº do PEL — _eh_do_pelotao).
--     • Demais militares: veem o seu GRUPAMENTO exato (GP+PEL — _eh_do_grupamento)
--       e a si mesmos.
--
--   Depende de: 04 (_sessao_militar, militares), 101/106 (_posto_rank),
--   232 (_srai_pode), 255 (_eh_do_grupamento), 256 (_eh_do_pelotao),
--   276 (efetivo_fotos). Idempotente. Rodar no SQL Editor (depois do 276).
-- ════════════════════════════════════════════════════════════════════════

-- ── Quem vê a Companhia inteira (visão do carômetro) ──────────────────────
create or replace function public._carometro_ve_cia(p_nivel text, p_funcao text)
returns boolean language sql immutable as $$
  select public._srai_pode(p_nivel, p_funcao)                          -- Admin / SRAI / Cmt Cia
      or ( coalesce(p_funcao,'') ~* '(cmt|comandante)' and coalesce(p_funcao,'') ~* 'pel' )  -- Cmt de Pelotão
      or ( coalesce(p_funcao,'') ~* 'aux' and coalesce(p_funcao,'') ~* 'p\s*[1-5]' );         -- Aux P1..P5
$$;
grant execute on function public._carometro_ve_cia(text, text) to anon;

-- ── Listar o efetivo visível, com foto e dados básicos ────────────────────
create or replace function public.carometro_listar(p_token uuid, p_filtros jsonb default '{}'::jsonb)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_me record; v_rows jsonb;
  v_ve_cia boolean; v_cmt_pel boolean; v_aux_pel boolean;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada. Faça login novamente.'; end if;
  perform set_config('statement_timeout', '30000', true);

  v_cmt_pel := ( coalesce(v_me.funcao,'') ~* '(cmt|comandante)' and coalesce(v_me.funcao,'') ~* 'pel' );
  v_ve_cia  := public._carometro_ve_cia(v_me.nivel_acesso, v_me.funcao);
  v_aux_pel := ( lower(coalesce(v_me.nivel_acesso,'')) = 'admin_pelotao' and not v_cmt_pel );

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
             v_ve_cia
          or m.id = v_me.id
          or ( v_aux_pel and public._eh_do_pelotao(array[m.grupamento_id], v_me.grupamento_id) )
          or public._eh_do_grupamento(array[m.grupamento_id], v_me.grupamento_id)
       )
  ) t;

  return jsonb_build_object(
    'ok', true,
    've_cia', v_ve_cia,
    'aux_pel', v_aux_pel,
    'eu', jsonb_build_object('id', v_me.id, 'nome_guerra', v_me.nome_guerra, 'grupamento_id', v_me.grupamento_id),
    'rows', v_rows
  );
end $$;
grant execute on function public.carometro_listar(uuid, jsonb) to anon;

notify pgrst, 'reload schema';
