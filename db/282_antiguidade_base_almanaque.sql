-- ════════════════════════════════════════════════════════════════════════
-- 282_antiguidade_base_almanaque.sql
--   Define a ANTIGUIDADE do efetivo (campo antiguidade_ordem, 1..N global — o
--   MESMO usado pela aba Efetivo e pelo arrastar) = ORDEM OFICIAL do Almanaque:
--       posto (graduação) → ATIVA antes do QPR/QOR → ORD. ANT. → última
--       promoção → ORD. TUR. → matrícula.
--   (No mesmo posto, a ativa/QPPM é sempre mais antiga que a reserva reconvocada.)
--   Com isso a ordem passa a BATER com o almanaque nas DUAS telas (Carômetro e
--   Efetivo), e o arrastar (carometro_reordenar / efetivo_reordenar) ajusta a
--   partir desta base.
--
--   ATENÇÃO: sobrescreve a ordem manual de antiguidade que estivesse no campo
--   antiguidade_ordem. Rode SOMENTE se quer a ordem oficial do almanaque como
--   base (recomendado, já que o almanaque é a fonte oficial).
--   Quem não consta do almanaque (Cabos/Soldados, sem antiguidade_posto) entra
--   logo após os do mesmo posto que têm ORD. ANT., ordenado por promoção/matrícula.
--   Depende de: 280 (antiguidade_posto/turma). Idempotente. Rodar no SQL Editor.
-- ════════════════════════════════════════════════════════════════════════

with ord as (
  select id,
         row_number() over (
           order by public._posto_rank(posto_graduacao),
                    public._quadro_reserva(situacao_efetivo, posto_graduacao),
                    antiguidade_posto nulls last,
                    ultima_promocao nulls last,
                    antiguidade_turma nulls last,
                    matricula_clean
         )::int as pos
    from public.militares
   where ativo = true and matricula_clean not in ('0000001','0000002','0000003','0000004')
)
update public.militares m
   set antiguidade_ordem = o.pos
  from ord o
 where m.id = o.id;

notify pgrst, 'reload schema';
