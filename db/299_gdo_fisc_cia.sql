-- ════════════════════════════════════════════════════════════════════════
-- 299_gdo_fisc_cia.sql — Comparativo das 7 Cias (Autos de Infração + Atos de
--                        Fiscalização) do BPM MAmb, para a GDO.
--
-- CAMINHO 100% SEPARADO — NÃO toca gaia_atos / gaia_fiscalizacoes / SRAI /
-- Emprego Operacional (esses continuam SÓ 3ª Cia, intactos). Esta tabela é
-- alimentada por um botão próprio (comparativo 7 Cias) a partir do MESMO xlsx
-- do GAIA, SEM o filtro da 3ª Cia e SEM PII (sem nome/CPF do fiscalizado).
--
-- Grão: 1 linha por ATO de fiscalização (chave num_ato_fisc). A Cia é lida da
-- coluna UNIDADE_DO_RESPONSÁVEL_ATO (quem fez o ato — atribuição organizacional,
-- não geográfica), via regex "N CIA PM MAMB" no cliente.
--
-- Valores: guarda valor_multa_simples_ufemg (e diária/advertência) em UFEMG;
-- o R$ é calculado no painel pela taxa do ANO do ato (ufemg_anual / ufemg_listar).
--
-- Leitura e escrita: gate reaproveitado _srai_pode (SRAI / Cmt Cia / Admin / P3).
-- Depende de: 04 (_sessao_militar), 232 (_srai_pode). Idempotente.
-- ════════════════════════════════════════════════════════════════════════

create table if not exists public.gdo_fisc_cia (
  num_ato_fisc              text primary key,   -- Nº do Ato de Fiscalização (chave)
  num_ai                    text,               -- Nº do Auto de Infração, se gerou
  tem_ai                    boolean not null default false,
  cia                       int,                -- 1..7; null = BPM MAmb SEDE / não-numérica
  pelotao                   text,
  gp                        text,
  grupamento                text,
  ano                       int,
  mes                       int,
  data_abertura             date,
  municipio                 text,
  latitude                  numeric,
  longitude                 numeric,
  bioma                     text,
  agenda                    text,
  porte                     text,
  situacao_fiscalizacao     text,
  status_af                 text,
  status_ai                 text,
  tipo_demanda              text,
  demandante                text,
  operacao_vinculada        text,
  nome_operacao             text,
  valor_multa_simples_ufemg    numeric,
  valor_multa_diaria_ufemg     numeric,
  valor_advertencia_ufemg      numeric,
  importado_por             text,
  importado_em              timestamptz not null default now(),
  updated_at                timestamptz not null default now()
);
create index if not exists idx_gdofc_ano on public.gdo_fisc_cia (ano);
create index if not exists idx_gdofc_cia on public.gdo_fisc_cia (cia);
create index if not exists idx_gdofc_data on public.gdo_fisc_cia (data_abertura);
create index if not exists idx_gdofc_temai on public.gdo_fisc_cia (tem_ai);

