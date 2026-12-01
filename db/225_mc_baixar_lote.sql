-- ══════════════════════════════════════════════════════════════════════
--  MONITORAMENTO CONTÍNUO (MC) — BAIXA EM LOTE (uma única chamada)
--  Rodar no Supabase (SQL Editor). Idempotente (create or replace).
--
--  PROBLEMA (relatado na Op. ADSUMUS IV, GP Pedra Azul, 28/11/2026):
--  um relatório de serviço com 25 Monitoramentos (1 demanda + 24 lançadas
--  como "+ Outra demanda com a mesma resposta") baixava SÓ os 2 primeiros;
--  os 23 "extras" ficavam PENDENTE. Causa: o front baixava demanda por
--  demanda, em série, e AINDA aguardava (`await`) o espelho da planilha
--  (Apps Script) a cada item. Rodando em segundo plano DEPOIS do envio,
--  bastava uma chamada travar/demorar — ou o militar fechar a tela — para
--  os itens seguintes nunca baixarem. O número (GEOCODE) sempre foi
--  reconhecido certo; o laço é que era frágil.
--
--  CORREÇÃO: esta função baixa TODOS os códigos de uma vez (um array),
--  em UMA transação — imune a travar no meio ou a fechar a página. Mesma
--  lógica do `mc_baixar` por item (inclusive o resolvedor de zero à
--  esquerda, db/158). Retorna quantos baixaram e quais códigos não foram
--  encontrados (p/ o front avisar o operador, sem silêncio).
--
--  p_dados = { "itens": [ { "codigo": "...", "data_atendimento": "...",
--              "numero_reds": "...", "numero_gaia": "...",
--              "numero_auto_infracao": "...", "observacoes_resposta": "...",
--              "equipe": "...", "viatura": "...",
--              "atendido_por_matricula": "...", "atendido_por_nome": "..." },
--              ... ] }
-- ══════════════════════════════════════════════════════════════════════

create or replace function public.mc_baixar_lote(p_dados jsonb)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_item      jsonb;
  v_codigo    text;
  v_alt       text;
  v_baixados  int := 0;
  v_faltantes text[] := '{}';
begin
  for v_item in
    select * from jsonb_array_elements(coalesce(p_dados->'itens', '[]'::jsonb))
  loop
    v_codigo := nullif(trim(v_item->>'codigo'), '');
    if v_codigo is null then continue; end if;

    -- Resolvedor de zero à esquerda (igual db/158): se não houver match
    -- exato, casa ignorando zeros à esquerda — só p/ códigos numéricos.
    if not exists (select 1 from public.mc_demandas where codigo = v_codigo) then
      select codigo into v_alt from public.mc_demandas
       where v_codigo ~ '^[0-9]+$' and codigo ~ '^[0-9]+$'
         and ltrim(codigo, '0') = ltrim(v_codigo, '0')
       order by codigo limit 1;
      if v_alt is not null then v_codigo := v_alt; end if;
    end if;

    update public.mc_demandas set
      data_atendimento     = coalesce(nullif(v_item->>'data_atendimento','')::date, data_atendimento),
      numero_reds          = coalesce(nullif(v_item->>'numero_reds',''),          numero_reds),
      numero_gaia          = coalesce(nullif(v_item->>'numero_gaia',''),          numero_gaia),
      numero_auto_infracao = coalesce(nullif(v_item->>'numero_auto_infracao',''), numero_auto_infracao),
      resultado            = coalesce(nullif(v_item->>'resultado',''),            resultado),
      observacoes_resposta = coalesce(nullif(v_item->>'observacoes_resposta',''), observacoes_resposta),
      equipe               = coalesce(nullif(v_item->>'equipe',''),               equipe),
      viatura              = coalesce(nullif(v_item->>'viatura',''),              viatura),
      atendido_por_matricula = coalesce(nullif(v_item->>'atendido_por_matricula',''), atendido_por_matricula),
      atendido_por_nome      = coalesce(nullif(v_item->>'atendido_por_nome',''),      atendido_por_nome),
      situacao = 'RESPONDIDA'
    where codigo = v_codigo;

    if found then
      v_baixados := v_baixados + 1;
    else
      v_faltantes := array_append(v_faltantes, v_codigo);
    end if;
  end loop;

  return jsonb_build_object('baixados', v_baixados, 'nao_encontrados', to_jsonb(v_faltantes));
end; $$;

grant execute on function public.mc_baixar_lote(jsonb) to anon;
