-- ════════════════════════════════════════════════════════════════════════
-- 256_srai_escopo_pelotao_inteiro.sql
--   Escopo do Controle (Recursos de Auto de Infração), níveis de VISÃO:
--     • GESTOR (SRAI / Cmt Cia / Admin)  → vê tudo E edita (v_gestor).
--     • CMT de Pelotão                   → vê TODA a Companhia (read-only).
--     • AUX de Pelotão                   → vê TODO o seu pelotão (read-only).
--     • Demais militares                 → seus autos + equipe (GP+PEL).
--
--   Até a db/255, o não-gestor só via eh_minha + eh_equipe (grupamento EXATO
--   GP+PEL) — então quem é de nível Pelotão (grupamento_id só com PEL, sem GP)
--   NÃO via nada. Correção:
--     - Cmt e Aux de Pelotão têm o MESMO nivel_acesso 'admin_pelotao'; a
--       distinção é pela FUNÇÃO (igual Ofícios db/201/217): Cmt casa
--       '(cmt|comandante)'+'pel'; Aux casa 'aux'+'pel'.
--     - Cmt de Pelotão entra no "vê tudo" (v_ve_tudo), porém SEM editar
--       (o flag de edição continua sendo v_gestor = _srai_pode).
--     - Aux de Pelotão ganha eh_pelotao: casa só pelo Nº do PEL (ignora GP).
--
--   Escopo desta carga: SOMENTE o Controle (srai_ai_listar). As dashboards
--   GAIA do Emprego Operacional continuam mostrando tudo. Gaveta segue
--   read-only p/ não-gestor (Cmt/Aux de Pelotão veem/filtram, não editam).
--   Retorna 've_tudo' (visão) além de 'gestor' (edição).
--   Idempotente. Substitui o srai_ai_listar da db/255.
-- ════════════════════════════════════════════════════════════════════════

-- ── helper: o auto pertence ao mesmo PELOTÃO do militar? (casa só por PEL) ──
create or replace function public._eh_do_pelotao(p_grupamentos text[], p_grupamento_id text)
returns boolean language plpgsql immutable as $$
declare v_pel text;
begin
  v_pel := (regexp_match(coalesce(p_grupamento_id,''), '(\d+)\s*º?\s*PEL', 'i'))[1];
  if v_pel is null then return false; end if;
  return exists (
    select 1 from unnest(coalesce(p_grupamentos,'{}'::text[])) gg
     where (regexp_match(gg, '(\d+)\s*º?\s*PEL', 'i'))[1] = v_pel
  );
end $$;
grant execute on function public._eh_do_pelotao(text[], text) to anon;

