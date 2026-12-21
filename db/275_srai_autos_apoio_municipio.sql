-- ════════════════════════════════════════════════════════════════════════
-- 275_srai_autos_apoio_municipio.sql
--   AUTOS DE INFRAÇÃO DE APOIO — vínculo à 3ª Cia pelo MUNICÍPIO da fiscalização.
--
--   PROBLEMA: em operação com apoio de militares de OUTRAS Cias, o auto de
--   infração é lavrado em município da 3ª Cia, mas o GAIA atribui a Unidade
--   Responsável à Cia do militar. O relatório que o painel puxa (idUnidade=221,
--   3ª Cia) NÃO traz esses autos → o SRAI fica cego para autos que deve tramitar.
--
--   SOLUÇÃO: uma varredura do BPM inteiro (gaia-sync escopo 'apoio') traz os
--   autos; o cliente manda só os de outras Cias e este RPC grava APENAS os
--   lavrados em MUNICÍPIO da 3ª Cia (municipios_grupos via vw_municipio_grupamento,
--   mesma fonte das demandas/MC), marcando-os como apoio.
--
--   Escopo desta mudança:
--     • SÓ autos de infração (gaia_atos) → Controle (srai.html) + dashboard de
--       autos (gaia-fiscalizacao.html). NÃO toca gaia_fiscalizacoes (Emprego
--       Operacional do P3) — o ato de fiscalização continua por militar/unidade.
--     • Visão no Controle: SRAI/gestor (vê tudo) + PELOTÃO DA ÁREA (pelo município).
--     • Selo "🤝 Apoio — lavrado por [militar], lotado em [Unidade responsável]".
--
--   Idempotente. Depende de: db/00 (vw_municipio_grupamento), db/165
--   (mc_muni_norm/canon), db/255 (_eh_do_grupamento), db/256 (_eh_do_pelotao),
--   db/265 (srai_ai_listar + data_ai). Base do srai_ai_listar aqui = db/265.
--
--   DEPLOY: rodar este SQL + `supabase functions deploy gaia-sync` (escopo
--   'apoio' = BPM 218 com abas completas).
-- ════════════════════════════════════════════════════════════════════════

-- 1) Colunas novas em gaia_atos ──────────────────────────────────────────
alter table public.gaia_atos add column if not exists apoio_externo boolean not null default false;
alter table public.gaia_atos add column if not exists unidade_responsavel text;
create index if not exists idx_gaia_apoio on public.gaia_atos (apoio_externo) where apoio_externo;

