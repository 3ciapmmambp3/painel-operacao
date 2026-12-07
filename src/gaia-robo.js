/* ══════════════════════════════════════════════════════════════════════
   Robô GAIA → Painel — 3ª Cia PM MAmb  (BOOKMARKLET)
   ----------------------------------------------------------------------
   RODA NA PÁGINA DO GAIA (ecosistemas.meioambiente.mg.gov.br), via bookmarklet,
   na SUA sessão já logada. Fluxo:

     1) lê o token da sua sessão (localStorage.access_token) — nada é guardado;
     2) lista os relatórios gerados e pega o último CONCLUÍDO do tipo UNIFICADO
        (o mesmo relatório unificado .xlsx que o painel já importa);
     3) baixa o arquivo pronto (…/relatorio/{ticket}/download);
     4) abre a aba do painel (gaia-fiscalizacao.html) e ENTREGA os bytes do xlsx
        por postMessage — o painel (que tem a sessão + o efetivo) casa os
        militares da 3ª Cia e grava via gaia_importar.

   Segurança: o token NUNCA sai do domínio do GAIA (só é usado aqui, para as
   chamadas do próprio GAIA). O painel só aceita mensagem vinda da origem do
   GAIA. Nenhuma credencial é guardada ou trafega para o painel.

   IMPORTANTE: você precisa, ANTES, gerar no GAIA o "Relatório Unificado"
   escopado na 3ª Cia (Unidade responsável agrupada - PMMG) e esperar ficar
   "Concluído". O robô NÃO gera o relatório — ele pega o que já está pronto.

   Este arquivo é a versão LEGÍVEL (fonte). O atalho (javascript:…) que o
   usuário instala está embutido em gaia-fiscalizacao.html (constante BOOKMARKLET)
   e deve ser mantido em sincronia com este código.
   ══════════════════════════════════════════════════════════════════════ */
