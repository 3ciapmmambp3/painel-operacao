-- ════════════════════════════════════════════════════════════════════════
-- 239_emergencia_painel_first.sql
--
-- Emergência Ambiental PAINEL-FIRST para as linhas editadas/lançadas pelo
-- painel: o sync da planilha (emergencia_sync) deixa de SOBRESCREVER as linhas
-- marcadas fonte_painel=true. Assim a edição feita no painel persiste.
--
-- Também adiciona:
--   • data_recebimento — a data que calcula o vencimento (vence = +4 dias);
--   • data_ocorrencia  — data do acidente (informativa).
--
-- O painel grava essas colunas direto (RLS já permite update anon) e marca
-- fonte_painel=true. Depende de: 155_emergencia_demandas.sql. Idempotente.
-- ════════════════════════════════════════════════════════════════════════

alter table public.emergencia_demandas add column if not exists data_recebimento date;
alter table public.emergencia_demandas add column if not exists data_ocorrencia   date;
alter table public.emergencia_demandas add column if not exists fonte_painel boolean not null default false;

-- backfill: data_recebimento = data_gerada quando ainda não houver (base do prazo).
update public.emergencia_demandas set data_recebimento = data_gerada
 where data_recebimento is null and data_gerada is not null;


-- ── emergencia_sync: igual ao 155, mas NÃO atualiza linhas fonte_painel=true ──
create or replace function public.emergencia_sync(linhas jsonb)
returns table (inseridas int, atualizadas int, total int)
language plpgsql
security definer
set search_path = public
as $$
declare
  r jsonb;
  v_codigo text;
  v_muni   text;
  v_gp     text;
  v_gpc    text;
  v_exists boolean;
  v_ins int := 0;
  v_upd int := 0;
