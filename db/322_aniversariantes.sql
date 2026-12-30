-- ══════════════════════════════════════════════════════════════════════
--  db/322 — Aniversariantes da Companhia (Meu Dia / Comunicação Org. P5).
--  Usa militares.data_nascimento (já existe, db/107). NÃO devolve o ANO
--  (só dia/mês) — evita expor idade. Todo militar logado pode ver.
--  Rodar depois do db/106 (_posto_rank). Idempotente.
-- ══════════════════════════════════════════════════════════════════════

create or replace function public.aniversariantes_mes(p_token uuid, p_mes int default null)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_me record; v_mes int; v_out jsonb;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão expirada. Faça login novamente.'; end if;
  v_mes := coalesce(p_mes, extract(month from current_date)::int);

  select coalesce(jsonb_agg(to_jsonb(t) order by t.dia, t.rank_posto, t.nome_completo), '[]'::jsonb)
    into v_out
  from (
    select m.id, m.nome_completo, m.nome_guerra, m.posto_graduacao, m.grupamento_id,
           extract(day   from m.data_nascimento)::int as dia,
           extract(month from m.data_nascimento)::int as mes,
           ( extract(month from m.data_nascimento)::int = extract(month from current_date)::int
             and extract(day from m.data_nascimento)::int = extract(day from current_date)::int ) as is_hoje,
           public._posto_rank(m.posto_graduacao) as rank_posto
      from public.militares m
     where m.ativo = true
       and m.data_nascimento is not null
       and extract(month from m.data_nascimento)::int = v_mes
       and m.matricula_clean not in ('0000001','0000002','0000003','0000004')
  ) t;

  return v_out;
end;
$$;

grant execute on function public.aniversariantes_mes(uuid, int) to anon;

notify pgrst, 'reload schema';
