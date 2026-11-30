/* ══════════════════════════════════════════════════════════════════════
   Importador de ALERTAS do HARPIA por LOCALIZAÇÃO (área + croqui) — 3ª Cia
   ----------------------------------------------------------------------
   RODA NA PÁGINA DO HARPIA (alertas.sccon.com.br OU harpia.meioambiente.mg.gov.br),
   LOGADO — o token da API de alertas fica no sessionStorage.

   Muitos MC (lançados à mão) têm coordenada mas o `codigo` NÃO é o id do alerta
   do HARPIA. Então casamos por LOCAL: para cada MC sem área (kml_content nulo),
   acha o alerta do HARPIA naquele ponto e grava:
     • geoJsonGeometry → kml_content  (área/polígono no mapa do MC)
     • urlScreen (croqui antes/depois) → Storage (ou link direto) → anexos
   Matching CONSERVADOR (só casa com alta confiança): id exato do alerta, OU
   ponto dentro do polígono, OU a ≤ LIMITE_M metros da borda. Senão, NÃO casa.
   COMPLEMENTAR: só preenche o que falta, não mexe em datas/baixa/lote.
   ══════════════════════════════════════════════════════════════════════ */
(function(){
  'use strict';
  function _depois(){ if(window.__harpiaDepois){ var f=window.__harpiaDepois; window.__harpiaDepois=null; setTimeout(function(){ try{f();}catch(e){} },300); } }
  if(window.__harpiaAlertasRodando){ alert('O importador de alertas já está rodando.'); return; }
  if(!/alertas\.sccon\.com\.br|harpia\.meioambiente\.mg\.gov\.br/.test(location.host)){
    alert('Abra o HARPIA (harpia.meioambiente.mg.gov.br ou alertas.sccon.com.br), faça login e rode o importador de alertas por lá.');
    _depois(); return;
  }
  window.__harpiaAlertasRodando = true;

  var SB  = 'https://zrnbebjszwkmquzthjfa.supabase.co';
  var KEY = 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InpybmJlYmpzendrbXF1enRoamZhIiwicm9sZSI6ImFub24iLCJpYXQiOjE3NzkzOTA4MzEsImV4cCI6MjA5NDk2NjgzMX0.di9t2SOCTLZ2uPFOnTOiy6srvt7GC5cdqenZZScXve4';
  var H   = { apikey:KEY, Authorization:'Bearer '+KEY };
  var API = 'https://deforestation-data-alertas.sccon.com.br/api-projects/alerts/V2/search';
  var MAPA_CIDADES = SB+'/storage/v1/object/public/anexos-operacionais/mc-ref/harpia-cidades-mg.json';
  var DATA_INI = '2023-06-01';           // janela de busca por cidade (cobre os MC)
  var LIMITE_M = 60;                      // casa por proximidade só até 60 m da borda
  var LOTE_CRO = 50;                      // ids por consulta de croqui (urlScreen)
  var PAUSA = 120;

  function hojeISO(){ var d=new Date(); return d.getFullYear()+'-'+('0'+(d.getMonth()+1)).slice(-2)+'-'+('0'+d.getDate()).slice(-2); }
  function norm(s){ return (s==null?'':String(s)).toUpperCase().normalize('NFD').replace(/[̀-ͯ]/g,'').replace(/\s*-\s*MG$/,'').replace(/[^A-Z ]/g,'').trim(); }
  function tokenHarpia(){ var raw=sessionStorage.getItem('token'),tok=raw; try{var o=JSON.parse(raw);tok=o.access_token||o.token||o.accessToken||o.jwt||raw;}catch(e){} return tok; }

  // ── overlay ───────────────────────────────────────────────────────────
  var old=document.getElementById('__harpiaAlertasBox'); if(old) old.remove();
  var box=document.createElement('div'); box.id='__harpiaAlertasBox';
  box.style.cssText='position:fixed;top:16px;right:16px;z-index:2147483647;width:410px;max-width:92vw;background:#122235;color:#eaf1ec;border:1px solid #2f6ea0;border-radius:12px;box-shadow:0 18px 50px rgba(0,0,0,.5);font:13px/1.5 Arial,Helvetica,sans-serif;overflow:hidden';
  box.innerHTML='<div style="background:#1f6b9e;padding:10px 14px;font-weight:800;display:flex;align-items:center;gap:8px">🛰️ Importar alertas do HARPIA (por local)'
    +'<button id="haClose" style="margin-left:auto;background:transparent;border:0;color:#fff;font-size:18px;cursor:pointer;line-height:1">✕</button></div>'
    +'<div style="padding:14px">'
    +'<div id="haMsg" style="margin-bottom:10px">Preparando…</div>'
    +'<div style="background:#091521;border-radius:8px;height:12px;overflow:hidden;border:1px solid #2f6ea0"><div id="haBar" style="height:100%;width:0;background:#49a7e0;transition:width .2s"></div></div>'
    +'<div id="haStat" style="margin-top:8px;font-size:12px;color:#9fc4e0"></div>'
    +'<div id="haLog" style="margin-top:10px;max-height:160px;overflow:auto;font-size:11.5px;color:#cfe0ee;border-top:1px solid #244;padding-top:8px;display:none"></div>'
    +'</div>';
  document.body.appendChild(box);
  var elMsg=box.querySelector('#haMsg'), elBar=box.querySelector('#haBar'), elStat=box.querySelector('#haStat'), elLog=box.querySelector('#haLog');
  box.querySelector('#haClose').onclick=function(){ window.__harpiaAlertasCancel=true; box.remove(); window.__harpiaAlertasRodando=false; };
  function setMsg(t){ elMsg.innerHTML=t; } function setBar(p){ elBar.style.width=Math.round(p*100)+'%'; }
  function setStat(t){ elStat.textContent=t; } function log(t){ elLog.style.display='block'; var d=document.createElement('div'); d.textContent=t; elLog.appendChild(d); elLog.scrollTop=elLog.scrollHeight; }
  var sleep=function(ms){ return new Promise(function(r){ setTimeout(r,ms); }); };

  // ── GeoJSON geometry → KML ────────────────────────────────────────────
  function ringKml(r){ return '<outerBoundaryIs><LinearRing><coordinates>'+r.map(function(p){return p[0]+','+p[1]+',0';}).join(' ')+'</coordinates></LinearRing></outerBoundaryIs>'; }
  function polyKml(co){ return '<Polygon>'+ringKml(co[0])+co.slice(1).map(function(h){return '<innerBoundaryIs><LinearRing><coordinates>'+h.map(function(p){return p[0]+','+p[1]+',0';}).join(' ')+'</coordinates></LinearRing></innerBoundaryIs>';}).join('')+'</Polygon>'; }
  function geomKml(g){ if(!g) return ''; if(g.type==='Polygon') return polyKml(g.coordinates); if(g.type==='MultiPolygon') return '<MultiGeometry>'+g.coordinates.map(polyKml).join('')+'</MultiGeometry>'; return ''; }
  function wrapKml(cod,g){ return '<?xml version="1.0" encoding="UTF-8"?><kml xmlns="http://www.opengis.net/kml/2.2"><Document><Folder><name>MC_'+cod+'</name><Placemark><name>'+cod+'</name><Style><LineStyle><color>ff0000ff</color><width>2</width></LineStyle><PolyStyle><fill>0</fill></PolyStyle></Style>'+geomKml(g)+'</Placemark></Folder></Document></kml>'; }

  // ── geometria: ponto-dentro + distância à borda (metros) ──────────────
  function rings(g){ if(!g) return []; if(g.type==='Polygon') return [g.coordinates[0]]; if(g.type==='MultiPolygon') return g.coordinates.map(function(p){return p[0];}); return []; }
  function inRing(p,r){ var x=p[0],y=p[1],ins=false; for(var i=0,j=r.length-1;i<r.length;j=i++){ var xi=r[i][0],yi=r[i][1],xj=r[j][0],yj=r[j][1]; var h=((yi>y)!=(yj>y))&&(x<(xj-xi)*(y-yi)/(yj-yi)+xi); if(h)ins=!ins; } return ins; }
  function inside(p,g){ return rings(g).some(function(r){return inRing(p,r);}); }
  function distBordaM(p,g){ var mlon=105000, mlat=111000, best=1e12; rings(g).forEach(function(r){ for(var i=0;i<r.length;i++){ var dx=(r[i][0]-p[0])*mlon, dy=(r[i][1]-p[1])*mlat, d=Math.sqrt(dx*dx+dy*dy); if(d<best)best=d; } }); return best; }
  function areaRel(g){ var r=rings(g)[0]; if(!r)return 1e18; var a=0; for(var i=0,j=r.length-1;i<r.length;j=i++){ a+=(r[j][0]*r[i][1]-r[i][0]*r[j][1]); } return Math.abs(a); }

  function temCroquiHarpia(d){ return Array.isArray(d.anexos) && d.anexos.some(function(a){ return a && a.fonte==='harpia'; }); }
  // "ind:true" no anexo marca que o ponto JÁ foi individualizado (área do alerta
  // próprio no kml) — serve p/ não reprocessar os pontos de operação a cada rodada.
  function jaIndividualizado(d){ return Array.isArray(d.anexos) && d.anexos.some(function(a){ return a && a.fonte==='harpia' && a.ind===true; }); }

  async function uploadCroqui(cod, blob){
    var path='mc-croqui-harpia/'+cod+'.png';
    var r=await fetch(SB+'/storage/v1/object/anexos-operacionais/'+path, { method:'POST', headers:Object.assign({'Content-Type':'image/png','x-upsert':'true'}, H), body:blob });
    if(!r.ok) throw new Error('upload '+r.status);
    return SB+'/storage/v1/object/public/anexos-operacionais/'+path;
  }
  async function croquiUrl(cod, urlScreen){
    try{ var ir=await fetch(urlScreen); if(ir.ok){ var b=await ir.blob(); if(b&&b.size>0) return { url:await uploadCroqui(cod,b), modo:'rehost' }; } }catch(e){}
    return { url:urlScreen, modo:'link' };
  }

  async function buscaCidade(tok, cityId, end){
    var body={ selectedFilters:[{ localType:'CITY', parentLocalIds:[cityId] }], rangeDate:[{ start:DATA_INI, end:end }] };
    var r=await fetch(API, { method:'POST', headers:{ 'Authorization':'Bearer '+tok, 'Content-Type':'application/json' }, body:JSON.stringify(body) });
    if(r.status===401||r.status===403) throw { expirou:true };
    if(!r.ok) throw new Error('busca cidade HTTP '+r.status);
    var j=await r.json(); return Array.isArray(j)?j:(j.items||j.content||j.data||[]);
  }
  // casa um ponto a um alerta do conjunto (id exato > dentro > borda<=LIMITE)
  function casar(p, codigo, lista){
    var idCod = /^\d+$/.test(codigo) ? Number(codigo) : null;
    var dentro=[], best=null, bestD=1e12;
    for(var i=0;i<lista.length;i++){ var a=lista[i]; var g=a.geoJsonGeometry||a.geometry; if(!g) continue;
      if(idCod!=null && a.id===idCod) return { a:a, modo:'id' };
      if(inside(p,g)) dentro.push(a);
      var d=distBordaM(p,g); if(d<bestD){ bestD=d; best=a; }
    }
    if(dentro.length){ dentro.sort(function(x,y){return areaRel(x.geoJsonGeometry||x.geometry)-areaRel(y.geoJsonGeometry||y.geometry);}); return { a:dentro[0], modo:'dentro' }; }
    if(best && bestD<=LIMITE_M) return { a:best, modo:'borda', d:Math.round(bestD) };
    return null;
  }

  // ── fluxo ─────────────────────────────────────────────────────────────
  (async function run(){
    try{
      // 1) mapa de cidades (Storage) + token
      setMsg('Carregando mapa de municípios…');
      var cidades={}; try{ cidades=await (await fetch(MAPA_CIDADES)).json(); }catch(e){ setMsg('❌ Não consegui carregar o mapa de municípios. Tente de novo.'); window.__harpiaAlertasRodando=false; _depois(); return; }
      var tok=tokenHarpia();
      if(!tok){ setMsg('⚠️ Não encontrei a sessão do HARPIA.<br>Faça <b>login</b> e rode de novo.'); window.__harpiaAlertasRodando=false; _depois(); return; }

      // 2) Carrega os MC pendentes (com coordenada):
      //    A) SEM área (kml nulo)  → precisa de ÁREA (+croqui) — pontos manuais etc.
      //    B) de OPERAÇÃO com área mas SEM croqui HARPIA → precisa só de CROQUI (adsumus).
      async function carregar(filtro, rotulo){
        var acc=[], off=0, PAG=1000;
        while(!window.__harpiaAlertasCancel){
          var rq=await fetch(SB+'/rest/v1/mc_demandas?select=id,codigo,municipio,coord_x,coord_y,anexos&ativo=eq.true&coord_y=not.is.null&'+filtro+'&order=municipio&limit='+PAG+'&offset='+off, {headers:H});
          if(!rq.ok){ throw new Error('Supabase '+rq.status); }
          var lote=await rq.json(); if(!lote.length) break;
          acc=acc.concat(lote); setMsg('Carregando '+rotulo+'… <b>'+acc.length+'</b>');
          if(lote.length<PAG) break; off+=PAG;
        }
        return acc;
      }
      var semArea = await carregar('kml_content=is.null', 'MCs sem área');
      var opSemCro = await carregar('kml_content=not.is.null&operacao=not.is.null', 'MCs de operação');

      // 3) monta pendências e agrupa por cidade (via município → id)
      var porCidade={}, semCidade=0, aptos=0, nArea=0, nCro=0, nInd=0, idSet={};
      function add(d, needArea, isOp){
        if(idSet[d.id]) return; // não duplica
        var needCro = !temCroquiHarpia(d);
        // operação já individualizada (área própria + marcada) → nada a fazer
        if(isOp && jaIndividualizado(d) && !needCro) return;
        if(!needArea && !needCro && !isOp) return;
        var lx=parseFloat(d.coord_x), ly=parseFloat(d.coord_y); if(!isFinite(lx)||!isFinite(ly)) return;
        var cid=cidades[norm(d.municipio)]; if(!cid){ semCidade++; return; }
        idSet[d.id]=1;
        (porCidade[cid]=porCidade[cid]||[]).push({ id:d.id, codigo:String(d.codigo||''), pt:[lx,ly], anexos:(d.anexos||[]), needArea:needArea, needCro:needCro, isOp:!!isOp });
        aptos++; if(needArea)nArea++; if(needCro)nCro++; if(isOp&&!needArea)nInd++;
      }
      semArea.forEach(function(d){ add(d, true, false); });
      opSemCro.forEach(function(d){ add(d, false, true); });
      var cityIds=Object.keys(porCidade);
      if(!aptos){ setMsg('✅ Nada a casar — áreas e croquis já importados (ou sem município reconhecido).'); window.__harpiaAlertasRodando=false; _depois(); return; }

      // 3.5) teste de conexão
      setMsg('Testando conexão com a API do HARPIA…');
      try{ await buscaCidade(tok, Number(cityIds[0]), hojeISO()); }
      catch(e){ if(e&&e.expirou){ setMsg('⚠️ Sessão do HARPIA expirada. Recarregue o HARPIA logado e rode de novo.'); } else { setMsg('❌ A API não respondeu: '+((e&&e.message)||e)); } window.__harpiaAlertasRodando=false; _depois(); return; }

      if(!confirm('Importar do HARPIA por LOCALIZAÇÃO?\n\n• '+aptos+' MC em '+cityIds.length+' município(s)\n   – '+nArea+' sem ÁREA (traz polígono + croqui)\n   – '+nInd+' de operação p/ INDIVIDUALIZAR a área (hoje vêm agrupadas) + croqui\n'+(semCidade?('• '+semCidade+' sem município reconhecido (ficam de fora)\n'):'')+'\nPara cada ponto, acha o alerta do HARPIA naquele lugar (casa só com alta confiança). Nos de operação, troca a área AGRUPADA pela INDIVIDUAL do GEOCOD. Dá pra acompanhar e fechar quando quiser — o que entrar fica salvo.')){
        box.remove(); window.__harpiaAlertasRodando=false; _depois(); return;
      }

      // 4) por cidade: busca alertas, casa pontos, grava ÁREA na hora
      var hoje=hojeISO();
      var feitasCid=0, areaOK=0, indivOK=0, naoCasou=0, erros=0, matches=[]; // matches p/ fase croqui
      for(var ci=0; ci<cityIds.length && !window.__harpiaAlertasCancel; ci++){
        var cid=cityIds[ci], pts=porCidade[cid], lista;
        try{ lista=await buscaCidade(tok, Number(cid), hoje); }
        catch(e){ if(e&&e.expirou){ setMsg('⚠️ Sessão expirada no meio. Recarregue o HARPIA logado e rode de novo — o que entrou fica salvo.'); break; } erros+=pts.length; feitasCid++; setBar(feitasCid/cityIds.length); await sleep(PAUSA); continue; }
        for(var pi=0; pi<pts.length && !window.__harpiaAlertasCancel; pi++){
          var p=pts[pi];
          try{
            var m=casar(p.pt, p.codigo, lista);
            if(!m){ naoCasou++; continue; }
            // Grava a geometria INDIVIDUAL do alerta no kml_content quando:
            //  • falta área (ponto sem polígono), OU
            //  • casou por ID EXATO (código = id do alerta) → INDIVIDUALIZA um
            //    ponto de operação cujo kml era o AGRUPADO (vários alertas juntos).
            var individualiza = (!p.needArea && m.modo==='id');
            var body={};
            if(p.needArea || individualiza){
              var g=m.a.geoJsonGeometry||m.a.geometry;
              if(g&&g.coordinates) body.kml_content=wrapKml(p.codigo, g);
            }
            // operação que individualizou e JÁ tinha croqui → marca ind:true aqui
            if(individualiza && !p.needCro && body.kml_content){
              body.anexos=(p.anexos||[]).map(function(a){ return (a&&a.fonte==='harpia')?Object.assign({},a,{ind:true}):a; });
            }
            if(Object.keys(body).length){
              var pr=await fetch(SB+'/rest/v1/mc_demandas?id=eq.'+encodeURIComponent(p.id), {method:'PATCH', headers:Object.assign({'Content-Type':'application/json',Prefer:'return=minimal'}, H), body:JSON.stringify(body)});
              if(!pr.ok){ var pt2=(await pr.text()||'').slice(0,50); throw new Error('PATCH '+pr.status+' '+pt2); }
              if(p.needArea) areaOK++; else if(individualiza) indivOK++;
            }
            if(p.needCro){ matches.push({ id:p.id, codigo:p.codigo, alertId:m.a.id, anexos:p.anexos, isOp:p.isOp }); }
            log('✔ '+p.codigo+(p.needArea?' 🗺️área':(individualiza?' ✂️individualizou':''))+(p.needCro?' 📄croqui?':'')+' ('+m.modo+(m.d?(' '+m.d+'m'):'')+') ← alerta '+m.a.id);
          }catch(e){ erros++; log('✖ '+p.codigo+' — '+(e.message||e)); }
        }
        feitasCid++; setBar(feitasCid/cityIds.length*0.8);
        setMsg('Casando por município… <b>'+feitasCid+'/'+cityIds.length+'</b>');
        setStat('🗺️ áreas: '+areaOK+(indivOK?('  ·  ✂️ individualizadas: '+indivOK):'')+'  ·  – sem casar: '+naoCasou+(erros?('  ·  ✖ '+erros):''));
        lista=null; await sleep(PAUSA);
      }

      // 5) CROQUI: busca urlScreen dos alertas casados (em lote por id) e grava
      var croOK=0, croLink=0;
      var idsUnicos=[]; var vistos={}; matches.forEach(function(m){ if(!vistos[m.alertId]){ vistos[m.alertId]=true; idsUnicos.push(m.alertId); } });
      if(matches.length && !window.__harpiaAlertasCancel){
        setMsg('Trazendo croquis dos alertas casados…');
        var urlById={};
        for(var b=0;b<idsUnicos.length && !window.__harpiaAlertasCancel;b+=LOTE_CRO){
          var ids=idsUnicos.slice(b,b+LOTE_CRO);
          try{ var r=await fetch(API,{method:'POST',headers:{'Authorization':'Bearer '+tok,'Content-Type':'application/json'},body:JSON.stringify({idsAlerts:ids})});
            if(r.ok){ var arr=await r.json(); if(!Array.isArray(arr))arr=arr.items||[]; arr.forEach(function(a){ if(a&&a.id!=null&&a.urlScreen) urlById[a.id]=a.urlScreen; }); }
          }catch(e){}
          await sleep(PAUSA);
        }
        for(var mi=0; mi<matches.length && !window.__harpiaAlertasCancel; mi++){
          var mm=matches[mi]; var us=urlById[mm.alertId]; if(!us) continue;
          try{
            var cq=await croquiUrl(mm.codigo, us);
            var base=(Array.isArray(mm.anexos)?mm.anexos:[]).filter(function(x){ return x && x.fonte!=='harpia'; });
            var anx={ tipo:'arquivo', nome:'Croqui HARPIA '+mm.codigo, web_view_link:cq.url, link:cq.url, fonte:'harpia' };
            if(mm.isOp) anx.ind=true;   // operação: marca individualizado (área própria já gravada)
            base.unshift(anx);
            var pr2=await fetch(SB+'/rest/v1/mc_demandas?id=eq.'+encodeURIComponent(mm.id), {method:'PATCH', headers:Object.assign({'Content-Type':'application/json',Prefer:'return=minimal'}, H), body:JSON.stringify({ anexos:base })});
            if(pr2.ok){ if(cq.modo==='rehost')croOK++; else croLink++; }
          }catch(e){}
          setBar(0.8+0.2*(mi+1)/matches.length);
          setMsg('Trazendo croquis… <b>'+(mi+1)+'/'+matches.length+'</b>');
          setStat('🗺️ áreas: '+areaOK+(indivOK?('  ·  ✂️ individualizadas: '+indivOK):'')+'  ·  📄 croquis: '+(croOK+croLink)+'  ·  – sem casar: '+naoCasou);
        }
      }

      if(window.__harpiaAlertasCancel) setMsg('⏹ Interrompido. O que entrou está salvo.');
      else {
        setBar(1);
        setMsg('✅ <b>Concluído!</b> '+areaOK+' área(s), '+indivOK+' individualizada(s) e '+(croOK+croLink)+' croqui(s). '+naoCasou+' sem alerta no local. Volte ao painel e atualize (Ctrl+Shift+R).');
        if(!areaOK&&!indivOK){ log('⚠️ Nada casou. Pode ser que esses pontos não tenham alerta do HARPIA no local, ou a coordenada esteja distante. Me mande este print.'); }
      }
    }catch(e){ setMsg('❌ Erro: '+((e&&e.message)||e)); }
    finally{ window.__harpiaAlertasRodando=false; _depois(); }
  })();
})();
