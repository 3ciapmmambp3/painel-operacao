-- ╔══════════════════════════════════════════════════════════════════════╗
-- ║ db/301 — Restringe o UPDATE do comparativo das 7 Cias (gdo_fisc_cia).  ║
-- ║ Decisão do user: só Aux P3, Cmt de Cia e Admin Geral podem atualizar   ║
-- ║ o comparativo das 7 Cias (antes era SRAI/Cmt/Admin/P3).                ║
-- ║ A LEITURA (gdo_fisc_painel) continua aberta a qualquer sessão (db/300).║
-- ║ Depende de: 04 (_sessao_militar), 299 (gdo_fisc_cia_importar). Idempotente.║
-- ╚══════════════════════════════════════════════════════════════════════╝

create or replace function public.gdo_fisc_cia_importar(p_token uuid, p_linhas jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_me record; r jsonb; v_ins int:=0; v_upd int:=0; v_ex boolean; v_key text; v_pode boolean;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  -- Trava estrita: Admin Geral, Aux P3 (função contém "P3") ou Cmt de Cia.
  v_pode := v_me.nivel_acesso = 'admin_geral'
            or (coalesce(v_me.funcao,'') ~* '(^|[^a-z])p3([^a-z]|$)')
            or (coalesce(v_me.funcao,'') ~* '(cmt|comandante)'
                and coalesce(v_me.funcao,'') ~* '(cia|companhia)');
  if not v_pode then
    raise exception 'Sem permissão — só Aux P3, Cmt de Cia ou Admin Geral atualizam o comparativo das 7 Cias.';
  end if;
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

grant execute on function public.gdo_fisc_cia_importar(uuid, jsonb) to anon, authenticated;
