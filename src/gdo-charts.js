/* ══════════════════════════════════════════════════════════════════════
   gdo-charts.js — gráficos compartilhados do GDO: donut (pizza por Cia) e
   linha (evolução mensal). Mesma aparência das telas Apreensões/Fiscalização.
   Injeta o CSS uma vez. Uso:
     <script src="gdo-charts.js"></script>
     GDOCharts.donut(el, [{label, value, color}], {fmt});
     GDOCharts.linha(el, [12 valores Jan..Dez], {fmt, meses});
   fmt (opcional) = função de formatação de número; default pt-BR.
   ══════════════════════════════════════════════════════════════════════ */
(function(){
  'use strict';
  var MESES=['Jan','Fev','Mar','Abr','Mai','Jun','Jul','Ago','Set','Out','Nov','Dez'];
  function fmtDefault(n){ var v=Math.round((+n||0)*100)/100; return v.toLocaleString('pt-BR'); }

  function injectCSS(){
    if(document.getElementById('gdo-charts-css')) return;
    var st=document.createElement('style'); st.id='gdo-charts-css';
    st.textContent=
      '.donut-wrap{display:flex;align-items:center;gap:14px;flex-wrap:wrap;}'+
      '.donut{width:148px;height:148px;flex:none;}'+
      '.d-tot{fill:var(--text-white);font-size:20px;font-weight:800;}'+
      '.d-lab{fill:var(--text-hint);font-size:9px;text-transform:uppercase;letter-spacing:.5px;}'+
      '.donut-leg{flex:1 1 auto;min-width:140px;}'+
      '.lg-row{display:flex;align-items:center;gap:7px;font-size:12px;color:var(--text-muted);padding:2px 0;}'+
      '.lg-row b{color:var(--text-white);margin-left:auto;}'+
      '.lg-dot{width:10px;height:10px;border-radius:3px;flex:none;}'+
      '.lg-pc{color:var(--text-hint);width:38px;text-align:right;}'+
      '.lnchart{width:100%;height:auto;}'+
      '.ln-x{fill:var(--text-hint);font-size:9px;}'+
      '.ln-v{fill:var(--text-muted);font-size:9px;font-weight:700;}'+
      '.gdo-2col{display:grid;grid-template-columns:1fr 1fr;gap:16px;align-items:stretch;}'+
      '.gdo-2col>div{display:flex;flex-direction:column;}'+
      '.gdo-2col>div>.card{flex:1 1 auto;}'+
      '@media(max-width:860px){.gdo-2col{grid-template-columns:1fr;}}';
    (document.head||document.documentElement).appendChild(st);
  }

  function donut(el, data, opt){
    if(!el) return; injectCSS();
    var fmt=(opt&&opt.fmt)||fmtDefault;
    data=(data||[]).filter(function(d){ return d && +d.value>0; });
    var tot=data.reduce(function(s,d){ return s+(+d.value); },0);
    if(!tot){ el.innerHTML='<div class="empty">Sem dados no filtro.</div>'; return; }
    var R=52, C=2*Math.PI*R, off=0;
    var segs=data.map(function(d){
      var dash=d.value/tot*C;
      var s='<circle r="'+R+'" cx="70" cy="70" fill="none" stroke="'+d.color+'" stroke-width="22" stroke-dasharray="'+dash+' '+(C-dash)+'" stroke-dashoffset="'+(-off)+'" transform="rotate(-90 70 70)"></circle>';
      off+=dash; return s;
    }).join('');
    var leg=data.slice().sort(function(a,b){ return b.value-a.value; }).map(function(d){
      return '<div class="lg-row"><span class="lg-dot" style="background:'+d.color+'"></span>'+d.label
        +'<b>'+fmt(d.value)+'</b><span class="lg-pc">'+Math.round(d.value/tot*100)+'%</span></div>';
    }).join('');
    el.innerHTML='<div class="donut-wrap"><svg viewBox="0 0 140 140" class="donut">'+segs
      +'<text x="70" y="68" text-anchor="middle" class="d-tot">'+fmt(tot)+'</text>'
      +'<text x="70" y="84" text-anchor="middle" class="d-lab">total</text></svg>'
      +'<div class="donut-leg">'+leg+'</div></div>';
  }

  function linha(el, serie, opt){
    if(!el) return; injectCSS();
    var fmt=(opt&&opt.fmt)||fmtDefault;
    var meses=(opt&&opt.meses)||MESES;
    serie=(serie||[]).slice(0,12); while(serie.length<12) serie.push(0);
    var max=Math.max.apply(null,[1].concat(serie)), W=560, Hh=180, pad=28;
    var xs=function(i){ return pad+(i*(W-2*pad)/11); };
    var ys=function(v){ return Hh-pad-(v/max*(Hh-2*pad)); };
    var pts=serie.map(function(v,i){ return xs(i).toFixed(1)+','+ys(v).toFixed(1); }).join(' ');
    var area=xs(0).toFixed(1)+','+(Hh-pad)+' '+pts+' '+xs(11).toFixed(1)+','+(Hh-pad);
    var dots=serie.map(function(v,i){ return v>0?'<circle cx="'+xs(i).toFixed(1)+'" cy="'+ys(v).toFixed(1)+'" r="3" fill="var(--gold)"></circle>':''; }).join('');
    var vlab=serie.map(function(v,i){ return v>0?'<text x="'+xs(i).toFixed(1)+'" y="'+(ys(v)-6).toFixed(1)+'" text-anchor="middle" class="ln-v">'+fmt(v)+'</text>':''; }).join('');
    var xlab=meses.map(function(m,i){ return '<text x="'+xs(i).toFixed(1)+'" y="'+(Hh-9)+'" text-anchor="middle" class="ln-x">'+m+'</text>'; }).join('');
    el.innerHTML=serie.some(function(v){ return v>0; })
      ? '<svg viewBox="0 0 '+W+' '+Hh+'" class="lnchart"><polygon points="'+area+'" fill="rgba(155,138,92,.12)"></polygon>'
        +'<polyline points="'+pts+'" fill="none" stroke="var(--gold)" stroke-width="2"></polyline>'+dots+vlab+xlab+'</svg>'
      : '<div class="empty">Sem dados no filtro.</div>';
  }

  if(document.readyState==='loading') document.addEventListener('DOMContentLoaded', injectCSS); else injectCSS();
  window.GDOCharts={ donut:donut, linha:linha };
})();