-- 2) gaia_apoio_importar: igual ao gaia_importar (db/265), porém
--    (a) só grava se o MUNICÍPIO do auto for da 3ª Cia; (b) marca apoio_externo
--    e guarda a unidade_responsavel; (c) devolve 'ignorados'. ────────────────
drop function if exists public.gaia_apoio_importar(uuid, jsonb);
create or replace function public.gaia_apoio_importar(p_token uuid, p_linhas jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_me record; r jsonb; v_ins int:=0; v_upd int:=0; v_ign int:=0; v_ex boolean; v_key text; v_muni_ok boolean;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  if not public._srai_pode(v_me.nivel_acesso, v_me.funcao) then
    raise exception 'Sem permissão (SRAI / Cmt Cia / Admin).'; end if;
  if p_linhas is null or jsonb_typeof(p_linhas)<>'array' then raise exception 'esperado um array.'; end if;

  for r in select * from jsonb_array_elements(p_linhas) loop
    v_key := nullif(btrim(r->>'num_ai'),'');
    if v_key is null then continue; end if;

    -- GATE: o município da fiscalização pertence à 3ª Cia? (municipios_grupos)
    select exists (
      select 1 from public.vw_municipio_grupamento v
       where public.mc_muni_norm(v.municipio_upper) = public.mc_muni_canon(r->>'municipio')
    ) into v_muni_ok;
    if not coalesce(v_muni_ok,false) then v_ign := v_ign+1; continue; end if;

    select true into v_ex from public.gaia_atos where num_ai = v_key;

    insert into public.gaia_atos (
      num_ai, numero_reds, af_vinculado, num_ato_fisc, municipio, data_abertura, data_ai, fiscalizado,
      doc_fiscalizado, nome_envolvido, cpf_envolvido, descricao_infracao, codigo_ai,
      descricao_codigo, valor_multa_simples_ufemg, valor_multa_diaria_ufemg,
      valor_advertencia_ufemg, agenda, bioma, porte, latitude, longitude, status_af,
      status_ai, situacao_fiscalizacao, tipo_demanda, demandante, operacao_vinculada,
      nome_operacao, servidores, militares, grupamentos, bem_apreendido, valoracao_bem,
      raw, apoio_externo, unidade_responsavel, importado_por, importado_em, updated_at
    ) values (
      v_key, nullif(btrim(r->>'numero_reds'),''), nullif(btrim(r->>'af_vinculado'),''), nullif(btrim(r->>'num_ato_fisc'),''),
      nullif(btrim(r->>'municipio'),''), nullif(r->>'data_abertura','')::date, nullif(r->>'data_ai','')::date,
      nullif(btrim(r->>'fiscalizado'),''), nullif(btrim(r->>'doc_fiscalizado'),''),
      nullif(btrim(r->>'nome_envolvido'),''), nullif(btrim(r->>'cpf_envolvido'),''),
      nullif(btrim(r->>'descricao_infracao'),''), nullif(btrim(r->>'codigo_ai'),''),
      nullif(btrim(r->>'descricao_codigo'),''),
      nullif(r->>'valor_multa_simples_ufemg','')::numeric,
      nullif(r->>'valor_multa_diaria_ufemg','')::numeric,
      nullif(r->>'valor_advertencia_ufemg','')::numeric,
      nullif(btrim(r->>'agenda'),''), nullif(btrim(r->>'bioma'),''), nullif(btrim(r->>'porte'),''),
      nullif(r->>'latitude','')::numeric, nullif(r->>'longitude','')::numeric,
      nullif(btrim(r->>'status_af'),''), nullif(btrim(r->>'status_ai'),''),
      nullif(btrim(r->>'situacao_fiscalizacao'),''), nullif(btrim(r->>'tipo_demanda'),''),
      nullif(btrim(r->>'demandante'),''), nullif(btrim(r->>'operacao_vinculada'),''),
      nullif(btrim(r->>'nome_operacao'),''), nullif(btrim(r->>'servidores'),''),
      coalesce(r->'militares','[]'::jsonb),
      coalesce((select array_agg(e) from jsonb_array_elements_text(coalesce(r->'grupamentos','[]'::jsonb)) e),'{}'),
      nullif(btrim(r->>'bem_apreendido'),''), nullif(btrim(r->>'valoracao_bem'),''),
      coalesce(r->'raw','{}'::jsonb), true, nullif(btrim(r->>'unidade_responsavel'),''),
      v_me.matricula, now(), now()
    )
    on conflict (num_ai) do update set
      numero_reds=excluded.numero_reds, af_vinculado=excluded.af_vinculado, num_ato_fisc=excluded.num_ato_fisc,
      municipio=excluded.municipio, data_abertura=excluded.data_abertura,
      data_ai=coalesce(excluded.data_ai, public.gaia_atos.data_ai),
      fiscalizado=excluded.fiscalizado, doc_fiscalizado=excluded.doc_fiscalizado,
      nome_envolvido=excluded.nome_envolvido, cpf_envolvido=excluded.cpf_envolvido,
      descricao_infracao=excluded.descricao_infracao, codigo_ai=excluded.codigo_ai,
      descricao_codigo=excluded.descricao_codigo,
      valor_multa_simples_ufemg=excluded.valor_multa_simples_ufemg,
      valor_multa_diaria_ufemg=excluded.valor_multa_diaria_ufemg,
      valor_advertencia_ufemg=excluded.valor_advertencia_ufemg,
      agenda=excluded.agenda, bioma=excluded.bioma, porte=excluded.porte,
      latitude=excluded.latitude, longitude=excluded.longitude,
      status_af=excluded.status_af, status_ai=excluded.status_ai,
      situacao_fiscalizacao=excluded.situacao_fiscalizacao, tipo_demanda=excluded.tipo_demanda,
      demandante=excluded.demandante, operacao_vinculada=excluded.operacao_vinculada,
      nome_operacao=excluded.nome_operacao, servidores=excluded.servidores,
      militares=excluded.militares, grupamentos=excluded.grupamentos,
      bem_apreendido=excluded.bem_apreendido, valoracao_bem=excluded.valoracao_bem,
      raw=excluded.raw, apoio_externo=true, unidade_responsavel=excluded.unidade_responsavel,
      updated_at=now();

    if coalesce(v_ex,false) then v_upd:=v_upd+1; else v_ins:=v_ins+1; end if;
    v_ex:=null;
  end loop;
  return jsonb_build_object('ok',true,'inseridos',v_ins,'atualizados',v_upd,'ignorados',v_ign,'total',v_ins+v_upd);
end $$;
grant execute on function public.gaia_apoio_importar(uuid, jsonb) to anon;

-- 2b) gaia_importar (3ª Cia / 221): grava apoio_externo=FALSE e guarda a
--     unidade_responsavel. Importante p/ RECONQUISTAR como não-apoio um auto que
--     antes entrou pela varredura (ex.: militar corrigida no GAIA → agora vem no
--     221 → o selo 🤝 some). Base = db/265, só acrescenta os 2 campos. ───────────
create or replace function public.gaia_importar(p_token uuid, p_linhas jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_me record; r jsonb; v_ins int:=0; v_upd int:=0; v_ex boolean; v_key text;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  if not public._srai_pode(v_me.nivel_acesso, v_me.funcao) then
    raise exception 'Sem permissão (SRAI / Cmt Cia / Admin).'; end if;
  if p_linhas is null or jsonb_typeof(p_linhas)<>'array' then raise exception 'esperado um array.'; end if;

  for r in select * from jsonb_array_elements(p_linhas) loop
    v_key := nullif(btrim(r->>'num_ai'),'');
    if v_key is null then continue; end if;
    select true into v_ex from public.gaia_atos where num_ai = v_key;

    insert into public.gaia_atos (
      num_ai, numero_reds, af_vinculado, num_ato_fisc, municipio, data_abertura, data_ai, fiscalizado,
      doc_fiscalizado, nome_envolvido, cpf_envolvido, descricao_infracao, codigo_ai,
      descricao_codigo, valor_multa_simples_ufemg, valor_multa_diaria_ufemg,
      valor_advertencia_ufemg, agenda, bioma, porte, latitude, longitude, status_af,
      status_ai, situacao_fiscalizacao, tipo_demanda, demandante, operacao_vinculada,
      nome_operacao, servidores, militares, grupamentos, bem_apreendido, valoracao_bem,
      raw, apoio_externo, unidade_responsavel, importado_por, importado_em, updated_at
    ) values (
      v_key, nullif(btrim(r->>'numero_reds'),''), nullif(btrim(r->>'af_vinculado'),''), nullif(btrim(r->>'num_ato_fisc'),''),
      nullif(btrim(r->>'municipio'),''), nullif(r->>'data_abertura','')::date, nullif(r->>'data_ai','')::date,
      nullif(btrim(r->>'fiscalizado'),''), nullif(btrim(r->>'doc_fiscalizado'),''),
      nullif(btrim(r->>'nome_envolvido'),''), nullif(btrim(r->>'cpf_envolvido'),''),
      nullif(btrim(r->>'descricao_infracao'),''), nullif(btrim(r->>'codigo_ai'),''),
      nullif(btrim(r->>'descricao_codigo'),''),
      nullif(r->>'valor_multa_simples_ufemg','')::numeric,
      nullif(r->>'valor_multa_diaria_ufemg','')::numeric,
      nullif(r->>'valor_advertencia_ufemg','')::numeric,
      nullif(btrim(r->>'agenda'),''), nullif(btrim(r->>'bioma'),''), nullif(btrim(r->>'porte'),''),
      nullif(r->>'latitude','')::numeric, nullif(r->>'longitude','')::numeric,
      nullif(btrim(r->>'status_af'),''), nullif(btrim(r->>'status_ai'),''),
      nullif(btrim(r->>'situacao_fiscalizacao'),''), nullif(btrim(r->>'tipo_demanda'),''),
      nullif(btrim(r->>'demandante'),''), nullif(btrim(r->>'operacao_vinculada'),''),
      nullif(btrim(r->>'nome_operacao'),''), nullif(btrim(r->>'servidores'),''),
      coalesce(r->'militares','[]'::jsonb),
      coalesce((select array_agg(e) from jsonb_array_elements_text(coalesce(r->'grupamentos','[]'::jsonb)) e),'{}'),
      nullif(btrim(r->>'bem_apreendido'),''), nullif(btrim(r->>'valoracao_bem'),''),
      coalesce(r->'raw','{}'::jsonb), false, nullif(btrim(r->>'unidade_responsavel'),''),
      v_me.matricula, now(), now()
    )
    on conflict (num_ai) do update set
      numero_reds=excluded.numero_reds, af_vinculado=excluded.af_vinculado, num_ato_fisc=excluded.num_ato_fisc,
      municipio=excluded.municipio, data_abertura=excluded.data_abertura,
      data_ai=coalesce(excluded.data_ai, public.gaia_atos.data_ai),
      fiscalizado=excluded.fiscalizado, doc_fiscalizado=excluded.doc_fiscalizado,
      nome_envolvido=excluded.nome_envolvido, cpf_envolvido=excluded.cpf_envolvido,
      descricao_infracao=excluded.descricao_infracao, codigo_ai=excluded.codigo_ai,
      descricao_codigo=excluded.descricao_codigo,
      valor_multa_simples_ufemg=excluded.valor_multa_simples_ufemg,
      valor_multa_diaria_ufemg=excluded.valor_multa_diaria_ufemg,
      valor_advertencia_ufemg=excluded.valor_advertencia_ufemg,
      agenda=excluded.agenda, bioma=excluded.bioma, porte=excluded.porte,
      latitude=excluded.latitude, longitude=excluded.longitude,
      status_af=excluded.status_af, status_ai=excluded.status_ai,
      situacao_fiscalizacao=excluded.situacao_fiscalizacao, tipo_demanda=excluded.tipo_demanda,
      demandante=excluded.demandante, operacao_vinculada=excluded.operacao_vinculada,
      nome_operacao=excluded.nome_operacao, servidores=excluded.servidores,
      militares=excluded.militares, grupamentos=excluded.grupamentos,
      bem_apreendido=excluded.bem_apreendido, valoracao_bem=excluded.valoracao_bem,
      raw=excluded.raw, apoio_externo=false, unidade_responsavel=excluded.unidade_responsavel,
      updated_at=now();

    if coalesce(v_ex,false) then v_upd:=v_upd+1; else v_ins:=v_ins+1; end if;
    v_ex:=null;
  end loop;
  return jsonb_build_object('ok',true,'inseridos',v_ins,'atualizados',v_upd,'total',v_ins+v_upd);
end $$;
grant execute on function public.gaia_importar(uuid, jsonb) to anon;

-- 3) srai_ai_listar: + apoio_externo/unidade_responsavel + visão "pelotão da
--    área" p/ apoio. Base = db/265 (data = coalesce(data_ai, data_abertura)). ──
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
  v_grup_tem_gp boolean := (coalesce(v_grup,'') ~* '(\d+)\s*º?\s*GP');
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  perform set_config('statement_timeout', '55000', true);
  v_gestor := public._srai_pode(v_me.nivel_acesso, v_me.funcao);
  v_mat    := nullif(btrim(coalesce(v_me.matricula,'')),'');
  v_cmt_pel := ( coalesce(v_me.funcao,'') ~* '(cmt|comandante)'
                 and coalesce(v_me.funcao,'') ~* 'pel' );
  v_pel_scope := ( lower(coalesce(v_me.nivel_acesso,'')) = 'admin_pelotao' and not v_cmt_pel );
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
           g.data_abertura, g.data_ai,
           coalesce(g.data_ai, g.data_abertura) as data_relatorio,
           g.fiscalizado, g.doc_fiscalizado, g.situacao_fiscalizacao, g.descricao_infracao,
           g.valor_multa_simples_ufemg, g.valor_multa_diaria_ufemg, g.valor_advertencia_ufemg,
           g.bem_apreendido, g.agenda, g.bioma, g.tipo_demanda, g.nome_operacao, g.codigo_ai,
           coalesce(g.apoio_externo,false) as apoio_externo, g.unidade_responsavel,
           case when nullif(btrim(g.bem_apreendido),'') is not null then 'Sim' else 'Não' end as bens_apreendidos,
           g.bem_apreendido as bens_descricao,
           g.militares, g.grupamentos,
           coalesce(
             ( select v.grupamento_completo
                 from public.vw_municipio_grupamento v
                where public.mc_muni_norm(v.municipio_upper) = public.mc_muni_canon(g.municipio)
                limit 1 ),
             (g.grupamentos)[1]
           ) as grupamento,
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
     where (v_ano   is null or extract(year  from coalesce(g.data_ai, g.data_abertura)) = v_ano)
       and (v_mes   is null or extract(month from coalesce(g.data_ai, g.data_abertura)) = v_mes)
       and (v_busca is null or g.num_ai ilike '%'||v_busca||'%'
            or coalesce(g.numero_reds,'') ilike '%'||v_busca||'%'
            or coalesce(g.num_ato_fisc,'') ilike '%'||v_busca||'%'
            or coalesce(g.fiscalizado,'') ilike '%'||v_busca||'%'
            or coalesce(g.doc_fiscalizado,'') ilike '%'||v_busca||'%'
            or g.militares::text ilike '%'||v_busca||'%')
  ),
  vis as (
    select * from base
      -- Visão: gestor/Cmt Pel (tudo) + minha + equipe/pelotão (lotação). Para
      -- AUTOS DE APOIO (lavrados por outra Cia na área da 3ª Cia), o PELOTÃO DA
      -- ÁREA (município) também vê — senão ninguém da 3ª Cia o veria pela lotação.
     where (v_ve_tudo or eh_minha or eh_equipe or eh_pelotao
            or (apoio_externo and public._eh_do_pelotao(array[grupamento], v_me.grupamento_id)))
       and (v_grup is null
            or (case when v_grup_tem_gp
                     then public._eh_do_grupamento(array[grupamento], v_grup)
                     else public._eh_do_pelotao(array[grupamento], v_grup)
                end))
  )
  select
    coalesce(jsonb_agg(to_jsonb(t) order by t.data_relatorio desc nulls last, t.num_ai)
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