-- ── RPC: importar (upsert por num_ato_fisc) — escrita: SRAI/Cmt/Admin/P3 ──
create or replace function public.gdo_fisc_cia_importar(p_token uuid, p_linhas jsonb)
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
    v_ex := null;
    select true into v_ex from public.gdo_fisc_cia where num_ato_fisc = v_key;

    insert into public.gdo_fisc_cia (
      num_ato_fisc, num_ai, tem_ai, cia, pelotao, gp, grupamento, ano, mes,
      data_abertura, municipio, latitude, longitude, bioma, agenda, porte,
      situacao_fiscalizacao, status_af, status_ai, tipo_demanda, demandante,
      operacao_vinculada, nome_operacao, valor_multa_simples_ufemg,
      valor_multa_diaria_ufemg, valor_advertencia_ufemg, importado_por, updated_at
    ) values (
      v_key, nullif(btrim(r->>'num_ai'),''),
      coalesce((r->>'tem_ai')::boolean, nullif(btrim(r->>'num_ai'),'') is not null),
      nullif(r->>'cia','')::int,
      nullif(btrim(r->>'pelotao'),''), nullif(btrim(r->>'gp'),''),
      nullif(btrim(r->>'grupamento'),''),
      nullif(r->>'ano','')::int, nullif(r->>'mes','')::int,
      nullif(r->>'data_abertura','')::date,
      nullif(btrim(r->>'municipio'),''),
      nullif(r->>'latitude','')::numeric, nullif(r->>'longitude','')::numeric,
      nullif(btrim(r->>'bioma'),''), nullif(btrim(r->>'agenda'),''),
      nullif(btrim(r->>'porte'),''), nullif(btrim(r->>'situacao_fiscalizacao'),''),
      nullif(btrim(r->>'status_af'),''), nullif(btrim(r->>'status_ai'),''),
      nullif(btrim(r->>'tipo_demanda'),''), nullif(btrim(r->>'demandante'),''),
      nullif(btrim(r->>'operacao_vinculada'),''), nullif(btrim(r->>'nome_operacao'),''),
      nullif(r->>'valor_multa_simples_ufemg','')::numeric,
      nullif(r->>'valor_multa_diaria_ufemg','')::numeric,
      nullif(r->>'valor_advertencia_ufemg','')::numeric,
      v_me.id::text, now()
    )
    on conflict (num_ato_fisc) do update set
      num_ai=excluded.num_ai, tem_ai=excluded.tem_ai, cia=excluded.cia,
      pelotao=excluded.pelotao, gp=excluded.gp, grupamento=excluded.grupamento,
      ano=excluded.ano, mes=excluded.mes, data_abertura=excluded.data_abertura,
      municipio=excluded.municipio, latitude=excluded.latitude, longitude=excluded.longitude,
      bioma=excluded.bioma, agenda=excluded.agenda, porte=excluded.porte,
      situacao_fiscalizacao=excluded.situacao_fiscalizacao, status_af=excluded.status_af,
      status_ai=excluded.status_ai, tipo_demanda=excluded.tipo_demanda,
      demandante=excluded.demandante, operacao_vinculada=excluded.operacao_vinculada,
      nome_operacao=excluded.nome_operacao,
      valor_multa_simples_ufemg=excluded.valor_multa_simples_ufemg,
      valor_multa_diaria_ufemg=excluded.valor_multa_diaria_ufemg,
      valor_advertencia_ufemg=excluded.valor_advertencia_ufemg,
      importado_por=excluded.importado_por, updated_at=now();

    if v_ex then v_upd:=v_upd+1; else v_ins:=v_ins+1; end if;
  end loop;

  return jsonb_build_object('ok',true,'inseridos',v_ins,'atualizados',v_upd);
end $$;

-- ── RPC: listar — leitura: SRAI/Cmt/Admin/P3. Devolve { dados:[...],
--    atualizado_em: <max(updated_at)> } para o rótulo "Última atualização". ──
create or replace function public.gdo_fisc_painel(p_token uuid, p_ano int default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_me record; v_pode boolean; v_dados jsonb; v_at timestamptz;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  v_pode := public._srai_pode(v_me.nivel_acesso, v_me.funcao)
            or (coalesce(v_me.funcao,'') ~* '(^|[^a-z])p3([^a-z]|$)');
  if not v_pode then raise exception 'Sem permissão (SRAI / Cmt Cia / Admin / P3).'; end if;

  select coalesce(jsonb_agg(to_jsonb(t) order by t.data_abertura desc nulls last), '[]'::jsonb)
    into v_dados
  from (
    select num_ato_fisc, num_ai, tem_ai, cia, pelotao, gp, grupamento, ano, mes,
           data_abertura, municipio, latitude, longitude, bioma, agenda, porte,
           situacao_fiscalizacao, status_af, status_ai, tipo_demanda, demandante,
           operacao_vinculada, nome_operacao, valor_multa_simples_ufemg,
           valor_multa_diaria_ufemg, valor_advertencia_ufemg
    from public.gdo_fisc_cia
    where (p_ano is null or ano = p_ano)
  ) t;

  select max(updated_at) into v_at from public.gdo_fisc_cia where (p_ano is null or ano = p_ano);

  return jsonb_build_object('dados', v_dados, 'atualizado_em', v_at);
end $$;

-- Mesmo escopo de execução das demais RPCs do painel.
grant execute on function public.gdo_fisc_cia_importar(uuid, jsonb) to anon, authenticated;
grant execute on function public.gdo_fisc_painel(uuid, int) to anon, authenticated;
