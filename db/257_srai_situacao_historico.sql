-- ════════════════════════════════════════════════════════════════════════
-- 257_srai_situacao_historico.sql
--   Histórico de movimentações da SITUAÇÃO DO PROCESSO (SRAI).
--
--   NÃO cria outro campo de situação: continua em srai_auto_dados.situacao.
--   Cada vez que a situação MUDA (via srai_ai_salvar), grava um registro
--   imutável em srai_situacao_hist (situação anterior → nova, data/hora,
--   usuário responsável, observação opcional da movimentação).
--
--   - Dedup: só grava quando a nova situação é DISTINTA da atual (clique
--     repetido ou reenvio por falha de rede não gera linha duplicada), com
--     guarda extra contra duplo-submit (mesma nova situação em < 5s).
--   - Imutável: RLS ligada sem policies (acesso só via RPC security definer);
--     trigger bloqueia UPDATE e DELETE.
--   - srai_ai_salvar: reescrita a partir da db/254, preservando TODO o
--     comportamento (upsert em srai_auto_dados, carimbo notificado_em 1×,
--     aviso no Meu Dia) e ACRESCENTANDO o registro do histórico. Aceita
--     p_dados->>'mov_obs' (observação da movimentação, opcional).
--   - srai_situacao_hist_get(num_ai): lista o histórico, mais recente 1º.
--
--   Idempotente. Rodar no SQL Editor depois da db/256.
-- ════════════════════════════════════════════════════════════════════════

-- ── Tabela de histórico (uma linha por mudança de situação) ──
create table if not exists public.srai_situacao_hist (
  id                 uuid primary key default gen_random_uuid(),
  num_ai             text not null,
  situacao_anterior  text,
  situacao_nova      text not null,
  alterado_em        timestamptz not null default now(),
  usuario_matricula  text,
  usuario_nome       text,
  obs                text
);
create index if not exists ix_srai_sit_hist_auto on public.srai_situacao_hist (num_ai, alterado_em desc);

-- Imutável: RLS ligada, sem policies → PostgREST/anon não acessa direto.
alter table public.srai_situacao_hist enable row level security;
revoke all on public.srai_situacao_hist from anon, authenticated, public;

-- Trigger bloqueia alteração/exclusão (histórico permanente).
create or replace function public._srai_hist_imutavel()
returns trigger language plpgsql as $$
begin
  raise exception 'Histórico de movimentações é imutável (não pode ser % ).', tg_op;
end $$;
drop trigger if exists trg_srai_hist_imutavel on public.srai_situacao_hist;
create trigger trg_srai_hist_imutavel
  before update or delete on public.srai_situacao_hist
  for each row execute function public._srai_hist_imutavel();

-- ── srai_ai_salvar (v2): grava histórico quando a situação muda ──
create or replace function public.srai_ai_salvar(p_token uuid, p_num_ai text, p_dados jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_me record; v_key text; v_notif boolean := false; v_tem_dados boolean; v_ja timestamptz;
  v_sit_old text; v_sit_new text; v_mov_obs text; v_hist boolean := false;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  if not public._srai_pode(v_me.nivel_acesso, v_me.funcao) then
    raise exception 'Sem permissão (seção SRAI).'; end if;
  v_key := nullif(btrim(p_num_ai),'');
  if v_key is null then raise exception 'Nº do auto ausente.'; end if;
  if not exists (select 1 from public.gaia_atos where num_ai = v_key) then
    raise exception 'Auto não encontrado no GAIA.'; end if;

  -- situação ATUAL (antes do upsert) para comparar e montar o histórico
  select situacao into v_sit_old from public.srai_auto_dados where num_ai = v_key;
  v_sit_new := nullif(p_dados->>'situacao','');
  v_mov_obs := nullif(btrim(p_dados->>'mov_obs'),'');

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
    nullif(p_dados->>'data_envio_mp','')::date, v_sit_new,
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

  -- histórico: só quando a situação MUDA (dedup de clique/reenvio) + guarda anti duplo-submit
  if v_sit_new is not null and v_sit_new is distinct from v_sit_old
     and not exists (
       select 1 from public.srai_situacao_hist
        where num_ai = v_key and situacao_nova = v_sit_new
          and alterado_em > now() - interval '5 seconds'
     ) then
    insert into public.srai_situacao_hist
      (num_ai, situacao_anterior, situacao_nova, usuario_matricula, usuario_nome, obs)
    values
      (v_key, v_sit_old, v_sit_new, v_me.matricula,
       coalesce(v_me.nome_guerra, v_me.nome_completo), v_mov_obs);
    v_hist := true;
  end if;

  -- carimba a notificação UMA vez (dedupe): só se há dados e ainda não notificou
  select notificado_em into v_ja from public.srai_auto_dados where num_ai = v_key;
  if v_tem_dados and v_ja is null then
    update public.srai_auto_dados set notificado_em = now() where num_ai = v_key;
    v_notif := true;
  end if;

  return jsonb_build_object('ok', true, 'notificado', v_notif, 'historico', v_hist);
end $$;
grant execute on function public.srai_ai_salvar(uuid, text, jsonb) to anon;

-- ── Histórico de movimentações de um auto (mais recente primeiro) ──
create or replace function public.srai_situacao_hist_get(p_token uuid, p_num_ai text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_me record; v_key text; v_rows jsonb;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  v_key := nullif(btrim(p_num_ai),'');
  if v_key is null then return jsonb_build_object('ok', true, 'rows', '[]'::jsonb); end if;

  select coalesce(jsonb_agg(to_jsonb(h) order by h.alterado_em desc), '[]'::jsonb)
    into v_rows
  from (
    select id, num_ai, situacao_anterior, situacao_nova, alterado_em,
           usuario_nome, usuario_matricula, obs
      from public.srai_situacao_hist
     where num_ai = v_key
  ) h;

  return jsonb_build_object('ok', true, 'rows', v_rows);
end $$;
grant execute on function public.srai_situacao_hist_get(uuid, text) to anon;

notify pgrst, 'reload schema';

-- ════════════════════════════════════════════════════════════════════════
-- FIM. Ordem no SQL Editor: depois da 256.
-- ════════════════════════════════════════════════════════════════════════
