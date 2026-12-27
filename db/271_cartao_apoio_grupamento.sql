-- ════════════════════════════════════════════════════════════════════════
--  CARTÃO PROGRAMA — lançar em OUTRO grupamento (APOIO) com rastreabilidade
--
--  Problema: o Cartão Programa só podia ser lançado para o grupamento de
--  LOTAÇÃO do militar (db/139 travava o operacional no próprio grupamento).
--  Em apoios, quem costuma lançar é o militar mais antigo — que muitas vezes
--  NÃO pertence ao grupamento apoiado.
--
--  Agora: qualquer militar logado lança para qualquer grupamento. Quando o
--  grupamento ≠ a lotação dele E ele não tem escopo de gestão sobre aquele
--  grupamento (apoio real), o MOTIVO passa a ser obrigatório — e o cartão fica
--  marcado como apoio (apoio=true) com o motivo, para o comando saber por que
--  um militar de fora lançou ali. Quem criou (criado_por_*) já era registrado.
--
--  Depende de: 127 (cartao_criar/editar, _cartao_pode_ver), 138/139.
--  Idempotente. Rodar por último.
-- ════════════════════════════════════════════════════════════════════════

alter table public.cartoes_programa add column if not exists apoio             boolean not null default false;
alter table public.cartoes_programa add column if not exists apoio_motivo_tipo text;
alter table public.cartoes_programa add column if not exists apoio_motivo_obs  text;

-- ─── CRIAR: libera outro grupamento; apoio real exige motivo ────────────────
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

-- ─── EDITAR: além da gestão, o CRIADOR edita o próprio cartão (inclui apoio) ──
create or replace function public.cartao_editar(p_token uuid, p_id uuid, dados jsonb)
returns public.cartoes_programa
language plpgsql security definer set search_path = public as $$
declare v_me record; v_cur public.cartoes_programa; v_row public.cartoes_programa;
        v_demandas jsonb;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão expirada. Faça login novamente.'; end if;
  select * into v_cur from public.cartoes_programa where id = p_id and ativo = true;
  if v_cur.id is null then raise exception 'Cartão não encontrado.'; end if;
  -- gestão com escopo OU o próprio militar que criou (caso de apoio).
  if not ( public._cartao_pode_ver(v_me.nivel_acesso, v_me.funcao, v_me.grupamento_id, v_cur.grupamento_id)
           or lpad(regexp_replace(coalesce(v_cur.criado_por_matricula,''),'\D','','g'),7,'0') = v_me.matricula_clean ) then
    raise exception 'Você não pode editar este cartão.';
  end if;

  v_demandas := coalesce(dados->'demandas', v_cur.demandas);

  update public.cartoes_programa set
    grupamento_id       = coalesce(nullif(dados->>'grupamento_id',''), grupamento_id),
    grupamento_completo = coalesce(nullif(dados->>'grupamento_completo',''), grupamento_completo),
    data_empenho        = coalesce(nullif(dados->>'data_empenho','')::date, data_empenho),
    turno               = coalesce(nullif(dados->>'turno',''), turno),
    equipe              = coalesce(nullif(dados->>'equipe',''), equipe),
    mes_servico         = coalesce(nullif(dados->>'mes_servico',''), mes_servico),
    tipo_servico        = coalesce(nullif(dados->>'tipo_servico',''), tipo_servico),
    operacao            = coalesce(nullif(dados->>'operacao',''), operacao),
    operacao_descr      = case when dados ? 'operacao_descr' then nullif(dados->>'operacao_descr','') else operacao_descr end,
    efetivo_total       = case when dados ? 'efetivo_total' then nullif(dados->>'efetivo_total','')::int else efetivo_total end,
    efetivo_ferias      = case when dados ? 'efetivo_ferias' then nullif(dados->>'efetivo_ferias','')::int else efetivo_ferias end,
    efetivo_licenciado  = case when dados ? 'efetivo_licenciado' then nullif(dados->>'efetivo_licenciado','')::int else efetivo_licenciado end,
    comandante          = coalesce(nullif(dados->>'comandante',''), comandante),
    motorista           = coalesce(nullif(dados->>'motorista',''), motorista),
    patrulheiros        = case when dados ? 'patrulheiros' then dados->'patrulheiros' else patrulheiros end,
    total_militares     = case when dados ? 'total_militares' then nullif(dados->>'total_militares','')::int else total_militares end,
    viatura             = coalesce(nullif(dados->>'viatura',''), viatura),
    demandas            = v_demandas,
    status              = public._cartao_status(v_demandas, respostas),
    alterou_escala      = case when dados ? 'alterou_escala' then (dados->>'alterou_escala')::boolean else alterou_escala end,
    motivo_alteracao    = case when dados ? 'motivo_alteracao' then nullif(dados->>'motivo_alteracao','') else motivo_alteracao end,
    observacoes_equipe  = case when dados ? 'observacoes_equipe' then nullif(dados->>'observacoes_equipe','') else observacoes_equipe end,
    apoio_motivo_tipo   = case when dados ? 'apoio_motivo_tipo' then nullif(dados->>'apoio_motivo_tipo','') else apoio_motivo_tipo end,
    apoio_motivo_obs    = case when dados ? 'apoio_motivo_obs'  then nullif(dados->>'apoio_motivo_obs','')  else apoio_motivo_obs  end
  where id = p_id returning * into v_row;

  return v_row;
end;
$$;

grant execute on function public.cartao_criar(uuid, jsonb)            to anon;
grant execute on function public.cartao_editar(uuid, uuid, jsonb)     to anon;
