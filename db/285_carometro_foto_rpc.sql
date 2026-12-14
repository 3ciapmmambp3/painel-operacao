-- ════════════════════════════════════════════════════════════════════════
-- 285_carometro_foto.sql
--   Serve a foto de UM militar (para a aba Efetivo e onde mais precisar),
--   respeitando a MESMA regra de visibilidade do carômetro (inclui o sigilo
--   da P2): se o solicitante não pode ver a foto daquele militar, devolve
--   oculto=true (sem imagem). Carrega sob demanda (não infla o efetivo_listar).
--   Depende de: 284 (imagem na efetivo_fotos), 277/278 (_carometro_ve_cia,
--   _eh_inteligencia, _eh_do_pelotao, _eh_do_grupamento). Idempotente.
-- ════════════════════════════════════════════════════════════════════════

create or replace function public.carometro_foto(p_token uuid, p_matricula text)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_me record; v_mc text; r record;
  v_ve_cia boolean; v_cmt_pel boolean; v_aux_pel boolean; v_ve_intel boolean; v_vis boolean;
begin
  select * into v_me from public._sessao_militar(p_token);
  if v_me.id is null then raise exception 'Sessão expirada. Faça login novamente.'; end if;
  v_mc := lpad(regexp_replace(coalesce(p_matricula,''), '\D', '', 'g'), 7, '0');

  v_cmt_pel  := ( coalesce(v_me.funcao,'') ~* '(cmt|comandante)' and coalesce(v_me.funcao,'') ~* 'pel' );
  v_ve_cia   := public._carometro_ve_cia(v_me.nivel_acesso, v_me.funcao);
  v_aux_pel  := ( lower(coalesce(v_me.nivel_acesso,'')) = 'admin_pelotao' and not v_cmt_pel );
  v_ve_intel := ( lower(coalesce(v_me.nivel_acesso,'')) = 'admin_geral'
               or ( coalesce(v_me.funcao,'') ~* '(cmt|comandante)' and coalesce(v_me.funcao,'') ~* '\ycia\y' )
               or public._eh_inteligencia(v_me.funcao) );

  select m.id, m.funcao, m.grupamento_id, f.drive_id, f.imagem, f.imagem_mime
    into r
    from public.militares m
    left join public.efetivo_fotos f on f.matricula_clean = m.matricula_clean
   where m.matricula_clean = v_mc;
  if r.id is null then return jsonb_build_object('ok', true, 'oculto', false); end if;

  v_vis := (
        ( v_ve_cia or r.id = v_me.id
          or ( v_aux_pel and public._eh_do_pelotao(array[r.grupamento_id], v_me.grupamento_id) )
          or public._eh_do_grupamento(array[r.grupamento_id], v_me.grupamento_id) )
        and ( not public._eh_inteligencia(r.funcao) or v_ve_intel or r.id = v_me.id )
      )
      or ( v_ve_intel and public._eh_inteligencia(r.funcao) )
      or r.id = v_me.id;

  if not v_vis then return jsonb_build_object('ok', true, 'oculto', true); end if;

  return jsonb_build_object('ok', true,
    'drive_id',    r.drive_id,
    'imagem_b64',  case when r.imagem is not null then encode(r.imagem,'base64') end,
    'imagem_mime', r.imagem_mime);
end $$;
grant execute on function public.carometro_foto(uuid, text) to anon;

notify pgrst, 'reload schema';
