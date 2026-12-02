-- ════════════════════════════════════════════════════════════════════════
-- 237_levantamento_indices_timeout.sql
--
-- Corrige "canceling statement due to statement timeout" no Levantamento:
--  1) Índices nas colunas de data usadas na contagem (data_gerada dos módulos
--     e data_recebimento das denúncias) → as contagens por período viram
--     index range scan em vez de varrer a tabela inteira (MC é grande).
--  2) A função roda com statement_timeout folgado (55s), acima do default curto
--     do papel anon, mas abaixo do limite do gateway.
--
-- Depende de: 236. Idempotente. Rodar no SQL Editor.
-- ════════════════════════════════════════════════════════════════════════

/* ─── 1) Índices de data ─────────────────────────────────────────────── */
create index if not exists idx_nuden_data_gerada      on public.nuden_demandas      (data_gerada);
create index if not exists idx_ddu_data_gerada        on public.ddu_demandas        (data_gerada);
create index if not exists idx_ri_data_gerada         on public.ri_demandas         (data_gerada);
create index if not exists idx_emergencia_data_gerada on public.emergencia_demandas (data_gerada);
create index if not exists idx_mc_data_gerada         on public.mc_demandas         (data_gerada);
create index if not exists idx_denuncias_data_receb   on public.denuncias           (data_recebimento);


/* ─── 2) Função com timeout folgado (mesma lógica do 236) ────────────── */
create or replace function public.levantamento_demandas(
  p_token uuid,
  p_ini_a date, p_fim_a date,
  p_ini_b date, p_fim_b date,
  p_grupamento text default null)
returns jsonb
language plpgsql security definer
set search_path = public
set statement_timeout to '55000'
as $$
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

  i := 1;
  while i < array_length(v_tbls,1) loop
    v_key := v_tbls[i]; v_tbl := v_tbls[i+1];
    -- 1 varredura por tabela: conta os 2 períodos de uma vez (FILTER),
    -- com o índice de data_gerada ajudando a pular linhas fora dos intervalos.
    execute format(
      'select
         count(*) filter (where data_gerada >= $1 and data_gerada <= $2),
         count(*) filter (where data_gerada >= $3 and data_gerada <= $4)
       from public.%I
       where coalesce(ativo,true) and coalesce(situacao,'''') <> ''INATIVADA''
         and ($5 is null or grupamento_completo ilike ''%%''||$5||''%%'')
         and data_gerada >= least($1,$3) and data_gerada <= greatest($2,$4)', v_tbl)
      into v_a, v_b using p_ini_a, p_fim_a, p_ini_b, p_fim_b, v_g;
    v_tipos := v_tipos || jsonb_build_object(v_key, jsonb_build_object('a', coalesce(v_a,0), 'b', coalesce(v_b,0)));
    i := i + 2;
  end loop;

  select
    count(*) filter (where tipo='requisicao' and data_recebimento >= p_ini_a and data_recebimento <= p_fim_a),
    count(*) filter (where tipo='requisicao' and data_recebimento >= p_ini_b and data_recebimento <= p_fim_b),
    count(*) filter (where tipo='denuncia'   and data_recebimento >= p_ini_a and data_recebimento <= p_fim_a),
    count(*) filter (where tipo='denuncia'   and data_recebimento >= p_ini_b and data_recebimento <= p_fim_b)
    into v_rqa, v_rqb, v_bca, v_bcb
    from public.denuncias
   where coalesce(ativo,true) and coalesce(situacao,'') <> 'INATIVADA'
     and (v_g is null or grupamento_completo ilike '%'||v_g||'%')
     and data_recebimento >= least(p_ini_a,p_ini_b) and data_recebimento <= greatest(p_fim_a,p_fim_b);

  v_tipos := v_tipos
    || jsonb_build_object('requisicao', jsonb_build_object('a', coalesce(v_rqa,0), 'b', coalesce(v_rqb,0)))
    || jsonb_build_object('balcao',     jsonb_build_object('a', coalesce(v_bca,0), 'b', coalesce(v_bcb,0)));

  return jsonb_build_object('ok', true, 'tipos', v_tipos,
    'periodo_a', jsonb_build_object('ini', p_ini_a, 'fim', p_fim_a),
    'periodo_b', jsonb_build_object('ini', p_ini_b, 'fim', p_fim_b));
end $$;

grant execute on function public.levantamento_demandas(uuid, date, date, date, date, text) to anon;

-- ════════════════════════════════════════════════════════════════════════
-- FIM. Rodar no SQL Editor (depois do 236).
-- ════════════════════════════════════════════════════════════════════════
