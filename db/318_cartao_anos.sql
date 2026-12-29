-- ════════════════════════════════════════════════════════════════════════
--  CARTÃO PROGRAMA — anos distintos para o filtro
--
--  O seletor de ano era gerado no cliente (ano atual ± alguns), então um
--  cartão lançado para um ano fora dessa janela (ex.: 2027 criado em 2026)
--  não aparecia no filtro. Este RPC devolve os anos que realmente existem
--  na tabela; o front monta o seletor a partir deles (sempre incluindo o
--  ano corrente). A visibilidade por linha continua no cartao_listar — aqui
--  só expomos a lista de anos, que não é sensível.
--
--  Depende de: 127 (cartoes_programa). Idempotente.
-- ════════════════════════════════════════════════════════════════════════

create or replace function public.cartao_anos(p_token uuid)
returns setof int
language sql security definer set search_path = public as $$
  select distinct c.ano
  from public.cartoes_programa c
  where c.ano is not null
  order by c.ano desc
$$;

grant execute on function public.cartao_anos(uuid) to anon;
