-- =====================================================================
--  DOCUMENTOS — edição dos metadados (sem re-upload obrigatório).
--  Depende de 315_documentos.sql. Idempotente.
--  Troca o arquivo só quando um novo link vem preenchido; senão mantém.
-- =====================================================================

create or replace function public.documentos_atualizar(p_token uuid, p_id uuid, p_dados jsonb)
returns public.documentos
language plpgsql security definer set search_path = public as $$
declare v_me record; v_row public.documentos; v_tem_arquivo boolean;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão expirada. Faça login novamente.'; end if;
  if not public._pode_gerenciar_documentos(v_me.nivel_acesso, v_me.funcao) then
    raise exception 'Edição de documentos restrita a Admin e chefias (Cmt / Aux P1–P5).';
  end if;

  v_tem_arquivo := nullif(p_dados->>'link','') is not null;  -- veio um arquivo novo?

  update public.documentos set
    nome        = coalesce(nullif(p_dados->>'nome',''), nome),
    tipo        = coalesce(nullif(p_dados->>'tipo',''), tipo),
    origem      = nullif(p_dados->>'origem',''),
    numero      = nullif(p_dados->>'numero',''),
    data_doc    = nullif(p_dados->>'data_doc','')::date,
    observacao  = nullif(p_dados->>'observacao',''),
    nome_arquivo = case when v_tem_arquivo then nullif(p_dados->>'nome_arquivo','') else nome_arquivo end,
    drive_id     = case when v_tem_arquivo then nullif(p_dados->>'drive_id','')     else drive_id end,
    link         = case when v_tem_arquivo then p_dados->>'link'                     else link end,
    tamanho      = case when v_tem_arquivo then nullif(p_dados->>'tamanho','')::bigint else tamanho end
  where id = p_id
  returning * into v_row;

  if v_row.id is null then raise exception 'Documento não encontrado.'; end if;
  return v_row;
end;
$$;

grant execute on function public.documentos_atualizar(uuid, uuid, jsonb) to anon;

notify pgrst, 'reload schema';
