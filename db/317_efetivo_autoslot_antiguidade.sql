-- ══════════════════════════════════════════════════════════════════════
--  EFETIVO — encaixe automático na baliza ao cadastrar (antiguidade)
--
--  PROBLEMA: militar cadastrado na mão ficava com antiguidade_ordem NULL.
--    • efetivo_listar faz coalesce(antiguidade_ordem,999999) → o novo ia pro
--      FIM da baliza (um 1º Ten caía ABAIXO de uma ASPM/Sd — _posto_rank 5 vs 99).
--    • a coluna # mostra `antiguidade_ordem ?? (i+1)`: quem tem ordem nula
--      exibe a POSIÇÃO (i+1), duplicando um número já gravado (ex.: dois #195).
--    • a sequência não re-densificava (não saía o 196).
--
--  SOLUÇÃO: ao criar, encaixa o militar pelo POSTO (_posto_rank → desempate por
--    última promoção) e renumera a baliza ATIVA inteira densa 1..N — sem furos,
--    sem duplicados. É o comportamento correto de antiguidade: um Ten novo
--    empurra os de baixo +1. Também corrige o estado atual (quem estiver com
--    ordem NULL é encaixado pelo posto nesta migração).
--
--  Depende de: 102 (militares/efetivo_listar/efetivo_pode), 106 (_posto_rank),
--    173 (efetivo_criar). Idempotente. Rodar depois do 316.
-- ══════════════════════════════════════════════════════════════════════

-- ─── 1) Renumera a baliza ATIVA 1..N, encaixando ordens NULL pelo posto ──
--  • Linhas com antiguidade_ordem preenchida mantêm a ordem RELATIVA entre si.
--  • Linhas com ordem NULL são encaixadas pela antiguidade canônica do posto
--    (quantos militares COM ordem ficam à frente dela) e entram na baliza.
create or replace function public._efetivo_renumerar_baliza()
returns void
language plpgsql security definer set search_path = public as $$
begin
  with base as (
    select m.id, m.antiguidade_ordem, m.ultima_promocao, m.matricula_clean,
           public._posto_rank(m.posto_graduacao) as rk
      from public.militares m
     where m.ativo = true
       and m.matricula_clean not in ('0000001','0000002','0000003','0000004')
  ),
  slotted as (
    select b.id,
           case
             when b.antiguidade_ordem is not null then b.antiguidade_ordem::numeric
             else (
               select count(*) from base x
                where x.antiguidade_ordem is not null
                  and ( x.rk < b.rk
                     or ( x.rk = b.rk
                          and coalesce(x.ultima_promocao,'9999-12-31')
                              < coalesce(b.ultima_promocao,'9999-12-31') ) )
             ) + 0.5
           end as sortkey,
           b.rk, b.ultima_promocao, b.matricula_clean
      from base b
  ),
  ranked as (
    select id,
           row_number() over (
             order by sortkey, rk, ultima_promocao nulls last, matricula_clean
           ) as rn
      from slotted
  )
  update public.militares m
     set antiguidade_ordem = r.rn
    from ranked r
   where r.id = m.id
     and m.antiguidade_ordem is distinct from r.rn;
end;
$$;
grant execute on function public._efetivo_renumerar_baliza() to anon;

