-- ════════════════════════════════════════════════════════════════════════
-- 238_srai_auto_detalhe_por_auto.sql
--
-- Agora cada Auto de Infração do Relatório de Serviço carrega SEU PRÓPRIO
-- Tipo de Cientificação, Penalidade de Advertência e Bens Apreendidos. O
-- relatório grava isso no item como um JSON na chave
--   "Autos de Infração — detalhes" = [{"n":"700721/2026","tipo":"...",
--        "pen":"Sim","bens":"Não","bensDesc":""}, ...]
--
-- O gatilho _srai_upsert_item passa a ler esse JSON e criar 1 registro por
-- auto com os dados DAQUELE auto. Fallback: relatórios antigos (sem o JSON)
-- continuam no formato compartilhado (campos do item valem para todos os autos).
--
-- Preserva a regra: depois que o SRAI mexe no registro (preenchido_em), uma
-- reedição do relatório NÃO sobrescreve Tipo/Penalidade/Bens.
--
-- Depende de: 232, 233, 234. Idempotente. Rodar no SQL Editor (depois do 234).
-- ════════════════════════════════════════════════════════════════════════

create or replace function public._srai_upsert_item(
  p_rel uuid, p_item uuid, p_categoria text, p_dados jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_rel      record;
  v_det      jsonb;
  v_el       jsonb;
  v_reds     text;
  v_ato      text;
  v_data_a   date;
  v_num      text;
  -- fallback (formato antigo, compartilhado)
  v_auto_raw text; v_tipo text; v_bens text; v_bens_d text; v_pen text;
begin
  select data, fracao_atuacao, comandante, motorista, patrulheiros, equipe
    into v_rel from public.relatorios where id = p_rel;

  v_reds   := public._srai_pick(p_dados, 'reds');
  v_ato    := public._srai_pick(p_dados, 'ato de fiscal');
  v_data_a := public._srai_data(public._srai_pick(p_dados, 'data.*auto'));

  -- ── FORMATO NOVO: detalhes por-auto (JSON string) ──────────────────────
  begin
    v_det := nullif(p_dados->>'Autos de Infração — detalhes','')::jsonb;
  exception when others then v_det := null; end;

  if v_det is not null and jsonb_typeof(v_det) = 'array' then
    for v_el in select * from jsonb_array_elements(v_det) loop
      v_num := btrim(coalesce(v_el->>'n',''));
      if v_num = '' then continue; end if;
      insert into public.srai_autos (
        relatorio_id, relatorio_item_id, categoria, numero_auto, data_auto,
        numero_reds, numero_ato, grupamento, data_relatorio,
        comandante, motorista, patrulheiros, equipe,
        tipo_cientificacao, penalidade_advertencia, bens_apreendidos, bens_descricao, origem
      ) values (
        p_rel, p_item, p_categoria, v_num, coalesce(v_data_a, v_rel.data),
        v_reds, v_ato, v_rel.fracao_atuacao, v_rel.data,
        v_rel.comandante, v_rel.motorista, v_rel.patrulheiros, v_rel.equipe,
        nullif(v_el->>'tipo',''), nullif(v_el->>'pen',''), nullif(v_el->>'bens',''), nullif(v_el->>'bensDesc',''), 'relatorio'
      )
      on conflict (relatorio_id, numero_auto) do update set
        relatorio_item_id = excluded.relatorio_item_id,
        categoria         = excluded.categoria,
        data_auto         = coalesce(excluded.data_auto, public.srai_autos.data_auto),
        numero_reds       = coalesce(excluded.numero_reds, public.srai_autos.numero_reds),
        numero_ato        = coalesce(excluded.numero_ato,  public.srai_autos.numero_ato),
        grupamento        = excluded.grupamento,
        data_relatorio    = excluded.data_relatorio,
        comandante        = excluded.comandante,
        motorista         = excluded.motorista,
        patrulheiros      = excluded.patrulheiros,
        equipe            = excluded.equipe,
        tipo_cientificacao = case when public.srai_autos.preenchido_em is not null
                                  then public.srai_autos.tipo_cientificacao
                                  else coalesce(excluded.tipo_cientificacao, public.srai_autos.tipo_cientificacao) end,
        penalidade_advertencia = case when public.srai_autos.preenchido_em is not null
                                  then public.srai_autos.penalidade_advertencia
                                  else coalesce(excluded.penalidade_advertencia, public.srai_autos.penalidade_advertencia) end,
        bens_apreendidos   = case when public.srai_autos.preenchido_em is not null
                                  then public.srai_autos.bens_apreendidos
                                  else coalesce(excluded.bens_apreendidos, public.srai_autos.bens_apreendidos) end,
        bens_descricao     = case when public.srai_autos.preenchido_em is not null
                                  then public.srai_autos.bens_descricao
                                  else coalesce(excluded.bens_descricao, public.srai_autos.bens_descricao) end,
        atualizado_em      = now();
    end loop;
    return;
  end if;

  -- ── FORMATO ANTIGO (fallback): "Nº Auto de Infração" string + compartilhados ──
  v_auto_raw := coalesce(p_dados->>'Nº Auto de Infração', public._srai_pick(p_dados, '^n.{0,2}\s*auto de infra'));
  if coalesce(btrim(v_auto_raw),'') = '' then return; end if;
  v_tipo   := public._srai_pick(p_dados, 'tipo de cientific');
  v_bens   := public._srai_pick(p_dados, 'houve bens');
  v_bens_d := public._srai_pick(p_dados, 'quais bens');
  v_pen    := public._srai_pick(p_dados, 'penalidade');

  for v_num in
    select btrim(x)
      from regexp_split_to_table(
             regexp_replace(v_auto_raw, '\s*\(\s*\d+\s*autos?\s*\)\s*$', '', 'i'),
             '\s*,\s*') as x
     where btrim(x) <> ''
  loop
    insert into public.srai_autos (
      relatorio_id, relatorio_item_id, categoria, numero_auto, data_auto,
      numero_reds, numero_ato, grupamento, data_relatorio,
      comandante, motorista, patrulheiros, equipe,
      tipo_cientificacao, bens_apreendidos, bens_descricao, penalidade_advertencia, origem
    ) values (
      p_rel, p_item, p_categoria, v_num, coalesce(v_data_a, v_rel.data),
      v_reds, v_ato, v_rel.fracao_atuacao, v_rel.data,
      v_rel.comandante, v_rel.motorista, v_rel.patrulheiros, v_rel.equipe,
      nullif(v_tipo,''), nullif(v_bens,''), nullif(v_bens_d,''), nullif(v_pen,''), 'relatorio'
    )
    on conflict (relatorio_id, numero_auto) do update set
      relatorio_item_id  = excluded.relatorio_item_id,
      categoria          = excluded.categoria,
      data_auto          = coalesce(excluded.data_auto, public.srai_autos.data_auto),
      numero_reds        = coalesce(excluded.numero_reds, public.srai_autos.numero_reds),
      numero_ato         = coalesce(excluded.numero_ato,  public.srai_autos.numero_ato),
      grupamento         = excluded.grupamento,
      data_relatorio     = excluded.data_relatorio,
      comandante         = excluded.comandante,
      motorista          = excluded.motorista,
      patrulheiros       = excluded.patrulheiros,
      equipe             = excluded.equipe,
      tipo_cientificacao = case when public.srai_autos.preenchido_em is not null
                                then public.srai_autos.tipo_cientificacao
                                else coalesce(excluded.tipo_cientificacao, public.srai_autos.tipo_cientificacao) end,
      bens_apreendidos   = case when public.srai_autos.preenchido_em is not null
                                then public.srai_autos.bens_apreendidos
                                else coalesce(excluded.bens_apreendidos, public.srai_autos.bens_apreendidos) end,
      bens_descricao     = case when public.srai_autos.preenchido_em is not null
                                then public.srai_autos.bens_descricao
                                else coalesce(excluded.bens_descricao, public.srai_autos.bens_descricao) end,
      penalidade_advertencia = case when public.srai_autos.preenchido_em is not null
                                then public.srai_autos.penalidade_advertencia
                                else coalesce(excluded.penalidade_advertencia, public.srai_autos.penalidade_advertencia) end,
      atualizado_em      = now();
  end loop;
end $$;

-- ════════════════════════════════════════════════════════════════════════
-- FIM. Rodar no SQL Editor (depois do 234). O gatilho já existe (trg_srai_item);
-- esta migração só troca o corpo da função _srai_upsert_item.
-- ════════════════════════════════════════════════════════════════════════
