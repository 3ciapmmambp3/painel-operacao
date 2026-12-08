-- ════════════════════════════════════════════════════════════════════════
-- 253_statement_timeout_por_papel.sql
--   FIX DEFINITIVO do "canceling statement due to statement timeout".
--
--   PORQUÊ a db/251 e a db/252 NÃO resolveram:
--     o `perform set_config('statement_timeout','55000',true)` DENTRO da função
--     NÃO tem efeito sobre a chamada em curso. No PostgreSQL o cronômetro do
--     statement_timeout é armado no INÍCIO do comando (o SELECT que o PostgREST
--     dispara); mudar o valor depois, de dentro da função, não re-arma o
--     cronômetro — continua valendo o limite padrão do Supabase para o papel
--     `anon` (poucos segundos). Por isso a consulta era cortada igual.
--
--   SOLUÇÃO (recomendada pelo próprio Supabase): elevar o statement_timeout
--   NO PAPEL. Passa a valer a partir da próxima requisição (o PostgREST faz
--   SET ROLE a cada chamada). Idempotente.
-- ════════════════════════════════════════════════════════════════════════

alter role anon          set statement_timeout = '55s';
alter role authenticated set statement_timeout = '55s';
-- authenticator é o papel de conexão do PostgREST; cobre casos de borda
alter role authenticator set statement_timeout = '55s';

-- recarrega a configuração do PostgREST (novas requisições já pegam o limite)
notify pgrst, 'reload config';