-- ─── 2) efetivo_criar: após inserir, encaixa pelo posto e renumera ───────
--  Idêntica à db/173, só acrescenta a chamada ao renumerador no fim. Se o
--  Aux P1 preencher o campo "Ordem", esse valor é honrado como slot pedido
--  (desempate pelo posto); se deixar vazio (caso comum), encaixa pelo posto.
create or replace function public.efetivo_criar(p_token uuid, p_dados jsonb)
returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare v_me record; v_clean text; v_mat text; v_id uuid; v_nome text;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão expirada. Faça login novamente.'; end if;
  if not public._efetivo_pode(v_me.nivel_acesso, v_me.funcao) then
    raise exception 'Inclusão no efetivo restrita ao Aux P1 / Comando.';
  end if;

  v_clean := lpad(regexp_replace(coalesce(p_dados->>'matricula',''), '\D', '', 'g'), 7, '0');
  if v_clean = '0000000' then raise exception 'Informe o Nº PM (7 dígitos).'; end if;
  v_nome := nullif(btrim(p_dados->>'nome_completo'),'');
  if v_nome is null then raise exception 'Informe o nome completo.'; end if;

  select id into v_id from public.militares where matricula_clean = v_clean;
  if v_id is not null then raise exception 'Já existe um militar com esse Nº PM.'; end if;

  v_mat := substr(v_clean,1,3)||'.'||substr(v_clean,4,3)||'-'||substr(v_clean,7,1);
  insert into public.militares (
    matricula, matricula_clean, posto_graduacao, nome_completo, nome_guerra, funcao,
    grupamento_id, nivel_acesso, senha_hash, primeiro_acesso, ativo,
    cod_rpm, nome_rpm, cod_unidade_principal, nome_unidade_principal, cod_unidade,
    nome_unidade, cod_siad, tipo_atividade, cod_municipio,
    ultima_promocao, classificacao_curso, antiguidade_ordem, situacao_efetivo,
    rg, rg_orgao_expedidor, rg_emissao, cpf, titulo_eleitor, cnh_numero, cnh_categoria, cnh_validade,
    data_nascimento, data_ingresso, nome_mae, nome_pai,
    telefone_funcional, telefone_pessoal1, telefone_pessoal2,
    endereco_funcional, endereco_residencial1, endereco_residencial2,
    end_res_logradouro, end_res_numero, end_res_complemento, end_res_bairro, end_res_cidade, end_res_cep,
    email_pessoal, email_funcional, sexo
  ) values (
    v_mat, v_clean, nullif(p_dados->>'posto_graduacao',''), v_nome,
    nullif(p_dados->>'nome_guerra',''), nullif(p_dados->>'funcao',''),
    nullif(p_dados->>'grupamento_id',''), 'operacional', crypt('Mudar@123', gen_salt('bf')), true, true,
    nullif(p_dados->>'cod_rpm',''), nullif(p_dados->>'nome_rpm',''),
    nullif(p_dados->>'cod_unidade_principal',''), nullif(p_dados->>'nome_unidade_principal',''),
    nullif(p_dados->>'cod_unidade',''), nullif(p_dados->>'nome_unidade',''),
    nullif(p_dados->>'cod_siad',''), nullif(p_dados->>'tipo_atividade',''), nullif(p_dados->>'cod_municipio',''),
    nullif(p_dados->>'ultima_promocao','')::date, nullif(p_dados->>'classificacao_curso',''),
    nullif(p_dados->>'antiguidade_ordem','')::int, coalesce(nullif(p_dados->>'situacao_efetivo',''),'ATIVO'),
    nullif(p_dados->>'rg',''), nullif(p_dados->>'rg_orgao_expedidor',''), nullif(p_dados->>'rg_emissao','')::date,
    nullif(p_dados->>'cpf',''), nullif(p_dados->>'titulo_eleitor',''),
    nullif(p_dados->>'cnh_numero',''), nullif(p_dados->>'cnh_categoria',''), nullif(p_dados->>'cnh_validade','')::date,
    nullif(p_dados->>'data_nascimento','')::date, nullif(p_dados->>'data_ingresso','')::date,
    nullif(p_dados->>'nome_mae',''), nullif(p_dados->>'nome_pai',''),
    nullif(p_dados->>'telefone_funcional',''), nullif(p_dados->>'telefone_pessoal1',''), nullif(p_dados->>'telefone_pessoal2',''),
    nullif(p_dados->>'endereco_funcional',''), nullif(p_dados->>'endereco_residencial1',''), nullif(p_dados->>'endereco_residencial2',''),
    nullif(p_dados->>'end_res_logradouro',''), nullif(p_dados->>'end_res_numero',''), nullif(p_dados->>'end_res_complemento',''),
    nullif(p_dados->>'end_res_bairro',''), nullif(p_dados->>'end_res_cidade',''), nullif(p_dados->>'end_res_cep',''),
    nullif(p_dados->>'email_pessoal',''), nullif(p_dados->>'email_funcional',''), nullif(p_dados->>'sexo','')
  ) returning id into v_id;

  -- Encaixa o novo militar na baliza pelo posto e renumera 1..N (sem duplicar #).
  perform public._efetivo_renumerar_baliza();

  return jsonb_build_object('ok', true, 'id', v_id);
end;
$$;
grant execute on function public.efetivo_criar(uuid, jsonb) to anon;

-- ─── 3) Correção do estado ATUAL (encaixa quem está com ordem NULL) ──────
select public._efetivo_renumerar_baliza();

-- ══════════════════════════════════════════════════════════════════════
-- FIM. Reusa _posto_rank (106). Rollback: reinstalar efetivo_criar da db/173
--   e `drop function public._efetivo_renumerar_baliza();` (a baliza já densa
--   permanece — não há perda de dados).
-- ══════════════════════════════════════════════════════════════════════
