/* ══════════════════════════════════════════════════════════════════════
   gdo-subnav.js — fileira de navcards padrão no topo das telas internas do GDO.
   Inclua <script src="gdo-subnav.js"></script> antes de </body>. Injeta a nav
   como primeiro filho de .wrap (ou dentro de #gdo-subnav, se existir) e destaca
   a página atual. Fonte única: editar aqui reflete em todas as telas.
   ══════════════════════════════════════════════════════════════════════ */
(function(){
  'use strict';
  var ITEMS=[
    {f:'gdo.html',              acc:'#b07aa1', ic:'📊', t:'Painel GDO',             d:'Visão geral · indicadores'},
    {f:'gdo-mensal.html', view:'gav', acc:'#c9a84a', ic:'📈', t:'GAV', d:'Indicadores GDO · por mês'},
    {f:'gdo-mensal.html', view:'poe', acc:'#f28e2b', ic:'🎯', t:'POE', d:'Operações · por mês'},
    {f:'gdo-criminal.html',     acc:'#e15759', ic:'📉', t:'Monitoramento Criminal', d:'MV · CVPE · CVPA · IF'},
    {f:'gdo-apreensoes.html',   acc:'#59a14f', ic:'🪖', t:'Apreensões & Prisões',   d:'Prisões · armas · veículos'},
    {f:'gdo-fiscalizacao.html', acc:'#4e79a7', ic:'🧾', t:'Autos & Fiscalização',   d:'Atos · autos · multa (R$)'},
    {f:'gdo-frota.html',        acc:'#76b7b2', ic:'🚙', t:'Frota & Investimento',   d:'Viaturas por Cia · onde investir'}
  ];
  function esc(s){ return String(s==null?'':s).replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;'); }
  var cur=(location.pathname.split('/').pop()||'').toLowerCase().replace(/\.html?$/,'');
  // view atual (?view=gav|poe) — p/ destacar o card certo quando 2 cards apontam
  // pra mesma página (GAV/POE em gdo-mensal). Sem parâmetro = gav (default da tela).
  var curView=(((new URLSearchParams(location.search)).get('view'))||'gav').toLowerCase();
  function card(it){
    var active = it.f.replace(/\.html?$/,'')===cur && (!it.view || it.view===curView);
    var href = it.f + (it.view ? '?view='+it.view : '');
    var inner='<span class="ic">'+it.ic+'</span><span class="nc-tx"><span class="nc-t">'+esc(it.t)
      +'</span><span class="nc-d">'+esc(it.d)+'</span></span><span class="nc-ar">'+(active?'●':'→')+'</span>';
    return active
      ? '<span class="navcard active" style="--acc:'+it.acc+'" aria-current="page">'+inner+'</span>'
      : '<a class="navcard" href="'+href+'" style="--acc:'+it.acc+'">'+inner+'</a>';
  }
  function build(){
    var host=document.getElementById('gdo-subnav');
    if(!host){
      var w=document.querySelector('.wrap'); if(!w) return;
      host=document.createElement('nav'); host.id='gdo-subnav';
      w.insertBefore(host, w.firstChild);
    }
    host.className='gdo-nav';
    host.innerHTML=ITEMS.map(card).join('');
  }
  if(document.readyState==='loading') document.addEventListener('DOMContentLoaded', build); else build();
})();
