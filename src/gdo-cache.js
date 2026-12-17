/* gdo-cache.js — cache de sessão simples para as páginas do GDO.
   Ao reabrir uma aba na mesma sessão, mostra os dados em cache na hora e
   atualiza em segundo plano (sem spinner). Falha silenciosa se faltar quota. */
(function(){
  function k(n){ return 'gdoc_'+n; }
  window.gdoCache = {
    get: function(n){ try{ var s=sessionStorage.getItem(k(n)); return s?JSON.parse(s):null; }catch(e){ return null; } },
    set: function(n,v){ try{ sessionStorage.setItem(k(n), JSON.stringify(v)); }catch(e){} },
    del: function(n){ try{ sessionStorage.removeItem(k(n)); }catch(e){} }
  };
})();