begin
  if linhas is null or jsonb_typeof(linhas) <> 'array' then
    raise exception 'emergencia_sync: esperado um array JSON';
  end if;

  for r in select * from jsonb_array_elements(linhas)
  loop
    v_codigo := nullif(trim(r->>'codigo'), '');
    if v_codigo is null then continue; end if;

    v_muni := upper(trim(coalesce(r->>'municipio','')));
    v_gp := null; v_gpc := null;
    if v_muni <> '' then
      select gp_responsavel, grupamento_completo into v_gp, v_gpc
        from public.vw_municipio_grupamento
        where translate(municipio_upper,'ÁÀÂÃÄÉÈÊËÍÌÎÏÓÒÔÕÖÚÙÛÜÇ','AAAAAEEEEIIIIOOOOOUUUUC')
            = translate(v_muni,       'ÁÀÂÃÄÉÈÊËÍÌÎÏÓÒÔÕÖÚÙÛÜÇ','AAAAAEEEEIIIIOOOOOUUUUC')
        limit 1;
    end if;

    select true into v_exists from public.emergencia_demandas where codigo = v_codigo;

    insert into public.emergencia_demandas (
      codigo, tipo_demanda, data_gerada, natureza, municipio, endereco,
      fracao_responsavel, gp_responsavel, grupamento_completo,
      data_envio, data_vencimento, status_prazo,
      data_atendimento, numero_gaia, numero_reds, resultado, status_atendimento,
      info_complementares, numero_auto_infracao, equipe, viatura,
      anexos, fonte_aba, raw, synced_at, situacao
    ) values (
      v_codigo,
      nullif(r->>'tipo_demanda',''),
      nullif(r->>'data_gerada','')::date,
      nullif(r->>'natureza',''),
      nullif(r->>'municipio',''),
      nullif(r->>'endereco',''),
      nullif(r->>'fracao_responsavel',''),
      v_gp, coalesce(v_gpc, nullif(r->>'fracao_responsavel','')),
      nullif(r->>'data_envio','')::date,
      nullif(r->>'data_vencimento','')::date,
      nullif(r->>'status_prazo',''),
      nullif(r->>'data_atendimento','')::date,
      nullif(r->>'numero_gaia',''),
      nullif(r->>'numero_reds',''),
      nullif(r->>'resultado',''),
      nullif(r->>'status_atendimento',''),
      nullif(r->>'info_complementares',''),
      nullif(r->>'numero_auto_infracao',''),
      nullif(r->>'equipe',''),
      nullif(r->>'viatura',''),
      coalesce(r->'anexos','[]'::jsonb),
      nullif(r->>'fonte_aba',''),
      coalesce(r->'raw','{}'::jsonb),
      now(),
      case when nullif(r->>'data_atendimento','') is not null then 'RESPONDIDA' else 'PENDENTE' end
    )
    on conflict (codigo) do update set
      tipo_demanda = coalesce(excluded.tipo_demanda, public.emergencia_demandas.tipo_demanda),
      data_gerada  = coalesce(excluded.data_gerada,  public.emergencia_demandas.data_gerada),
      natureza     = coalesce(excluded.natureza,     public.emergencia_demandas.natureza),
      municipio    = coalesce(excluded.municipio,    public.emergencia_demandas.municipio),
      endereco     = coalesce(excluded.endereco,     public.emergencia_demandas.endereco),
      fracao_responsavel  = coalesce(excluded.fracao_responsavel,  public.emergencia_demandas.fracao_responsavel),
      gp_responsavel      = coalesce(excluded.gp_responsavel,      public.emergencia_demandas.gp_responsavel),
      grupamento_completo = coalesce(excluded.grupamento_completo, public.emergencia_demandas.grupamento_completo),
      data_envio      = coalesce(excluded.data_envio,      public.emergencia_demandas.data_envio),
      data_vencimento = coalesce(excluded.data_vencimento, public.emergencia_demandas.data_vencimento),
      status_prazo    = coalesce(excluded.status_prazo,    public.emergencia_demandas.status_prazo),
      data_atendimento   = coalesce(public.emergencia_demandas.data_atendimento,   excluded.data_atendimento),
      numero_gaia        = coalesce(public.emergencia_demandas.numero_gaia,        excluded.numero_gaia),
      numero_reds        = coalesce(public.emergencia_demandas.numero_reds,        excluded.numero_reds),
      resultado          = coalesce(public.emergencia_demandas.resultado,          excluded.resultado),
      status_atendimento = coalesce(public.emergencia_demandas.status_atendimento, excluded.status_atendimento),
      info_complementares = coalesce(excluded.info_complementares, public.emergencia_demandas.info_complementares),
      numero_auto_infracao = coalesce(public.emergencia_demandas.numero_auto_infracao, excluded.numero_auto_infracao),
      equipe  = coalesce(public.emergencia_demandas.equipe,  excluded.equipe),
      viatura = coalesce(public.emergencia_demandas.viatura, excluded.viatura),
      anexos = case when jsonb_array_length(coalesce(excluded.anexos,'[]'::jsonb)) > 0
                    then excluded.anexos else public.emergencia_demandas.anexos end,
      fonte_aba = coalesce(excluded.fonte_aba, public.emergencia_demandas.fonte_aba),
      raw       = excluded.raw,
      synced_at = now(),
      situacao = case
        when coalesce(public.emergencia_demandas.data_atendimento, excluded.data_atendimento) is not null
             and public.emergencia_demandas.situacao in ('PENDENTE','EM ANDAMENTO')
          then 'RESPONDIDA'
        else public.emergencia_demandas.situacao
      end
    where coalesce(public.emergencia_demandas.fonte_painel, false) = false;   -- PAINEL-FIRST: não sobrescreve

    if coalesce(v_exists,false) then v_upd := v_upd + 1; else v_ins := v_ins + 1; end if;
    v_exists := null;
  end loop;

  return query select v_ins, v_upd, (v_ins + v_upd);
end;
$$;

grant execute on function public.emergencia_sync(jsonb) to anon;

-- ════════════════════════════════════════════════════════════════════════
-- FIM. Rodar no SQL Editor (depois do 155). O painel grava data_recebimento/
-- data_ocorrencia e fonte_painel=true via PATCH; o sync passa a respeitar.
-- ════════════════════════════════════════════════════════════════════════
