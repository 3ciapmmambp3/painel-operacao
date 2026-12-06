-- ════════════════════════════════════════════════════════════════════════
-- 244_gaia_credenciais.sql — Credenciais do GAIA (cifradas) p/ o robô gaia-sync
--
-- Cada militar (SRAI / Aux P3 / Admin Geral) cadastra CPF+senha do GAIA. A senha
-- é CIFRADA pela função de borda gaia-sync (chave GAIA_CRED_KEY, só no servidor)
-- e guardada aqui como texto cifrado. A tabela NÃO tem policy de SELECT: nem anon
-- nem authenticated leem; só o service_role (a função) acessa. Ninguém lê a senha.
--
-- gaia_whoami: a função usa p/ validar a sessão de quem chamou e checar se pode
-- (SRAI / Cmt Cia / Admin / Aux P3). Depende de: 04 (_sessao_militar), 232 (_srai_pode).
-- Idempotente. Rodar no SQL Editor.
-- ════════════════════════════════════════════════════════════════════════

create table if not exists public.gaia_credenciais (
  matricula      text primary key,
  cpf            text not null,
  senha_cifrada  text not null,                 -- AES-GCM (iv+ciphertext) base64; chave só no servidor
  atualizado_por text,
  atualizado_em  timestamptz not null default now()
);

alter table public.gaia_credenciais enable row level security;
-- Sem policy de SELECT/INSERT/UPDATE: PostgREST (anon/authenticated) não acessa.
-- Só o service_role (a função gaia-sync) lê/grava — ele ignora RLS.
revoke all on public.gaia_credenciais from anon, authenticated;

-- ── RPC: identifica quem chamou + se tem permissão p/ o robô ──
-- pode = SRAI / Cmt da Cia / Admin Geral (via _srai_pode) OU função de Aux P3.
create or replace function public.gaia_whoami(p_token uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_me record; v_pode boolean;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then return jsonb_build_object('ok', false, 'erro', 'Sessão inválida ou expirada.'); end if;
  v_pode := public._srai_pode(v_me.nivel_acesso, v_me.funcao)
            or (coalesce(v_me.funcao,'') ~* '(^|[^a-z])p3([^a-z]|$)');   -- Aux P3
  return jsonb_build_object('ok', true, 'matricula', v_me.matricula, 'pode', v_pode);
end $$;

grant execute on function public.gaia_whoami(uuid) to anon;

notify pgrst, 'reload schema';
