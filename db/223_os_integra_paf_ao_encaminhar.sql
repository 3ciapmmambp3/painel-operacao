-- ══════════════════════════════════════════════════════════════════════
--  223 · Controle de OS → cadastra a Operação no PAF ao ENCAMINHAR
--
--  Quando uma OS marcada "é PAF" chega na etapa 'encaminhada' (Encaminhamento
--  ao Grupamento), o sistema cria/atualiza automaticamente a operação no PAF
--  (operacoes_paf_fapi), reaproveitando os dados da OS — sem recadastrar no
--  admin. Campos próprios do PAF ficam na OS: paf_id_operacao, pelotoes,
--  grupamentos (preenchidos no form da OS quando "é PAF"). Link = paf_op_id.
--  Cancelar a OS desativa a operação PAF vinculada.
--
--  Permissão: a integração roda dentro do os_mudar_etapa (Aux P3/Admin) —
--  security definer — então o Aux P3 passa a cadastrar o PAF via OS.
--  Idempotente. Rodar no Supabase. Depende de db/26, db/59, db/207, db/210.
-- ══════════════════════════════════════════════════════════════════════

alter table public.ordens_servico add column if not exists paf_id_operacao text;
alter table public.ordens_servico add column if not exists pelotoes        int[]  not null default '{}';
alter table public.ordens_servico add column if not exists grupamentos     text[] not null default '{}';
alter table public.ordens_servico add column if not exists paf_op_id       uuid;

