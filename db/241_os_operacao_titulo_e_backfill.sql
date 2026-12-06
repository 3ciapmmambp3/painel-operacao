-- ══════════════════════════════════════════════════════════════════════
--  241 · OS → Operação: título "OS NNN.3/ANO - <operação> - <pel>",
--         vínculo por os_id (não duplica ao editar) e BACKFILL das já
--         autorizadas/aguardando execução.
--
--  Substitui o bloco simples do db/240 (que cadastrava só o título puro).
--  O nome no Cadastro de Operações passa a ser idêntico ao da aba Controle
--  de OS: OS <numero padrão 3 díg>.3/<ano> - <operação> - <grupamento de destino>.
--
--  Idempotente. Depende de db/240 (os_salvar) e db/16 (operacoes).
-- ══════════════════════════════════════════════════════════════════════

-- 1) vínculo operação ↔ OS
alter table public.operacoes add column if not exists os_id uuid references public.ordens_servico(id) on delete set null;
create unique index if not exists uq_operacoes_os on public.operacoes(os_id) where os_id is not null;

-- 2) helper: cadastra/atualiza a operação a partir de UMA OS (não-PAF)
create or replace function public._os_cadastrar_operacao(p_os_id uuid, p_por text default null)
returns void language plpgsql security definer set search_path = public as $$
declare o public.ordens_servico%rowtype; v_nome text; v_por text; v_id uuid;
begin
  select * into o from public.ordens_servico where id = p_os_id;
  if o.id is null then return; end if;

  -- não elegível (PAF, sem nome, ou sentinela da UI) → desativa eventual vínculo e sai
  if coalesce(o.is_paf,false)
     or nullif(btrim(coalesce(o.operacao,'')),'') is null
     or upper(btrim(coalesce(o.operacao,''))) = 'OUTRA OPERAÇÃO NÃO DESCRITA ACIMA' then
    update public.operacoes set ativo=false, atualizado_em=now() where os_id = o.id;
    return;
  end if;

  v_por  := coalesce(p_por, o.atualizado_por, 'OS');
  -- título = "OS nnn.3/ano - <nome da operação>" (o próprio nome digitado já traz o Pelotão quando se aplica).
  -- Remove um "OS/O.S. nnn..." repetido no início do nome (evita duplicar o número).
  v_nome := 'OS ' || lpad(o.numero::text, 3, '0') || '.3/' || o.ano || ' - '
            || regexp_replace(btrim(o.operacao), '^\s*o\.?\s*s\.?\s*[0-9][0-9._/ ]*\s*[-–—]\s*', '', 'i');

  if exists (select 1 from public.operacoes where os_id = o.id) then
    -- já vinculada a esta OS → mantém em sincronia (OS é a fonte)
    update public.operacoes set
      nome = v_nome, inicio = o.data_operacao_inicio, final = o.data_operacao_fim,
      ativo = true, atualizado_por = v_por, atualizado_em = now()
    where os_id = o.id;
  else
    -- adota linha antiga do db/240 (título puro, sem os_id), senão insere nova
    select id into v_id from public.operacoes
      where os_id is null and upper(btrim(nome)) = upper(btrim(o.operacao))
      order by criado_em limit 1;
    if v_id is not null then
      update public.operacoes set
        os_id = o.id, nome = v_nome,
        inicio = coalesce(inicio, o.data_operacao_inicio),
        final  = coalesce(final,  o.data_operacao_fim),
        ativo = true, atualizado_por = v_por, atualizado_em = now()
      where id = v_id;
    else
      insert into public.operacoes (nome, inicio, final, ativo, os_id, atualizado_por)
      values (v_nome, o.data_operacao_inicio, o.data_operacao_fim, true, o.id, v_por);
    end if;
  end if;
end $$;

-- 3) os_salvar passa a usar o helper (substitui o bloco do db/240)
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
            paf_id_operacao, paf_nome, pelotoes, grupamentos,
            data_operacao_inicio, data_operacao_fim,
            os_url, os_arquivo, planilha_url, planilha_arquivo, doc_origem_url, doc_origem_arquivo,
            criado_por, atualizado_por)
    values (v_num, v_ano, nullif(btrim(p_dados->>'operacao'),''), nullif(btrim(p_dados->>'descricao'),''),
            coalesce((p_dados->>'com_diarias')::boolean,false), coalesce((p_dados->>'is_paf')::boolean,false),
            nullif(btrim(p_dados->>'grupamento'),''),
            nullif(btrim(p_dados->>'paf_id_operacao'),''), nullif(btrim(p_dados->>'paf_nome'),''), v_pels, v_gps,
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
      paf_nome = case when p_dados ? 'paf_nome' then nullif(btrim(p_dados->>'paf_nome'),'') else paf_nome end,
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

  -- Operação PAF vinculada em sincronia (inalterado)
  if coalesce(v_row.is_paf,false) and v_row.paf_op_id is not null then
    update public.operacoes_paf_fapi set
      id_operacao = coalesce(nullif(btrim(v_row.paf_id_operacao),''), id_operacao),
      nome        = coalesce(nullif(btrim(v_row.paf_nome),''), v_row.operacao),
      pelotoes    = coalesce(v_row.pelotoes,'{}'),
      grupamentos = coalesce(v_row.grupamentos,'{}'),
      inicio      = v_row.data_operacao_inicio,
      final       = v_row.data_operacao_fim,
      os_numero   = coalesce(nullif(btrim(v_row.operacao),''), v_row.numero||'/'||v_row.ano),
      os_url      = coalesce(v_row.os_url, os_url),
      atualizado_por = v_me.matricula, atualizado_em = now()
    where id = v_row.paf_op_id;
  end if;

  -- NÃO-PAF → Cadastro de Operações (título OS NNN.3/ANO - operação - pel)
  perform public._os_cadastrar_operacao(v_row.id, v_me.matricula);

  return to_jsonb(v_row);
end $$;

grant execute on function public.os_salvar(uuid, uuid, jsonb) to anon, authenticated;

-- 3b) listar por STATUS: Ativas (hoje) → Futuras → Encerradas/Concluídas.
--     Dentro: ativas/encerradas mais recentes primeiro; futuras as mais próximas primeiro.
--     "hoje" em horário local (BRT) p/ não virar o dia em UTC. Cadastro e Relatório.
create or replace function public.operacoes_listar()
returns setof public.operacoes
language sql stable security definer set search_path = public as $$
  select o.* from public.operacoes o
  where o.ativo = true
  order by
    case
      when o.inicio is null or o.final is null then 0
      when (now() at time zone 'America/Sao_Paulo')::date between o.inicio and o.final then 0   -- ativa hoje
      when (now() at time zone 'America/Sao_Paulo')::date < o.inicio then 1                      -- futura
      else 2                                                                                     -- encerrada/concluída
    end,
    case when (now() at time zone 'America/Sao_Paulo')::date < o.inicio then o.inicio end asc nulls last,  -- futuras: mais próximas primeiro
    o.inicio desc nulls last,                                                                    -- ativas/encerradas: mais recentes primeiro
    o.nome;
$$;
grant execute on function public.operacoes_listar() to anon;

-- 4) BACKFILL: OS não-PAF já autorizadas / aguardando execução (com nome de operação)
select public._os_cadastrar_operacao(id, atualizado_por)
  from public.ordens_servico
 where not coalesce(is_paf,false)
   and etapa in ('autorizada','sdv','encaminhada','execucao')
   and nullif(btrim(operacao),'') is not null;

notify pgrst, 'reload schema';