(function(){
  'use strict';
  var GAIA   = 'https://ecosistemas.meioambiente.mg.gov.br';
  // A origem do painel é injetada por gaia-fiscalizacao.html (montarBookmarklet):
  // o placeholder abaixo é trocado por location.origin na hora de montar o atalho,
  // então o atalho instalado pelo preview aponta pro preview, e o de produção pra produção.
  var PAINEL = '__PAINEL_ORIGIN__';
  var API    = GAIA + '/fisc/atofiscalizacao/relatorio/';

  if (location.host.indexOf('ecosistemas.meioambiente.mg.gov.br') < 0){
    alert('Abra o portal GAIA (Ecossistemas) e clique no 🔄 GAIA → Painel por lá.');
    return;
  }
  if (window.__gaiaRobo){ alert('A atualização do GAIA já está em andamento. Aguarde terminar.'); return; }
  window.__gaiaRobo = true;

  var tok = null, amb = null;
  try { tok = localStorage.getItem('access_token'); amb = localStorage.getItem('Ambiente'); } catch(e){}
  if (!tok){ alert('Não encontrei sua sessão do GAIA. Faça login no portal e tente de novo.'); window.__gaiaRobo = false; return; }

  function H(json){ var h = { Authorization: 'Bearer ' + tok }; if (amb) h['Ambiente'] = amb; if (json) h['Accept'] = 'application/json'; return h; }

  // ── Overlay de progresso ──────────────────────────────────────────────
  var box = document.createElement('div');
  box.style.cssText = 'position:fixed;top:16px;right:16px;z-index:2147483647;width:340px;max-width:92vw;background:#13241b;color:#eaf1ec;border:1px solid #2f5e45;border-radius:12px;box-shadow:0 18px 50px rgba(0,0,0,.5);font:13px/1.5 Arial,Helvetica,sans-serif;overflow:hidden';
  box.innerHTML = '<div style="background:#1f6b45;padding:10px 14px;font-weight:800">🔄 GAIA → Painel'
    + '<button id="gx" style="float:right;background:transparent;border:0;color:#fff;font-size:18px;line-height:1;cursor:pointer">✕</button></div>'
    + '<div style="padding:14px"><div id="gm">Procurando o relatório concluído…</div></div>';
  document.body.appendChild(box);
  var gm = box.querySelector('#gm');
  box.querySelector('#gx').onclick = function(){ box.remove(); window.__gaiaRobo = false; };
  function msg(t){ gm.innerHTML = t; }
  function fim(){ window.__gaiaRobo = false; }

  // ── 1) acha o relatório UNIFICADO concluído ───────────────────────────
  fetch(API + 'gerados?page=0&size=20', { headers: H(true) })
    .then(function(r){ if(!r.ok) throw new Error('HTTP ' + r.status); return r.json(); })
    .then(function(j){
      var lista = (j && j.content) || [];
      var conc  = lista.filter(function(x){ return String(x.status).toUpperCase() === 'CONCLUIDO'; });
      var uni   = conc.filter(function(x){ return String(x.tipo).toUpperCase() === 'UNIFICADO'; });
      var alvo  = uni[0];   // já vêm por data desc
      if (!conc.length){ msg('❌ Nenhum relatório <b>Concluído</b> no GAIA.<br><br>Gere o <b>Relatório Unificado</b> da 3ª Cia e espere ficar Concluído; depois clique aqui de novo.'); return fim(); }
      if (!alvo){ msg('⚠️ Há relatório concluído, mas não do tipo <b>Unificado</b>.<br>Gere o <b>Relatório Unificado</b> (é o formato que o painel lê) e tente de novo.'); return fim(); }

      // ── 2) baixa o xlsx pronto ──
      msg('Baixando o relatório pronto do GAIA…');
      return fetch(API + alvo.ticket + '/download', { headers: H(false) })
        .then(function(r){ if(!r.ok) throw new Error('download HTTP ' + r.status); return r.arrayBuffer(); })
        .then(function(buf){ entregarAoPainel(buf); });
    })
    .catch(function(e){ msg('❌ Erro: ' + (e && e.message ? e.message : e) + '<br>Confira se você está logado no GAIA e tente de novo.'); fim(); });

  // ── 3) abre o painel e entrega os bytes por postMessage ───────────────
  function entregarAoPainel(buf){
    msg('Abrindo o painel e enviando (' + Math.round(buf.byteLength/1024) + ' KB)…');
    var w = window.open(PAINEL + '/gaia-fiscalizacao.html#robo', 'painelGaiaRobo');
    if (!w){ msg('⚠️ O navegador bloqueou a aba do painel. Permita pop-ups para o GAIA e clique de novo.'); return fim(); }

    var enviado = false, tentativas = 0;
    function enviar(){ if (enviado) return; enviado = true; w.postMessage({ tipo:'gaia-robo-xlsx', buf: buf }, PAINEL); msg('✅ Enviado! Acompanhe a importação na aba do painel.'); }

    window.addEventListener('message', function(ev){
      if (ev.origin !== PAINEL) return;
      var d = ev.data || {};
      if (d.tipo === 'painel-robo-ready') enviar();
      else if (d.tipo === 'painel-robo-done'){ var r = d.res || {}; msg('✅ <b>Importado!</b> ' + (r.ins||0) + ' novos, ' + (r.upd||0) + ' atualizados (' + (r.encontrados||0) + ' da 3ª Cia; ' + (r.semMil||0) + ' fora da Cia).'); fim(); }
      else if (d.tipo === 'painel-robo-erro'){ msg('❌ Painel: ' + (d.erro || 'erro na importação')); fim(); }
    });

    // ping ativo até o painel responder (cobre corrida de carregamento)
    var iv = setInterval(function(){
      tentativas++;
      try { w.postMessage({ tipo:'gaia-robo-ping' }, PAINEL); } catch(e){}
      if (enviado || tentativas > 40){ clearInterval(iv); if (!enviado){ msg('⚠️ Não consegui falar com o painel. Confirme que você está <b>logado</b> no painel (abra painel.bpmmamb.com.br, faça login) e clique de novo.'); fim(); } }
    }, 1500);
  }
})();
