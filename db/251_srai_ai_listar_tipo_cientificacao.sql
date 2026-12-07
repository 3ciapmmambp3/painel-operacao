-- ════════════════════════════════════════════════════════════════════════
-- 251_srai_ai_listar_tipo_cientificacao.sql
--   srai_ai_listar / gaia_listar / gaia_fisc_listar:
--   1) Tipo de Cientificação, código de postagem (rastreamento), data de
--      postagem (envio do termo) e data de cientificação (conclusão/recebimento)
--      passam a vir do GAIA (raw do import, aba Cientificação) quando o SRAI
--      ainda não preencheu — auto-preenchimento. "concluído" = há data de
--      cientificação. Expõe raw->'cientificacoes' (a aba inteira do ato).
--   2) Campo "srai": RPM pelo Pelotão (15ª=4/5, 8ª=1, 12ª=2/3); quando o ato
--      não tem Pelotão, resolve pelo município (vw_municipio_grupamento) —
--      todos caem em alguma SRAI. (_srai_pel / _srai_do_ato)
--   3) statement_timeout elevado (bases grandes).
-- Idempotente. Substitui a versão da db/249 e db/250.
-- ════════════════════════════════════════════════════════════════════════

-- ── SRAI pela RPM do Pelotão; quando o ato não tem Pelotão, resolve pelo município ──
create or replace function public._srai_pel(p_pel int) returns text language sql immutable as $$
  select case when p_pel in (4,5) then 'SRAI-15ª RPM'
              when p_pel = 1      then 'SRAI-8ª RPM'
              when p_pel in (2,3) then 'SRAI-12ª RPM'
              else '— (sem Pelotão)' end;
$$;

create or replace function public._srai_do_ato(p_grupamentos text[], p_municipio text)
returns text language plpgsql stable as $$
declare v_pel int; v_muni text;
begin
  -- 1) Pelotão pelo grupamento do próprio ato
  select (regexp_match(g, '(\d+)\s*º?\s*PEL', 'i'))[1]::int into v_pel
    from unnest(coalesce(p_grupamentos, '{}'::text[])) g
   where g ~* 'PEL' limit 1;
  -- 2) senão, pelo município (todos pertencem a algum Pelotão → alguma SRAI)
  if v_pel is null then
    v_muni := upper(btrim(coalesce(p_municipio,'')));
    if v_muni <> '' then
      select coalesce(
               (regexp_match(nullif(btrim(v.pelotao::text),''), '(\d+)'))[1]::int,
               (regexp_match(v.grupamento_completo, '(\d+)\s*º?\s*PEL', 'i'))[1]::int )
        into v_pel
        from public.vw_municipio_grupamento v
       where translate(v.municipio_upper,'ÁÀÂÃÄÉÈÊËÍÌÎÏÓÒÔÕÖÚÙÛÜÇ','AAAAAEEEEIIIIOOOOOUUUUC')
           = translate(v_muni,           'ÁÀÂÃÄÉÈÊËÍÌÎÏÓÒÔÕÖÚÙÛÜÇ','AAAAAEEEEIIIIOOOOOUUUUC')
       limit 1;
    end if;
  end if;
  return public._srai_pel(v_pel);
end $$;
grant execute on function public._srai_pel(int) to anon;
grant execute on function public._srai_do_ato(text[], text) to anon;

