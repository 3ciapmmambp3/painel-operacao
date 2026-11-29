/* ══════════════════════════════════════════════════════════════════════
   Importador de ALERTAS do HARPIA (área + croqui) — 3ª Cia PM MAmb
   ----------------------------------------------------------------------
   RODA NA PÁGINA DO HARPIA (harpia.meioambiente.mg.gov.br), LOGADO — o token
   da API de alertas fica no sessionStorage. Mira nos MC do painel SEM área
   (kml_content nulo) — que é a lacuna dos alertas feitos direto no HARPIA —
   e, para cada um, consulta a API por idsAlerts (em lote pequeno) e grava:
     • geoJsonGeometry → kml_content  (a área/polígono aparece no mapa do MC)
     • urlScreen (croqui antes/depois) → Storage (ou link direto) → anexos
   Casa pelo codigo (= ID do alerta). COMPLEMENTAR: só preenche o que falta,
   NÃO mexe em datas, baixa ou no Carregar lote.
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
  var LOTE = 10;                 // ids por consulta à API (pequeno = seguro)
  var PAUSA = 150;

  function tokenHarpia(){
    var raw = sessionStorage.getItem('token'), tok = raw;
    try { var o = JSON.parse(raw); tok = o.access_token || o.token || o.accessToken || o.jwt || raw; } catch(e){}
    return tok;
  }

  // ── overlay de progresso ──────────────────────────────────────────────
  var old = document.getElementById('__harpiaAlertasBox'); if(old) old.remove();
  var box = document.createElement('div'); box.id='__harpiaAlertasBox';
  box.style.cssText='position:fixed;top:16px;right:16px;z-index:2147483647;width:400px;max-width:92vw;background:#122235;color:#eaf1ec;border:1px solid #2f6ea0;border-radius:12px;box-shadow:0 18px 50px rgba(0,0,0,.5);font:13px/1.5 Arial,Helvetica,sans-serif;overflow:hidden';
  box.innerHTML='<div style="background:#1f6b9e;padding:10px 14px;font-weight:800;display:flex;align-items:center;gap:8px">🛰️ Importar alertas do HARPIA'
    +'<button id="haClose" style="margin-left:auto;background:transparent;border:0;color:#fff;font-size:18px;cursor:pointer;line-height:1">✕</button></div>'
    +'<div style="padding:14px">'
    +'<div id="haMsg" style="margin-bottom:10px">Procurando MCs sem área…</div>'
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

  function temCroquiHarpia(d){ return Array.isArray(d.anexos) && d.anexos.some(function(a){ return a && a.fonte==='harpia'; }); }

  async function uploadCroqui(cod, blob){
    var path='mc-croqui-harpia/'+cod+'.png';
    var r=await fetch(SB+'/storage/v1/object/anexos-operacionais/'+path, { method:'POST', headers:Object.assign({'Content-Type':'image/png','x-upsert':'true'}, H), body:blob });
    if(!r.ok) throw new Error('upload '+r.status);
    return SB+'/storage/v1/object/public/anexos-operacionais/'+path;
  }
  // tenta baixar e re-hospedar (permanente); se o navegador bloquear (CORS),
  // cai pro link público direto do HARPIA — nunca trava por causa da imagem.
  async function croquiUrl(cod, urlScreen){
    try{ var ir=await fetch(urlScreen); if(ir.ok){ var b=await ir.blob(); if(b && b.size>0){ return { url:await uploadCroqui(cod,b), modo:'rehost' }; } } }catch(e){}
    return { url:urlScreen, modo:'link' };
  }

  // ── loop principal ────────────────────────────────────────────────────
  (async function run(){
    try{
      // 1) MCs ativos SEM área (kml_content nulo) = a lacuna dos alertas feitos
      //    direto no HARPIA. Consulta leve e direta (sem baixar kml de todos).
      setMsg('Carregando MCs sem área…');
      var rows=[], off=0, PAG=1000;
      while(!window.__harpiaAlertasCancel){
        var rq=await fetch(SB+'/rest/v1/mc_demandas?select=id,codigo,anexos&ativo=eq.true&kml_content=is.null&order=codigo&limit='+PAG+'&offset='+off, {headers:H});
        if(!rq.ok){ throw new Error('Supabase '+rq.status+' ao listar MCs'); }
        var lote=await rq.json(); if(!lote.length) break;
        rows=rows.concat(lote); setMsg('Carregando MCs sem área… <b>'+rows.length+'</b>');
        if(lote.length<PAG) break; off+=PAG;
      }
      // 2) agrupa por codigo (dedupe) — só códigos numéricos (IDs de alerta)
      var porCod={};
      rows.forEach(function(d){
        if(!d.codigo) return; var c=String(d.codigo); if(!/^\d+$/.test(c)) return;
        var g=porCod[c]||(porCod[c]={codigo:c, anexos:(d.anexos||[]), needCroqui:true});
        if(Array.isArray(d.anexos)&&d.anexos.length && !(g.anexos&&g.anexos.length)) g.anexos=d.anexos;
        if(temCroquiHarpia(d)) g.needCroqui=false;
      });
      var pend=Object.keys(porCod);
      var total=pend.length;
      if(!total){ setMsg('✅ Nada pendente — todos os MC já têm área (polígono no mapa).'); setStat(''); window.__harpiaAlertasRodando=false; _depois(); return; }

      var tok=tokenHarpia();
      if(!tok){ setMsg('⚠️ Não encontrei a sessão do HARPIA.<br>Faça <b>login</b> no HARPIA e rode de novo.'); window.__harpiaAlertasRodando=false; _depois(); return; }
      var AH={ 'Authorization':'Bearer '+tok, 'Content-Type':'application/json' };

      // 2.5) TESTE DE CONEXÃO — confirma que a API responde antes de confirmar nada
      setMsg('Testando conexão com a API de alertas do HARPIA…');
      var teste;
      try{
        var tr=await fetch(API, {method:'POST', headers:AH, body:JSON.stringify({ idsAlerts:[Number(pend[0])] })});
        var ttxt=await tr.text(); var tj=null; try{tj=JSON.parse(ttxt);}catch(e){}
        teste={ status:tr.status, ok:tr.ok, arr:(Array.isArray(tj)?tj:((tj&&(tj.content||tj.items||tj.data))||[])), corpo:(ttxt||'').slice(0,180) };
      }catch(e){ teste={ status:0, ok:false, arr:[], corpo:'FALHA/CORS: '+(e&&e.message||e) }; }
      if(!teste.ok){
        setMsg('❌ A API de alertas recusou a chamada (<b>HTTP '+teste.status+'</b>).'
          + (teste.status===401||teste.status===403 ? '<br>Parece <b>sessão expirada</b> — recarregue o HARPIA logado e rode de novo.' : '<br>Resposta: <code style="font-size:10px">'+teste.corpo.replace(/</g,'&lt;')+'</code>'));
        window.__harpiaAlertasRodando=false; _depois(); return;
      }
      log('✓ teste: HTTP '+teste.status+' · a API respondeu com '+teste.arr.length+' alerta(s) para o 1º código ('+pend[0]+')');

      var semCroqui=pend.filter(function(c){return porCod[c].needCroqui;}).length;
      if(!confirm('Importar do HARPIA a ÁREA de '+total+' ponto(s) sem polígono?\n\n• '+total+' sem ÁREA (polígono no mapa)\n• '+semCroqui+' também sem CROQUI (imagem antes/depois)\n\nA conexão foi testada e OK (HTTP '+teste.status+'). Casa pelo ID do alerta (= código do MC). Dá pra acompanhar e fechar quando quiser — o que foi importado fica salvo.')){
        box.remove(); window.__harpiaAlertasRodando=false; _depois(); return;
      }

      var feito=0, areaOK=0, croOK=0, croLink=0, naoAchou=0, erros=0;
      for(var i=0; i<pend.length && !window.__harpiaAlertasCancel; i+=LOTE){
        var grupo=pend.slice(i, i+LOTE);
        var ids=grupo.map(Number);
        var alertas=[];
        try{
          var r=await fetch(API, {method:'POST', headers:AH, body:JSON.stringify({ idsAlerts:ids })});
          if(r.status===401||r.status===403){ setMsg('⚠️ Sessão do HARPIA expirada no meio. Recarregue o HARPIA (logado) e rode de novo — o que já entrou fica salvo.'); break; }
          if(!r.ok){ var et=(await r.text()||'').slice(0,80); erros+=grupo.length; grupo.forEach(function(c){ log('✖ '+c+' — API HTTP '+r.status); }); feito+=grupo.length; setBar(feito/total); log('   ↳ '+et); await sleep(PAUSA); continue; }
          var j=await r.json(); alertas=Array.isArray(j)?j:(j.content||j.items||j.data||[]);
        }catch(e){ erros+=grupo.length; grupo.forEach(function(c){ log('✖ '+c+' — '+(e.message||e)); }); feito+=grupo.length; setBar(feito/total); await sleep(PAUSA); continue; }
        var achados={}; alertas.forEach(function(a){ if(a&&a.id!=null) achados[String(a.id)]=a; });

        for(var k=0; k<grupo.length && !window.__harpiaAlertasCancel; k++){
          var cod=grupo[k], g=porCod[cod], a=achados[cod];
          if(!a){ naoAchou++; log('– '+cod+' — não encontrado no HARPIA'); feito++; setBar(feito/total); continue; }
          var body={}; var fezA=false, fezC='';
          try{
            var geom=a.geoJsonGeometry||a.geometry;
            if(geom&&geom.coordinates){ body.kml_content=wrapKml(cod, geom); fezA=true; }
            if(g.needCroqui && a.urlScreen){
              var cq=await croquiUrl(cod, a.urlScreen);
              var base=(Array.isArray(g.anexos)?g.anexos:[]).filter(function(x){ return x && x.fonte!=='harpia'; });
              base.unshift({ tipo:'arquivo', nome:'Croqui HARPIA '+cod, web_view_link:cq.url, link:cq.url, fonte:'harpia' });
              body.anexos=base; fezC=cq.modo;
            }
            if(Object.keys(body).length){
              var pr=await fetch(SB+'/rest/v1/mc_demandas?codigo=eq.'+encodeURIComponent(cod), {method:'PATCH', headers:Object.assign({'Content-Type':'application/json',Prefer:'return=minimal'}, H), body:JSON.stringify(body)});
              if(!pr.ok){ var pt=(await pr.text()||'').slice(0,60); throw new Error('PATCH '+pr.status+' '+pt); }
              if(fezA) areaOK++; if(fezC==='rehost') croOK++; if(fezC==='link') croLink++;
              log('✔ '+cod+(fezA?' 🗺️área':'')+(fezC?(' 📄croqui'+(fezC==='link'?'(link)':'')):''));
            } else { log('– '+cod+' — alerta sem polígono'); }
          }catch(e){ erros++; log('✖ '+cod+' — '+(e.message||e)); }
          feito++; setBar(feito/total);
          setMsg('Importando… <b>'+feito+'/'+total+'</b>');
          setStat('🗺️ áreas: '+areaOK+'  ·  📄 croquis: '+(croOK+croLink)+(naoAchou?('  ·  – sem alerta: '+naoAchou):'')+(erros?('  ·  ✖ erros: '+erros):''));
        }
        await sleep(PAUSA);
      }
      if(window.__harpiaAlertasCancel) setMsg('⏹ Interrompido. O que foi importado está salvo.');
      else {
        setMsg('✅ <b>Concluído!</b> '+areaOK+' área(s) e '+(croOK+croLink)+' croqui(s). Volte ao painel e atualize (Ctrl+Shift+R).');
        setBar(1);
        if(!areaOK && !croOK && !croLink){ log('⚠️ Nada foi importado. '+(naoAchou?('A API não achou '+naoAchou+' código(s). '):'')+(erros?(erros+' erro(s). '):'')+'Me mande este print.'); }
      }
    }catch(e){ setMsg('❌ Erro: '+((e&&e.message)||e)); }
    finally{ window.__harpiaAlertasRodando=false; _depois(); }
  })();
})();
