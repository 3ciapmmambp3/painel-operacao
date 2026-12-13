-- ════════════════════════════════════════════════════════════════════════
--  283 — Corrige a foto do 3º Sgt PM Alan Miranda Versiani (146.433-8)
-- ────────────────────────────────────────────────────────────────────────
--  A foto estava incorreta: o banco apontava para uma cópia duplicada no
--  Drive (1vj0nB0X…), que foi removida. O arquivo correto/atual na pasta é
--  18ILQv1MV3emPCa9gvoDd_r8sbe-IqTYl.
-- ════════════════════════════════════════════════════════════════════════

update public.efetivo_fotos
   set drive_id       = '18ILQv1MV3emPCa9gvoDd_r8sbe-IqTYl',
       atualizado_em  = now()
 where matricula_clean = '1464338';
