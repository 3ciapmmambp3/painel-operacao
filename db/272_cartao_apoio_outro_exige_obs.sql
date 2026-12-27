-- ════════════════════════════════════════════════════════════════════════
--  CARTÃO PROGRAMA — apoio com motivo "Outro" EXIGE a observação
--
--  Complementa db/271: quando o cartão é de apoio (grupamento ≠ lotação, sem
--  escopo de gestão) e o motivo escolhido é "Outro", a observação passa a ser
--  obrigatória — senão o militar seleciona "Outro" e não descreve nada.
--  Só redefine cartao_criar (demais objetos do db/271 permanecem). Idempotente.
-- ════════════════════════════════════════════════════════════════════════

create or replace function public.cartao_criar(p_token uuid, dados jsonb)
returns public.cartoes_programa
language plpgsql security definer set search_path = public as $$
declare
  v_me record; v_ano int; v_seq int; v_grup text; v_row public.cartoes_programa;
  v_demandas jsonb := coalesce(dados->'demandas', '[]'::jsonb);
  v_tem_escopo boolean; v_proprio boolean; v_apoio boolean;
  v_mtipo text; v_mobs text;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão expirada. Faça login novamente.'; end if;

  v_grup := nullif(btrim(dados->>'grupamento_id'), '');
  if v_grup is null then raise exception 'Grupamento é obrigatório.'; end if;
  if coalesce(dados->>'data_empenho','') = '' then raise exception 'Data de empenho é obrigatória.'; end if;

  -- Apoio = grupamento de atuação diferente da lotação E sem escopo de gestão
  -- sobre ele. Nesse caso o motivo é obrigatório (rastreabilidade do comando).
  v_tem_escopo := public._cartao_pode_ver(v_me.nivel_acesso, v_me.funcao, v_me.grupamento_id, v_grup);
  v_proprio    := upper(v_grup) = upper(coalesce(v_me.grupamento_id,''));
  v_apoio      := (not v_proprio) and (not v_tem_escopo);

  v_mtipo := nullif(btrim(dados->>'apoio_motivo_tipo'), '');
  v_mobs  := nullif(btrim(dados->>'apoio_motivo_obs'),  '');
  if v_apoio and v_mtipo is null then
    raise exception 'Este cartão é de apoio a outro grupamento. Informe o motivo do apoio.';
  end if;
  if v_apoio and v_mtipo = 'Outro' and v_mobs is null then
    raise exception 'Motivo "Outro": descreva o apoio no campo de observação.';
  end if;
  if not v_apoio then v_mtipo := null; v_mobs := null; end if;   -- não guarda motivo fora de apoio

  v_ano := coalesce(nullif(dados->>'ano','')::int, extract(year from (dados->>'data_empenho')::date)::int);
  v_seq := public.proximo_numero(v_ano, 'cartao');

  insert into public.cartoes_programa (
    numero, numero_seq, ano,
    grupamento_id, grupamento_completo, data_empenho, turno, equipe, mes_servico,
    tipo_servico, operacao, operacao_descr,
    efetivo_total, efetivo_ferias, efetivo_licenciado,
    comandante, motorista, patrulheiros, total_militares, viatura,
    demandas, respostas, status,
    alterou_escala, motivo_alteracao, observacoes_equipe,
    apoio, apoio_motivo_tipo, apoio_motivo_obs,
    criado_por_matricula, criado_por_nome, criado_por_posto
  ) values (
    lpad(v_seq::text, 3, '0') || '/' || v_ano::text, v_seq, v_ano,
    v_grup, nullif(dados->>'grupamento_completo',''), (dados->>'data_empenho')::date,
    nullif(dados->>'turno',''), nullif(dados->>'equipe',''), nullif(dados->>'mes_servico',''),
    nullif(dados->>'tipo_servico',''), nullif(dados->>'operacao',''), nullif(dados->>'operacao_descr',''),
    nullif(dados->>'efetivo_total','')::int, nullif(dados->>'efetivo_ferias','')::int, nullif(dados->>'efetivo_licenciado','')::int,
    nullif(dados->>'comandante',''), nullif(dados->>'motorista',''),
    coalesce(dados->'patrulheiros','[]'::jsonb), nullif(dados->>'total_militares','')::int, nullif(dados->>'viatura',''),
    v_demandas, '{}'::jsonb, public._cartao_status(v_demandas, '{}'::jsonb),
    coalesce((dados->>'alterou_escala')::boolean, false), nullif(dados->>'motivo_alteracao',''), nullif(dados->>'observacoes_equipe',''),
    v_apoio, v_mtipo, v_mobs,
    v_me.matricula, coalesce(v_me.nome_completo, v_me.matricula), v_me.posto_graduacao
  ) returning * into v_row;

  return v_row;
end;
$$;

grant execute on function public.cartao_criar(uuid, jsonb) to anon;
