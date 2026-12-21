-- ════════════════════════════════════════════════════════════════════════
-- 305_gdo_atualizado_em.sql
-- RPC leve para o painel mostrar a "última atualização" dos dados do GDO
-- (quando a extração BISP foi carregada), independente do filtro de período.
--   atualizado_em = max(gdo_reds.carregado_em) do ano.
-- Usada pelo Painel GDO (gdo.html) e pelo Quadro Mensal (gdo-mensal.html).
-- Idempotente.
-- ════════════════════════════════════════════════════════════════════════

create or replace function public.gdo_atualizado_em(p_token uuid, p_ano int)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_me record; v_ano int; v_upd timestamptz;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;
  v_ano := coalesce(p_ano, extract(year from now())::int);
  select max(carregado_em) into v_upd from gdo_reds where ano::int = v_ano;
  return jsonb_build_object('ok', true, 'ano', v_ano, 'atualizado_em', v_upd);
end $$;

grant execute on function public.gdo_atualizado_em(uuid, int) to anon;
notify pgrst, 'reload schema';
