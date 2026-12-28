-- =====================================================================
--  DOCUMENTOS — Repositório para consulta da tropa (Memorando, OS,
--  Informativo, Legislação, Orientação, etc.) — 3ª Cia PM MAmb.
--  Os BYTES do arquivo ficam no Google Drive (via Apps Script
--  CARTAO_DRIVE_URL, subpasta 'documentos'); aqui só os metadados.
--  Leitura: todo militar logado. Escrita: Admin + chefias (Cmt / Aux P).
--  Depende de 04_sessoes_e_militares_seguranca.sql (_sessao_militar).
--  Idempotente.
-- =====================================================================

create table if not exists public.documentos (
  id            uuid primary key default gen_random_uuid(),
  nome          text not null,                 -- Nome do documento
  tipo          text not null,                 -- Memorando / Informativo / Legislação / ...
  origem        text,                          -- Quem fez: CPE / BPM MAmb / DOP / CGA / ...
  numero        text,                          -- nº do documento (opcional)
  data_doc      date,                          -- data do documento (opcional)
  observacao    text,
  nome_arquivo  text,
  drive_id      text,                          -- id do arquivo no Drive
  link          text not null,                 -- link do Drive (compartilhável)
  tamanho       bigint,
  criado_por_matricula text,
  criado_por_nome       text,
  criado_em     timestamptz not null default now()
);
create index if not exists idx_documentos_criado_em on public.documentos(criado_em desc);
create index if not exists idx_documentos_tipo       on public.documentos(tipo);

-- Quem pode publicar/excluir: Admin (qualquer nível) ou chefia
-- (função Cmt* — Cia/Pel/GP/SI — ou Aux P1–P5).
create or replace function public._pode_gerenciar_documentos(p_nivel text, p_funcao text)
returns boolean language sql immutable as $$
  select coalesce(p_nivel,'') in ('admin_geral','admin','admin_pelotao','admin_gp')
    or lower(coalesce(p_funcao,'')) like 'cmt%'
    or lower(coalesce(p_funcao,'')) like 'aux p%';
$$;

-- Listar: qualquer militar logado (todos veem tudo).
create or replace function public.documentos_listar(p_token uuid)
returns setof public.documentos
language plpgsql security definer set search_path = public as $$
begin
  if (select id from public._sessao_militar(p_token)) is null then
    raise exception 'Sessão expirada. Faça login novamente.';
  end if;
  return query select * from public.documentos order by criado_em desc;
end;
$$;

-- Registrar: só Admin/chefias; resolve quem publicou pelo token.
create or replace function public.documentos_registrar(p_token uuid, p_dados jsonb)
returns public.documentos
language plpgsql security definer set search_path = public as $$
declare v_me record; v_row public.documentos;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão expirada. Faça login novamente.'; end if;
  if not public._pode_gerenciar_documentos(v_me.nivel_acesso, v_me.funcao) then
    raise exception 'Publicação de documentos restrita a Admin e chefias (Cmt / Aux P1–P5).';
  end if;

  insert into public.documentos
    (nome, tipo, origem, numero, data_doc, observacao, nome_arquivo, drive_id, link, tamanho,
     criado_por_matricula, criado_por_nome)
  values (
    nullif(p_dados->>'nome',''), nullif(p_dados->>'tipo',''), nullif(p_dados->>'origem',''),
    nullif(p_dados->>'numero',''), nullif(p_dados->>'data_doc','')::date, nullif(p_dados->>'observacao',''),
    nullif(p_dados->>'nome_arquivo',''), nullif(p_dados->>'drive_id',''), nullif(p_dados->>'link',''),
    nullif(p_dados->>'tamanho','')::bigint, v_me.matricula, v_me.nome_completo
  ) returning * into v_row;

  return v_row;
end;
$$;

-- Excluir: só Admin/chefias.
create or replace function public.documentos_excluir(p_token uuid, p_id uuid)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_me record;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão expirada. Faça login novamente.'; end if;
  if not public._pode_gerenciar_documentos(v_me.nivel_acesso, v_me.funcao) then
    raise exception 'Exclusão de documentos restrita a Admin e chefias.';
  end if;
  delete from public.documentos where id = p_id;
  return jsonb_build_object('ok', true);
end;
$$;

-- Segurança: leitura liberada (igual às demais); escrita só pelas funções.
alter table public.documentos enable row level security;
drop policy if exists documentos_select_anon on public.documentos;
create policy documentos_select_anon on public.documentos for select to anon using (true);

grant execute on function public.documentos_listar(uuid)        to anon;
grant execute on function public.documentos_registrar(uuid, jsonb) to anon;
grant execute on function public.documentos_excluir(uuid, uuid)   to anon;

notify pgrst, 'reload schema';
