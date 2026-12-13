-- ════════════════════════════════════════════════════════════════════════
-- 284_carometro_gerenciar_fotos.sql
--   Gerenciar fotos pelo próprio painel (sem Drive/SQL manual):
--     • efetivo_fotos ganha a imagem no banco (bytea) — fotos poucas e leves
--       (redimensionadas no navegador, ~15-40 KB). O drive_id continua como
--       fallback; quando há imagem no banco, ela tem prioridade.
--     • carometro_set_foto(token, matricula, imagem_base64, mime): grava/troca
--       a foto. carometro_del_foto(token, matricula): remove a foto.
--     • carometro_listar passa a devolver imagem_b64/imagem_mime e pode_editar.
--     • Quem gere fotos E antiguidade = Aux P1 + Comando + Aux P2
--       (_carometro_pode_editar). carometro_reordenar passa a aceitar os mesmos.
--   Depende de: 281 (carometro_listar/reordenar), 278 (_eh_inteligencia),
--   111/102 (_efetivo_pode). Idempotente. Rodar no SQL Editor.
-- ════════════════════════════════════════════════════════════════════════

alter table public.efetivo_fotos
  add column if not exists imagem               bytea,
  add column if not exists imagem_mime          text,
  add column if not exists imagem_atualizado_em timestamptz;

-- Quem pode editar fotos e antiguidade: Aux P1 + Comando (Cmt Cia/Admin) + Aux P2.
create or replace function public._carometro_pode_editar(p_nivel text, p_funcao text)
returns boolean language sql stable as $$
  select public._efetivo_pode(p_nivel, p_funcao) or public._eh_inteligencia(p_funcao);
$$;
grant execute on function public._carometro_pode_editar(text, text) to anon;

-- ── Gravar / trocar a foto de um militar ────────────────────────────────
create or replace function public.carometro_set_foto(
  p_token uuid, p_matricula text, p_imagem_base64 text, p_mime text default 'image/jpeg')
returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_me record; v_mc text; v_bytes bytea;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão expirada. Faça login novamente.'; end if;
  if not public._carometro_pode_editar(v_me.nivel_acesso, v_me.funcao) then
    raise exception 'Gerenciar fotos é restrito ao Aux P1 / Comando / Aux P2.';
  end if;
  if p_imagem_base64 is null or length(p_imagem_base64) = 0 then
    raise exception 'Imagem vazia.';
  end if;

  v_mc := lpad(regexp_replace(coalesce(p_matricula,''), '\D', '', 'g'), 7, '0');
  if not exists (select 1 from public.militares
                  where matricula_clean = v_mc and ativo = true) then
    raise exception 'Militar não encontrado (matrícula %).', p_matricula;
  end if;

  -- aceita tanto base64 puro quanto data URI ("data:image/...;base64,....")
  v_bytes := decode(regexp_replace(p_imagem_base64, '^data:[^,]*,', ''), 'base64');
  if octet_length(v_bytes) > 2*1024*1024 then
    raise exception 'Imagem muito grande (máx. 2 MB).';
  end if;

  insert into public.efetivo_fotos
      (matricula_clean, drive_id, nome_arquivo, imagem, imagem_mime, imagem_atualizado_em, atualizado_em)
  values (v_mc, null, null, v_bytes, coalesce(p_mime,'image/jpeg'), now(), now())
  on conflict (matricula_clean) do update
     set imagem               = excluded.imagem,
         imagem_mime          = excluded.imagem_mime,
         imagem_atualizado_em = now(),
         atualizado_em        = now();

  return jsonb_build_object('ok', true, 'matricula_clean', v_mc);
end $$;
grant execute on function public.carometro_set_foto(uuid, text, text, text) to anon;

-- ── Remover a foto de um militar ────────────────────────────────────────
create or replace function public.carometro_del_foto(p_token uuid, p_matricula text)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_me record; v_mc text;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão expirada. Faça login novamente.'; end if;
  if not public._carometro_pode_editar(v_me.nivel_acesso, v_me.funcao) then
    raise exception 'Gerenciar fotos é restrito ao Aux P1 / Comando / Aux P2.';
  end if;
  v_mc := lpad(regexp_replace(coalesce(p_matricula,''), '\D', '', 'g'), 7, '0');
  delete from public.efetivo_fotos where matricula_clean = v_mc;
  return jsonb_build_object('ok', true, 'matricula_clean', v_mc);
end $$;
grant execute on function public.carometro_del_foto(uuid, text) to anon;

