-- ════════════════════════════════════════════════════════════════════════
-- 250_gaia_listar_jsonb_sem_limite.sql
--   gaia_listar e gaia_fisc_listar devolviam SETOF → o PostgREST corta em 1000
--   linhas (db-max-rows). Passam a devolver um ARRAY JSON (um único valor), que
--   não é cortado — os dashboards voltam a mostrar todos os atos.
--   O front já lê como array (Array.isArray(j)?j:[]), então não muda nada lá.
-- Idempotente. Depende de 242/247 (gaia_atos), 246 (gaia_fiscalizacoes).
-- ════════════════════════════════════════════════════════════════════════

-- (mudança de tipo de retorno exige DROP antes do CREATE)
drop function if exists public.gaia_listar(uuid);
create or replace function public.gaia_listar(p_token uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_me record;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  return coalesce((
    select jsonb_agg(to_jsonb(g) order by g.data_abertura desc nulls last, g.num_ai desc)
      from public.gaia_atos g), '[]'::jsonb);
end $$;
grant execute on function public.gaia_listar(uuid) to anon;

drop function if exists public.gaia_fisc_listar(uuid);
create or replace function public.gaia_fisc_listar(p_token uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_me record;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  return coalesce((
    select jsonb_agg(to_jsonb(f) order by f.data_abertura desc nulls last, f.num_ato_fisc desc)
      from public.gaia_fiscalizacoes f), '[]'::jsonb);
end $$;
grant execute on function public.gaia_fisc_listar(uuid) to anon;

notify pgrst, 'reload schema';
