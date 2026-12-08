-- ════════════════════════════════════════════════════════════════════════
-- 254_srai_ai_salvar_notifica_meudia.sql
--   Fluxo novo (por NUM_AI, tabela srai_auto_dados):
--   1) srai_ai_salvar passa a CARIMBAR notificado_em UMA vez (dedupe) quando o
--      SRAI preenche os dados — e devolve {ok, notificado}.
--   2) srai_avisos_get passa a ler srai_auto_dados + gaia_atos, direcionando o
--      aviso do "Meu Dia" aos MILITARES do auto (gaia_atos.militares), por 30 dias.
--      Pede para entrarem no GAIA e concluir, pois o SRAI já preencheu.
--   Idempotente. Substitui srai_ai_salvar (db/248) e srai_avisos_get (db/232-234).
-- ════════════════════════════════════════════════════════════════════════

create or replace function public.srai_ai_salvar(p_token uuid, p_num_ai text, p_dados jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_me record; v_key text; v_notif boolean := false; v_tem_dados boolean; v_ja timestamptz;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  if not public._srai_pode(v_me.nivel_acesso, v_me.funcao) then
    raise exception 'Sem permissão (seção SRAI).'; end if;
  v_key := nullif(btrim(p_num_ai),'');
  if v_key is null then raise exception 'Nº do auto ausente.'; end if;
  if not exists (select 1 from public.gaia_atos where num_ai = v_key) then
    raise exception 'Auto não encontrado no GAIA.'; end if;

  -- há dados relevantes preenchidos pelo SRAI? (dispara o aviso ao militar)
  v_tem_dados := coalesce(nullif(p_dados->>'situacao',''),
                          nullif(p_dados->>'tipo_cientificacao',''),
                          nullif(p_dados->>'codigo_postagem',''),
                          nullif(p_dados->>'data_postagem',''),
                          nullif(p_dados->>'data_cientificacao','')) is not null;

  insert into public.srai_auto_dados (
    num_ai, tipo_cientificacao, codigo_postagem, data_postagem, data_cientificacao,
    data_envio_mp, situacao, penalidade_advertencia, obs, anexo_link, anexo_nome,
    preenchido_por_matricula, preenchido_por_nome, preenchido_em, updated_at
  ) values (
    v_key, nullif(p_dados->>'tipo_cientificacao',''), nullif(p_dados->>'codigo_postagem',''),
    nullif(p_dados->>'data_postagem','')::date, nullif(p_dados->>'data_cientificacao','')::date,
    nullif(p_dados->>'data_envio_mp','')::date, nullif(p_dados->>'situacao',''),
    nullif(p_dados->>'penalidade_advertencia',''), nullif(p_dados->>'obs',''),
    nullif(p_dados->>'anexo_link',''), nullif(p_dados->>'anexo_nome',''),
    v_me.matricula, coalesce(v_me.nome_guerra, v_me.nome_completo), now(), now()
  )
  on conflict (num_ai) do update set
    tipo_cientificacao=excluded.tipo_cientificacao, codigo_postagem=excluded.codigo_postagem,
    data_postagem=excluded.data_postagem, data_cientificacao=excluded.data_cientificacao,
    data_envio_mp=excluded.data_envio_mp, situacao=excluded.situacao,
    penalidade_advertencia=excluded.penalidade_advertencia, obs=excluded.obs,
    anexo_link=coalesce(excluded.anexo_link, public.srai_auto_dados.anexo_link),
    anexo_nome=coalesce(excluded.anexo_nome, public.srai_auto_dados.anexo_nome),
    preenchido_por_matricula=excluded.preenchido_por_matricula,
    preenchido_por_nome=excluded.preenchido_por_nome, preenchido_em=now(), updated_at=now();

  -- carimba a notificação UMA vez (dedupe): só se há dados e ainda não notificou
  select notificado_em into v_ja from public.srai_auto_dados where num_ai = v_key;
  if v_tem_dados and v_ja is null then
    update public.srai_auto_dados set notificado_em = now() where num_ai = v_key;
    v_notif := true;
  end if;

  return jsonb_build_object('ok', true, 'notificado', v_notif);
end $$;
grant execute on function public.srai_ai_salvar(uuid, text, jsonb) to anon;

-- ── Aviso do "Meu Dia": autos que o SRAI preencheu, para os militares do auto ──
create or replace function public.srai_avisos_get(p_token uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_me record; v_janela timestamptz := now() - interval '30 days';
  v_total int := 0; v_teasers jsonb := '[]'::jsonb; v_mat text;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then return jsonb_build_object('tem', false); end if;
  v_mat := nullif(btrim(coalesce(v_me.matricula,'')),'');
  if v_mat is null then return jsonb_build_object('tem', false); end if;

  select count(*)::int into v_total
    from public.srai_auto_dados d
    join public.gaia_atos g on g.num_ai = d.num_ai
   where d.notificado_em is not null and d.notificado_em >= v_janela
     and g.militares @> jsonb_build_array(jsonb_build_object('matricula', v_mat));

  if v_total = 0 then return jsonb_build_object('tem', false); end if;

  select coalesce(jsonb_agg(jsonb_build_object(
           'numero_auto',        num_ai,
           'numero_ato',         num_ato_fisc,
           'reds',               numero_reds,
           'grupamento',         grupamento,
           'data_cientificacao', data_cientificacao,
           'anexo_link',         anexo_link
         ) order by notificado_em desc), '[]'::jsonb)
    into v_teasers
  from (
    select d.num_ai, g.num_ato_fisc, g.numero_reds, (g.grupamentos)[1] as grupamento,
           d.data_cientificacao, d.anexo_link, d.notificado_em
      from public.srai_auto_dados d
      join public.gaia_atos g on g.num_ai = d.num_ai
     where d.notificado_em is not null and d.notificado_em >= v_janela
       and g.militares @> jsonb_build_array(jsonb_build_object('matricula', v_mat))
     order by d.notificado_em desc
     limit 5
  ) q;

  return jsonb_build_object('tem', true, 'total', v_total, 'teasers', v_teasers);
end $$;
grant execute on function public.srai_avisos_get(uuid) to anon;

notify pgrst, 'reload schema';
