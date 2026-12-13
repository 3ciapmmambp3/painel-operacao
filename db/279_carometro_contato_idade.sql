-- ════════════════════════════════════════════════════════════════════════
-- 279_carometro_contato_idade.sql
--   Carômetro: o carometro_listar passa a:
--     • devolver contato (e-mail e telefone) p/ o modal;
--     • devolver a IDADE (anos, derivada de data_nascimento — não expõe a data)
--       p/ o KPI "média de idade";
--     • devolver antiguidade_ordem e classificacao_curso (ordenação);
--     • ORDENAR por ANTIGUIDADE igual à aba Efetivo
--       (antiguidade_ordem → posto → última promoção → matrícula), de modo que
--       a ordem do servidor já seja a antiguidade (o front usa como __ord).
--   Mantém o escopo de visão (255/256) e o sigilo da P2 (278).
--   Depende de: 278. Idempotente. Rodar no SQL Editor.
-- ════════════════════════════════════════════════════════════════════════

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
  v_ve_intel := ( lower(coalesce(v_me.nivel_acesso,'')) = 'admin_geral'
               or ( coalesce(v_me.funcao,'') ~* '(cmt|comandante)' and coalesce(v_me.funcao,'') ~* '\ycia\y' )
               or public._eh_inteligencia(v_me.funcao) );

  select coalesce(
           jsonb_agg(to_jsonb(t) order by t.ord_antig, t.rank_posto, t.ultima_promocao nulls last, t.matricula_clean),
           '[]'::jsonb)
    into v_rows
  from (
    select m.id, m.matricula, m.matricula_clean, m.posto_graduacao,
           m.nome_completo, m.nome_guerra, m.funcao, m.grupamento_id,
           coalesce(m.situacao_efetivo,'ATIVO') as situacao_efetivo,
           m.nome_unidade, m.nome_unidade_principal, m.nome_rpm,
           m.tipo_atividade, m.ultima_promocao, m.classificacao_curso, m.antiguidade_ordem,
           m.email, m.email_funcional, m.email_pessoal,
           m.telefone_funcional, m.telefone_pessoal1,
           case when m.data_nascimento is not null
                then extract(year from age(m.data_nascimento))::int end as idade,
           f.drive_id,
           coalesce(m.antiguidade_ordem, 999999) as ord_antig,
           public._posto_rank(m.posto_graduacao) as rank_posto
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
    've_cia', v_ve_cia,
    'aux_pel', v_aux_pel,
    've_intel', v_ve_intel,
    'eu', jsonb_build_object('id', v_me.id, 'nome_guerra', v_me.nome_guerra, 'grupamento_id', v_me.grupamento_id),
    'rows', v_rows
  );
end $$;
grant execute on function public.carometro_listar(uuid, jsonb) to anon;

notify pgrst, 'reload schema';
