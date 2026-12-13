-- ════════════════════════════════════════════════════════════════════════
-- 275_notif_comprovado_identificacao.sql — identificação completa de quem
--   recebeu/registrou a comprovação.
--
--   "Vieira" (nome de guerra) é ambíguo — há vários na 3ª Cia. Passa a gravar o
--   identificador completo: POSTO/GRADUAÇÃO + NOME COMPLETO + Nº PM (matrícula),
--   no mesmo padrão já usado em denúncias/férias:  "3º Sgt PM FULANO — 123.456-7".
--
--   Só muda O QUE é gravado em srai_notif_dados.comprovado_por_nome /
--   atualizado_por_nome (o srai_notif_listar e o front já exibem esses campos).
--   Vale para registros NOVOS; os antigos permanecem como estavam.
--   Recria srai_notif_comprovar (base db/274, mantém comprovado_em). Idempotente.
-- ════════════════════════════════════════════════════════════════════════

create or replace function public.srai_notif_comprovar(p_token uuid, p_num_notificacao text, p_dados jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_me record; v_key text; v_comp boolean; v_ident text;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  v_key := nullif(btrim(p_num_notificacao),'');
  if v_key is null then raise exception 'Nº da notificação ausente.'; end if;
  if not exists (select 1 from public.gaia_notificacoes where num_notificacao = v_key) then
    raise exception 'Notificação não encontrada no GAIA.'; end if;
  v_comp := coalesce((p_dados->>'comprovado')::boolean, false);

  -- identificação: "<posto/grad> <nome completo> — <matrícula>"
  v_ident := nullif(btrim(coalesce(v_me.posto_graduacao,'') || ' ' ||
                          coalesce(nullif(btrim(v_me.nome_completo),''), v_me.nome_guerra, '')), '');
  v_ident := coalesce(v_ident, v_me.nome_guerra, v_me.nome_completo);
  if nullif(btrim(v_me.matricula),'') is not null then
    v_ident := coalesce(v_ident || ' — ', '') || btrim(v_me.matricula);
  end if;

  insert into public.srai_notif_dados (
    num_notificacao, comprovado, data_comprovacao, comprovado_por_matricula, comprovado_por_nome,
    comprovado_em, anexos, obs, virou_ai, num_ai_gerado, atualizado_por_matricula, atualizado_por_nome,
    atualizado_em, updated_at
  ) values (
    v_key,
    v_comp,
    nullif(p_dados->>'data_comprovacao','')::date,
    case when v_comp then v_me.matricula else null end,
    case when v_comp then v_ident else null end,
    case when v_comp then now() else null end,
    coalesce(p_dados->'anexos','[]'::jsonb),
    nullif(p_dados->>'obs',''),
    coalesce((p_dados->>'virou_ai')::boolean, false),
    nullif(btrim(p_dados->>'num_ai_gerado'),''),
    v_me.matricula, v_ident, now(), now()
  )
  on conflict (num_notificacao) do update set
    comprovado=coalesce((p_dados->>'comprovado')::boolean, public.srai_notif_dados.comprovado),
    data_comprovacao=coalesce(nullif(p_dados->>'data_comprovacao','')::date, public.srai_notif_dados.data_comprovacao),
    comprovado_por_matricula=case when v_comp
      then coalesce(public.srai_notif_dados.comprovado_por_matricula, v_me.matricula) else public.srai_notif_dados.comprovado_por_matricula end,
    comprovado_por_nome=case when v_comp
      then coalesce(public.srai_notif_dados.comprovado_por_nome, v_ident) else public.srai_notif_dados.comprovado_por_nome end,
    comprovado_em=case when v_comp
      then coalesce(public.srai_notif_dados.comprovado_em, now()) else public.srai_notif_dados.comprovado_em end,
    anexos=case when p_dados ? 'anexos' then coalesce(p_dados->'anexos','[]'::jsonb) else public.srai_notif_dados.anexos end,
    obs=case when p_dados ? 'obs' then nullif(p_dados->>'obs','') else public.srai_notif_dados.obs end,
    virou_ai=coalesce((p_dados->>'virou_ai')::boolean, public.srai_notif_dados.virou_ai),
    num_ai_gerado=coalesce(nullif(btrim(p_dados->>'num_ai_gerado'),''), public.srai_notif_dados.num_ai_gerado),
    atualizado_por_matricula=v_me.matricula,
    atualizado_por_nome=v_ident,
    atualizado_em=now(), updated_at=now();

  return jsonb_build_object('ok', true);
end $$;
grant execute on function public.srai_notif_comprovar(uuid, text, jsonb) to anon;

-- ── Backfill: recompõe a identificação dos registros JÁ existentes a partir da
--    matrícula guardada (resolve o "Vieira" dos lançamentos anteriores). Idempotente.
update public.srai_notif_dados d
set comprovado_por_nome =
      coalesce(
        nullif(btrim(coalesce(m.posto_graduacao,'') || ' ' ||
                     coalesce(nullif(btrim(m.nome_completo),''), m.nome_guerra, '')),''),
        m.nome_guerra, m.nome_completo
      )
      || case when nullif(btrim(m.matricula),'') is not null then ' — ' || btrim(m.matricula) else '' end
from public.militares m
where d.comprovado_por_matricula is not null
  and ( m.matricula = d.comprovado_por_matricula
        or m.matricula_clean = regexp_replace(coalesce(d.comprovado_por_matricula,''),'\D','','g') );

update public.srai_notif_dados d
set atualizado_por_nome =
      coalesce(
        nullif(btrim(coalesce(m.posto_graduacao,'') || ' ' ||
                     coalesce(nullif(btrim(m.nome_completo),''), m.nome_guerra, '')),''),
        m.nome_guerra, m.nome_completo
      )
      || case when nullif(btrim(m.matricula),'') is not null then ' — ' || btrim(m.matricula) else '' end
from public.militares m
where d.atualizado_por_matricula is not null
  and ( m.matricula = d.atualizado_por_matricula
        or m.matricula_clean = regexp_replace(coalesce(d.atualizado_por_matricula,''),'\D','','g') );

notify pgrst, 'reload schema';
