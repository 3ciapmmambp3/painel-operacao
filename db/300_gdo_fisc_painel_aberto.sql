-- ════════════════════════════════════════════════════════════════════════
-- 300_gdo_fisc_painel_aberto.sql — leitura do comparativo das 7 Cias para
--                                  TODOS os militares logados.
--
-- Decisão do user (2026-12-16): a tela gdo-fiscalizacao.html pode ser vista por
-- qualquer sessão válida (não só comando). A ESCRITA (gdo_fisc_cia_importar)
-- continua gated em _srai_pode — só quem atualiza o GAIA grava. Idempotente.
-- Depende de: 04 (_sessao_militar), 299 (tabela gdo_fisc_cia).
-- ════════════════════════════════════════════════════════════════════════

create or replace function public.gdo_fisc_painel(p_token uuid, p_ano int default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_me record; v_dados jsonb; v_at timestamptz;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  -- leitura liberada a qualquer sessão válida (dados sem PII)

  select coalesce(jsonb_agg(to_jsonb(t) order by t.data_abertura desc nulls last), '[]'::jsonb)
    into v_dados
  from (
    select num_ato_fisc, num_ai, tem_ai, cia, pelotao, gp, grupamento, ano, mes,
           data_abertura, municipio, latitude, longitude, bioma, agenda, porte,
           situacao_fiscalizacao, status_af, status_ai, tipo_demanda, demandante,
           operacao_vinculada, nome_operacao, valor_multa_simples_ufemg,
           valor_multa_diaria_ufemg, valor_advertencia_ufemg
    from public.gdo_fisc_cia
    where (p_ano is null or ano = p_ano)
  ) t;

  select max(updated_at) into v_at from public.gdo_fisc_cia where (p_ano is null or ano = p_ano);

  return jsonb_build_object('dados', v_dados, 'atualizado_em', v_at);
end $$;

grant execute on function public.gdo_fisc_painel(uuid, int) to anon, authenticated;
