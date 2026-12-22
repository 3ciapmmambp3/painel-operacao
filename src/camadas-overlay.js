/* camadas-overlay.js — camadas de referência (Unidades de Conservação, Biomas,
   Limites de municípios e Contorno das 7 Cias PM MAmb) para o Mapa de Consulta.
   Fontes (empacotadas no painel, geradas do oficial e simplificadas p/ web):
     uc_mamb.geojson        — UCs Estaduais+Federais+Municipais (IDE/SISEMA-MG, 385)
     biomas_mg.geojson      — Biomas IBGE recortados em MG (Mata Atlântica/Cerrado/Caatinga)
     municipios_mg.geojson  — Malha municipal IBGE de MG (853 limites)
     cias_mamb.geojson      — Contorno oficial das 7 Cias (Cias_MAmb_2026)
   API:
     CamadasAmbientais.load(key)           -> Promise(geojson)
     CamadasAmbientais.fill(key, grupo)    -> carrega e desenha um L.geoJSON no layerGroup
     CamadasAmbientais.data(key)           -> geojson já carregado (ou null)
   Carrega sob demanda (só quando a camada é ligada) e faz cache. */
(function(){
  var URLS = {
    uc:         'uc_mamb.geojson',
    biomas:     'biomas_mg.geojson',
    municipios: 'municipios_mg.geojson',
    cias:       'cias_mamb.geojson'
  };
  var cache = {}, proms = {};

  function load(key){
    if(cache[key]) return Promise.resolve(cache[key]);
    if(proms[key]) return proms[key];
    proms[key] = fetch(URLS[key])
      .then(function(r){ if(!r.ok) throw new Error('HTTP '+r.status); return r.json(); })
      .then(function(d){ cache[key] = d; return d; })
      .catch(function(e){ proms[key] = null; console.warn('[CamadasAmbientais] falhou ao carregar '+key, e); throw e; });
    return proms[key];
  }

  var BIOMA_COR = { 'Mata Atlântica':'#2e7d32', 'Cerrado':'#c9a227', 'Caatinga':'#c2591f' };

  function styleFor(key, f){
    if(key === 'uc')         return { color:'#00e676', weight:1.4, opacity:0.9,  fillColor:'#00e676', fillOpacity:0.12 };
    if(key === 'cias')       return { color:'#f50057', weight:2.5, opacity:0.95, fillColor:'#f50057', fillOpacity:0.03 };
    if(key === 'municipios') return { color:'#90a4ae', weight:0.8, opacity:0.85, fill:false };
    if(key === 'biomas'){
      var c = (BIOMA_COR[f && f.properties && f.properties.bioma]) || '#8d6e63';
      return { color:c, weight:1.3, opacity:0.85, fillColor:c, fillOpacity:0.12 };
    }
    return {};
  }

  function tipFor(key, p){
    p = p || {};
    if(key === 'uc')         return '🏞️ ' + (p.nome || 'UC') + (p.esfera ? (' — ' + p.esfera) : '') + (p.categoria ? (' (' + p.categoria + ')') : '');
    if(key === 'cias')       return p.nome || (p.cia ? (p.cia + ' Cia PM MAmb') : '');
    if(key === 'municipios') return p.nome || '';
    if(key === 'biomas')     return 'Bioma: ' + (p.bioma || '');
    return '';
  }

  function fill(key, layerGroup){
    return load(key).then(function(d){
      if(typeof L === 'undefined' || !layerGroup) return layerGroup;
      layerGroup.clearLayers();
      L.geoJSON(d, {
        style: function(f){ return styleFor(key, f); },
        onEachFeature: function(f, lyr){
          var t = tipFor(key, f && f.properties);
          if(t) lyr.bindTooltip(t, { sticky:true, className:'leaflet-tooltip-pel' });
        }
      }).addTo(layerGroup);
      return layerGroup;
    }).catch(function(){ return layerGroup; });
  }

  window.CamadasAmbientais = {
    load: load,
    fill: fill,
    data: function(k){ return cache[k] || null; },
    URLS: URLS
  };
})();
