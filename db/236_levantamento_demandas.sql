-- ════════════════════════════════════════════════════════════════════════
-- 236_levantamento_demandas.sql — Levantamento de Demandas (Gestão Operacional)
--
-- Quadro comparativo de DEMANDAS RECEBIDAS por tipo, entre DOIS períodos
-- livres (A e B), para o comandante extrair conforme a necessidade. Sempre
-- atualizado (conta direto nas tabelas de demandas do painel).
--
-- Fontes (mesmo Supabase):
--   Requisições (PJ e MP)  → denuncias (tipo='requisicao'), data_recebimento
--   Denúncia de Balcão     → denuncias (tipo='denuncia'),   data_recebimento
--   Denúncias SISDEN/NUDEN → nuden_demandas,      data_gerada
--   DDU                    → ddu_demandas,        data_gerada
--   Emergências Ambientais → emergencia_demandas, data_gerada
--   Monitoramento Contínuo → mc_demandas,         data_gerada
--   FTP – Previncêndio     → ri_demandas,         data_gerada
--
-- Conta só ativas e não INATIVADA. Escopo opcional por grupamento (ilike em
-- grupamento_completo); sem escopo = Companhia inteira.
--
-- Permissão: admin_geral/admin/admin_pelotao ou Cmt Cia (quem acessa a Gestão
-- Operacional). Idempotente. Rodar no SQL Editor.
-- ════════════════════════════════════════════════════════════════════════

create or replace function public.levantamento_demandas(
  p_token uuid,
  p_ini_a date, p_fim_a date,
  p_ini_b date, p_fim_b date,
  p_grupamento text default null)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_me    record;
  v_g     text := nullif(btrim(coalesce(p_grupamento,'')),'');
  v_tbls  text[] := array['nuden','nuden_demandas','ddu','ddu_demandas',
                          'ri','ri_demandas','emergencia','emergencia_demandas',
                          'mc','mc_demandas'];
  i       int;
  v_key   text; v_tbl text;
  v_a     int; v_b int;
  v_tipos jsonb := '{}'::jsonb;
  v_rqa int; v_rqb int; v_bca int; v_bcb int;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  if not (coalesce(v_me.nivel_acesso,'') in ('admin_geral','admin','admin_pelotao')
          or (coalesce(v_me.funcao,'') ~* '(cmt|comandante)' and coalesce(v_me.funcao,'') ~* '\ycia\y')) then
    raise exception 'Sem permissão (Gestão Operacional).';
  end if;

  -- Módulos (nuden/ddu/ri/emergencia/mc): mesma estrutura, data_gerada.
  i := 1;
  while i < array_length(v_tbls,1) loop
    v_key := v_tbls[i]; v_tbl := v_tbls[i+1];
    execute format(
      'select count(*) from public.%I
         where coalesce(ativo,true) and coalesce(situacao,'''') <> ''INATIVADA''
           and data_gerada >= $1 and data_gerada <= $2
           and ($3 is null or grupamento_completo ilike ''%%''||$3||''%%'')', v_tbl)
      into v_a using p_ini_a, p_fim_a, v_g;
    execute format(
      'select count(*) from public.%I
         where coalesce(ativo,true) and coalesce(situacao,'''') <> ''INATIVADA''
           and data_gerada >= $1 and data_gerada <= $2
           and ($3 is null or grupamento_completo ilike ''%%''||$3||''%%'')', v_tbl)
      into v_b using p_ini_b, p_fim_b, v_g;
    v_tipos := v_tipos || jsonb_build_object(v_key, jsonb_build_object('a', v_a, 'b', v_b));
    i := i + 2;
  end loop;

  -- denuncias: requisição (PJ e MP) e balcão, por data_recebimento.
  select
    count(*) filter (where tipo='requisicao' and data_recebimento >= p_ini_a and data_recebimento <= p_fim_a),
    count(*) filter (where tipo='requisicao' and data_recebimento >= p_ini_b and data_recebimento <= p_fim_b),
    count(*) filter (where tipo='denuncia'   and data_recebimento >= p_ini_a and data_recebimento <= p_fim_a),
    count(*) filter (where tipo='denuncia'   and data_recebimento >= p_ini_b and data_recebimento <= p_fim_b)
    into v_rqa, v_rqb, v_bca, v_bcb
    from public.denuncias
   where coalesce(ativo,true) and coalesce(situacao,'') <> 'INATIVADA'
     and (v_g is null or grupamento_completo ilike '%'||v_g||'%');

  v_tipos := v_tipos
    || jsonb_build_object('requisicao', jsonb_build_object('a', v_rqa, 'b', v_rqb))
    || jsonb_build_object('balcao',     jsonb_build_object('a', v_bca, 'b', v_bcb));

  return jsonb_build_object('ok', true, 'tipos', v_tipos,
    'periodo_a', jsonb_build_object('ini', p_ini_a, 'fim', p_fim_a),
    'periodo_b', jsonb_build_object('ini', p_ini_b, 'fim', p_fim_b));
end $$;

grant execute on function public.levantamento_demandas(uuid, date, date, date, date, text) to anon;

-- ════════════════════════════════════════════════════════════════════════
-- FIM. Rodar no SQL Editor.
-- ════════════════════════════════════════════════════════════════════════
