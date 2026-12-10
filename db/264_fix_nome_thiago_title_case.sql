-- ════════════════════════════════════════════════════════════════════════
-- 264_fix_nome_thiago_title_case.sql
--   Corrige a grafia do nome gravado em CAIXA ALTA no cadastro (militares),
--   que faz o chip do topo (auth.js -> militares.nome_completo) aparecer fora
--   do padrão dos demais. Troca "THIAGO JARDIM DE CASTRO" -> "Thiago Jardim de
--   Castro". Idempotente: só atinge a linha cujo nome, ignorando caixa, bate.
--
--   OBS: o painel NÃO força maiúsculo (não há text-transform no chip). O que
--   aparece é exatamente o nome_completo salvo. Depois de rodar, faça logout e
--   login (ou recarregue após novo login) p/ a sessão (sessionStorage) pegar o
--   nome corrigido.
-- ════════════════════════════════════════════════════════════════════════

-- 1) Confere qual linha será afetada (rode e veja antes de atualizar):
select id, matricula, nome_completo
  from public.militares
 where upper(btrim(nome_completo)) = 'THIAGO JARDIM DE CASTRO';

-- 2) Aplica a correção:
update public.militares
   set nome_completo = 'Thiago Jardim de Castro'
 where upper(btrim(nome_completo)) = 'THIAGO JARDIM DE CASTRO';

-- 3) Confirma o resultado:
select id, matricula, nome_completo
  from public.militares
 where upper(btrim(nome_completo)) = 'THIAGO JARDIM DE CASTRO'
    or nome_completo = 'Thiago Jardim de Castro';