-- ─── os_salvar: grava também paf_id_operacao / pelotoes / grupamentos ──
create or replace function public.os_salvar(p_token uuid, p_id uuid, p_dados jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_me record; v_row public.ordens_servico%rowtype; v_novo boolean; v_num integer; v_ano integer;
  v_pels int[];  v_gps text[];
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  if not public._pode_gerenciar_os_paf(v_me.nivel_acesso, v_me.funcao) then
    raise exception 'Sem permissão: controle do Aux P3 / Admin Geral.'; end if;

  v_novo := p_id is null;
  v_ano  := coalesce((p_dados->>'ano')::integer, extract(year from now())::integer);
  v_num  := nullif(btrim(p_dados->>'numero'),'')::integer;
  if v_novo and v_num is null then
    select coalesce(max(numero),0)+1 into v_num from public.ordens_servico where ano = v_ano;
  end if;
  v_pels := coalesce((select array_agg(e::int) from jsonb_array_elements_text(coalesce(p_dados->'pelotoes','[]'::jsonb)) e), '{}');
  v_gps  := coalesce((select array_agg(e)      from jsonb_array_elements_text(coalesce(p_dados->'grupamentos','[]'::jsonb)) e), '{}');

  if v_novo then
    insert into public.ordens_servico (numero, ano, operacao, descricao, com_diarias, is_paf, grupamento,
            paf_id_operacao, pelotoes, grupamentos,
            data_operacao_inicio, data_operacao_fim,
            os_url, os_arquivo, planilha_url, planilha_arquivo, doc_origem_url, doc_origem_arquivo,
            criado_por, atualizado_por)
    values (v_num, v_ano, nullif(btrim(p_dados->>'operacao'),''), nullif(btrim(p_dados->>'descricao'),''),
            coalesce((p_dados->>'com_diarias')::boolean,false), coalesce((p_dados->>'is_paf')::boolean,false),
            nullif(btrim(p_dados->>'grupamento'),''),
            nullif(btrim(p_dados->>'paf_id_operacao'),''), v_pels, v_gps,
            nullif(btrim(p_dados->>'data_operacao_inicio'),'')::date, nullif(btrim(p_dados->>'data_operacao_fim'),'')::date,
            nullif(btrim(p_dados->>'os_url'),''), nullif(btrim(p_dados->>'os_arquivo'),''),
            nullif(btrim(p_dados->>'planilha_url'),''), nullif(btrim(p_dados->>'planilha_arquivo'),''),
            nullif(btrim(p_dados->>'doc_origem_url'),''), nullif(btrim(p_dados->>'doc_origem_arquivo'),''),
            v_me.matricula, v_me.matricula)
    returning * into v_row;
    insert into public.os_tramitacao (os_id, etapa, data, responsavel, criado_por)
    values (v_row.id, coalesce(nullif(btrim(p_dados->>'etapa'),''),'elaboracao'), current_date, v_me.matricula, v_me.matricula);
  else
    update public.ordens_servico set
      operacao = coalesce(nullif(btrim(p_dados->>'operacao'),''), operacao),
      descricao = p_dados->>'descricao',
      com_diarias = coalesce((p_dados->>'com_diarias')::boolean, com_diarias),
      is_paf = coalesce((p_dados->>'is_paf')::boolean, is_paf),
      grupamento = p_dados->>'grupamento',
      paf_id_operacao = case when p_dados ? 'paf_id_operacao' then nullif(btrim(p_dados->>'paf_id_operacao'),'') else paf_id_operacao end,
      pelotoes    = case when p_dados ? 'pelotoes'    then v_pels else pelotoes end,
      grupamentos = case when p_dados ? 'grupamentos' then v_gps  else grupamentos end,
      data_operacao_inicio = nullif(btrim(p_dados->>'data_operacao_inicio'),'')::date,
      data_operacao_fim    = nullif(btrim(p_dados->>'data_operacao_fim'),'')::date,
      os_url = coalesce(p_dados->>'os_url', os_url),
      os_arquivo = coalesce(p_dados->>'os_arquivo', os_arquivo),
      planilha_url = coalesce(p_dados->>'planilha_url', planilha_url),
      planilha_arquivo = coalesce(p_dados->>'planilha_arquivo', planilha_arquivo),
      doc_origem_url = coalesce(p_dados->>'doc_origem_url', doc_origem_url),
      doc_origem_arquivo = coalesce(p_dados->>'doc_origem_arquivo', doc_origem_arquivo),
      atualizado_por = v_me.matricula, atualizado_em = now()
    where id = p_id returning * into v_row;
    if v_row.id is null then raise exception 'OS não encontrada.'; end if;
  end if;
  return to_jsonb(v_row);
end $$;

-- ─── os_mudar_etapa: ao 'encaminhada' cadastra/atualiza o PAF ─────────
create or replace function public.os_mudar_etapa(p_token uuid, p_id uuid, p_dados jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_me record; v_row public.ordens_servico%rowtype; v_etapa text; v_pafid uuid;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  if not public._pode_gerenciar_os_paf(v_me.nivel_acesso, v_me.funcao) then
    raise exception 'Sem permissão.'; end if;
  v_etapa := p_dados->>'etapa';
  if v_etapa is null or v_etapa not in ('elaboracao','aguardando_autorizacao','autorizada','sdv','paf','encaminhada','execucao','concluida','cancelada') then
    raise exception 'Etapa inválida.'; end if;

  update public.ordens_servico set etapa = v_etapa, atualizado_por = v_me.matricula, atualizado_em = now()
  where id = p_id returning * into v_row;
  if v_row.id is null then raise exception 'OS não encontrada.'; end if;

  insert into public.os_tramitacao (os_id, etapa, data, responsavel, obs, criado_por)
  values (p_id, v_etapa, coalesce(nullif(btrim(p_dados->>'data'),'')::date, current_date),
          coalesce(nullif(btrim(p_dados->>'responsavel'),''), v_me.matricula),
          nullif(btrim(p_dados->>'obs'),''), v_me.matricula);

  -- INTEGRAÇÃO PAF: ao ENCAMINHAR ao Grupamento, cadastra/atualiza a Operação no PAF
  if v_etapa = 'encaminhada' and coalesce(v_row.is_paf, false) then
    if v_row.paf_op_id is null then
      insert into public.operacoes_paf_fapi (tipo, id_operacao, nome, pelotoes, grupamentos, inicio, final, os_numero, ativo, atualizado_por)
      values ('PAF',
              coalesce(nullif(btrim(v_row.paf_id_operacao),''), 'OS '||v_row.numero||'/'||v_row.ano),
              v_row.operacao, coalesce(v_row.pelotoes,'{}'), coalesce(v_row.grupamentos,'{}'),
              v_row.data_operacao_inicio, v_row.data_operacao_fim,
              v_row.numero||'/'||v_row.ano, true, v_me.matricula)
      returning id into v_pafid;
      update public.ordens_servico set paf_op_id = v_pafid where id = p_id;
    else
      update public.operacoes_paf_fapi set
        id_operacao = coalesce(nullif(btrim(v_row.paf_id_operacao),''), id_operacao),
        nome = v_row.operacao, pelotoes = coalesce(v_row.pelotoes,'{}'), grupamentos = coalesce(v_row.grupamentos,'{}'),
        inicio = v_row.data_operacao_inicio, final = v_row.data_operacao_fim,
        os_numero = v_row.numero||'/'||v_row.ano, ativo = true,
        atualizado_por = v_me.matricula, atualizado_em = now()
      where id = v_row.paf_op_id;
    end if;
  elsif v_etapa = 'cancelada' and v_row.paf_op_id is not null then
    update public.operacoes_paf_fapi set ativo = false, atualizado_por = v_me.matricula, atualizado_em = now()
    where id = v_row.paf_op_id;
  end if;

  return to_jsonb(v_row);
end $$;

grant execute on function public.os_salvar(uuid, uuid, jsonb)      to anon, authenticated;
grant execute on function public.os_mudar_etapa(uuid, uuid, jsonb) to anon, authenticated;

notify pgrst, 'reload schema';