-- ── carometro_listar v5: devolve imagem_b64/imagem_mime + pode_editar ───
create or replace function public.carometro_listar(p_token uuid, p_filtros jsonb default '{}'::jsonb)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_me record; v_rows jsonb;
  v_ve_cia boolean; v_cmt_pel boolean; v_aux_pel boolean; v_ve_intel boolean;
  v_pode boolean; v_pode_edit boolean;
  v_fracoes int; v_pelotoes int;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada. Faça login novamente.'; end if;
  perform set_config('statement_timeout', '30000', true);

  v_cmt_pel  := ( coalesce(v_me.funcao,'') ~* '(cmt|comandante)' and coalesce(v_me.funcao,'') ~* 'pel' );
  v_ve_cia   := public._carometro_ve_cia(v_me.nivel_acesso, v_me.funcao);
  v_aux_pel  := ( lower(coalesce(v_me.nivel_acesso,'')) = 'admin_pelotao' and not v_cmt_pel );
  v_ve_intel := ( lower(coalesce(v_me.nivel_acesso,'')) = 'admin_geral'
               or ( coalesce(v_me.funcao,'') ~* '(cmt|comandante)' and coalesce(v_me.funcao,'') ~* '\ycia\y' )
               or public._eh_inteligencia(v_me.funcao) );
  v_pode_edit := public._carometro_pode_editar(v_me.nivel_acesso, v_me.funcao);
  v_pode      := v_pode_edit;   -- ordenar antiguidade = mesmos que editam

  select count(distinct grupamento_id) filter (where grupamento_id ~* 'GP'),
         count(distinct (regexp_match(grupamento_id, '(\d+)\s*º?\s*PEL', 'i'))[1]) filter (where grupamento_id ~* 'PEL')
    into v_fracoes, v_pelotoes
    from public.militares
   where ativo = true and matricula_clean not in ('0000001','0000002','0000003','0000004');

  select coalesce(
           jsonb_agg(to_jsonb(t) order by t.ord_antig, t.rank_posto, t.qpr_rank, t.antiguidade_posto nulls last,
                                           t.ultima_promocao nulls last, t.matricula_clean),
           '[]'::jsonb)
    into v_rows
  from (
    select m.id, m.matricula, m.matricula_clean, m.posto_graduacao,
           m.nome_completo, m.nome_guerra, m.funcao, m.grupamento_id,
           coalesce(m.situacao_efetivo,'ATIVO') as situacao_efetivo,
           m.nome_unidade, m.nome_unidade_principal, m.nome_rpm,
           m.tipo_atividade, m.ultima_promocao, m.classificacao_curso, m.antiguidade_ordem,
           m.antiguidade_posto, m.antiguidade_turma,
           m.email, m.email_funcional, m.email_pessoal,
           m.telefone_funcional, m.telefone_pessoal1,
           case when m.data_nascimento is not null
                then extract(year from age(m.data_nascimento))::int end as idade,
           f.drive_id,
           case when f.imagem is not null then encode(f.imagem,'base64') end as imagem_b64,
           f.imagem_mime,
           coalesce(m.antiguidade_ordem, 999999) as ord_antig,
           public._posto_rank(m.posto_graduacao) as rank_posto,
           public._quadro_reserva(m.situacao_efetivo, m.posto_graduacao) as qpr_rank
      from public.militares m
      left join public.efetivo_fotos f on f.matricula_clean = m.matricula_clean
     where m.ativo = true
       and m.matricula_clean not in ('0000001','0000002','0000003','0000004')
       and (
             (
               ( v_ve_cia
                 or m.id = v_me.id
                 or ( v_aux_pel and public._eh_do_pelotao(array[m.grupamento_id], v_me.grupamento_id) )
                 or public._eh_do_grupamento(array[m.grupamento_id], v_me.grupamento_id) )
               and ( not public._eh_inteligencia(m.funcao) or v_ve_intel or m.id = v_me.id )
             )
             or ( v_ve_intel and public._eh_inteligencia(m.funcao) )
             or m.id = v_me.id
       )
  ) t;

  return jsonb_build_object(
    'ok', true,
    've_cia', v_ve_cia, 'aux_pel', v_aux_pel, 've_intel', v_ve_intel,
    'pode_ordenar', v_pode, 'pode_editar', v_pode_edit,
    'cia', jsonb_build_object('fracoes', coalesce(v_fracoes,0), 'pelotoes', coalesce(v_pelotoes,0)),
    'eu', jsonb_build_object('id', v_me.id, 'nome_guerra', v_me.nome_guerra, 'grupamento_id', v_me.grupamento_id),
    'rows', v_rows
  );
end $$;
grant execute on function public.carometro_listar(uuid, jsonb) to anon;

-- ── carometro_reordenar: libera também Aux P2 (mesma regra de edição) ───
create or replace function public.carometro_reordenar(p_token uuid, p_ids uuid[])
returns void
language plpgsql security definer set search_path = public as $$
declare v_me record;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão expirada. Faça login novamente.'; end if;
  if not public._carometro_pode_editar(v_me.nivel_acesso, v_me.funcao) then
    raise exception 'Ordenação da antiguidade restrita ao Aux P1 / Comando / Aux P2.';
  end if;
  if p_ids is null or array_length(p_ids,1) is null then return; end if;

  with atual as (
    select m.id,
           row_number() over (order by coalesce(m.antiguidade_ordem,999999),
                                        public._posto_rank(m.posto_graduacao),
                                        public._quadro_reserva(m.situacao_efetivo, m.posto_graduacao),
                                        m.antiguidade_posto nulls last,
                                        m.ultima_promocao nulls last,
                                        m.matricula_clean)::int as pos
      from public.militares m
     where m.ativo = true and m.matricula_clean not in ('0000001','0000002','0000003','0000004')
  ),
  payload as (
    select id, ordinality::int as k from unnest(p_ids) with ordinality as u(id, ordinality)
  ),
  hidden as (
    select a.id, a.pos from atual a where not exists (select 1 from payload p where p.id = a.id)
  ),
  vis_slots as (
    select a.pos, row_number() over (order by a.pos) as slot_rank
      from atual a where not exists (select 1 from hidden h where h.id = a.id)
  ),
  vis_final as (
    select p.id, vs.pos as newpos
      from payload p join vis_slots vs on vs.slot_rank = p.k
  ),
  final as (
    select id, pos as newpos from hidden
    union all
    select id, newpos from vis_final
  )
  update public.militares m set antiguidade_ordem = f.newpos
    from final f where m.id = f.id;
end $$;
grant execute on function public.carometro_reordenar(uuid, uuid[]) to anon;

notify pgrst, 'reload schema';
