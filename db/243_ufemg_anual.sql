-- ════════════════════════════════════════════════════════════════════════
-- 243_ufemg_anual.sql — Valor da UFEMG por ano (vigência)
--
-- A UFEMG (Unidade Fiscal do Estado de MG) é atualizada todo ano. O valor em
-- UFEMG de um auto NÃO muda; o que muda é a conversão p/ R$, que deve usar a
-- UFEMG DO ANO DO AUTO (vigência). Esta tabela guarda o valor em R$ de cada ano,
-- compartilhado entre todos (quem publicar a UFEMG nova lança uma vez aqui).
--
-- Leitura: qualquer sessão válida. Escrita: mesmo gate do SRAI (_srai_pode):
-- admin_geral, função ~ SRAI ou Cmt da Cia. Depende de: 04 (_sessao_militar),
-- 232 (_srai_pode). Idempotente. Rodar no SQL Editor.
-- ════════════════════════════════════════════════════════════════════════

create table if not exists public.ufemg_anual (
  ano            int primary key,
  valor_rs       numeric not null,              -- valor de 1 UFEMG em R$ naquele ano
  atualizado_por text,
  atualizado_em  timestamptz not null default now()
);

-- Semente: só o ano corrente com o valor que já era o padrão do painel (5,8872).
-- CONFIRA e ajuste pela publicação oficial; adicione os anos anteriores pela tela.
insert into public.ufemg_anual (ano, valor_rs) values (2026, 5.8872)
on conflict (ano) do nothing;

-- ── RPC: listar (qualquer sessão válida) ──
create or replace function public.ufemg_listar(p_token uuid)
returns setof public.ufemg_anual language plpgsql stable security definer set search_path = public as $$
declare v_me record;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  return query select * from public.ufemg_anual order by ano desc;
end $$;

-- ── RPC: salvar/atualizar um ano (gate SRAI) ──
create or replace function public.ufemg_salvar(p_token uuid, p_ano int, p_valor numeric)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_me record;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  if not public._srai_pode(v_me.nivel_acesso, v_me.funcao) then
    raise exception 'Sem permissão (SRAI / Cmt Cia / Admin).'; end if;
  if p_ano is null or p_ano < 2000 or p_ano > 2100 then raise exception 'Ano inválido.'; end if;
  if p_valor is null or p_valor <= 0 then raise exception 'Valor da UFEMG deve ser maior que zero.'; end if;

  insert into public.ufemg_anual (ano, valor_rs, atualizado_por, atualizado_em)
  values (p_ano, p_valor, v_me.matricula, now())
  on conflict (ano) do update set
    valor_rs=excluded.valor_rs, atualizado_por=excluded.atualizado_por, atualizado_em=now();
  return jsonb_build_object('ok', true, 'ano', p_ano, 'valor_rs', p_valor);
end $$;

alter table public.ufemg_anual enable row level security;
drop policy if exists ufemg_sel on public.ufemg_anual;
create policy ufemg_sel on public.ufemg_anual for select using (true);

grant execute on function public.ufemg_listar(uuid) to anon;
grant execute on function public.ufemg_salvar(uuid, int, numeric) to anon;

notify pgrst, 'reload schema';