-- ── Controle (srai_ai_listar): + eh_pelotao (admin_pelotao → PEL inteiro) ──
create or replace function public.srai_ai_listar(p_token uuid, p_filtros jsonb default '{}'::jsonb)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_me record; v_rows jsonb; v_tot int:=0; v_conc int:=0; v_pend int:=0;
  v_grup text := nullif(p_filtros->>'grupamento','');
  v_ano  int  := nullif(p_filtros->>'ano','')::int;
  v_mes  int  := nullif(p_filtros->>'mes','')::int;
  v_busca text := nullif(btrim(p_filtros->>'busca'),'');
  v_status text := nullif(p_filtros->>'status','');
  v_gestor boolean; v_mat text; v_pel_scope boolean; v_cmt_pel boolean; v_ve_tudo boolean;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  perform set_config('statement_timeout', '55000', true);
  v_gestor := public._srai_pode(v_me.nivel_acesso, v_me.funcao);
  v_mat    := nullif(btrim(coalesce(v_me.matricula,'')),'');
  -- Cmt de Pelotão (função casa cmt/comandante + pel): vê toda a Companhia.
  v_cmt_pel := ( coalesce(v_me.funcao,'') ~* '(cmt|comandante)'
                 and coalesce(v_me.funcao,'') ~* 'pel' );
  -- Aux de Pelotão: admin_pelotao que NÃO é Cmt → vê todo o seu pelotão (só PEL).
  v_pel_scope := ( lower(coalesce(v_me.nivel_acesso,'')) = 'admin_pelotao' and not v_cmt_pel );
  -- "Vê tudo" (visão, não edição): gestor OU Cmt de Pelotão.
  v_ve_tudo := ( v_gestor or v_cmt_pel );

  with rel as (
    select distinct on (k) k, comandante, origem_militar, data_relatorio
      from (
        select nullif(regexp_replace(coalesce(numero_auto,''),'\D','','g'),'') as k,
               comandante, origem_militar, data_relatorio
          from public.srai_autos
      ) z
     where k is not null
     order by k, data_relatorio desc nulls last
  ),
  base as (
    select g.num_ai, g.num_ai as id, g.num_ai as numero_auto,
           coalesce(g.numero_reds, '') as numero_reds,
           g.num_ato_fisc, g.num_ato_fisc as numero_ato, g.municipio,
           g.data_abertura, g.data_abertura as data_relatorio,
           g.fiscalizado, g.doc_fiscalizado, g.situacao_fiscalizacao, g.descricao_infracao,
           g.valor_multa_simples_ufemg, g.valor_multa_diaria_ufemg, g.valor_advertencia_ufemg,
           g.bem_apreendido, g.agenda, g.bioma, g.tipo_demanda, g.nome_operacao, g.codigo_ai,
           case when nullif(btrim(g.bem_apreendido),'') is not null then 'Sim' else 'Não' end as bens_apreendidos,
           g.bem_apreendido as bens_descricao,
           g.militares, g.grupamentos, (g.grupamentos)[1] as grupamento,
           public._srai_do_ato(g.grupamentos, g.municipio) as srai,
           coalesce(d.tipo_cientificacao, g.raw->>'tipo_cientificacao') as tipo_cientificacao,
           coalesce(d.codigo_postagem, nullif(g.raw->>'codigo_postagem','')) as codigo_postagem,
           coalesce(d.data_postagem, nullif(g.raw->>'data_postagem','')::date) as data_postagem,
           coalesce(d.data_cientificacao, nullif(g.raw->>'data_cientificacao','')::date) as data_cientificacao,
           g.raw->>'status_cientificacao' as status_cientificacao_gaia,
           d.data_envio_mp, d.situacao, d.penalidade_advertencia, d.obs, d.anexo_link, d.anexo_nome,
           d.preenchido_por_nome, d.preenchido_em, d.notificado_em,
           r.comandante, r.origem_militar, r.data_relatorio as data_relatorio_rel,
           ( v_mat is not null and g.militares @> jsonb_build_array(jsonb_build_object('matricula', v_mat)) ) as eh_minha,
           public._eh_do_grupamento(g.grupamentos, v_me.grupamento_id) as eh_equipe,
           ( v_pel_scope and public._eh_do_pelotao(g.grupamentos, v_me.grupamento_id) ) as eh_pelotao,
           case when coalesce(d.data_cientificacao, nullif(g.raw->>'data_cientificacao','')::date) is not null
                then 'concluido' else 'pendente' end as status
      from public.gaia_atos g
      left join public.srai_auto_dados d on d.num_ai = g.num_ai
      left join rel r on r.k = nullif(regexp_replace(coalesce(g.num_ai,''),'\D','','g'),'')
     where (v_grup  is null or exists (select 1 from unnest(g.grupamentos) gg where gg ilike '%'||v_grup||'%'))
       and (v_ano   is null or extract(year  from g.data_abertura) = v_ano)
       and (v_mes   is null or extract(month from g.data_abertura) = v_mes)
       and (v_busca is null or g.num_ai ilike '%'||v_busca||'%'
            or coalesce(g.numero_reds,'') ilike '%'||v_busca||'%'
            or coalesce(g.num_ato_fisc,'') ilike '%'||v_busca||'%'
            or coalesce(g.fiscalizado,'') ilike '%'||v_busca||'%'
            or coalesce(g.doc_fiscalizado,'') ilike '%'||v_busca||'%'
            or g.militares::text ilike '%'||v_busca||'%')
  ),
  vis as ( select * from base where v_ve_tudo or eh_minha or eh_equipe or eh_pelotao )
  select
    coalesce(jsonb_agg(to_jsonb(t) order by t.data_abertura desc nulls last, t.num_ai)
             filter (where v_status is null or t.status = v_status), '[]'::jsonb),
    count(*)::int,
    (count(*) filter (where t.status =  'concluido'))::int,
    (count(*) filter (where t.status <> 'concluido'))::int
  into v_rows, v_tot, v_conc, v_pend
  from vis t;

  return jsonb_build_object('ok', true, 'gestor', v_gestor, 've_tudo', v_ve_tudo, 'rows', v_rows,
    'kpis', jsonb_build_object('total', v_tot, 'concluidos', v_conc, 'pendentes', v_pend));
end $$;
grant execute on function public.srai_ai_listar(uuid, jsonb) to anon;

notify pgrst, 'reload schema';
