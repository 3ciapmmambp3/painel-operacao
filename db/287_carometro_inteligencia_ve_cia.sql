-- ════════════════════════════════════════════════════════════════════════
-- 287_carometro_inteligencia_ve_cia.sql
--   A Seção de Inteligência (P2) passa a enxergar a COMPANHIA INTEIRA no
--   Carômetro — da mesma forma que o Cmt da Cia e os Cmt de Pelotão.
--   Antes: "Aux P2" já via a Cia (pela regra de Aux P1..P5), mas "Agente de
--   Inteligência" e "Cmt SI" ficavam presos ao grupamento (ADM). Agora
--   qualquer militar da P2 (_eh_inteligencia) vê a Cia toda.
--   Como todo mundo da P2 já tem v_ve_intel = true (db/278/284), continua
--   vendo também a própria Seção de Inteligência (sigilo mantido para os demais).
--
--   Basta redefinir o helper _carometro_ve_cia; carometro_listar o chama em
--   tempo de execução, então nada mais precisa mudar.
--   Depende de: 277 (_carometro_ve_cia), 278 (_eh_inteligencia).
--   Idempotente. Rodar no SQL Editor.
-- ════════════════════════════════════════════════════════════════════════

-- ── Quem vê a Companhia inteira (visão do carômetro) ──────────────────────
create or replace function public._carometro_ve_cia(p_nivel text, p_funcao text)
returns boolean language sql immutable as $$
  select public._srai_pode(p_nivel, p_funcao)                          -- Admin / SRAI / Cmt Cia
      or ( coalesce(p_funcao,'') ~* '(cmt|comandante)' and coalesce(p_funcao,'') ~* 'pel' )  -- Cmt de Pelotão
      or ( coalesce(p_funcao,'') ~* 'aux' and coalesce(p_funcao,'') ~* 'p\s*[1-5]' )          -- Aux P1..P5
      or public._eh_inteligencia(p_funcao);                                                   -- Seção de Inteligência (P2)
$$;
grant execute on function public._carometro_ve_cia(text, text) to anon;

notify pgrst, 'reload schema';
