/* ══════════════════════════════════════════════════════════════════════
   topnav.js — barra de navegação superior COMPARTILHADA (hubs por seção).

   Uso na página (auth.js precisa vir ANTES):
     <script src="auth.js"></script>
     <script src="topnav.js" data-ativo="p3"></script>

   data-ativo marca o item atual:
     meudia | visaogeral | p1 | p2 | p3 | p4 | p5 | consulta | adm
   Se omitido, a aba ativa é inferida da URL (detectarAtivo).
   A barra é inserida logo após o <header> da página (ou no topo do body,
   se não houver header). O CSS vem do global.css (.topnav / .hubdot).

   Barra: MEU DIA · VISÃO GERAL · P1 · P2 · P3 · P4 · P5 · GESTÃO OPERACIONAL · ADM
   (GESTÃO OPERACIONAL = hub-go.html, só p/ admin; Consulta saiu da barra —
    agora vive em "Links úteis" do Meu Dia.)
   Fonte única — mexer aqui reflete em TODAS as páginas; página nova é só
   incluir este script (não há risco de esquecer um item).
   ══════════════════════════════════════════════════════════════════════ */
(function(){
  const cur = document.currentScript;
  const ativoAttr = (cur && cur.dataset.ativo) || '';

  // Resolve a aba ativa pela URL quando a página não informa data-ativo.
  // Necessário porque painel.html serve VÁRIAS abas (?tab=) com o mesmo script.
  function detectarAtivo(){
    const p = (location.pathname.split('/').pop() || '').toLowerCase();
    if (p === 'inicio.html') return 'meudia';
    const mHub = p.match(/^hub-(p[1-5])\.html$/);
    if (mHub) return mHub[1];
    if (p === 'hub-srai.html' || p === 'srai.html' || p === 'srai-notificacao.html' || p === 'gaia-fiscalizacao.html') return 'srai';
    if (p === 'agenda.html'){
      const s = new URLSearchParams(location.search).get('secao');
      if (/^p[1-5]$/.test(s||'')) return s;
    }
    if (p === 'hub-go.html' || p === 'gdo.html') return 'go';
    // analise-criminal.html é "dual-home": Inteligência pertence à P2, o
    // resto (Ocorrências, Mapa, Auditorias…) à P3. O parâmetro ?sub decide.
    if (p === 'analise-criminal.html'){
      const sub = new URLSearchParams(location.search).get('sub');
      return sub === 'inteligencia' ? 'p2' : 'p3';
    }
    // admin.html: os painéis de cadastro (Metas/Operações/PAF/FAPI/Quesitos)
    // pertencem à P3 (abertos pelos cards "Gestão e Cadastros" do hub-p3);
    // sem ?tab (ou Relatórios/Importação) é a área de Administração (ADM).
    if (p === 'admin.html'){
      const t = new URLSearchParams(location.search).get('tab') || '';
      if (['metas','operacoes','paf','fapi','quesitos'].includes(t)) return 'p3';
      return 'adm';
    }
    if (p === 'painel.html'){
      const t = new URLSearchParams(location.search).get('tab') || '';
      if (t === 'consulta') return 'consulta';
      // OP POE (operacoes) e OP GDO Rural (gdo-rural) são análise operacional → P3.
      if (['operacoes','gdo-rural'].includes(t)) return 'p3';
      if (['relatorios','importacao'].includes(t)) return 'adm';
      return 'visaogeral';
    }
    return '';
  }
  const ativo = ativoAttr || detectarAtivo();

  // Módulos de cada aba (para o menu suspenso). Espelha os cards dos hubs.
  // A "Agenda da Seção" NÃO entra aqui (é gated por membro — fica só no hub).
  const MODULOS = {
    p1: [
      {ic:'👥', t:'Efetivo', h:'efetivo.html'},
      {ic:'📸', t:'Carômetro', h:'carometro.html'},
      {ic:'🗓️', t:'TTA — Treinamento Tático', h:'tta.html'},
      {ic:'🗂️', t:'Meus TTA', h:'meus-tta.html'},
      // Aux P1 / Admin Geral / CMT Cia → controle; demais → formulário.
      {ic:'⚖️', t:'Controle de Requisição Judicial', h:'nova-requisicao-judicial.html', hGest:'requisicoes-judiciais.html', reqGest:'reqjud'},
      {ic:'✉️', t:'Controle de Ofícios', h:'oficios.html'},
      {ic:'🏖️', t:'Férias', h:'ferias.html'},
      {ic:'📰', t:'Publicações', soon:true},
    ],
    p2: [
      {ic:'🕵', t:'Inteligência', h:'analise-criminal.html?sub=inteligencia'},
      {ic:'🪪', t:'FIU — Ficha de Ingresso', h:'fiu.html'},
      {ic:'🧩', t:'Produção de Conhecimento', soon:true},
      {ic:'🎯', t:'Alvos e Monitoramento', soon:true},
      {ic:'📈', t:'Estatística Criminal', soon:true},
    ],
    p3: [
      {ic:'📄', t:'Relatório de Serviço', h:'meus-relatorios.html'},
      {ic:'📋', t:'Controle de Demandas', h:'denuncias.html'},
      {ic:'🪪', t:'Cartão Programa', h:'cartao-programa.html'},
      {ic:'🛡️', t:'Operações POE', h:'painel.html?tab=operacoes'},
      {ic:'🌿', t:'Operações GDO Rural', h:'painel.html?tab=gdo-rural'},
      {ic:'📊', t:'Produtividade', h:'produtividade.html'},
      {ic:'🌳', t:'GAIA · Atos de Fiscalização', h:'gaia-fiscalizacao-geral.html'},
      {ic:'🔴', t:'Análise Criminal', h:'analise-criminal.html'},
      {ic:'📑', t:'Relatório Consolidado GDO', h:'relatorio-gdo.html'},
      {ic:'🤝', t:'Visitas Tranquilizadoras', h:'analise-criminal.html?sub=visitas'},
      {ic:'🏘️', t:'Reunião Comunitária Rural', h:'analise-criminal.html?sub=rcr'},
      // "Gestão e Cadastros" — no hub-p3 só aparecem p/ Aux P3 ou Admin Geral.
      // O menu espelha essa regra (req:'gestP3').
      {ic:'📋', t:'Controle de OS', h:'ordens-servico.html', req:'gestP3'},
      {ic:'📊', t:'Metas', h:'admin.html?tab=metas', req:'gestP3'},
      {ic:'🎯', t:'Cadastro de Operações', h:'admin.html?tab=operacoes', req:'gestP3'},
      {ic:'🌲', t:'PAF', h:'admin.html?tab=paf', req:'gestP3'},
      {ic:'🏭', t:'FAPI', h:'admin.html?tab=fapi', req:'gestP3'},
      {ic:'📋', t:'Campos e Quesitos', h:'admin.html?tab=quesitos', req:'gestP3'},
    ],
    p4: [
      {ic:'📝', t:'Movimentação de Viaturas', h:'movimentacao-viaturas.html'},
      {ic:'📋', t:'Minhas Movimentações', h:'minhas-movimentacoes.html'},
      {ic:'🚔', t:'Gestão de Viaturas', h:'viaturas-gestao.html', req:'vtr'},
      {ic:'⛽', t:'Abastecimento', h:'abastecimento.html', req:'vtr'},
      {ic:'🔧', t:'Revisão da frota', h:'revisao-frota.html'},
      {ic:'⚠️', t:'Acidentes', h:'acidentes.html', req:'vtr'},
      {ic:'🔫', t:'SAT', h:'https://armamento.bpmmamb.com.br', ext:true},
      {ic:'📦', t:'CPELOG', h:'https://inventario.cpelog.com.br/login', ext:true},
      {ic:'assets/drone.png', t:'Pilotos de Drone', h:'https://pilotodrone.bpmmamb.com.br/', ext:true},
      {ic:'🧭', t:'SIGA CPE', h:'https://p4.bpmmamb.com.br', ext:true},
      {ic:'📦', t:'Material e Patrimônio', soon:true},
    ],
    p5: [
      {ic:'🎂', t:'Aniversariantes da Companhia', h:'hub-p5.html'},
      {ic:'🎴', t:'Cartão de Aniversário', h:'cartao-aniversario.html', req:'cartao'},
      {ic:'📣', t:'Divulgação de Operações', h:'divulgacao-operacoes.html', req:'divulg'},
      {ic:'🗞️', t:'Release / Imprensa', h:'release-imprensa.html', req:'divulg'},
      {ic:'📱', t:'Redes e Clipping', soon:true},
    ],
    srai: [
      {ic:'🧾', t:'Controle de Autos de Infração', h:'srai.html'},
      {ic:'📋', t:'Controle de Autos de Notificação', h:'srai-notificacao.html'},
      {ic:'📊', t:'GAIA · Fiscalização (dashboard)', h:'gaia-fiscalizacao.html'},
    ],
    go: [
      {ic:'📊', t:'Desempenho Operacional (GDO)', h:'gdo.html'},
      {ic:'🎯', t:'Supervisão e Controle', h:'supervisao-controle.html'},
      {ic:'📈', t:'Levantamento de Demandas', h:'levantamento-demandas.html'},
      {ic:'📣', t:'Chamada de Instrução', h:'chamada-instrucao.html'},
      {ic:'📊', t:'Painel de Demandas', h:'https://painel-3cia.vercel.app', sso:true},
    ],
  };

  function montar(){
    const sessao = (typeof sessaoLer === 'function') ? sessaoLer() : null;
    const nivel  = sessao ? sessao.nivel_acesso : 'operacional';
    // Colaborador é restrito a UMA seção (área, derivada da função "COLABORADOR P1").
    // Mostra só a aba dessa seção; esconde as demais + Gestão Operacional + ADM.
    const colabSec = (typeof auth_colabSecao === 'function') ? auth_colabSecao(sessao)
                     : (sessao && sessao.categoria === 'colaborador'
                        ? ((((sessao.funcao||'').toLowerCase().match(/\bp\s*([1-5])\b/)||[])[1]) ? 'p'+(sessao.funcao.toLowerCase().match(/\bp\s*([1-5])\b/)[1]) : null)
                        : null);
    const ehColab = !!(sessao && sessao.categoria === 'colaborador');
    const showSec = k => !ehColab || colabSec === k;   // colaborador: só a sua seção
    const isAdmin = !ehColab && ['admin_geral','admin','admin_pelotao','admin_gp'].includes(nivel);
    // Gestão Operacional (Supervisão e Controle) = mesma regra da página: sem admin_gp.
    const podeGO = !ehColab && ['admin_geral','admin','admin_pelotao'].includes(nivel);
    // Permissões por item (MESMAS regras do secnav.js e das páginas — não afrouxar).
    const funcao = (sessao && sessao.funcao || '').toLowerCase().trim();
    const grup   = (sessao && sessao.grupamento_id || '').toUpperCase();
    const podeGestP3       = funcao === 'aux p3' || nivel === 'admin_geral'
      || (/(cmt|comandante)/.test(funcao) && /\bcia\b/.test(funcao));
    const podeGerenciarVtr = nivel === 'admin_geral' || funcao.indexOf('aux p4') === 0;
    const podeGerenciarTTA = nivel === 'admin_geral' || (funcao === 'aux p1' && grup === 'ADM');
    // Controle de Requisição Judicial: Aux P1 (qualquer GP), Admin Geral ou CMT da Cia.
    const podeReqJud = nivel === 'admin_geral'
      || /aux\s*p?\s*1/.test(funcao)
      || (/(cmt|comandante)/.test(funcao) && /\bcia\b/.test(funcao));
    // Seção SRAI (Controle de Autos de Infração): função contém "SRAI",
    // Admin Geral ou CMT da Cia. Espelha _srai_pode() do banco.
    const podeSrai = nivel === 'admin_geral'
      || /srai/.test(funcao)
      || (/(cmt|comandante)/.test(funcao) && /\bcia\b/.test(funcao));
    // Cartão de Aniversário (P5): Admin Geral, Admin Pelotão (Aux Pel), Aux P1, Aux P2, Cmt Pelotão, Cmt Cia.
    const podeCartao = (typeof podeCartaoAniversario === 'function')
      ? podeCartaoAniversario(sessao)
      : (nivel === 'admin_geral' || nivel === 'admin_pelotao' || /aux\s*p?\s*1/.test(funcao) || /aux\s*p?\s*2/.test(funcao)
         || (/(cmt|comandante)/.test(funcao) && (/\bcia\b/.test(funcao) || /pelot|\bpel\b/.test(funcao))));
    // Um item com req:'x' só aparece quando canReq['x'] for verdadeiro.
    const canReq = { gestP3: podeGestP3, vtr: podeGerenciarVtr, tta: podeGerenciarTTA, reqjud: podeReqJud, srai: podeSrai, cartao: podeCartao, divulg: podeCartao };
    const on = k => ativo===k ? ' active' : '';

    // Ícone pode ser um EMOJI ou um CAMINHO DE IMAGEM (ex.: assets/drone.png).
    const icoHTML = ic => /\.(png|jpe?g|svg|webp|gif)(\?|#|$)/i.test(ic||'')
      ? `<img src="${ic}" alt="" style="width:22px;height:22px;object-fit:contain;vertical-align:middle;box-sizing:border-box">`
      : (ic || '');
    // Aba com menu suspenso (mega): clicar no nome vai ao hub; passar o mouse
    // mostra os módulos daquela seção pra ir direto, de qualquer página.
    const tab = (k, href, rot) => {
      const itens = (MODULOS[k]||[])
        .filter(m => !m.req || canReq[m.req])   // esconde itens sem permissão (mesma regra dos cards)
        .map(m => {
        // Destino que muda por permissão: hGest quando canReq[reqGest], senão h.
        const href = (m.reqGest && canReq[m.reqGest] && m.hGest) ? m.hGest : m.h;
        return m.soon
        ? `<span class="tn-soon"><span class="tn-ic">${icoHTML(m.ic)}</span>${m.t}<em>em breve</em></span>`
        : m.sso
          // App externo com login único (SSO): leva o token da sessão no
          // fragmento (#) — o painel-3cia valida e entra sem pedir senha.
          ? `<a href="${m.h}${sessao&&sessao.token ? '/sso#t='+encodeURIComponent(sessao.token) : ''}" target="_blank" rel="noopener noreferrer"><span class="tn-ic">${icoHTML(m.ic)}</span>${m.t}<em style="margin-left:auto;font-style:normal;opacity:.6">↗</em></a>`
        : m.ext
          ? `<a href="${m.h}" target="_blank" rel="noopener noreferrer"><span class="tn-ic">${icoHTML(m.ic)}</span>${m.t}<em style="margin-left:auto;font-style:normal;opacity:.6">↗</em></a>`
          : `<a href="${href}"><span class="tn-ic">${icoHTML(m.ic)}</span>${m.t}</a>`;
        }).join('');
      return `<div class="topnav-item tn-has">
          <a class="topnav-link${on(k)}" href="${href}">${rot} <span class="chev">▾</span></a>
          <div class="topnav-dropdown tn-mega">${itens}</div>
        </div>`;
    };

    const nav = document.createElement('nav');
    nav.className = 'topnav';
    nav.id = 'topnav';
    nav.innerHTML = `
      <a class="topnav-link${on('meudia')}" href="inicio.html">☀️ MEU DIA</a>
      ${ehColab ? '' : `<a class="topnav-link${on('visaogeral')}" href="painel.html?tab=inicio">📊 VISÃO GERAL</a>`}
      ${showSec('p1') ? tab('p1','hub-p1.html','<span class="hubdot hub-p1"></span> RECURSOS HUMANOS') : ''}
      ${showSec('p2') ? tab('p2','hub-p2.html','<span class="hubdot hub-p2"></span> INTELIGÊNCIA') : ''}
      ${showSec('p3') ? tab('p3','hub-p3.html','<span class="hubdot hub-p3"></span> EMPREGO OPERACIONAL') : ''}
      ${showSec('p4') ? tab('p4','hub-p4.html','<span class="hubdot hub-p4"></span> APOIO LOGÍSTICO') : ''}
      ${showSec('srai') ? tab('srai','hub-srai.html','<span class="hubdot hub-srai"></span> RECURSOS DE AUTO DE INFRAÇÃO') : ''}
      ${showSec('p5') ? tab('p5','hub-p5.html','<span class="hubdot hub-p5"></span> COMUNICAÇÃO ORGANIZACIONAL') : ''}
      ${podeGO ? tab('go','hub-go.html','🎛️ GESTÃO OPERACIONAL') : ''}
      <div class="topnav-item" id="admTopnavItem" style="display:${isAdmin?'':'none'};">
        <div class="topnav-link${on('adm')}" data-dropdown="ddAdm">⚙ ADM <span class="chev">▾</span></div>
        <div class="topnav-dropdown" id="ddAdm">
          <a href="painel.html?tab=relatorios">📋 Relatórios</a>
          ${nivel==='admin_geral' ? '<a href="painel.html?tab=importacao">📥 Importação</a>' : ''}
          ${nivel==='admin_geral' ? '<a href="admin.html">⚙️ Administração</a>' : ''}
        </div>
      </div>`;

    // CSS do mega-menu (uma vez): abre no hover; itens com ícone; "em breve" apagado.
    if(!document.getElementById('tn-mega-css')){
      const st=document.createElement('style'); st.id='tn-mega-css';
      st.textContent =
        // Barra fixa ao rolar (fica no topo). Injetado aqui p/ vencer os
        // `.topnav{position:relative}` inline de cada página. z-index alto p/
        // ficar acima do conteúdo, abaixo dos modais (9999) e do hover (9990).
        '.topnav{position:sticky;top:0;z-index:900;}'+
        '.topnav-item:hover > .topnav-dropdown{display:block;}'+
        // Enquanto um mega-menu está aberto (hover), a barra sobe acima do conteúdo
        // da página (o painel POE/GDO Rural tem cards com z-index alto que tapavam o menu).
        '.topnav.tn-megaopen{z-index:9990;}'+
        '.topnav-dropdown.tn-mega{min-width:252px;z-index:9990;}'+
        '.topnav-dropdown a,.topnav-dropdown .tn-soon{display:flex;align-items:center;gap:8px;padding:9px 12px;font-size:12.5px;border-radius:6px;white-space:nowrap;}'+
        '.topnav-dropdown .tn-ic{width:18px;text-align:center;flex-shrink:0;}'+
        '.topnav-dropdown .tn-soon{color:var(--text-hint);cursor:default;}'+
        '.topnav-dropdown .tn-soon em{margin-left:auto;font-style:normal;font-size:9px;font-weight:700;text-transform:uppercase;letter-spacing:.4px;border:1px solid var(--border);border-radius:4px;padding:1px 5px;color:var(--text-hint);}';
      document.head.appendChild(st);
    }

    const header = document.querySelector('header');
    if (header && header.parentNode) {
      header.insertAdjacentElement('afterend', nav);
      // Fixa o header (brasões) e a barra no topo. Aplicado INLINE (não via CSS)
      // para vencer o `.topnav{position:relative}` que algumas páginas têm inline.
      header.style.position = 'sticky';
      header.style.top = '0';
      header.style.zIndex = '901';
      nav.style.position = 'sticky';
      nav.style.zIndex = '900';
      const ajustarTop = () => { nav.style.top = (header.offsetHeight || 0) + 'px'; };
      ajustarTop();
      window.addEventListener('resize', ajustarTop);
    } else {
      document.body.insertAdjacentElement('afterbegin', nav);
    }

    // Mega-menu (hover): eleva a barra acima do conteúdo enquanto aberto.
    nav.querySelectorAll('.topnav-item.tn-has').forEach(it => {
      it.addEventListener('mouseenter', () => nav.classList.add('tn-megaopen'));
      it.addEventListener('mouseleave', () => nav.classList.remove('tn-megaopen'));
    });

    // Dropdown (ADM)
    nav.querySelectorAll('.topnav-link[data-dropdown]').forEach(link => {
      link.addEventListener('click', (e) => {
        e.stopPropagation();
        const dd = document.getElementById(link.dataset.dropdown);
        const aberto = dd.classList.contains('open');
        document.querySelectorAll('.topnav-dropdown.open').forEach(d => d.classList.remove('open'));
        if (!aberto) dd.classList.add('open');
      });
    });
    document.addEventListener('click', () => {
      document.querySelectorAll('.topnav-dropdown.open').forEach(d => d.classList.remove('open'));
    });
  }

  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', montar);
  else montar();
})();
