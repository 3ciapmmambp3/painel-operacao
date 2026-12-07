-- ════════════════════════════════════════════════════════════════════════
-- 245_srai_listar_escopo_militar.sql — SRAI: militar vê os próprios autos (leitura)
--
-- Antes: srai_listar era só da gestão (_srai_pode). Agora QUALQUER militar pode
-- LISTAR, mas:
--   • gestor (SRAI / Cmt Cia / Admin) → vê todos os autos da Cia (como antes);
--   • demais → vê só os AUTOS DELE ou DA EQUIPE, pela EQUIPE CADASTRADA NO GAIA
--     (Servidores do auto), não pelo relatório de serviço.
-- Cruza srai_autos.numero_auto ↔ gaia_atos.num_ai (por dígitos) e checa:
--   eh_minha  = minha matrícula está em gaia_atos.militares;
--   eh_equipe = meu grupamento (nº do GP) aparece em gaia_atos.grupamentos.
-- Cada linha vem com eh_minha / eh_equipe (p/ os chips no cliente); o retorno traz
-- gestor=true/false. Edição continua travada no banco (srai_salvar exige _srai_pode).
--
-- CORREÇÃO: tudo num único SELECT (a CTE não é visível entre comandos separados).
-- Depende de: 232/234/235 (srai_autos/srai_listar), 242 (gaia_atos). Idempotente.
-- ════════════════════════════════════════════════════════════════════════

create or replace function public.srai_listar(p_token uuid, p_filtros jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_me     record;
  v_rows   jsonb;
  v_tot    int := 0; v_conc int := 0; v_pend int := 0;
  v_status text := nullif(p_filtros->>'status','');
  v_grup   text := nullif(p_filtros->>'grupamento','');
  v_ano    int  := nullif(p_filtros->>'ano','')::int;
  v_mes    int  := nullif(p_filtros->>'mes','')::int;
  v_busca  text := nullif(btrim(p_filtros->>'busca'),'');
  v_gestor boolean;
  v_mat    text;
  v_meu_gp int;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão inválida ou expirada.'; end if;

  v_gestor := public._srai_pode(v_me.nivel_acesso, v_me.funcao);
  v_mat    := nullif(btrim(coalesce(v_me.matricula,'')),'');
  v_meu_gp := (regexp_match(coalesce(v_me.grupamento_id,''), '(\d+)\D*GP', 'i'))[1]::int;

  with base as (
    select s.id, s.relatorio_id, s.categoria, s.numero_auto, s.data_auto,
           s.numero_reds, s.numero_ato, s.grupamento, s.data_relatorio,
           s.comandante, s.motorista, s.patrulheiros, s.equipe,
           s.tipo_cientificacao, s.bens_apreendidos, s.bens_descricao, s.penalidade_advertencia,
           s.situacao,
           s.codigo_postagem, s.data_postagem, s.data_cientificacao, s.data_envio_mp, s.obs,
           s.anexo_link, s.anexo_nome, s.origem, s.nr_pm, s.origem_militar,
           s.preenchido_por_nome, s.preenchido_em, s.notificado_em,
           case when s.data_postagem is not null and s.data_cientificacao is not null
                then 'concluido' else 'pendente' end as status,
           ( v_mat is not null and exists (
               select 1 from public.gaia_atos g
                where nullif(regexp_replace(coalesce(s.numero_auto,''), '\D', '', 'g'),'')
                    = nullif(regexp_replace(coalesce(g.num_ai,''),     '\D', '', 'g'),'')
                  and g.militares @> jsonb_build_array(jsonb_build_object('matricula', v_mat)) ) ) as eh_minha,
           ( v_meu_gp is not null and exists (
               select 1 from public.gaia_atos g
               cross join lateral unnest(g.grupamentos) gg
                where nullif(regexp_replace(coalesce(s.numero_auto,''), '\D', '', 'g'),'')
                    = nullif(regexp_replace(coalesce(g.num_ai,''),     '\D', '', 'g'),'')
                  and (regexp_match(gg, '(\d+)\D*GP', 'i'))[1]::int = v_meu_gp ) ) as eh_equipe
      from public.srai_autos s
     where (v_grup  is null or s.grupamento ilike '%'||v_grup||'%')
       and (v_ano   is null or extract(year  from s.data_relatorio) = v_ano)
       and (v_mes   is null or extract(month from s.data_relatorio) = v_mes)
       and (v_busca is null or s.numero_auto ilike '%'||v_busca||'%'
            or coalesce(s.numero_reds,'') ilike '%'||v_busca||'%'
            or coalesce(s.numero_ato,'')  ilike '%'||v_busca||'%')
  ),
  vis as ( select * from base where v_gestor or eh_minha or eh_equipe )
  select
    coalesce(jsonb_agg(to_jsonb(t) order by t.data_relatorio desc nulls last, t.numero_auto)
             filter (where v_status is null or t.status = v_status), '[]'::jsonb),
    count(*)::int,
    (count(*) filter (where t.status =  'concluido'))::int,
    (count(*) filter (where t.status <> 'concluido'))::int
  into v_rows, v_tot, v_conc, v_pend
  from vis t;

  return jsonb_build_object('ok', true, 'gestor', v_gestor, 'rows', v_rows,
    'kpis', jsonb_build_object('total', v_tot, 'concluidos', v_conc, 'pendentes', v_pend));
end $$;

grant execute on function public.srai_listar(uuid, jsonb) to anon;

notify pgrst, 'reload schema';
