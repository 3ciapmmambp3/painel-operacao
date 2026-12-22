/* cias-overlay.js — camada de contorno das 7 Cias PM MAmb para mapas Leaflet.
   Fonte: cias_mamb.geojson (oficial Cias_MAmb_2026, WGS84, simplificado ~1km).
   Uso:
     CiasOverlay.load().then(()=>{ map.addLayer(CiasOverlay.makeLayer()); });
   ou, se já pré-carregado (CiasOverlay.data existe), CiasOverlay.makeLayer() direto.
   makeLayer(opts): opts = {color, weight, opacity, fill, fillColor, fillOpacity, dashArray, interactive} */
(function(){
  var _data = null, _p = null;
  var URL = 'cias_mamb.geojson';

  function load(){
    if (_data) return Promise.resolve(_data);
    if (_p)    return _p;
    _p = fetch(URL)
      .then(function(r){ if(!r.ok) throw new Error('HTTP '+r.status); return r.json(); })
      .then(function(d){ _data = d; return d; })
      .catch(function(e){ _p = null; console.warn('[CiasOverlay] falhou ao carregar', e); throw e; });
    return _p;
  }

  function makeLayer(opts){
    opts = opts || {};
    if (!_data || typeof L === 'undefined') return null;
    var style = {
      color:       opts.color       != null ? opts.color       : '#f50057',
      weight:      opts.weight      != null ? opts.weight      : 2.5,
      opacity:     opts.opacity     != null ? opts.opacity     : 0.95,
      fill:        opts.fill        != null ? opts.fill        : true,
      fillColor:   opts.fillColor   != null ? opts.fillColor   : (opts.color || '#f50057'),
      fillOpacity: opts.fillOpacity != null ? opts.fillOpacity : 0.03,
      dashArray:   opts.dashArray   != null ? opts.dashArray   : null
    };
    return L.geoJSON(_data, {
      interactive: opts.interactive != null ? opts.interactive : true,
      style: function(){ return style; },
      onEachFeature: function(f, lyr){
        var nome = f && f.properties && (f.properties.nome || (f.properties.cia ? (f.properties.cia + ' Cia PM MAmb') : ''));
        if (nome) lyr.bindTooltip(nome, { sticky:true });
      }
    });
  }

  window.CiasOverlay = {
    load: load,
    makeLayer: makeLayer,
    get data(){ return _data; }
  };

  /* pré-carrega assim que o script roda (não bloqueia; ignora erro de rede) */
  try { load().catch(function(){}); } catch(e){}
})();
