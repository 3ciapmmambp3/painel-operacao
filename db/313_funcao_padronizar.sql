-- ══════════════════════════════════════════════════════════════════════
--  313_funcao_padronizar.sql
--
--  Pedido (2026-12-28): padronizar a FUNÇÃO em Efetivo e Usuários (mesma
--  tabela public.militares) para um nome único por papel. Variações gravadas
--  ao longo do tempo ("Cmt Grupamento", "Comandante de Pelotão", CAIXA ALTA,
--  Título…) passam a gravar a mesma sigla-chave que o formulário já salva
--  (ex.: "CMT GP"). A EXIBIÇÃO vira Título no front (funcRotulo/auth.js).
--
--  Também consolida as duas funções da Seção de Inteligência da nossa Cia:
--  "CMT SI" e "AGENTE DE INTELIGENCIA" (acesso = Aux P2, já garantido por
--  db/217 _efetivo_pode e db/278 _eh_inteligencia — nada muda no acesso).
--
--  Mapeamento (mesma precedência do funcKey no auth.js e das checagens do banco):
--    agente + intelig                       -> AGENTE DE INTELIGENCIA
--    (cmt|cmd|comandante) + (si|intelig)    -> CMT SI
--    (cmt|cmd|comandante) + (cia|companhia) -> CMT CIA
--    (cmt|cmd|comandante) + (pel|pelot)     -> CMT PEL
--    (cmt|cmd|comandante) + (gp|grup)       -> CMT GP
--    (aux|auxiliar) + p<1..5>               -> AUX P1..P5
--    srai / aspm / operacional              -> idem (em caixa alta)
--  Quem não casa nenhum padrão fica INTACTO.
--
--  SOMENTE normaliza quem está divergente (m.funcao IS DISTINCT FROM canônico).
--  Idempotente: rodar de novo não muda mais nada. Banco COMPARTILHADO e AO VIVO.
-- ══════════════════════════════════════════════════════════════════════

-- (Opcional) Pré-visualize o que será alterado ANTES de rodar o UPDATE:
--   select funcao as antes, count(*)
--   from public.militares
--   where funcao is not null and funcao <> ''
--   group by funcao order by 1;

update public.militares m
set funcao = c.canon
from (
  select id,
    case
      when funcao ~* 'agente' and funcao ~* 'intelig'                                  then 'AGENTE DE INTELIGENCIA'
      when funcao ~* '\y(cmt|cmd|comandante)\y' and (funcao ~* '\ysi\y' or funcao ~* 'intelig')          then 'CMT SI'
      when funcao ~* '\y(cmt|cmd|comandante)\y' and (funcao ~* '\ycia\y' or funcao ~* 'companhia')       then 'CMT CIA'
      when funcao ~* '\y(cmt|cmd|comandante)\y' and (funcao ~* '\ypel\y' or funcao ~* 'pelot')           then 'CMT PEL'
      when funcao ~* '\y(cmt|cmd|comandante)\y' and (funcao ~* '\ygp\y'  or funcao ~* 'grup')            then 'CMT GP'
      when (funcao ~* '\yaux\y' or funcao ~* 'auxiliar') and funcao ~* '\yp\s*1\y'     then 'AUX P1'
      when (funcao ~* '\yaux\y' or funcao ~* 'auxiliar') and funcao ~* '\yp\s*2\y'     then 'AUX P2'
      when (funcao ~* '\yaux\y' or funcao ~* 'auxiliar') and funcao ~* '\yp\s*3\y'     then 'AUX P3'
      when (funcao ~* '\yaux\y' or funcao ~* 'auxiliar') and funcao ~* '\yp\s*4\y'     then 'AUX P4'
      when (funcao ~* '\yaux\y' or funcao ~* 'auxiliar') and funcao ~* '\yp\s*5\y'     then 'AUX P5'
      when funcao ~* '\ysrai\y'                                                        then 'SRAI'
      when funcao ~* '\yaspm\y'                                                        then 'ASPM'
      when funcao ~* '\yoperacional\y'                                                 then 'OPERACIONAL'
      else null
    end as canon
  from public.militares
  where funcao is not null and funcao <> ''
) c
where m.id = c.id
  and c.canon is not null
  and m.funcao is distinct from c.canon;

-- Confira o resultado:
--   select funcao, count(*) from public.militares
--   where funcao is not null and funcao <> '' group by funcao order by 1;

-- ══════════════════════════════════════════════════════════════════════
-- FIM. Rodar no SQL Editor do Supabase.
-- ══════════════════════════════════════════════════════════════════════
