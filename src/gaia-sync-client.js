/* ══════════════════════════════════════════════════════════════════════
   gaia-sync-client.js — "Atualizar do GAIA" em 1 clique (robô no servidor)
   ----------------------------------------------------------------------
   Usado pelo dashboard (gaia-fiscalizacao.html) e pela SRAI (srai.html).
   Chama a função de borda gaia-sync (login + gera + baixa o Relatório
   Unificado da 3ª Cia), recebe o xlsx, casa os Servidores com o efetivo e
   grava via gaia_importar. Cada militar (SRAI/Aux P3/Admin) cadastra a senha
   do GAIA uma vez — ela vai cifrada p/ o servidor; o painel nunca a guarda.

   Requer no page: XLSX (SheetJS), SB_AUTH_URL, SB_AUTH_KEY, sessao (token),
   e GRUPAMENTOS/efetivo via RPC. Expõe window.GaiaSync.atualizar({onOk}).
   ══════════════════════════════════════════════════════════════════════ */
(function(){
  'use strict';
  var FN = () => `${SB_AUTH_URL}/functions/v1/gaia-sync`;
  var H  = () => ({ apikey:SB_AUTH_KEY, Authorization:'Bearer '+SB_AUTH_KEY, 'Content-Type':'application/json' });
  var _e = s => String(s==null?'':s).replace(/[&<>"]/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c]));
  var EF = null;
  var MUNI3 = null;   // Set dos municípios da 3ª Cia (canônicos), p/ o filtro de autos de apoio

  async function _post(acao, extra){
    const r = await fetch(FN(), { method:'POST', headers:H(), body:JSON.stringify(Object.assign({ acao, token: sessao.token }, extra||{})) });
    let j=null; try{ j=await r.json(); }catch(e){}
    return { http:r.status, j:j||{} };
  }

  // ── casamento com o efetivo (mesma regra do dashboard) ──
  function _norm(s){ return String(s==null?'':s).normalize('NFD').replace(/[̀-ͯ]/g,'').toUpperCase().replace(/[^A-Z\s]/g,' ').replace(/\s+/g,' ').trim(); }
  function _toks(s){ return _norm(s).split(' ').filter(t=>t.length>=3); }
  function _numBR(x){ if(x==null||x==='') return 0; const s=String(x).trim(); if(/^\d+[.,]?\d*$/.test(s)&&!s.includes(',')&&(s.match(/\./g)||[]).length<=1){ const n=parseFloat(s); if(!isNaN(n)) return n; } const n=parseFloat(s.replace(/\./g,'').replace(',','.')); return isNaN(n)?0:n; }
  function _dataISO(v){ if(v==null||v==='') return ''; if(v instanceof Date){ const o=v.getTimezoneOffset(); return new Date(v.getTime()-o*60000).toISOString().slice(0,10); } const s=String(v).trim(); let m=s.match(/^(\d{2})\/(\d{2})\/(\d{4})/); if(m) return `${m[3]}-${m[2]}-${m[1]}`; m=s.match(/^(\d{4})-(\d{2})-(\d{2})/); if(m) return m[0]; return ''; }
  var GCOL={num_ai:'NUM_AI',af_vinculado:'AF_VINCULADO',num_ato_fisc:'NUM_ATO_FISC',municipio:'LOCAL_FISCALIZACAO_ATO',data_abertura:'DATA_ABERTURA_ATO',fiscalizado:'FISCALIZADO',doc_fiscalizado:'DOC_FISCALIZADO',nome_envolvido:'NOME_ENVOLVIDO',cpf_envolvido:'NUM_CPF_CNPJ_ENVOLVIDO',descricao_infracao:'DESCRICAO_INFRACAO',codigo_ai:'CODIGO',descricao_codigo:'DESCRICAO_CODIGO_AI',valor_multa_simples_ufemg:'VALOR_MULTA_SIMPLES_UFEMG',valor_multa_diaria_ufemg:'VALOR_MULTA_DIARIA_UFEMG',valor_advertencia_ufemg:'VALOR_ADVERTENCIA_UFEMG',agenda:'AGENDA',bioma:'BIOMA',porte:'PORTE',latitude:'LATITUDE',longitude:'LONGITUDE',status_af:'STATUS_AF',status_ai:'STATUS_AI',situacao_fiscalizacao:'SITUACAO_FISCALIZACAO',tipo_demanda:'TIPO_DEMANDA',demandante:'DEMANDANTE',operacao_vinculada:'OPERACAO_VINCULADA',nome_operacao:'NOME_OPERACAO',servidores:'Servidores',bem_apreendido:'BEM_APREENDIDO',valoracao_bem:'VALORACAO_BEM'};
  async function _efetivo(){ if(EF) return EF; try{ const r=await fetch(`${SB_AUTH_URL}/rest/v1/rpc/efetivo_listar`,{method:'POST',headers:H(),body:JSON.stringify({p_token:sessao.token,p_incluir_inativos:true})}); const j=await r.json(); EF=Array.isArray(j)?j:[]; }catch(e){ EF=[]; } return EF; }
  function _casar(nome){ const g=_toks(nome); if(!g.length) return null; const gs=new Set(g); let best=null,bn=0; for(const m of EF){ const mt=_toks(m.nome_completo); if(!mt.length) continue; let sh=0; for(const t of mt) if(gs.has(t)) sh++; const ex=_norm(m.nome_completo)===_norm(nome); if((ex||sh>=2)&&sh>bn){ best={matricula:m.matricula,nome:m.nome_completo,grupamento_id:m.grupamento_id}; bn=sh; } } return best; }
  // escopo pela UNIDADE do ato (referência à 3ª Cia) e nome do grupamento pelo Pel/Gp
  function _is3Cia(uni){ const n=String(uni||'').toUpperCase().replace(/[^0-9A-Z]/g,' ').replace(/\s+/g,' '); return /\b3 CIA PM MAMB\b/.test(n) || /\b3 CIA\b/.test(n); }
  // ── município da 3ª Cia (p/ autos de APOIO) — espelha mc_muni_norm/mc_muni_canon (db/165) ──
  function _muniNorm(s){ return String(s==null?'':s).normalize('NFD').replace(/[\u0300-\u036f]/g,'').toUpperCase().replace(/[^A-Z0-9]/g,''); }
  function _muniCanon(s){ const n=_muniNorm(s);
    if(n===_muniNorm('FELIZBURGO')) return _muniNorm('FELISBURGO');
    if(n===_muniNorm('ITABIRINHA DE MANTENA')) return _muniNorm('ITABIRINHA');
    return n; }
  // municipios_grupos (via vw_municipio_grupamento) contém SÓ municípios da 3ª Cia
  // → "está na view" = município da 3ª Cia. Carrega 1x (cliente); o servidor confere de novo.
  async function _muni3Cia(){ if(MUNI3) return MUNI3;
    try{ const r=await fetch(`${SB_AUTH_URL}/rest/v1/vw_municipio_grupamento?select=municipio_upper`,{headers:H()});
      const j=await r.json(); const s=new Set();
      (Array.isArray(j)?j:[]).forEach(x=>{ const c=_muniCanon(x&&x.municipio_upper); if(c) s.add(c); });
      MUNI3=s;
    }catch(e){ MUNI3=new Set(); }
    return MUNI3; }
  var _GPMAP=null;
  function _montarGpMap(){ _GPMAP=new Map(); (EF||[]).forEach(m=>{ const id=m.grupamento_id||''; const gp=(id.match(/(\d+)\s*GP/i)||[])[1], pel=(id.match(/(\d+)\s*PEL/i)||[])[1]; if(gp&&pel&&!_GPMAP.has(gp+'|'+pel)) _GPMAP.set(gp+'|'+pel,id); }); }
  function _grupDaUnidade(uni){ if(!uni) return null; const pel=(uni.match(/(\d+)\s*º?\s*Pel/i)||[])[1], gp=(uni.match(/(\d+)\s*º?\s*Gp/i)||[])[1]; if(!gp||!pel) return null; if(_GPMAP&&_GPMAP.has(gp+'|'+pel)) return _GPMAP.get(gp+'|'+pel); return gp+' GP / '+pel+' PEL / 3 Cia PM MAmb'; }

  // ── leitura tolerante de colunas/abas (acento/variação) ──
  function _na(s){ return String(s==null?'':s).normalize('NFD').replace(/[̀-ͯ]/g,'').toLowerCase().trim(); }
  function _sheet(wb, pref){ pref=_na(pref); const sn=wb.SheetNames.find(x=>_na(x).indexOf(pref)===0); return sn?XLSX.utils.sheet_to_json(wb.Sheets[sn],{defval:''}):[]; }
  function _g(row, needle){ needle=_na(needle); let k; for(k in row){ if(_na(k)===needle) return row[k]; } for(k in row){ if(_na(k).indexOf(needle)===0) return row[k]; } for(k in row){ if(_na(k).indexOf(needle)>=0) return row[k]; } return ''; }
  function _idxAto(rows){ const m=new Map(); rows.forEach(r=>{ const k=String(_g(r,'num_ato_fisc')||'').trim(); if(!k) return; (m.get(k)||m.set(k,[]).get(k)).push(r); }); return m; }
  var _MATMAP=null;
  function _montarMatMap(){ _MATMAP=new Map(); (EF||[]).forEach(m=>{ const d=String(m.matricula||'').replace(/\D/g,''); if(d&&!_MATMAP.has(d)) _MATMAP.set(d,m); }); }
  function _milEquipe(masp, nome){
    const d=String(masp||'').replace(/\D/g,'');
    const m = d && _MATMAP ? _MATMAP.get(d) : null;
    if(m) return {matricula:m.matricula, nome:m.nome_completo, grupamento_id:m.grupamento_id};
    const c = nome ? _casar(nome) : null; if(c) return c;
    return nome ? {matricula:(d||nome), nome:nome, grupamento_id:''} : null;   // mantém o integrante mesmo sem casar
  }

  async function _importarXlsx(buf, setSt){
    await _efetivo(); _montarGpMap(); _montarMatMap();
    const wb=XLSX.read(buf,{type:'array',cellDates:true});
    if(wb.SheetNames.length>3 && wb.SheetNames.some(s=>_na(s).indexOf('ato de fisc')===0)) return await _parseMultiaba(wb, setSt);
    return await _parseSingle(wb, setSt);
  }

  // ── MULTIABA (Gerar Relatório): junta as abas por NUM_ATO_FISC ──
  async function _parseMultiaba(wb, setSt, opts){
    var _apoio=!!(opts&&opts.apoio);
    const atos=_sheet(wb,'ato de fisc');
    const equipe=_idxAto(_sheet(wb,'equipe'));
    const ais=_idxAto(_sheet(wb,'auto de infra'));
    const atv=_idxAto(_sheet(wb,'atividade'));
    const env=_idxAto(_sheet(wb,'envolvido'));
    const dem=_idxAto(_sheet(wb,'tipo de demanda'));
    const apr=_idxAto(_sheet(wb,'apreens'));
    const anx=_idxAto(_sheet(wb,'anexo'));   // REDS (NUMERACAO_DOCUMENTO) + bioma
    const cien=_idxAto(_sheet(wb,'cientific'));   // tipo/status de cientificação
    const notf=_idxAto(_sheet(wb,'auto de notific'));   // Auto de Notificação (prazos, local, responsável)
    setSt(`Lidos ${atos.length} atos de fiscalização…`);
    const fisc=[]; const payload=[]; const notif=[]; let fora=0;
    for(const a of atos){
      const num=String(_g(a,'num_ato_fisc')||'').trim(); if(!num) continue;
      const uni=String(_g(a,'unidade do respons')||_g(a,'unidade')||'').trim();
      const municipio=String(_g(a,'local_fiscalizacao')||'').trim();
      if(_apoio){
        // APOIO: só autos de OUTRAS Cias (o 221 já trouxe os da 3ª Cia) lavrados
        // em MUNICÍPIO da 3ª Cia (vínculo pela área, não pela lotação do militar).
        if(_is3Cia(uni)){ fora++; continue; }
        // Filtro de município no cliente é só OTIMIZAÇÃO; o servidor (gaia_apoio_importar)
        // confere de novo. Se o set não carregou (MUNI3 vazio), NÃO descarta — deixa o
        // servidor decidir, senão um erro de carga esconderia todos os autos de apoio.
        if(MUNI3 && MUNI3.size>0 && !MUNI3.has(_muniCanon(municipio))){ fora++; continue; }
      } else {
        if(uni && !_is3Cia(uni)){ fora++; continue; }
      }
      const mil=[]; const seen=new Set();
      (equipe.get(num)||[]).forEach(e=>{ const m=_milEquipe(_g(e,'masp'), _g(e,'nome_integrante')||_g(e,'nome')); if(m){ const key=m.matricula||m.nome; if(!seen.has(key)){ seen.add(key); mil.push(m); } } });
      const gu=_grupDaUnidade(uni);
      // APOIO: lavrador é de outra Cia → NÃO usar a lotação dele; a ÁREA (grupamento)
      // é resolvida pelo município no servidor (srai_ai_listar / vw_municipio_grupamento).
      const grps = _apoio ? [] : (gu?[gu]:[...new Set(mil.map(m=>m.grupamento_id).filter(Boolean))]);
      const atvR=(atv.get(num)||[])[0]||{}, demR=(dem.get(num)||[])[0]||{}, envR=(env.get(num)||[])[0]||{}, aprR=(apr.get(num)||[])[0]||{};
      const aiRows=ais.get(num)||[]; const ai0=aiRows[0]||{};
      const anxRows=anx.get(num)||[];
      // REDS do anexo: prioriza a linha cujo TIPO é "REDS/Boletim de Ocorrência"
      // (coluna TIPO_DOCUMENTO_ANEXO), normaliza espaços e aceita o formato
      // AAAA-NNNNNNNNN-NNN. Fallback: qualquer NUMERACAO_DOCUMENTO com cara de
      // REDS (planilhas antigas em que o TIPO não vinha preenchido).
      const _redsFmt=v=>/^\d{4}-\d{9}-\d{3}$/.test(v);
      const _anxReds=anxRows.map(x=>({
        tipo:_na(_g(x,'tipo_documento_anexo')||_g(x,'tipo_documento')||''),
        num:String(_g(x,'numeracao_documento')||'').replace(/\s+/g,'').trim()
      }));
      const reds=((_anxReds.find(r=>/reds|boletim/.test(r.tipo) && r.num)||{}).num)
                 || (_anxReds.map(r=>r.num).find(_redsFmt)) || '';
      const bioma=(anxRows.map(x=>String(_g(x,'bioma')||'').trim()).find(Boolean))||String(_g(atvR,'bioma')||'').trim();
      const cienRows=cien.get(num)||[];
      // aba Cientificação inteira (todas as linhas do ato)
      const _dc=r=>({
        id:String(_g(r,'id_cientificacao')||'').trim(), num_doc:String(_g(r,'num_doc_cientificado')||'').trim(),
        tipo_doc:String(_g(r,'tipo_doc_cientificado')||'').trim(), nome:String(_g(r,'nome_cientificado')||'').trim(),
        cpf_cnpj:String(_g(r,'cpf_cnpj_cientificado')||'').trim(), adesao_previa:String(_g(r,'adesao_previa')||'').trim(),
        envolvimento:String(_g(r,'tipo_envolvimento')||'').trim(), tipo:String(_g(r,'tipo_cientificacao')||'').trim(),
        abertura:_dataISO(_g(r,'data_abertura_cientificacao')), conclusao:_dataISO(_g(r,'data_conclusao_cientificacao')),
        envio_termo:_dataISO(_g(r,'data_envio_termo')), rastreamento:String(_g(r,'codigo_rastreamento')||'').trim(),
        recebimento_termo:_dataISO(_g(r,'data_recebimento_termo')), comprovante:String(_g(r,'comprovante_anexado')||'').trim(),
        acesso_previo:_dataISO(_g(r,'acesso'))||String(_g(r,'acesso')||'').trim(), correspondencia_entregue:String(_g(r,'correspondencia_entregue')||'').trim(),
        publicacao_diario:_dataISO(_g(r,'data_publicacao_diario')), status:String(_g(r,'status_cientificacao')||'').trim()
      });
      const cientificacoes=cienRows.map(_dc);
      // cientificação "principal": a concluída, senão a primeira — para auto-preencher a postagem/cientificação no SRAI
      const cienR=cientificacoes.find(c=>c.conclusao)||cientificacoes[0]||{};
      const tipoCien=cienR.tipo||(cientificacoes.map(c=>c.tipo).find(Boolean))||'';
      const statCien=cienR.status||'';
      const cpGaia=cienR.rastreamento||'';
      const dpGaia=cienR.envio_termo||'';
      const dcGaia=cienR.conclusao||cienR.recebimento_termo||'';
      const base={
        num_ato_fisc:num, numero_reds:reds, municipio:String(_g(a,'local_fiscalizacao')||'').trim(),
        data_abertura:_dataISO(_g(a,'data_abertura')), situacao_fiscalizacao:String(_g(a,'situacao_fiscalizacao')||'').trim(),
        operacao_vinculada:String(_g(a,'operacao_vinculada')||'').trim(), nome_operacao:String(_g(a,'nome_operacao')||'').trim(),
        tipo_demanda:String(_g(demR,'tipo_demanda')||'').trim(), demandante:String(_g(demR,'demandante')||'').trim(),
        agenda:String(_g(atvR,'agenda')||'').trim(), bioma:bioma, porte:String(_g(atvR,'porte')||'').trim(),
        latitude:(_g(atvR,'latitude')===''?'':String(_numBR(_g(atvR,'latitude')))), longitude:(_g(atvR,'longitude')===''?'':String(_numBR(_g(atvR,'longitude')))),
        bem_apreendido:String(_g(aprR,'bem_apreendido')||'').trim(), militares:mil, grupamentos:grps,
        apoio_externo:_apoio, unidade_responsavel:uni,
        raw:{tipo_cientificacao:tipoCien, status_cientificacao:statCien, codigo_postagem:cpGaia, data_postagem:dpGaia, data_cientificacao:dcGaia, data_conclusao_ato:_dataISO(_g(a,'data_conclusao_do_ato')||_g(a,'data_conclusao')||''), cientificacoes:cientificacoes}
      };
      if(!_apoio) fisc.push(Object.assign({}, base, {
        num_ai:String(_g(ai0,'num_ai')||'').trim(),
        fiscalizado:String(_g(ai0,'fiscalizado')||_g(envR,'nome_envolvido')||'').trim(),
        doc_fiscalizado:String(_g(ai0,'doc_fiscalizado')||_g(envR,'cpf')||'').trim(),
        descricao_infracao:String(_g(ai0,'descricao_infracao')||'').trim(),
        af_vinculado:String(_g(ai0,'af_vinculado')||'').trim(), status_af:'', status_ai:String(_g(ai0,'status_ai')||'').trim()
      }));
      for(const ai of aiRows){
        const numai=String(_g(ai,'num_ai')||'').trim(); if(!numai) continue;
        payload.push(Object.assign({}, base, {
          num_ai:numai, af_vinculado:String(_g(ai,'af_vinculado')||'').trim(),
          data_ai:_dataISO(_g(ai,'data_lavratura_ai')),   // data da LAVRATURA do Auto de Infração (coluna DATA_LAVRATURA_AI)
          fiscalizado:String(_g(ai,'fiscalizado')||'').trim(), doc_fiscalizado:String(_g(ai,'doc_fiscalizado')||'').trim(),
          nome_envolvido:String(_g(envR,'nome_envolvido')||'').trim(), cpf_envolvido:String(_g(envR,'cpf')||'').trim(),
          descricao_infracao:String(_g(ai,'descricao_infracao')||'').trim(), codigo_ai:String(_g(ai,'codigo')||'').trim(),
          descricao_codigo:String(_g(ai,'descricao_codigo')||'').trim(),
          valor_multa_simples_ufemg:(_g(ai,'valor_multa_simples')===''?'':String(_numBR(_g(ai,'valor_multa_simples')))),
          valor_multa_diaria_ufemg:(_g(ai,'valor_multa_diaria')===''?'':String(_numBR(_g(ai,'valor_multa_diaria')))),
          valor_advertencia_ufemg:(_g(ai,'valor_advertencia')===''?'':String(_numBR(_g(ai,'valor_advertencia')))),
          status_af:'', status_ai:String(_g(ai,'status_ai')||'').trim(), valoracao_bem:''
        }));
      }
      // Auto(s) de Notificação deste ato.
      //  Chave: NUM_AUTO_NOT (coluna B) — NÃO "num_notificacao".
      //  Os prazos NÃO são fixos: vêm EM DIAS de CADA linha —
      //    coluna I PRAZO_REG  = prazo regulamentar
      //    coluna J PRAZO_COMP = prazo complementar (dado pelo militar; pode faltar)
      //  Datas absolutas a partir da DATA_NOTIFICACAO:
      //    prazo de regularização = DATA_NOTIFICACAO + PRAZO_REG
      //    prazo de comprovação   = DATA_NOTIFICACAO + PRAZO_REG + PRAZO_COMP
      //  Sem complementar (J vazio) → comprovação = DATA_NOTIFICACAO + PRAZO_REG.
      const _addDias=(iso,d)=>{ if(!iso || !(d>=0)) return ''; const dt=new Date(iso+'T12:00:00'); if(isNaN(dt)) return ''; dt.setDate(dt.getDate()+d); return dt.toISOString().slice(0,10); };
      if(!_apoio) for(const nt of (notf.get(num)||[])){
        const numnot=String(_g(nt,'num_auto_not')||_g(nt,'num_notificacao')||'').trim(); if(!numnot) continue;
        const respNome=String(_g(nt,'responsavel_lavratura')||'').trim();
        const respMil=respNome?_casar(respNome):null;
        const dNotIso=_dataISO(_g(nt,'data_notificacao')||_g(nt,'data_lavratura')||'')||'';
        const regDias=parseInt(String(_g(nt,'prazo_reg')||'').replace(/\D/g,''),10);
        const compDias=parseInt(String(_g(nt,'prazo_comp')||'').replace(/\D/g,''),10)||0;  // J ausente → 0
        const prazoRegAbs  = (dNotIso && regDias>=0) ? _addDias(dNotIso, regDias) : '';
        const prazoCompAbs = (dNotIso && regDias>=0) ? _addDias(dNotIso, regDias+compDias) : '';
        notif.push({
          num_notificacao:numnot, num_ato_fisc:num, numero_reds:reds,
          fiscalizado:String(_g(nt,'fiscalizado')||_g(ai0,'fiscalizado')||_g(envR,'nome_envolvido')||'').trim(),
          doc_fiscalizado:String(_g(ai0,'doc_fiscalizado')||_g(envR,'cpf')||'').trim(),
          municipio:String(_g(nt,'local_lavratura')||_g(a,'local_fiscalizacao')||'').trim(),
          data_notificacao:dNotIso||_dataISO(_g(a,'data_abertura')),
          prazo_reg:prazoRegAbs,
          prazo_comp:prazoCompAbs,
          local_apresentacao:String(_g(nt,'local_apresentacao_comprovacao')||'').trim(),
          descricao_not:String(_g(nt,'descricao_not')||_g(nt,'determinacao')||'').trim(),
          local_lavratura:String(_g(nt,'local_lavratura')||'').trim(),
          responsavel_lavratura:respNome,
          responsavel_matricula:respMil?respMil.matricula:'',
          militares:mil, grupamentos:grps,
          raw:{ status_not:String(_g(nt,'status_not')||'').trim(), af_vinculado:String(_g(nt,'af_vinculado')||'').trim(),
                representante:String(_g(nt,'representante')||'').trim(), determinacao:String(_g(nt,'determinacao')||'').trim(),
                prazo_reg_dias:(isNaN(regDias)?null:regDias), prazo_comp_dias:(isNaN(compDias)?null:compDias) }
        });
      }
    }
    if(_apoio){ return await _gravarApoio(payload, fora, atos.length, setSt); }
    if(!fisc.length && !payload.length && !notif.length){ setSt('Nenhum ato da 3ª Cia encontrado.'); return {ins:0,upd:0,encontrados:0,fisc:0,notif:0,semMil:fora,lidas:atos.length}; }
    return await _gravar(fisc, payload, notif, fora, atos.length, setSt);
  }

  // ── legado: UNIFICADO (uma aba só, colunas GCOL) ──
  async function _parseSingle(wb, setSt){
    const ws=wb.Sheets[wb.SheetNames.find(n=>/ato/i.test(n))||wb.SheetNames[0]];
    const rows=XLSX.utils.sheet_to_json(ws,{defval:''});
    const UNICOL = rows.length ? (Object.keys(rows[0]).find(k=>/unidade/i.test(k)&&/respons/i.test(k)) || Object.keys(rows[0]).find(k=>/unidade/i.test(k))) : null;
    setSt(`Lidas ${rows.length} linhas…`);
    const payload=[]; const fisc=[]; let fora=0;
    for(const row of rows){
      const uni = UNICOL ? String(row[UNICOL]||'').trim() : '';
      if(uni && !_is3Cia(uni)){ fora++; continue; }
      const serv=String(row[GCOL.servidores]||'').trim();
      const mil=[]; const seen=new Set();
      serv.split('|').map(s=>s.trim()).filter(Boolean).forEach(n=>{ const m=_casar(n); if(m&&!seen.has(m.matricula)){ seen.add(m.matricula); mil.push(m); } });
      const gu=_grupDaUnidade(uni);
      const grps = gu ? [gu] : [...new Set(mil.map(m=>m.grupamento_id).filter(Boolean))];
      const o={militares:mil,grupamentos:grps,raw:{}};
      for(const k in GCOL){ let v=row[GCOL[k]]; if(k==='data_abertura') v=_dataISO(v); else if(/ufemg|latitude|longitude/.test(k)) v=(v===''?'':String(_numBR(v))); else v=(v==null?'':String(v).trim()); o[k]=v; }
      { const _ck=Object.keys(row).find(k=>/conclus/i.test(k)&&/ato/i.test(k))||Object.keys(row).find(k=>/data.*conclus/i.test(k)); o.raw.data_conclusao_ato=_ck?_dataISO(row[_ck]||''):''; }
      if(o.num_ato_fisc) fisc.push(o);
      if(o.num_ai) payload.push(o);
    }
    if(!payload.length && !fisc.length){ setSt(`Nenhum ato da 3ª Cia (${rows.length} lidas).`); return {ins:0,upd:0,encontrados:0,fisc:0,semMil:fora,lidas:rows.length}; }
    return await _gravar(fisc, payload, [], fora, rows.length, setSt);
  }

  // ── grava: gaia_fiscalizacoes (todos) + gaia_atos (com AI) + gaia_notificacoes ──
  async function _gravar(fisc, payload, notif, fora, lidas, setSt){
    for(let i=0;i<fisc.length;i+=200){
      const r=await fetch(`${SB_AUTH_URL}/rest/v1/rpc/gaia_fisc_importar`,{method:'POST',headers:H(),body:JSON.stringify({p_token:sessao.token,p_linhas:fisc.slice(i,i+200)})});
      const j=await r.json(); if(!r.ok||j.ok===false) throw new Error((j&&(j.message||j.erro))||('HTTP '+r.status));
      setSt(`Gravando fiscalizações… ${Math.min(i+200,fisc.length)}/${fisc.length}`);
    }
    let ins=0,upd=0;
    for(let i=0;i<payload.length;i+=200){
      const r=await fetch(`${SB_AUTH_URL}/rest/v1/rpc/gaia_importar`,{method:'POST',headers:H(),body:JSON.stringify({p_token:sessao.token,p_linhas:payload.slice(i,i+200)})});
      const j=await r.json(); if(!r.ok||j.ok===false) throw new Error((j&&(j.message||j.erro))||('HTTP '+r.status));
      ins+=j.inseridos||0; upd+=j.atualizados||0; setSt(`Gravando autos… ${Math.min(i+200,payload.length)}/${payload.length}`);
    }
    // Notificações: tolerante a falha — se a migração db/268 (gaia_notif_importar)
    // ainda não estiver aplicada, NÃO quebra o import de autos/fiscalizações.
    notif=notif||[]; let nIns=0,nUpd=0, notifErr='';
    for(let i=0;i<notif.length;i+=200){
      try{
        const r=await fetch(`${SB_AUTH_URL}/rest/v1/rpc/gaia_notif_importar`,{method:'POST',headers:H(),body:JSON.stringify({p_token:sessao.token,p_linhas:notif.slice(i,i+200)})});
        const j=await r.json(); if(!r.ok||j.ok===false) throw new Error((j&&(j.message||j.erro))||('HTTP '+r.status));
        nIns+=j.inseridos||0; nUpd+=j.atualizados||0; setSt(`Gravando notificações… ${Math.min(i+200,notif.length)}/${notif.length}`);
      }catch(e){ notifErr=String(e&&e.message||e); break; }
    }
    if(notifErr) try{ console.warn('[GaiaSync] notificações não gravadas:', notifErr); }catch(_){}
    return {ins,upd,encontrados:payload.length,fisc:fisc.length,notif:notif.length,notifIns:nIns,notifUpd:nUpd,notifErr,semMil:fora,lidas};
  }

  // ── APOIO: grava SÓ os autos de infração (gaia_atos) via gaia_apoio_importar.
  //  NÃO toca gaia_fiscalizacoes (P3) nem notificações. O servidor confere de novo
  //  se o município é da 3ª Cia (defense-in-depth) e devolve 'ignorados'. ──
  async function _gravarApoio(payload, fora, lidas, setSt){
    let ins=0,upd=0,ign=0;
    for(let i=0;i<payload.length;i+=200){
      const r=await fetch(`${SB_AUTH_URL}/rest/v1/rpc/gaia_apoio_importar`,{method:'POST',headers:H(),body:JSON.stringify({p_token:sessao.token,p_linhas:payload.slice(i,i+200)})});
      const j=await r.json(); if(!r.ok||j.ok===false) throw new Error((j&&(j.message||j.erro))||('HTTP '+r.status));
      ins+=j.inseridos||0; upd+=j.atualizados||0; ign+=j.ignorados||0;
      setSt(`Gravando autos de apoio… ${Math.min(i+200,payload.length)}/${payload.length}`);
    }
    return {ins,upd,ign,enc:payload.length,semMil:fora,lidas};
  }
  async function _importarApoio(buf, setSt){
    await _efetivo(); _montarGpMap(); _montarMatMap(); await _muni3Cia();
    const wb=XLSX.read(buf,{type:'array',cellDates:true});
    if(!(wb.SheetNames.length>3 && wb.SheetNames.some(s=>_na(s).indexOf('ato de fisc')===0))){ setSt('Arquivo de apoio sem as abas esperadas.'); return {ins:0,upd:0,ign:0,enc:0}; }
    return await _parseMultiaba(wb, setSt, {apoio:true});
  }

  // ── UI (modal próprio, injetado) ──
  function _ui(){
    if(document.getElementById('gsync-ov')) return;
    const css=document.createElement('style');
    css.textContent='#gsync-ov{position:fixed;inset:0;background:rgba(0,0,0,.6);z-index:100000;display:none;align-items:center;justify-content:center}#gsync-ov.on{display:flex}#gsync-bx{background:var(--bg-card,#1e1e1e);border:1px solid var(--border,#333);border-radius:14px;max-width:440px;width:92vw;padding:20px;color:var(--text-white,#eee);font:14px system-ui,Arial}#gsync-bx h3{margin:0 0 6px;color:var(--gold,#c9a84a);font-size:17px}#gsync-bx .sub{font-size:12.5px;color:var(--text-muted,#aaa);margin-bottom:12px}#gsync-bx label{display:block;font-size:11px;text-transform:uppercase;letter-spacing:.4px;color:var(--gold,#c9a84a);font-weight:700;margin:10px 0 5px}#gsync-bx input{width:100%;box-sizing:border-box;background:var(--bg-input,#161616);border:1px solid var(--border-mid,#3a3a3a);border-radius:7px;padding:9px 11px;color:var(--text-white,#eee);font-size:14px}#gsync-bx .row{display:flex;gap:8px;justify-content:flex-end;margin-top:16px}#gsync-bx button{padding:9px 15px;border-radius:8px;border:1px solid var(--border-mid,#3a3a3a);background:var(--bg-input,#161616);color:var(--text-white,#eee);cursor:pointer;font-size:13px}#gsync-bx button.gold{background:var(--gold,#c9a84a);color:#1a1a1a;border-color:var(--gold,#c9a84a);font-weight:700}#gsync-msg{font-size:13px;line-height:1.5;white-space:pre-line;margin-top:6px}#gsync-bar{height:8px;background:var(--bg-input,#161616);border-radius:6px;overflow:hidden;margin-top:12px;display:none}#gsync-bar>i{display:block;height:100%;width:30%;background:var(--gold,#c9a84a);animation:gsyncind 1.1s linear infinite}@keyframes gsyncind{0%{margin-left:-30%}100%{margin-left:100%}}';
    document.head.appendChild(css);
    const ov=document.createElement('div'); ov.id='gsync-ov'; ov.innerHTML='<div id="gsync-bx"></div>';
    document.body.appendChild(ov);
  }
  function _open(html){ _ui(); document.getElementById('gsync-bx').innerHTML=html; document.getElementById('gsync-ov').classList.add('on'); }
  function _close(){ const o=document.getElementById('gsync-ov'); if(o) o.classList.remove('on'); }
  function _msg(t){ const m=document.getElementById('gsync-msg'); if(m) m.innerHTML=t; }
  function _busy(on){ const b=document.getElementById('gsync-bar'); if(b) b.style.display=on?'block':'none'; }

  function _telaProgresso(){
    _open('<h3>🔄 Atualizar do GAIA</h3><div class="sub">Atualização automática no servidor — login, geração e importação, sem você abrir o GAIA.</div><div id="gsync-msg">Conectando ao GAIA…</div><div id="gsync-bar"><i></i></div><div class="row"><button onclick="GaiaSync._close()">Fechar</button></div>');
    _busy(true);
  }
  var _credModo='novo';   // 'novo' (1º acesso / sem credencial) | 'editar' (atualizar/corrigir)
  function _telaCadastro(aviso, modo){
    _credModo = modo || 'novo';
    const editar = _credModo==='editar';
    const titulo = editar ? '🔐 Atualizar / corrigir acesso do GAIA' : '🔐 Cadastrar acesso do GAIA';
    const sub = editar
      ? 'Mudou sua senha no GAIA, ou digitou errado antes? Informe de novo seu CPF e a <b>senha atual</b> do portal. O painel confere no GAIA antes de salvar e guarda a senha <b>cifrada</b> — nunca a exibe.'
      : 'Sua credencial do portal GAIA (CPF + senha) para a atualização automática por você. A senha vai <b>cifrada</b> para o servidor — o painel nunca a guarda nem exibe.';
    const btnLbl = editar ? 'Salvar novo acesso' : 'Salvar e atualizar';
    _open('<h3>'+titulo+'</h3><div class="sub">'+sub+'</div>'
      +(aviso?`<div class="sub" style="color:var(--warn,#ffb74d)">${_e(aviso)}</div>`:'')
      +'<label>CPF</label><input id="gsync-cpf" inputmode="numeric" placeholder="000.000.000-00" autocomplete="off">'
      +'<label>Senha do GAIA</label>'
      +'<div style="position:relative">'
        +'<input id="gsync-sen" type="password" placeholder="sua senha do portal" autocomplete="off" style="padding-right:44px">'
        +'<button type="button" id="gsync-eye" onclick="GaiaSync._toggleSenha()" title="Mostrar/ocultar senha" aria-label="Mostrar senha" style="position:absolute;right:4px;top:50%;transform:translateY(-50%);border:0;background:transparent;padding:4px 8px;cursor:pointer;font-size:17px;line-height:1;color:var(--text-muted,#aaa)">👁</button>'
      +'</div>'
      +'<div id="gsync-msg" style="color:var(--warn,#ffb74d)"></div>'
      +'<div class="row"><button onclick="GaiaSync._close()">Cancelar</button><button class="gold" onclick="GaiaSync._salvar()">'+btnLbl+'</button></div>');
  }

  var _pend=null; // {onOk, de, ate}
  function _telaPeriodo(opts){
    _pend=opts||{};
    var ano=new Date().getFullYear();
    var hoje=new Date(Date.now()-3*3600*1000).toISOString().slice(0,10);
    _open('<h3>🔄 Atualizar do GAIA</h3><div class="sub">Escolha o período dos atos a importar (pela <b>data de abertura do ato</b>). Reimportar é seguro — atualiza o que já existe e traz os novos.</div>'
      +'<label>De</label><input id="gsync-de" type="date" value="'+ano+'-01-01">'
      +'<label>Até</label><input id="gsync-ate" type="date" value="'+hoje+'">'
      +'<div id="gsync-msg" style="color:var(--warn,#ffb74d)"></div>'
      +'<div style="margin-top:12px;padding-top:10px;border-top:1px solid var(--border-mid,#3a3a3a);font-size:11.5px;color:var(--text-muted,#aaa)">Mudou a senha no GAIA ou cadastrou errado? <a href="javascript:void(0)" onclick="GaiaSync.alterarCredencial()" style="color:var(--gold,#c9a84a);font-weight:700;text-decoration:underline">🔐 Atualizar meu acesso</a></div>'
      +'<div class="row"><button onclick="GaiaSync._close()">Cancelar</button><button class="gold" onclick="GaiaSync._irPeriodo()">Atualizar</button></div>');
  }
  function _irPeriodo(){
    var de=document.getElementById('gsync-de').value, ate=document.getElementById('gsync-ate').value;
    if(!de||!ate){ _msg('Informe o período.'); return; }
    if(de>ate){ _msg('A data inicial não pode ser maior que a final.'); return; }
    _pend.de=de; _pend.ate=ate; _executar(_pend);
  }
  async function _salvar(){
    const cpf=(document.getElementById('gsync-cpf').value||'').trim();
    const sen=(document.getElementById('gsync-sen').value||'');
    if(cpf.replace(/\D/g,'').length!==11){ _msg('Informe um CPF válido.'); return; }
    if(sen.length<3){ _msg('Informe a senha.'); return; }
    _msg('Conferindo no GAIA e salvando…');
    const { http, j } = await _post('salvar_cred', { cpf, senha: sen });
    if(http!==200 || j.ok===false){ _msg('❌ '+(j.erro||('Erro '+http))); return; }
    if(_credModo==='editar'){
      // atualização/correção: confirma e oferece atualizar agora (sem forçar)
      _open('<h3>✅ Acesso atualizado</h3><div class="sub">Sua credencial do GAIA foi conferida e salva com sucesso. Você já pode atualizar os dados do GAIA quando quiser.</div>'
        +'<div class="row"><button onclick="GaiaSync._close()">Fechar</button><button class="gold" onclick="GaiaSync._irAtualizar()">Atualizar do GAIA agora</button></div>');
      return;
    }
    _telaProgresso(); _executar(_pend);
  }
  function _irAtualizar(){ _telaPeriodo(_pend||{}); }
  // Mostrar/ocultar a senha digitada (conferência).
  function _toggleSenha(){
    const i=document.getElementById('gsync-sen'), b=document.getElementById('gsync-eye');
    if(!i) return;
    const mostrar = i.type==='password';
    i.type = mostrar ? 'text' : 'password';
    if(b){ b.textContent = mostrar ? '🙈' : '👁'; b.setAttribute('aria-label', mostrar ? 'Ocultar senha' : 'Mostrar senha'); }
    try{ i.focus(); }catch(e){}
  }

  // Mostra erro da sincronização e, se parecer problema de credencial, oferece correção.
  function _erroSync(erro){
    _busy(false);
    const txt=String(erro||'Erro');
    _msg('❌ '+_e(txt));
    const credFail=/login|senha|credenc|autentic|recadastr|recusad|inv[aá]lid|usu[aá]rio|401|403|428|502/i.test(txt);
    const bx=document.getElementById('gsync-bx'); const row=bx&&bx.querySelector('.row');
    if(row) row.innerHTML = credFail
      ? '<button onclick="GaiaSync._close()">Fechar</button><button class="gold" onclick="GaiaSync.alterarCredencial()">🔐 Corrigir meu acesso</button>'
      : '<button onclick="GaiaSync._close()">Fechar</button>';
  }

  async function _executar(opts){
    _pend=opts||{}; _telaProgresso();
    try{
      _msg('Gerando o Relatório Unificado da 3ª Cia no GAIA…');
      let r=await _post('sincronizar', {de:_pend.de, ate:_pend.ate});
      if(r.http===428 || (r.j&&r.j.precisaCadastrar)){ _busy(false); _telaCadastro('Cadastre seu acesso do GAIA para continuar.'); return; }
      if(r.http!==200 || r.j.ok===false){ _erroSync(r.j.erro||('Erro '+r.http)); return; }
      // ainda gerando? faz poll chamando 'baixar' com o ticket
      let tentativas=0; const ticket=r.j.ticket;
      while(r.j.pronto===false && tentativas<40){
        tentativas++; _msg(`Gerando no GAIA… (${r.j.status||'processando'})`);
        await new Promise(s=>setTimeout(s,4000));
        r=await _post('baixar', { ticket });
        if(r.http!==200 || r.j.ok===false){ _erroSync(r.j.erro||('Erro '+r.http)); return; }
      }
      if(!r.j.xlsxBase64){ _busy(false); _msg('❌ O relatório não ficou pronto a tempo. Tente de novo em instantes.'); return; }
      _msg('Relatório recebido. Importando…');
      const bin=atob(r.j.xlsxBase64); const buf=new Uint8Array(bin.length); for(let i=0;i<bin.length;i++) buf[i]=bin.charCodeAt(i);
      const res=await _importarXlsx(buf.buffer, _msg);
      _busy(false);
      _msg(`✅ <b>Atualizado!</b> ${res.ins||0} novos, ${res.upd||0} atualizados (${res.encontrados||0} da 3ª Cia; ${res.semMil||0} fora da Cia).`);
      try{ if(_pend&&_pend.onOk) _pend.onOk(res); }catch(e){}
      // NB: o comparativo das 7 Cias é um caminho SEPARADO (importação do arquivo do
      // BPM inteiro, GaiaSync.atualizar7Cias) — não roda aqui, para manter o update
      // da 3ª Cia rápido e independente.
    }catch(e){ _busy(false); _msg('❌ '+(e&&e.message?e.message:e)); }
  }

  // ══════════════════════════════════════════════════════════════════════
  //  ATUALIZAR COM APOIO — 3ª Cia (221) + autos de infração de APOIO (BPM 218,
  //  filtrados por MUNICÍPIO da 3ª Cia). Um clique; pede o período. A 2ª fase
  //  reusa a divisão adaptativa (igual às 7 Cias) porque o BPM é grande.
  //  Grava os autos de apoio em gaia_atos (Controle/dashboard de autos) —
  //  NÃO toca gaia_fiscalizacoes (Emprego Operacional do P3).
  // ══════════════════════════════════════════════════════════════════════
  var _apoioBig=false;
  function _telaPeriodoApoio(opts){
    _pend=opts||{}; _apoioBig=false;
    var ano=new Date().getFullYear();
    var hoje=new Date(Date.now()-3*3600*1000).toISOString().slice(0,10);
    _open('<h3>🔄 Atualizar do GAIA (com apoio)</h3><div class="sub">Atualiza a <b>3ª Cia</b> e ainda busca <b>autos de infração lavrados em municípios da 3ª Cia por militares de outras Cias</b> (apoio em operação). A busca de apoio gera o relatório do BPM inteiro e pode <b>demorar</b> (~1–2 min por mês do período); se for grande, ela divide sozinha.</div>'
      +'<label>De</label><input id="gsync-de" type="date" value="'+ano+'-01-01">'
      +'<label>Até</label><input id="gsync-ate" type="date" value="'+hoje+'">'
      +'<div id="gsync-msg" style="color:var(--warn,#ffb74d)"></div>'
      +'<div class="row"><button onclick="GaiaSync._close()">Cancelar</button><button class="gold" onclick="GaiaSync._irApoio()">Atualizar com apoio</button></div>');
  }
  function _irApoio(){
    var de=document.getElementById('gsync-de').value, ate=document.getElementById('gsync-ate').value;
    if(!de||!ate){ _msg('Informe o período.'); return; }
    if(de>ate){ _msg('A data inicial não pode ser maior que a final.'); return; }
    var dias=_diffDias(de,ate);
    if(dias>62 && !_apoioBig){
      _apoioBig=true;
      _msg('⚠️ Período longo ('+dias+' dias). A varredura do BPM é pesada e pode sobrecarregar o banco — o recomendado é até ~2 meses por vez. Clique de novo em "Atualizar com apoio" para prosseguir mesmo assim, ou reduza o período.');
      return;
    }
    _apoioBig=false;
    _executarComApoio(de,ate);
  }
  async function _executarComApoio(de, ate){
    _open('<h3>🔄 Atualizar do GAIA (com apoio)</h3><div class="sub">Fase 1: 3ª Cia · Fase 2: autos de apoio (BPM, por município). Pode demorar — não feche.</div><div id="gsync-msg">Iniciando…</div><div id="gsync-bar"><i></i></div><div class="row"><button onclick="GaiaSync._close()">Fechar</button></div>');
    _busy(true);
    try{
      // ── Fase 1: 3ª Cia (221), relatório completo (um só) ──
      _msg('1/2 · Gerando o relatório da 3ª Cia no GAIA…');
      const buf1=await _baixarEscopo('', de, ate, s=>_msg('1/2 · 3ª Cia — gerando no GAIA… ('+_e(s)+')'));
      _msg('1/2 · Importando a 3ª Cia…');
      const r1=await _importarXlsx(buf1, t=>_msg('1/2 · '+_e(t)));
      // ── Fase 2: apoio (BPM 218, abas completas) — divisão adaptativa + filtro por município ──
      await _muni3Cia();
      const fila=[{de:de,ate:ate}]; let aIns=0,aUpd=0,aIgn=0,aEnc=0,aLidas=0,blocos=0; const falhas=[];
      while(fila.length){
        const it=fila.shift(); const d1=it.de, a1=it.ate, rot=(d1===a1)?d1:(d1+'…'+a1);
        try{
          const buf=await _baixarEscopo('apoio', d1, a1, s=>_msg('2/2 · apoio '+rot+' — gerando no GAIA… ('+_e(s)+')'+(aEnc?(' · '+aEnc+' achados'):'')));
          const ra=await _importarApoio(buf, t=>_msg('2/2 · apoio '+rot+' — '+_e(t)));
          aIns+=ra.ins||0; aUpd+=ra.upd||0; aIgn+=ra.ign||0; aEnc+=ra.enc||0; aLidas+=ra.lidas||0; blocos++;
        }catch(e){
          const msg=String(e&&e.message||e);
          const tamanho=/per[ií]odo menor|retornou ERRO|ficou pronto|413|500|502|504/i.test(msg);
          if(tamanho && _diffDias(d1,a1)>8){ const mid=_meioData(d1,a1); fila.unshift({de:_addDia(mid,1),ate:a1}); fila.unshift({de:d1,ate:mid}); }
          else falhas.push(rot);
        }
      }
      _busy(false);
      _msg('✅ <b>Atualizado!</b><br>• 3ª Cia: '+(r1.ins||0)+' novos, '+(r1.upd||0)+' atualizados.<br>• Apoio (municípios da 3ª Cia, outras Cias): '+aIns+' novos, '+aUpd+' atualizados ('+aEnc+' autos, '+blocos+' bloco(s)'+(falhas.length?('; falhas: '+_e(falhas.join(', '))):'')+').'
        +'<br><span style="color:var(--text-hint);font-size:11px">diagnóstico: lidos '+aLidas+' atos do relatório · '+aIgn+' fora da 3ª Cia (servidor). Se "lidos" for ~6 mil, o gaia-sync veio sem o escopo 218 (redeploy a partir da pasta do repo).</span>');
      try{ if(_pend&&_pend.onOk) _pend.onOk(Object.assign({}, r1, {apoio:{ins:aIns,upd:aUpd,enc:aEnc}})); }catch(e){}
    }catch(e){ _erroSync(e&&e.message||e); }
  }

  // ══════════════════════════════════════════════════════════════════════
  //  COMPARATIVO 7 CIAS (BPM MAmb) — caminho SEPARADO. Lê o MESMO xlsx do GAIA,
  //  SEM o filtro da 3ª Cia e SEM PII (sem nome/CPF do fiscalizado). A Cia vem
  //  da UNIDADE_DO_RESPONSÁVEL_ATO (quem fez). Grava em gdo_fisc_cia. NÃO toca
  //  gaia_fiscalizacoes / gaia_atos / SRAI / Emprego Operacional.
  // ══════════════════════════════════════════════════════════════════════
  function _ciaUni(uni){
    const n=String(uni||'').toUpperCase().replace(/[^0-9A-Z]/g,' ').replace(/\s+/g,' ');
    if(n.indexOf('MAMB')<0) return null;                       // fora do BPM MAmb
    const mc=n.match(/([1-7])\s*CIA\s*PM\s*MAMB/);
    const pel=(uni.match(/(\d+)\s*º?\s*Pel/i)||[])[1]||null;
    const gp =(uni.match(/(\d+)\s*º?\s*Gp/i)||[])[1]||null;
    return { cia: mc?parseInt(mc[1],10):null, pel, gp };
  }
  function _row7(num, cu, src){
    const data=src.data_abertura||'';
    const ano=/^\d{4}/.test(data)?data.slice(0,4):'', mes=/^\d{4}-\d{2}/.test(data)?String(parseInt(data.slice(5,7),10)):'';
    const grup=(cu.gp&&cu.pel&&cu.cia)?(cu.gp+' GP / '+cu.pel+' PEL / '+cu.cia+' Cia PM MAmb'):'';
    const _s=v=>(v===''||v==null)?'':String(v);
    return {
      num_ato_fisc:num, num_ai:src.num_ai||'', tem_ai:!!src.num_ai,
      cia:(cu.cia==null?'':String(cu.cia)), pelotao:(cu.pel?cu.pel+' PEL':''), gp:(cu.gp?cu.gp+' GP':''), grupamento:grup,
      ano:(ano?String(parseInt(ano,10)):''), mes:mes, data_abertura:data,
      municipio:src.municipio||'', latitude:_s(src.latitude), longitude:_s(src.longitude),
      bioma:src.bioma||'', agenda:src.agenda||'', porte:src.porte||'',
      situacao_fiscalizacao:src.situacao_fiscalizacao||'', status_af:src.status_af||'', status_ai:src.status_ai||'',
      tipo_demanda:src.tipo_demanda||'', demandante:src.demandante||'',
      operacao_vinculada:src.operacao_vinculada||'', nome_operacao:src.nome_operacao||'',
      valor_multa_simples_ufemg:_s(src.vsimples), valor_multa_diaria_ufemg:_s(src.vdiaria), valor_advertencia_ufemg:_s(src.vadvert)
    };
  }
  function montar7Cias(buf){
    const wb=XLSX.read(buf,{type:'array',cellDates:true});
    const multi = wb.SheetNames.length>3 && wb.SheetNames.some(s=>_na(s).indexOf('ato de fisc')===0);
    const linhas=[]; let fora=0;
    if(multi){
      const atos=_sheet(wb,'ato de fisc');
      const ais=_idxAto(_sheet(wb,'auto de infra'));
      const atv=_idxAto(_sheet(wb,'atividade'));
      const dem=_idxAto(_sheet(wb,'tipo de demanda'));
      const anx=_idxAto(_sheet(wb,'anexo'));
      for(const a of atos){
        const num=String(_g(a,'num_ato_fisc')||'').trim(); if(!num) continue;
        const uni=String(_g(a,'unidade do respons')||_g(a,'unidade')||'').trim();
        const cu=_ciaUni(uni); if(!cu){ fora++; continue; }
        const atvR=(atv.get(num)||[])[0]||{}, demR=(dem.get(num)||[])[0]||{};
        const anxRows=anx.get(num)||[];
        const bioma=(anxRows.map(x=>String(_g(x,'bioma')||'').trim()).find(Boolean))||String(_g(atvR,'bioma')||'').trim();
        const aiRows=ais.get(num)||[];
        let vs=0,vd=0,va=0,numai='';
        aiRows.forEach(ai=>{ vs+=_numBR(_g(ai,'valor_multa_simples')); vd+=_numBR(_g(ai,'valor_multa_diaria')); va+=_numBR(_g(ai,'valor_advertencia')); if(!numai) numai=String(_g(ai,'num_ai')||'').trim(); });
        linhas.push(_row7(num, cu, {
          num_ai:numai, data_abertura:_dataISO(_g(a,'data_abertura')),
          municipio:String(_g(a,'local_fiscalizacao')||'').trim(),
          situacao_fiscalizacao:String(_g(a,'situacao_fiscalizacao')||'').trim(),
          operacao_vinculada:String(_g(a,'operacao_vinculada')||'').trim(), nome_operacao:String(_g(a,'nome_operacao')||'').trim(),
          tipo_demanda:String(_g(demR,'tipo_demanda')||'').trim(), demandante:String(_g(demR,'demandante')||'').trim(),
          agenda:String(_g(atvR,'agenda')||'').trim(), bioma:bioma, porte:String(_g(atvR,'porte')||'').trim(),
          latitude:(_g(atvR,'latitude')===''?'':_numBR(_g(atvR,'latitude'))), longitude:(_g(atvR,'longitude')===''?'':_numBR(_g(atvR,'longitude'))),
          status_af:'', status_ai:(aiRows[0]?String(_g(aiRows[0],'status_ai')||'').trim():''),
          vsimples:(aiRows.length?vs:''), vdiaria:(aiRows.length?vd:''), vadvert:(aiRows.length?va:'')
        }));
      }
    } else {
      const ws=wb.Sheets[wb.SheetNames.find(n=>/ato/i.test(n))||wb.SheetNames[0]];
      const rows=XLSX.utils.sheet_to_json(ws,{defval:''});
      const UNICOL = rows.length ? (Object.keys(rows[0]).find(k=>/unidade/i.test(k)&&/respons/i.test(k)) || Object.keys(rows[0]).find(k=>/unidade/i.test(k))) : null;
      for(const row of rows){
        const num=String(row[GCOL.num_ato_fisc]||'').trim(); if(!num) continue;
        const uni=UNICOL?String(row[UNICOL]||'').trim():'';
        const cu=_ciaUni(uni); if(!cu){ fora++; continue; }
        linhas.push(_row7(num, cu, {
          num_ai:String(row[GCOL.num_ai]||'').trim(), data_abertura:_dataISO(row[GCOL.data_abertura]),
          municipio:String(row[GCOL.municipio]||'').trim(), situacao_fiscalizacao:String(row[GCOL.situacao_fiscalizacao]||'').trim(),
          operacao_vinculada:String(row[GCOL.operacao_vinculada]||'').trim(), nome_operacao:String(row[GCOL.nome_operacao]||'').trim(),
          tipo_demanda:String(row[GCOL.tipo_demanda]||'').trim(), demandante:String(row[GCOL.demandante]||'').trim(),
          agenda:String(row[GCOL.agenda]||'').trim(), bioma:String(row[GCOL.bioma]||'').trim(), porte:String(row[GCOL.porte]||'').trim(),
          latitude:(row[GCOL.latitude]===''?'':_numBR(row[GCOL.latitude])), longitude:(row[GCOL.longitude]===''?'':_numBR(row[GCOL.longitude])),
          status_af:String(row[GCOL.status_af]||'').trim(), status_ai:String(row[GCOL.status_ai]||'').trim(),
          vsimples:(row[GCOL.valor_multa_simples_ufemg]===''?'':_numBR(row[GCOL.valor_multa_simples_ufemg])),
          vdiaria:(row[GCOL.valor_multa_diaria_ufemg]===''?'':_numBR(row[GCOL.valor_multa_diaria_ufemg])),
          vadvert:(row[GCOL.valor_advertencia_ufemg]===''?'':_numBR(row[GCOL.valor_advertencia_ufemg]))
        }));
      }
    }
    return { linhas, fora };
  }
  async function enviar7Cias(linhas, setSt){
    setSt=setSt||function(){}; let ins=0,upd=0;
    for(let i=0;i<linhas.length;i+=200){
      const r=await fetch(`${SB_AUTH_URL}/rest/v1/rpc/gdo_fisc_cia_importar`,{method:'POST',headers:H(),body:JSON.stringify({p_token:sessao.token,p_linhas:linhas.slice(i,i+200)})});
      const j=await r.json(); if(!r.ok||j.ok===false) throw new Error((j&&(j.message||j.erro))||('HTTP '+r.status));
      ins+=j.inseridos||0; upd+=j.atualizados||0; setSt(`Gravando comparativo 7 Cias… ${Math.min(i+200,linhas.length)}/${linhas.length}`);
    }
    return {ins,upd,total:linhas.length};
  }
  async function atualizar7Cias(buf, setSt){
    setSt=setSt||function(){};
    const {linhas,fora}=montar7Cias(buf);
    if(!linhas.length){ setSt('Nenhum ato do BPM MAmb encontrado no arquivo.'); return {ins:0,upd:0,total:0,fora}; }
    setSt(`Lidos ${linhas.length} atos do BPM MAmb…`);
    const res=await enviar7Cias(linhas, setSt); res.fora=fora;
    setSt(`✅ Comparativo 7 Cias atualizado: ${res.ins} novos, ${res.upd} atualizados (${linhas.length} atos).`);
    return res;
  }

  // ── 7 Cias via SERVIDOR (robô próprio): escopo BPM leve + divisão adaptativa ──
  // Tenta o período inteiro; se o GAIA recusar por tamanho/tempo, divide ao meio e
  // repete só os pedaços — o mínimo de gerações possível. Caminho separado da 3ª Cia.
  async function _baixarEscopo(escopo, de, ate, onProg){
    let r=await _post('sincronizar', {escopo, de, ate});
    if(r.http===428 || (r.j&&r.j.precisaCadastrar)) throw new Error('Cadastre seu acesso do GAIA (na tela da 3ª Cia) antes.');
    if(r.http!==200 || r.j.ok===false) throw new Error(r.j.erro||('Erro '+r.http));
    let tent=0; const ticket=r.j.ticket;
    while(r.j.pronto===false && tent<45){
      tent++; if(onProg) onProg(r.j.status||'processando');
      await new Promise(s=>setTimeout(s,4000));
      r=await _post('baixar', {escopo, ticket});
      if(r.http!==200 || r.j.ok===false) throw new Error(r.j.erro||('Erro '+r.http));
    }
    if(!r.j.xlsxBase64) throw new Error('não ficou pronto a tempo.');
    const bin=atob(r.j.xlsxBase64); const b=new Uint8Array(bin.length); for(let i=0;i<bin.length;i++) b[i]=bin.charCodeAt(i);
    return b.buffer;
  }
  function _diffDias(a,b){ return Math.round((new Date(b+'T00:00:00')-new Date(a+'T00:00:00'))/86400000); }
  function _addDia(d,n){ const t=new Date(d+'T00:00:00'); t.setDate(t.getDate()+n); return t.toISOString().slice(0,10); }
  function _meioData(a,b){ return _addDia(a, Math.floor(_diffDias(a,b)/2)); }
  var _pend7=null;
  function _telaPeriodo7(){
    var ano=new Date().getFullYear();
    var hoje=new Date(Date.now()-3*3600*1000).toISOString().slice(0,10);
    _open('<h3>🏛️ Puxar 7 Cias do GAIA</h3><div class="sub">Gera no servidor o relatório do <b>BPM inteiro</b> (só as abas do comparativo) e grava o resumo das 7 Cias. <b>Não altera</b> os autos da 3ª Cia. Se o período for grande, ele <b>divide sozinho</b>.</div>'
      +'<label>De</label><input id="g7-de" type="date" value="'+ano+'-01-01">'
      +'<label>Até</label><input id="g7-ate" type="date" value="'+hoje+'">'
      +'<div id="gsync-msg" style="color:var(--warn,#ffb74d)"></div>'
      +'<div class="row"><button onclick="GaiaSync._close()">Cancelar</button><button class="gold" onclick="GaiaSync._ir7()">Puxar</button></div>');
  }
  function _ir7(){
    var de=document.getElementById('g7-de').value, ate=document.getElementById('g7-ate').value;
    if(!de||!ate){ _msg('Informe o período.'); return; }
    if(de>ate){ _msg('A data inicial não pode ser maior que a final.'); return; }
    _executar7(de,ate);
  }
  async function _executar7(de, ate){
    _open('<h3>🏛️ Puxar 7 Cias do GAIA</h3><div class="sub">Gerando no servidor — pode demorar; se o período for grande ele divide sozinho.</div><div id="gsync-msg">Iniciando…</div><div id="gsync-bar"><i></i></div><div class="row"><button onclick="GaiaSync._close()">Fechar</button></div>');
    _busy(true);
    const fila=[{de:de,ate:ate}]; let nIns=0,nUpd=0,tot=0,blocos=0; const falhas=[];
    try{
      while(fila.length){
        const it=fila.shift(); const d1=it.de, a1=it.ate, rot=(d1===a1)?d1:(d1+'…'+a1);
        try{
          _msg(`🏛️ Gerando ${rot} no GAIA…`+(tot?` · parcial ${tot} atos`:''));
          const buf=await _baixarEscopo('bpm', d1, a1, s=>_msg(`🏛️ ${rot} — gerando no GAIA… (${_e(s)})`+(tot?` · parcial ${tot}`:'')));
          const r7=await atualizar7Cias(buf, t=>_msg(`🏛️ ${rot} — ${_e(t)}`));
          nIns+=r7.ins||0; nUpd+=r7.upd||0; tot+=r7.total||0; blocos++;
        }catch(e){
          const msg=String(e&&e.message||e);
          const tamanho=/per[ií]odo menor|retornou ERRO|ficou pronto|413|500|502|504/i.test(msg);
          if(tamanho && _diffDias(d1,a1)>8){ const mid=_meioData(d1,a1); fila.unshift({de:_addDia(mid,1),ate:a1}); fila.unshift({de:d1,ate:mid}); }
          else { falhas.push(rot); }
        }
      }
      _busy(false);
      _msg(`✅ <b>7 Cias atualizadas!</b> ${nIns} novos, ${nUpd} atualizados (${tot} atos em ${blocos} bloco(s)${falhas.length?`; falhas: ${_e(falhas.join(', '))}`:''}).`);
      try{ if(_pend7&&_pend7.onOk) _pend7.onOk({ins:nIns,upd:nUpd,total:tot}); }catch(e){}
    }catch(e){ _busy(false); _msg('❌ '+_e(e&&e.message||e)); }
  }

  window.GaiaSync = {
    atualizar: function(opts){ _telaPeriodo(opts||{}); },
    atualizarComApoio: function(opts){ _telaPeriodoApoio(opts||{}); },   // 3ª Cia + autos de apoio (por município)
    atualizar7CiasServidor: function(opts){ _pend7=opts||{}; _telaPeriodo7(); },   // robô próprio das 7 Cias
    cadastrar: function(opts){ _pend=opts||{}; _telaCadastro('', 'novo'); },
    // Atualizar/corrigir a credencial já cadastrada (senha mudou no GAIA ou errou no 1º acesso).
    alterarCredencial: function(opts){ if(opts) _pend=opts; _telaCadastro('', 'editar'); },
    importarBuffer: _importarXlsx,   // MULTIABA/UNIFICADO → grava gaia_fiscalizacoes + gaia_atos (3ª Cia)
    montar7Cias, atualizar7Cias,     // comparativo 7 Cias (BPM MAmb) → grava gdo_fisc_cia (separado)
    _salvar, _irPeriodo, _irAtualizar, _ir7, _irApoio, _toggleSenha, _close
  };
})();
