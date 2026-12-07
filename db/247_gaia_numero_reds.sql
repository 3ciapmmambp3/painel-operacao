-- ════════════════════════════════════════════════════════════════════════
-- 247_gaia_numero_reds.sql — REDS no GAIA (NUMERACAO_DOCUMENTO da aba Anexo)
--
-- O REDS vem do próprio extrato do GAIA (aba Anexo, TIPO_DOCUMENTO_ANEXO =
-- "REDS/Boletim de Ocorrência"). Adiciona a coluna numero_reds em gaia_atos e
-- gaia_fiscalizacoes e faz os importadores gravarem (+ bioma já existia).
-- Idempotente. Depende de 242 (gaia_atos) e 246 (gaia_fiscalizacoes).
-- ════════════════════════════════════════════════════════════════════════

alter table public.gaia_atos           add column if not exists numero_reds text;
alter table public.gaia_fiscalizacoes  add column if not exists numero_reds text;

-- ── gaia_importar: + numero_reds ──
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
      num_ai, numero_reds, af_vinculado, num_ato_fisc, municipio, data_abertura, fiscalizado,
      doc_fiscalizado, nome_envolvido, cpf_envolvido, descricao_infracao, codigo_ai,
      descricao_codigo, valor_multa_simples_ufemg, valor_multa_diaria_ufemg,
      valor_advertencia_ufemg, agenda, bioma, porte, latitude, longitude, status_af,
      status_ai, situacao_fiscalizacao, tipo_demanda, demandante, operacao_vinculada,
      nome_operacao, servidores, militares, grupamentos, bem_apreendido, valoracao_bem,
      raw, importado_por, importado_em, updated_at
    ) values (
      v_key, nullif(btrim(r->>'numero_reds'),''), nullif(btrim(r->>'af_vinculado'),''), nullif(btrim(r->>'num_ato_fisc'),''),
      nullif(btrim(r->>'municipio'),''), nullif(r->>'data_abertura','')::date,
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
      coalesce(r->'raw','{}'::jsonb), v_me.matricula, now(), now()
    )
    on conflict (num_ai) do update set
      numero_reds=excluded.numero_reds, af_vinculado=excluded.af_vinculado, num_ato_fisc=excluded.num_ato_fisc,
      municipio=excluded.municipio, data_abertura=excluded.data_abertura,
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
      raw=excluded.raw, updated_at=now();

    if coalesce(v_ex,false) then v_upd:=v_upd+1; else v_ins:=v_ins+1; end if;
    v_ex:=null;
  end loop;
  return jsonb_build_object('ok',true,'inseridos',v_ins,'atualizados',v_upd,'total',v_ins+v_upd);
end $$;

-- ── gaia_fisc_importar: + numero_reds ──
create or replace function public.gaia_fisc_importar(p_token uuid, p_linhas jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_me record; r jsonb; v_ins int:=0; v_upd int:=0; v_ex boolean; v_key text; v_pode boolean;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  v_pode := public._srai_pode(v_me.nivel_acesso, v_me.funcao)
            or (coalesce(v_me.funcao,'') ~* '(^|[^a-z])p3([^a-z]|$)');
  if not v_pode then raise exception 'Sem permissão (SRAI / Cmt Cia / Admin / P3).'; end if;
  if p_linhas is null or jsonb_typeof(p_linhas)<>'array' then raise exception 'esperado um array.'; end if;

  for r in select * from jsonb_array_elements(p_linhas) loop
    v_key := nullif(btrim(r->>'num_ato_fisc'),'');
    if v_key is null then continue; end if;
    select true into v_ex from public.gaia_fiscalizacoes where num_ato_fisc = v_key;

    insert into public.gaia_fiscalizacoes (
      num_ato_fisc, num_ai, numero_reds, af_vinculado, municipio, data_abertura, fiscalizado,
      doc_fiscalizado, descricao_infracao, agenda, bioma, porte, latitude, longitude,
      status_af, status_ai, situacao_fiscalizacao, tipo_demanda, demandante,
      operacao_vinculada, nome_operacao, servidores, militares, grupamentos,
      bem_apreendido, tem_ai, raw, importado_por, importado_em, updated_at
    ) values (
      v_key, nullif(btrim(r->>'num_ai'),''), nullif(btrim(r->>'numero_reds'),''), nullif(btrim(r->>'af_vinculado'),''),
      nullif(btrim(r->>'municipio'),''), nullif(r->>'data_abertura','')::date,
      nullif(btrim(r->>'fiscalizado'),''), nullif(btrim(r->>'doc_fiscalizado'),''),
      nullif(btrim(r->>'descricao_infracao'),''), nullif(btrim(r->>'agenda'),''),
      nullif(btrim(r->>'bioma'),''), nullif(btrim(r->>'porte'),''),
      nullif(r->>'latitude','')::numeric, nullif(r->>'longitude','')::numeric,
      nullif(btrim(r->>'status_af'),''), nullif(btrim(r->>'status_ai'),''),
      nullif(btrim(r->>'situacao_fiscalizacao'),''), nullif(btrim(r->>'tipo_demanda'),''),
      nullif(btrim(r->>'demandante'),''), nullif(btrim(r->>'operacao_vinculada'),''),
      nullif(btrim(r->>'nome_operacao'),''), nullif(btrim(r->>'servidores'),''),
      coalesce(r->'militares','[]'::jsonb),
      coalesce((select array_agg(e) from jsonb_array_elements_text(coalesce(r->'grupamentos','[]'::jsonb)) e),'{}'),
      nullif(btrim(r->>'bem_apreendido'),''),
      coalesce((nullif(btrim(r->>'num_ai'),'') is not null), false),
      coalesce(r->'raw','{}'::jsonb), v_me.matricula, now(), now()
    )
    on conflict (num_ato_fisc) do update set
      num_ai=excluded.num_ai, numero_reds=excluded.numero_reds, af_vinculado=excluded.af_vinculado, municipio=excluded.municipio,
      data_abertura=excluded.data_abertura, fiscalizado=excluded.fiscalizado,
      doc_fiscalizado=excluded.doc_fiscalizado, descricao_infracao=excluded.descricao_infracao,
      agenda=excluded.agenda, bioma=excluded.bioma, porte=excluded.porte,
      latitude=excluded.latitude, longitude=excluded.longitude, status_af=excluded.status_af,
      status_ai=excluded.status_ai, situacao_fiscalizacao=excluded.situacao_fiscalizacao,
      tipo_demanda=excluded.tipo_demanda, demandante=excluded.demandante,
      operacao_vinculada=excluded.operacao_vinculada, nome_operacao=excluded.nome_operacao,
      servidores=excluded.servidores, militares=excluded.militares, grupamentos=excluded.grupamentos,
      bem_apreendido=excluded.bem_apreendido, tem_ai=excluded.tem_ai, raw=excluded.raw, updated_at=now();

    if coalesce(v_ex,false) then v_upd:=v_upd+1; else v_ins:=v_ins+1; end if;
    v_ex:=null;
  end loop;
  return jsonb_build_object('ok',true,'inseridos',v_ins,'atualizados',v_upd,'total',v_ins+v_upd);
end $$;

notify pgrst, 'reload schema';