create or replace function public.srai_ai_listar(p_token uuid, p_filtros jsonb default '{}'::jsonb)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_me record; v_rows jsonb; v_tot int:=0; v_conc int:=0; v_pend int:=0;
  v_grup text := nullif(p_filtros->>'grupamento','');
  v_ano  int  := nullif(p_filtros->>'ano','')::int;
  v_mes  int  := nullif(p_filtros->>'mes','')::int;
  v_busca text := nullif(btrim(p_filtros->>'busca'),'');
  v_status text := nullif(p_filtros->>'status','');
  v_gestor boolean; v_mat text; v_meu_gp int;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  perform set_config('statement_timeout', '55000', true);   -- base grande: não estourar o limite padrão
  v_gestor := public._srai_pode(v_me.nivel_acesso, v_me.funcao);
  v_mat    := nullif(btrim(coalesce(v_me.matricula,'')),'');
  v_meu_gp := (regexp_match(coalesce(v_me.grupamento_id,''), '(\d+)\D*GP', 'i'))[1]::int;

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
           -- postagem/cientificação: usa o que o SRAI preencheu; senão auto-preenche com o GAIA (aba Cientificação)
           coalesce(d.codigo_postagem, nullif(g.raw->>'codigo_postagem','')) as codigo_postagem,
           coalesce(d.data_postagem, nullif(g.raw->>'data_postagem','')::date) as data_postagem,
           coalesce(d.data_cientificacao, nullif(g.raw->>'data_cientificacao','')::date) as data_cientificacao,
           g.raw->'cientificacoes' as cientificacoes,   -- toda a aba Cientificação do ato (uma linha por cientificado)
           g.raw->>'status_cientificacao' as status_cientificacao_gaia,
           d.data_envio_mp, d.situacao, d.penalidade_advertencia, d.obs, d.anexo_link, d.anexo_nome,
           d.preenchido_por_nome, d.preenchido_em, d.notificado_em,
           r.comandante, r.origem_militar, r.data_relatorio as data_relatorio_rel,
           ( v_mat is not null and g.militares @> jsonb_build_array(jsonb_build_object('matricula', v_mat)) ) as eh_minha,
           ( v_meu_gp is not null and exists (
               select 1 from unnest(g.grupamentos) gg
                where (regexp_match(gg, '(\d+)\D*GP', 'i'))[1]::int = v_meu_gp ) ) as eh_equipe,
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
  vis as ( select * from base where v_gestor or eh_minha or eh_equipe )
  select
    coalesce(jsonb_agg(to_jsonb(t) order by t.data_abertura desc nulls last, t.num_ai)
             filter (where v_status is null or t.status = v_status), '[]'::jsonb),
    count(*)::int,
    (count(*) filter (where t.status =  'concluido'))::int,
    (count(*) filter (where t.status <> 'concluido'))::int
  into v_rows, v_tot, v_conc, v_pend
  from vis t;

  return jsonb_build_object('ok', true, 'gestor', v_gestor, 'rows', v_rows,
    'kpis', jsonb_build_object('total', v_tot, 'concluidos', v_conc, 'pendentes', v_pend));
end $$;
grant execute on function public.srai_ai_listar(uuid, jsonb) to anon;

-- ── gaia_listar / gaia_fisc_listar: mesmo limite elevado (bases grandes) ──
create or replace function public.gaia_listar(p_token uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_me record;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  perform set_config('statement_timeout', '55000', true);
  return coalesce((select jsonb_agg(
                     to_jsonb(g) || jsonb_build_object('srai', public._srai_do_ato(g.grupamentos, g.municipio))
                     order by g.data_abertura desc nulls last, g.num_ai desc)
                     from public.gaia_atos g), '[]'::jsonb);
end $$;
grant execute on function public.gaia_listar(uuid) to anon;

create or replace function public.gaia_fisc_listar(p_token uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_me record;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  perform set_config('statement_timeout', '55000', true);
  return coalesce((select jsonb_agg(
                     to_jsonb(f) || jsonb_build_object('srai', public._srai_do_ato(f.grupamentos, f.municipio))
                     order by f.data_abertura desc nulls last, f.num_ato_fisc desc)
                     from public.gaia_fiscalizacoes f), '[]'::jsonb);
end $$;
grant execute on function public.gaia_fisc_listar(uuid) to anon;

-- ── data/hora da última importação (max updated_at das duas tabelas) ──
create or replace function public.gaia_ultima_importacao(p_token uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_me record; v_atos timestamptz; v_fisc timestamptz;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  select max(updated_at) into v_atos from public.gaia_atos;
  select max(updated_at) into v_fisc from public.gaia_fiscalizacoes;
  return jsonb_build_object(
    'atos', v_atos, 'fisc', v_fisc,
    'ultima', nullif(greatest(coalesce(v_atos,'epoch'::timestamptz), coalesce(v_fisc,'epoch'::timestamptz)), 'epoch'::timestamptz));
end $$;
grant execute on function public.gaia_ultima_importacao(uuid) to anon;

notify pgrst, 'reload schema';
