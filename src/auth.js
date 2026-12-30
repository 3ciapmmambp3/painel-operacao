/* Tema (escuro/claro): aplica a preferência salva o quanto antes, para telas
   que ainda não têm o bootstrap inline no <head>. Não causa "flash" nas que têm. */
(function(){ try{ var s=localStorage.getItem('poe_theme'); if(s) document.documentElement.setAttribute('data-theme', s); }catch(e){} })();

/**
 * ══════════════════════════════════════════════════════════════════
 *  SUPABASE AUTH — 3ª CIA PM MAmb
 *  Autenticação e gestão de usuários 100% via Supabase.
 *  Substitui a dependência da aba "MILITARES" do Google Sheets.
 *
 *  Tabela esperada no Supabase: public.militares
 *  Colunas:
 *    id              UUID (PK, gerado automaticamente)
 *    matricula       TEXT  UNIQUE NOT NULL  (ex: "146.322-3")
 *    matricula_clean TEXT  GENERATED/STORED (somente dígitos, 7 chars)
 *    posto_graduacao TEXT  (ex: "3º Sgt PM")
 *    nome_completo   TEXT  NOT NULL
 *    nome_guerra     TEXT
 *    email           TEXT
 *    senha_hash      TEXT  NOT NULL   (bcrypt-like via sha256 no frontend)
 *    primeiro_acesso BOOLEAN DEFAULT true
 *    ativo           BOOLEAN DEFAULT true
 *    nivel_acesso    TEXT  CHECK IN ('admin_geral','admin','admin_pelotao','operacional')
 *    funcao          TEXT
 *    grupamento_id   TEXT  (FK para tabela grupos, opcional)
 *    created_at      TIMESTAMPTZ DEFAULT now()
 *    updated_at      TIMESTAMPTZ DEFAULT now()
 *
 *  Segurança: a tabela militares tem RLS ativado SEM nenhuma policy —
 *  a chave anon não lê nem escreve uma linha direto via REST. Login,
 *  troca de senha e todo o CRUD de usuários passam por funções
 *  "security definer" (db/04_sessoes_e_militares_seguranca.sql) que
 *  resolvem quem está chamando a partir de um token de sessão opaco,
 *  não do que o navegador informar. Ver _sbRpc() abaixo.
 * ══════════════════════════════════════════════════════════════════
 */

/* ─── Configuração ─────────────────────────────────────────────── */
const SB_AUTH_URL = 'https://zrnbebjszwkmquzthjfa.supabase.co';
const SB_AUTH_KEY = 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InpybmJlYmpzendrbXF1enRoamZhIiwicm9sZSI6ImFub24iLCJpYXQiOjE3NzkzOTA4MzEsImV4cCI6MjA5NDk2NjgzMX0.di9t2SOCTLZ2uPFOnTOiy6srvt7GC5cdqenZZScXve4';
const SB_TABLE    = 'militares';
const SENHA_PADRAO = 'Mudar@123';

/* Anexos no Google Drive (OPCIONAL). Deixe '' para os anexos irem pro
 * Supabase Storage (padrão, já funciona). Para usar o Google Drive, publique
 * o Web App de db/APPS-SCRIPT-oficios-drive.gs (Executar como: Eu) e cole
 * aqui a URL /exec. Vale p/ Ofícios (e futuramente Requisição Judicial). */
const OFICIOS_DRIVE_URL = 'https://script.google.com/macros/s/AKfycbz0qm_ckK8zg01cIDE_apFVcAHp0W7zpQIjq6zom3WXg71XJhcvtFRuTjnpcMXT5kiDWw/exec';

/* Anexos da INTELIGÊNCIA no Google Drive (OPCIONAL) — CONTA SEPARADA
 * (si.8ciamamb@gmail.com). Deixe '' para os anexos irem pro Supabase Storage
 * (padrão atual). Para usar o Drive, publique db/APPS-SCRIPT-oficios-drive.gs
 * NESSA conta (Executar como: Eu) e cole aqui a URL /exec. Usa subpasta
 * 'inteligencia'. É separado do OFICIOS_DRIVE_URL de propósito (contas diferentes). */
const INTEL_DRIVE_URL = 'https://script.google.com/macros/s/AKfycbxSmtwcfMQGa0-a4ZYzf64TwS6Ul-OghfpHLkK-MXq9Hm9cVKT6WVUqfOyX2c9Fiw7ELQ/exec';

/* Anexos do CARTÃO PROGRAMA no Google Drive — CONTA SEPARADA
 * (3ciapmmamb.cartao@gmail.com). Deixe '' enquanto o Web App não estiver
 * publicado (o upload é desabilitado e o anexo fica só pelo link manual).
 * Para ativar: publique db/APPS-SCRIPT-oficios-drive.gs NESSA conta
 * (Executar como: Eu; Quem acessa: Qualquer pessoa) e cole aqui a URL /exec.
 * O painel envia subpasta 'cartao-programa'. */
const CARTAO_DRIVE_URL = 'https://script.google.com/macros/s/AKfycbwQ5EEfTk2CswmEmN8z7FEfD0pbzcOH3ZzGaVJNB9FC_0XDDybsvgSXKitm7hSKEnPW/exec';

/* Busca de arquivos das demandas por tipo no Drive da conta 3ciapmmamb.p3
 * (pastas MC/NUDEN/Balcão/RI/Emergência). Deixe '' enquanto o Web App de
 * db/APPS-SCRIPT-cartao-p3-drive.gs não estiver publicado NESSA conta; então
 * cole aqui a URL /exec. O Cartão Programa usa p/ anexar PDF/KML da demanda. */
const CARTAO_P3_DRIVE_URL = 'https://script.google.com/macros/s/AKfycbyxarwT_68D2A9ygk4ItGLxRl5wR6L8nZ9QMqnKn-_pGjL0qtbuZPsh4GSgUsTLhls7pg/exec';

/* Web App "AutomaçãoCastro" (conta 3ciapmmamb.p3) — lançamento manual de
 * demandas FTP/RI e Emergência Ambiental pelo painel: sobe o PDF no Drive,
 * grava a linha na planilha e faz o upsert no Supabase (espelho nos 3 lugares).
 * Deixe '' enquanto o Web App não estiver publicado; então publique
 * db/APPS-SCRIPT-AutomacaoCastro.gs (Implantar ▸ App da Web ▸ Executar como: Eu;
 * Quem acessa: Qualquer pessoa) e cole aqui a URL /exec. */
const AUTOMACAO_CASTRO_URL = 'https://script.google.com/macros/s/AKfycbzlK9BCO1VpiZj-DK8VSz9kJl9wr74Pj12wOmukp1wkUCU2PuEeBCKL74xDsCtpJV0knw/exec';

/* Níveis de acesso em ordem crescente de permissão */
const NIVEIS = ['operacional', 'admin_gp', 'admin_pelotao', 'admin', 'admin_geral'];

/* Admin Gerais iniciais (nunca podem ser rebaixados abaixo de admin_geral
   a menos que haja outro admin_geral) */
const ADMIN_GERAIS_FIXOS = ['1463223', '1384841']; // matricula_clean

/* ─── Posto/Graduação — lista ÚNICA e padronizada do painel ──────────
   Usada no cadastro de Usuários (admin) e no Efetivo (RH). O valor GRAVADO
   é exatamente o texto abaixo (ex.: "3º Sgt PM"), que é o formato esperado
   pelo banco (ver _posto_rank, db/106). O reconvocado ganha sufixo de quadro:
     • Oficiais (Cel → 2º Ten PM)  →  QOR   (ex.: "Cap PM QOR")
     • Demais praças (Asp → Sd PM) →  QPR   (ex.: "3º Sgt PM QPR")
   ASPM = Assistente Administrativo (NÃO é militar, não é reconvocável) e
   fica fora da lista padrão — é adicionado à parte onde fizer sentido. */
const POSTOS_PADRAO = [
  'Cel PM', 'Ten Cel PM', 'Maj PM', 'Cap PM', '1º Ten PM', '2º Ten PM',
  'Asp PM', 'Sub Ten PM', '1º Sgt PM', '2º Sgt PM', '3º Sgt PM', 'Cb PM', 'Sd PM'
];
const _POSTOS_OFICIAIS = new Set(['Cel PM', 'Ten Cel PM', 'Maj PM', 'Cap PM', '1º Ten PM', '2º Ten PM']);

/* Quadro do reconvocado conforme a graduação base: oficial → QOR, resto → QPR. */
function pgQuadroDe(base) { return _POSTOS_OFICIAIS.has(String(base || '').trim()) ? 'QOR' : 'QPR'; }

/* Separa um posto gravado em base + flag de reconvocado.
   "3º Sgt PM QPR" → { base:'3º Sgt PM', reconvocado:true, quadro:'QPR' } */
function pgSeparar(posto) {
  const s = String(posto || '').trim();
  const m = s.match(/\s+(QPR|QOR)$/i);
  return m
    ? { base: s.replace(/\s+(QPR|QOR)$/i, '').trim(), reconvocado: true, quadro: m[1].toUpperCase() }
    : { base: s, reconvocado: false, quadro: '' };
}

/* Monta o posto final a partir da base + flag reconvocado (QOR/QPR automático). */
function pgMontar(base, reconvocado) {
  const b = String(base || '').trim();
  if (!b) return '';
  return reconvocado ? (b + ' ' + pgQuadroDe(b)) : b;
}

/* Preenche um <select> com as opções padrão. Opções:
     incluirASPM  → acrescenta "ASPM — Assistente Administrativo" (valor "ASPM")
     placeholder  → texto da 1ª opção vazia (null = sem placeholder) */
function pgPreencherSelect(sel, { incluirASPM = false, placeholder = 'Selecione' } = {}) {
  if (!sel) return;
  let html = placeholder != null ? `<option value="">${placeholder}</option>` : '';
  html += POSTOS_PADRAO.map(p => `<option value="${p}">${p}</option>`).join('');
  if (incluirASPM) html += `<option value="ASPM">ASPM — Assistente Administrativo</option>`;
  sel.innerHTML = html;
}

/* ─── Título militar (mesmo critério do _titEf do Efetivo) ───────────
   Deixa o texto em formato título preservando siglas (PM, GP, PEL, SRAI…).
   Usado p/ exibir nome/posto/função sem CAIXA ALTA, igual à tela Efetivo. */
const _TITMIL_KEEP = new Set(['PM','GP','PEL','BPM','CPE','RPM','SIAD','SRAI','DDU','TCO','TC','MG','EB','ADM','AIMA','ASPM','QPM','QOPM','QOR','QPR','PAF','FAPI','GDO','CVPE','CVPA','IMV','IF','UF','II','III','IV']);
const _TITMIL_CONN = new Set(['de','da','do','das','dos','e']);
function tituloMil(s) {
  if (s == null || s === '') return s;
  return String(s).split(/(\s+|\/|-)/).map(tok => {
    if (/^\s+$/.test(tok) || tok === '/' || tok === '-') return tok;
    if (/\d/.test(tok)) return tok;                 // 3, 3º, P1… mantêm
    const up = tok.toUpperCase();
    if (up === 'MAMB' || up === 'MAMBI') return 'MAmb';
    if (_TITMIL_KEEP.has(up)) return up;
    const low = tok.toLowerCase();
    if (_TITMIL_CONN.has(low)) return low;
    return low.charAt(0).toUpperCase() + low.slice(1);
  }).join('');
}

/* ─── Função — lista ÚNICA (Admin › Usuários e Efetivo) ──────────────
   O VALOR gravado continua a sigla-chave (ex.: "AUX P1"), usada pelas
   checagens de acesso (que já comparam sem diferenciar maiúsculas). Só a
   EXIBIÇÃO vira título (via tituloMil), pra não ficar em caixa alta. */
const FUNCOES_PADRAO = [
  { v: 'CMT CIA' }, { v: 'CMT PEL' }, { v: 'CMT GP' },
  { v: 'AUX P1' }, { v: 'AUX P2' }, { v: 'AUX P3' }, { v: 'AUX P4' }, { v: 'AUX P5' },
  // Seção de Inteligência (Aux P2) — funções específicas da nossa Cia.
  // O acesso delas é o mesmo do Aux P2 (ver _efetivo_pode/_eh_inteligencia no banco).
  { v: 'CMT SI', t: 'Cmt SI' }, { v: 'AGENTE DE INTELIGENCIA', t: 'Agente de Inteligência' },
  { v: 'SRAI' }, { v: 'ASPM', t: 'ASPM — Assistente Administrativo' }, { v: 'OPERACIONAL' }
];
/* Canonicaliza uma função livre para a sigla-chave padrão (um dos .v acima),
   ou null se não reconhecida. Mesmos critérios das checagens de acesso do banco
   (ver _efetivo_pode em db/217 e _eh_inteligencia em db/278). Serve para que
   variações gravadas ("Cmt Grupamento", "Comandante de Pelotão", CAIXA ALTA…)
   sejam EXIBIDAS com o mesmo nome em todas as telas (Efetivo e Usuários). */
function funcKey(v) {
  const s = String(v == null ? '' : v).toUpperCase().normalize('NFD').replace(/[\u0300-\u036f]/g, '').trim();
  if (!s) return '';
  const cmt = /\b(CMT|CMD|COMANDANTE)\b/.test(s);
  if (/\bAGENTE\b/.test(s) && /INTELIG/.test(s)) return 'AGENTE DE INTELIGENCIA';
  if (cmt && (/\bSI\b/.test(s) || /INTELIG/.test(s))) return 'CMT SI';
  if (cmt && (/\bCIA\b/.test(s) || /COMPANHIA/.test(s))) return 'CMT CIA';
  if (cmt && (/\bPEL\b/.test(s) || /PELOT/.test(s))) return 'CMT PEL';
  if (cmt && (/\bGP\b/.test(s) || /GRUP/.test(s))) return 'CMT GP';
  const mp = s.match(/\bP\s*([1-5])\b/);
  if ((/\bAUX\b/.test(s) || /AUXILIAR/.test(s)) && mp) return 'AUX P' + mp[1];
  if (/\bSRAI\b/.test(s)) return 'SRAI';
  if (/\bASPM\b/.test(s)) return 'ASPM';
  if (/\bOPERACIONAL\b/.test(s)) return 'OPERACIONAL';
  return null;
}
/* Rótulo de exibição de uma função — sempre em Título, com o nome canônico
   (usa o label fixo quando houver). Variações e CAIXA ALTA viram o nome padrão. */
function funcRotulo(v) {
  const k = funcKey(v);
  if (k) { const f = FUNCOES_PADRAO.find(x => x.v === k); if (f) return f.t || tituloMil(f.v); }
  return tituloMil(v);
}
/* Preenche um <select> de Função com a lista padrão (value = sigla-chave). */
function funcPreencherSelect(sel, { placeholder = 'Selecione' } = {}) {
  if (!sel) return;
  let html = placeholder != null ? `<option value="">${placeholder}</option>` : '';
  html += FUNCOES_PADRAO.map(f => `<option value="${f.v}">${f.t || tituloMil(f.v)}</option>`).join('');
  sel.innerHTML = html;
}

/* ─── Lotação / Grupamento — lista ÚNICA (mesma do Admin › Usuários) ──
   O VALOR gravado é a string canônica COM município (igual à do Admin), que
   é a chave de escopo (grupamento_id) usada nos filtros e em
   auth_podeVerGrupamento. O RÓTULO exibido é a forma curta
   ("1 GP / 4 PEL / 3 Cia PM MAmb" / "4 PEL / 3 Cia PM MAmb"). */
const GRUPAMENTOS_PADRAO = [
  'ADM',
  '1 PEL / 3 CIA PM MAMB / GOVERNADOR VALADARES',
  '1 GP / 1 PEL / 3 CIA PM MAMB / GOVERNADOR VALADARES',
  '2 GP / 1 PEL / 3 CIA PM MAMB / MANTENA',
  '3 GP / 1 PEL / 3 CIA PM MAMB / AIMORES',
  '4 GP / 1 PEL / 3 CIA PM MAMB / CONSELHEIRO PENA',
  '5 GP / 1 PEL / 3 CIA PM MAMB / GUANHAES',
  '6 GP / 1 PEL / 3 CIA PM MAMB / SANTA MARIA DO SUACUI',
  '7 GP / 1 PEL / 3 CIA PM MAMB / SAO JOAO EVANGELISTA',
  '2 PEL / 3 CIA PM MAMB / IPATINGA',
  '1 GP / 2 PEL / 3 CIA PM MAMB / IPATINGA',
  '2 GP / 2 PEL / 3 CIA PM MAMB / MARILIERIA',
  '3 GP / 2 PEL / 3 CIA PM MAMB / PINGO D AGUA',
  '4 GP / 2 PEL / 3 CIA PM MAMB / JOAO MOLEVADE',
  '5 GP / 2 PEL / 3 CIA PM MAMB / BARAO DE COCAIS',
  '6 GP / 2 PEL / 3 CIA PM MAMB / ITABIRA',
  '3 PEL / 3 CIA PM MAMB / MANHUACU',
  '1 GP / 3 PEL / 3 CIA PM MAMB / MANHUACU',
  '2 GP / 3 PEL / 3 CIA PM MAMB / ALTO CAPARAO',
  '3 GP / 3 PEL / 3 CIA PM MAMB / MUTUM',
  '4 GP / 3 PEL / 3 CIA PM MAMB / IPANEMA',
  '5 GP / 3 PEL / 3 CIA PM MAMB / CARATINGA',
  '6 GP / 3 PEL / 3 CIA PM MAMB / PONTE NOVA',
  '7 GP / 3 PEL / 3 CIA PM MAMB / RAUL SOARES',
  '4 PEL / 3 CIA PM MAMB / TEOFILO OTONI',
  '1 GP / 4 PEL / 3 CIA PM MAMB / TEOFILO OTONI',
  '2 GP / 4 PEL / 3 CIA PM MAMB / AGUAS FORMOSAS',
  '3 GP / 4 PEL / 3 CIA PM MAMB / ITAMBACURI',
  '4 GP / 4 PEL / 3 CIA PM MAMB / MALACACHETA',
  '5 GP / 4 PEL / 3 CIA PM MAMB / NANUQUE',
  '6 GP / 4 PEL / 3 CIA PM MAMB / NOVO CRUZEIRO',
  '5 PEL / 3 CIA PM MAMB / ALMENARA',
  '1 GP / 5 PEL / 3 CIA PM MAMB / ALMENARA',
  '2 GP / 5 PEL / 3 CIA PM MAMB / ARACUAI',
  '3 GP / 5 PEL / 3 CIA PM MAMB / ITAOBIM',
  '4 GP / 5 PEL / 3 CIA PM MAMB / JEQUITINHONHA',
  '5 GP / 5 PEL / 3 CIA PM MAMB / PEDRA AZUL',
  '6 GP / 5 PEL / 3 CIA PM MAMB / RIO DO PRADO',
  '7 GP / 5 PEL / 3 CIA PM MAMB / SALTO DA DIVISA'
];
/* Rótulo curto de uma lotação: "1 GP / 4 PEL / 3 Cia PM MAmb" (sem município). */
function grupLabelCurto(v) {
  const s = String(v || '').trim();
  if (s.toUpperCase() === 'ADM') return 'ADM — Administração';
  const gp = (s.match(/(\d+)\s*GP/i) || [])[1];
  const pel = (s.match(/(\d+)\s*PEL/i) || [])[1];
  if (!pel) return s;
  // Cidade/sede = último trecho após a última barra (quando não for o próprio "… MAmb").
  // Ajuda quem não identifica o GP só pelo número. Ex.: "1 GP / 4 PEL / 3 Cia PM MAmb / TEOFILO OTONI".
  const partes = s.split('/').map(x => x.trim()).filter(Boolean);
  const ultimo = partes.length ? partes[partes.length - 1] : '';
  const cidade = /mamb/i.test(ultimo) ? '' : ultimo;
  const base = (gp ? gp + ' GP / ' : '') + pel + ' PEL / 3 Cia PM MAmb';
  return cidade ? base + ' / ' + cidade : base;
}

/* Quem acessa o Cartão de Aniversário (P5): Admin Geral, Admin Pelotão
   (Auxiliar do Pelotão), Aux P1, Aux P2, Comandante de Pelotão e Cmt de Cia. */
function podeCartaoAniversario(s){
  s = s || {};
  const nivel = (s.nivel_acesso || '');
  const f = (s.funcao || '').toLowerCase();
  if (nivel === 'admin_geral' || nivel === 'admin_pelotao') return true;
  if (/aux\s*p?\s*1/.test(f) || /aux\s*p?\s*2/.test(f)) return true;
  if (/(cmt|comandante)/.test(f) && (/\bcia\b/.test(f) || /pelot|\bpel\b/.test(f))) return true;
  return false;
}
/* Divulgação de Operações (coletiva de imprensa, P5): mesmo conjunto de acesso do
   Cartão de Aniversário — Admin Geral/Pelotão, Aux P1, Aux P2, Cmt Pelotão, Cmt Cia.
   Helper próprio p/ os perfis poderem divergir no futuro sem mexer no Cartão. */
function podeDivulgacaoOperacao(s){ return podeCartaoAniversario(s); }
/* Preenche um <select> de Lotação (optgroups por pelotão). value = canônico. */
function grupPreencherSelect(sel, { placeholder = 'Selecione a Lotação' } = {}) {
  if (!sel) return;
  const _e = s => String(s).replace(/&/g, '&amp;').replace(/"/g, '&quot;').replace(/</g, '&lt;');
  const adm = [], byPel = {};
  GRUPAMENTOS_PADRAO.forEach(v => {
    if (String(v).toUpperCase() === 'ADM') { adm.push(v); return; }
    const pel = (String(v).match(/(\d+)\s*PEL/i) || [])[1] || '?';
    (byPel[pel] = byPel[pel] || []).push(v);
  });
  const opt = v => `<option value="${_e(v)}">${_e(grupLabelCurto(v))}</option>`;
  let html = placeholder != null ? `<option value="">${placeholder}</option>` : '';
  if (adm.length) html += `<optgroup label="Administração">${adm.map(opt).join('')}</optgroup>`;
  Object.keys(byPel).sort((a, b) => (+a || 99) - (+b || 99)).forEach(pel => {
    html += `<optgroup label="${pel}º Pelotão">${byPel[pel].map(opt).join('')}</optgroup>`;
  });
  sel.innerHTML = html;
}

/* ─── Hash simples (SHA-256 via WebCrypto) ─────────────────────── */
async function hashSenha(senha) {
  const enc  = new TextEncoder();
  const buf  = await crypto.subtle.digest('SHA-256', enc.encode(senha));
  return Array.from(new Uint8Array(buf)).map(b => b.toString(16).padStart(2,'0')).join('');
}

/* ─── Utilitários Supabase REST ─────────────────────────────────── */
const _sbHeaders = {
  'apikey': SB_AUTH_KEY,
  'Authorization': `Bearer ${SB_AUTH_KEY}`,
  'Content-Type': 'application/json',
  'Prefer': 'return=representation'
};

async function _sbGet(params = '') {
  const sep = params ? `${params}&` : '';
  const url = `${SB_AUTH_URL}/rest/v1/${SB_TABLE}?${sep}limit=2000&order=nome_completo`;
  const res = await fetch(url, { headers: _sbHeaders });
  if (!res.ok) throw new Error(`[sbGet] ${res.status}: ${await res.text()}`);
  return res.json();
}

async function _sbGetOne(params = '') {
  const url = `${SB_AUTH_URL}/rest/v1/${SB_TABLE}?${params}&limit=1`;
  const res = await fetch(url, { headers: { ..._sbHeaders, 'Prefer': 'return=representation' } });
  if (!res.ok) throw new Error(`[sbGetOne] ${res.status}: ${await res.text()}`);
  const rows = await res.json();
  return rows[0] || null;
}

async function _sbInsert(body) {
  const res = await fetch(`${SB_AUTH_URL}/rest/v1/${SB_TABLE}`, {
    method: 'POST', headers: _sbHeaders, body: JSON.stringify(body)
  });
  if (!res.ok) throw new Error(`[sbInsert] ${res.status}: ${await res.text()}`);
  const rows = await res.json();
  return Array.isArray(rows) ? rows[0] : rows;
}

async function _sbPatch(filter, body) {
  const res = await fetch(`${SB_AUTH_URL}/rest/v1/${SB_TABLE}?${filter}`, {
    method: 'PATCH', headers: _sbHeaders, body: JSON.stringify({ ...body, updated_at: new Date().toISOString() })
  });
  if (!res.ok) throw new Error(`[sbPatch] ${res.status}: ${await res.text()}`);
  const rows = await res.json();
  return Array.isArray(rows) ? rows[0] : rows;
}

async function _sbDelete(filter) {
  const res = await fetch(`${SB_AUTH_URL}/rest/v1/${SB_TABLE}?${filter}`, {
    method: 'DELETE', headers: _sbHeaders
  });
  if (!res.ok) throw new Error(`[sbDelete] ${res.status}: ${await res.text()}`);
  return true;
}

/* Chama uma função do banco (security definer) via PostgREST /rpc/.
   Login, troca de senha e todo o CRUD de militares passam por aqui —
   a autorização é resolvida DENTRO do banco a partir do token de sessão,
   não confiando em nada que o navegador informar (ver db/04_*.sql). */
async function _sbRpc(fn, body) {
  const res = await fetch(`${SB_AUTH_URL}/rest/v1/rpc/${fn}`, {
    method: 'POST', headers: _sbHeaders, body: JSON.stringify(body || {})
  });
  if (!res.ok) throw new Error(`[rpc:${fn}] ${res.status}: ${await res.text()}`);
  return res.json();
}

/* ─── Helpers ────────────────────────────────────────────────────── */
function _limparMatricula(m) {
  return String(m || '').replace(/\D/g, '').padStart(7, '0');
}

function _formatarMatricula(clean) {
  clean = String(clean || '').replace(/\D/g, '');
  while (clean.length < 7) clean = '0' + clean;
  if (clean.length === 7) return `${clean.slice(0,3)}.${clean.slice(3,6)}-${clean.slice(6)}`;
  return clean;
}

function _nivelNum(nivel) {
  const i = NIVEIS.indexOf(nivel);
  return i === -1 ? 0 : i;
}

/* Verifica se o usuário atual (sessão) pode gerenciar o alvo */
function _podeManejar(sessao, alvo) {
  const meuNivel  = _nivelNum(sessao?.nivel_acesso);
  const alvNivel  = _nivelNum(alvo?.nivel_acesso);
  return meuNivel > alvNivel || sessao?.id === alvo?.id;
}

/* ─── SESSÃO ─────────────────────────────────────────────────────── */
const _SESSAO_KEY = 'poe_sessao_v2';

function sessaoSalvar(user) {
  const data = { ...user, ts: Date.now() };
  sessionStorage.setItem(_SESSAO_KEY, JSON.stringify(data));
  /* Propositalmente NÃO grava em localStorage: a sessão deve expirar ao
     fechar o navegador, exigindo login novamente — não apenas ao fechar a aba. */
}

function sessaoLer() {
  const raw = sessionStorage.getItem(_SESSAO_KEY);
  if (!raw) return null;
  try { return JSON.parse(raw); } catch { return null; }
}

function sessaoLimpar() {
  sessionStorage.removeItem(_SESSAO_KEY);
  localStorage.removeItem(_SESSAO_KEY);
  // Compatibilidade com a sessão antiga
  sessionStorage.removeItem('poe_sessao');
  localStorage.removeItem('poe_sessao');
}

/* ─── AUTENTICAÇÃO ───────────────────────────────────────────────── */

/**
 * Login: verifica matricula + senha contra o Supabase.
 * Retorna { ok, user, primeiroAcesso, erro }
 */
async function auth_login(matricula, senha) {
  try {
    const r = await _sbRpc('auth_login', { p_matricula: matricula, p_senha: senha });
    if (!r.ok) return { ok: false, erro: r.erro || 'Falha no login.' };
    sessaoSalvar(r.user);
    return { ok: true, user: r.user, primeiroAcesso: r.primeiroAcesso };
  } catch (e) {
    console.error('auth_login:', e);
    return { ok: false, erro: `Erro ao conectar: ${e.message}` };
  }
}

/**
 * Troca a senha do usuário logado (primeiro acesso ou reset voluntário).
 * Sempre a PRÓPRIA conta — resolvida pelo token da sessão atual, nunca
 * por um id recebido como parâmetro. Retorna { ok, erro }
 */
async function auth_trocarSenha(novaSenha) {
  try {
    const s = sessaoLer();
    if (!s?.token) return { ok: false, erro: 'Sessão expirada. Faça login novamente.' };
    const r = await _sbRpc('auth_trocar_senha', { p_token: s.token, p_nova_senha: novaSenha });
    if (r.ok) { s.primeiro_acesso = false; sessaoSalvar(s); }
    return r;
  } catch (e) {
    return { ok: false, erro: e.message };
  }
}

/* ─── CRUD DE USUÁRIOS ───────────────────────────────────────────── */

/* A partir daqui, todo o CRUD passa pelas funções do banco criadas em
   db/04_sessoes_e_militares_seguranca.sql: a autorização (quem pode criar,
   editar, promover, resetar senha, excluir) é decidida DENTRO do Postgres
   a partir do token da sessão atual — o parâmetro `sessao` continua sendo
   aceito nas assinaturas abaixo só para não obrigar a mudar quem chama
   (admin.html, primeiro-acesso.html), mas não tem mais peso nenhum na
   decisão de permissão; isso fecha a brecha de qualquer um com a chave
   anon conseguir escrever direto na tabela militares. */

/** Lista todos os militares (sem senha_hash — nunca sai do banco) */
async function auth_listarUsuarios() {
  const s = sessaoLer();
  if (!s?.token) throw new Error('Sessão expirada. Faça login novamente.');
  return _sbRpc('auth_listar_usuarios', { p_token: s.token });
}

/** Cria novo militar */
async function auth_criarUsuario(dados, _sessao) {
  try {
    const s = sessaoLer();
    if (!s?.token) return { ok: false, erro: 'Sessão expirada. Faça login novamente.' };
    return await _sbRpc('auth_criar_usuario', { p_token: s.token, p_dados: dados });
  } catch (e) {
    return { ok: false, erro: e.message };
  }
}

/** Atualiza dados do militar */
async function auth_atualizarUsuario(id, dados, _sessao) {
  try {
    const s = sessaoLer();
    if (!s?.token) return { ok: false, erro: 'Sessão expirada. Faça login novamente.' };
    return await _sbRpc('auth_atualizar_usuario', { p_token: s.token, p_id: id, p_dados: dados });
  } catch (e) {
    return { ok: false, erro: e.message };
  }
}

/** Reset de senha para padrão */
async function auth_resetarSenha(id, _sessao) {
  try {
    const s = sessaoLer();
    if (!s?.token) return { ok: false, erro: 'Sessão expirada. Faça login novamente.' };
    return await _sbRpc('auth_resetar_senha', { p_token: s.token, p_id: id });
  } catch (e) {
    return { ok: false, erro: e.message };
  }
}

/** Altera nível de acesso */
async function auth_alterarNivel(id, novoNivel, sessao) {
  return auth_atualizarUsuario(id, { nivel_acesso: novoNivel }, sessao);
}

/** Ativa ou desativa usuário */
async function auth_alterarAtivo(id, ativo, sessao) {
  return auth_atualizarUsuario(id, { ativo }, sessao);
}

/** Exclui usuário permanentemente */
async function auth_excluirUsuario(id, _sessao) {
  try {
    const s = sessaoLer();
    if (!s?.token) return { ok: false, erro: 'Sessão expirada. Faça login novamente.' };
    return await _sbRpc('auth_excluir_usuario', { p_token: s.token, p_id: id });
  } catch (e) {
    return { ok: false, erro: e.message };
  }
}

/* ─── VERIFICAÇÃO DE PERMISSÕES ──────────────────────────────────── */

/** Retorna true se o usuário tem o nível mínimo exigido */
function auth_temPermissao(sessao, nivelMinimo) {
  return _nivelNum(sessao?.nivel_acesso) >= _nivelNum(nivelMinimo);
}

/** Extrai o número do pelotão de uma string de grupamento_id */
function _pelotaoNum(gid) {
  const m = (gid || '').match(/(\d+)\s*PEL/i);
  return m ? parseInt(m[1]) : null;
}

/** Extrai o número do GP (grupamento maior, contém vários pelotões) de uma string de grupamento_id */
function _gpNum(gid) {
  const m = (gid || '').match(/(\d+)\s*GP/i);
  return m ? parseInt(m[1]) : null;
}

/** Verifica se pode ver dados de um determinado grupamento */
function auth_podeVerGrupamento(sessao, grupamento_id) {
  if (!sessao) return false;
  const nivel = sessao.nivel_acesso;
  if (nivel === 'admin_geral' || nivel === 'admin') return true;
  if (nivel === 'admin_pelotao') {
    // admin_pelotao enxerga TODOS os grupamentos (GPs) do PRÓPRIO PELOTÃO
    // (não o mesmo número de GP espalhado por todos os pelotões).
    const meuPel = _pelotaoNum(sessao.grupamento_id);
    if (meuPel === null) return sessao.grupamento_id === grupamento_id; // fallback
    return _pelotaoNum(grupamento_id) === meuPel;
  }
  if (nivel === 'admin_gp') {
    // Escopo isolado: só o próprio grupamento (não o pelotão inteiro)
    return sessao.grupamento_id === grupamento_id;
  }
  return false; // operacional não acessa painel admin
}

/** Perfil que acessa a área de Recursos Humanos / hub P1:
 *  admin_geral, Aux P1, CMT de Cia/Pelotão OU colaborador (perfil fixo
 *  "Colaborador RH"). Centraliza o gate que antes era repetido por página. */
/** Seção (p1..p5) de um colaborador, derivada da função ("COLABORADOR P1" → 'p1').
 *  null quando não é colaborador ou não tem área definida. */
function auth_colabSecao(sessao) {
  if (!sessao || sessao.categoria !== 'colaborador') return null;
  const m = (sessao.funcao || '').toString().toLowerCase().match(/\bp\s*([1-5])\b/);
  return m ? ('p' + m[1]) : null;
}

function auth_ehRH(sessao) {
  if (!sessao) return false;
  if (sessao.nivel_acesso === 'admin_geral') return true;
  if (sessao.categoria === 'colaborador') return auth_colabSecao(sessao) === 'p1';
  const fx = (sessao.funcao || '').toString().toUpperCase().normalize('NFD').replace(/[̀-ͯ]/g, '');
  if (/AUX/.test(fx) && /P\s*1/.test(fx)) return true;
  if (/(CMT|COMANDANTE)/.test(fx) && /\bCIA\b/.test(fx)) return true;
  if (/(CMT|COMANDANTE)/.test(fx) && /\bPEL\b/.test(fx)) return true; // CMT Pel assume na falta do CMT Cia
  return false;
}

/* ─── MIGRAÇÃO: importar dados da planilha (uso único) ──────────── */

/**
 * Importa um array de usuários (lidos da planilha) para o Supabase.
 * Não sobrescreve usuários já existentes (verifica matricula_clean).
 * Use apenas uma vez durante a migração inicial.
 * Retorna { inseridos, ignorados, erros }
 */
async function auth_migrarDaPlanilha(rows) {
  let inseridos = 0, ignorados = 0, erros = [];

  for (const row of rows) {
    try {
      const clean = _limparMatricula(row.matricula);
      const existe = await _sbGetOne(`matricula_clean=eq.${clean}`);
      if (existe) { ignorados++; continue; }

      const senhaOriginal = row.senha || SENHA_PADRAO;
      const hash = await hashSenha(senhaOriginal);

      // Mapeamento de perfil antigo → novo nivel_acesso
      let nivel = 'operacional';
      const perfilRaw = (row.perfil || '').toLowerCase();
      if (perfilRaw === 'admin') nivel = 'admin';

      // Admin Gerais fixos
      if (ADMIN_GERAIS_FIXOS.includes(clean)) nivel = 'admin_geral';

      await _sbInsert({
        matricula:       _formatarMatricula(clean),
        matricula_clean: clean,
        posto_graduacao: row.pg || null,
        nome_completo:   row.nome,
        nome_guerra:     row.guerra || null,
        funcao:          row.funcao || null,
        grupamento_id:   row.lotacao || null,
        nivel_acesso:    nivel,
        senha_hash:      hash,
        primeiro_acesso: row.primeiroAcesso !== false,
        ativo:           row.ativo !== false,
      });
      inseridos++;
    } catch (e) {
      erros.push({ matricula: row.matricula, erro: e.message });
    }
  }
  return { inseridos, ignorados, erros };
}

/* ─── SQL DE CRIAÇÃO DA TABELA ───────────────────────────────────── */
/**
 * Execute este SQL no SQL Editor do Supabase:
 *
 * CREATE TABLE IF NOT EXISTS public.militares (
 *   id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
 *   matricula       TEXT UNIQUE NOT NULL,
 *   matricula_clean TEXT GENERATED ALWAYS AS (regexp_replace(matricula, '[^0-9]', '', 'g')) STORED,
 *   posto_graduacao TEXT,
 *   nome_completo   TEXT NOT NULL,
 *   nome_guerra     TEXT,
 *   email           TEXT,
 *   senha_hash      TEXT NOT NULL,
 *   primeiro_acesso BOOLEAN NOT NULL DEFAULT true,
 *   ativo           BOOLEAN NOT NULL DEFAULT true,
 *   nivel_acesso    TEXT NOT NULL DEFAULT 'operacional'
 *                   CHECK (nivel_acesso IN ('admin_geral','admin','admin_pelotao','operacional')),
 *   funcao          TEXT,
 *   grupamento_id   TEXT,
 *   created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
 *   updated_at      TIMESTAMPTZ NOT NULL DEFAULT now()
 * );
 *
 * -- Índices úteis
 * CREATE INDEX IF NOT EXISTS idx_militares_clean ON public.militares(matricula_clean);
 * CREATE INDEX IF NOT EXISTS idx_militares_nivel ON public.militares(nivel_acesso);
 * CREATE INDEX IF NOT EXISTS idx_militares_ativo  ON public.militares(ativo);
 *
 * -- Trigger para atualizar updated_at automaticamente
 * CREATE OR REPLACE FUNCTION update_updated_at()
 * RETURNS TRIGGER AS $$ BEGIN NEW.updated_at = now(); RETURN NEW; END; $$ LANGUAGE plpgsql;
 *
 * CREATE TRIGGER trg_militares_updated_at
 *   BEFORE UPDATE ON public.militares
 *   FOR EACH ROW EXECUTE FUNCTION update_updated_at();
 *
 * -- RLS e todo o CRUD (login, criar/editar/excluir usuário, resetar
 * -- senha) foram movidos para db/04_sessoes_e_militares_seguranca.sql —
 * -- rode aquele arquivo depois de criar esta tabela. Ele deixa a tabela
 * -- sem NENHUMA policy de acesso direto (só via funções security definer
 * -- com token de sessão), então não crie policies "allow_all" aqui.
 */

/* ─── CACHE DE REFERÊNCIAS (militares, frações, operações, etc.) ────
   Evita buscar tudo de novo do Apps Script/Sheets toda vez que a pessoa
   troca de página — guarda por 5 minutos no sessionStorage (some quando
   fecha a aba). Se algo for cadastrado/alterado via Administração, chama
   auth_limparCacheReferencias() pra forçar buscar de novo na hora. ────── */
const AUTH_REFERENCIAS_CACHE_KEY = 'poe_referencias_cache_v1';
const AUTH_REFERENCIAS_CACHE_MS = 5 * 60 * 1000; // 5 minutos

async function auth_fetchReferencias(scriptUrl) {
  try {
    const bruto = sessionStorage.getItem(AUTH_REFERENCIAS_CACHE_KEY);
    if (bruto) {
      const cache = JSON.parse(bruto);
      if (cache.scriptUrl === scriptUrl && (Date.now() - cache.buscadoEm) < AUTH_REFERENCIAS_CACHE_MS) {
        return cache.dados;
      }
    }
  } catch (e) { /* cache corrompido — ignora e busca de novo */ }

  const res = await fetch(scriptUrl + '?action=referencias');
  const dados = await res.json();
  try {
    sessionStorage.setItem(AUTH_REFERENCIAS_CACHE_KEY, JSON.stringify({
      scriptUrl, dados, buscadoEm: Date.now(),
    }));
  } catch (e) { /* sessionStorage cheio/indisponível — segue sem cachear */ }
  return dados;
}

function auth_limparCacheReferencias() {
  try { sessionStorage.removeItem(AUTH_REFERENCIAS_CACHE_KEY); } catch (e) {}
}

/* ─── Exportações globais ────────────────────────────────────────── */
window.SbAuth = {
  login:            auth_login,
  trocarSenha:      auth_trocarSenha,
  listarUsuarios:   auth_listarUsuarios,
  criarUsuario:     auth_criarUsuario,
  atualizarUsuario: auth_atualizarUsuario,
  resetarSenha:     auth_resetarSenha,
  alterarNivel:     auth_alterarNivel,
  alterarAtivo:     auth_alterarAtivo,
  excluirUsuario:   auth_excluirUsuario,
  temPermissao:     auth_temPermissao,
  podeVerGrupamento: auth_podeVerGrupamento,
  ehRH:             auth_ehRH,
  colabSecao:       auth_colabSecao,
  migrarDaPlanilha: auth_migrarDaPlanilha,
  fetchReferencias: auth_fetchReferencias,
  limparCacheReferencias: auth_limparCacheReferencias,
  sessaoLer,
  sessaoSalvar,
  sessaoLimpar,
  formatarMatricula: _formatarMatricula,
  limparMatricula:   _limparMatricula,
  NIVEIS,
  SENHA_PADRAO,
  hashSenha,
};

/* ── Deep-link pós-login ──────────────────────────────────────────────
   Numa página interna SEM sessão, guarda o destino (arquivo + query + hash)
   para o index.html redirecionar pra lá logo após o login. Ex.: alguém manda
   o link nova-denuncia.html?tipo=denuncia; quem recebe cai no login e, ao
   entrar, vai direto pra essa tela. Roda síncrono, antes da guarda da página. */
(function(){
  try{
    var arq = (location.pathname.split('/').pop() || '').toLowerCase();
    if(!arq || arq === 'index.html' || arq === 'trocar-senha.html') return; // páginas do login
    if(/public/.test(arq)) return;                                          // páginas públicas
    if(sessaoLer()) return;                                                  // já logado, não precisa
    sessionStorage.setItem('painel_next', arq + location.search + location.hash);
  }catch(e){}
})();

/* ── Item "Gestão Operacional" na barra (só admin_geral/admin/admin_pelotao) ──
   Injeta o link nas páginas com <nav class="topnav"> ESTÁTICO. As páginas que
   montam a barra via topnav.js já incluem o item por lá (marcado data-gestao-op),
   então este bloco não duplica. */
document.addEventListener('DOMContentLoaded', function(){
  try{
    var s = JSON.parse(sessionStorage.getItem('poe_sessao_v2') || 'null');
    if(!s || ['admin_geral','admin','admin_pelotao'].indexOf(s.nivel_acesso) === -1) return;
    var nav = document.querySelector('nav.topnav');
    if(!nav || nav.querySelector('[data-gestao-op]')) return;   // sem barra estática, ou já tem o item
    var a = document.createElement('a');
    a.className = 'topnav-link';
    a.href = 'supervisao-controle.html';
    a.style.color = 'var(--gold)';
    a.setAttribute('data-gestao-op', '');
    a.textContent = '🎯 GESTÃO OPERACIONAL';
    var adm = nav.querySelector('#admTopnavItem');
    if(adm) nav.insertBefore(a, adm); else nav.appendChild(a);
  }catch(e){}
});

/* ── Cartão do usuário no topo (avatar + nome + badge + Sair): PADRÃO ÚNICO em
   todas as telas, igual ao da tela "Meu Dia". Cada página montava esse bloco
   por conta própria — daí o formato variava (sem badge, sem avatar, id
   diferente, ou só um "who"). Aqui uniformizamos num lugar só, de forma NÃO
   destrutiva: só criamos o que falta e atualizamos conteúdo/estilo, sem remover
   os outros botões que algumas telas têm no cabeçalho (painel, análise…).
   Roda ao carregar e reforça depois (telas que montam o topo async). ── */
var POE_UI_STYLE_PILL  = 'display:flex;align-items:center;gap:6px;font-size:11px;color:var(--text-muted);cursor:pointer;padding:5px 10px;border:1px solid var(--border);border-radius:5px;';
var POE_UI_STYLE_AV    = 'width:22px;height:22px;border-radius:50%;background:var(--gold);color:#1a1000;font-size:10px;font-weight:700;display:flex;align-items:center;justify-content:center;flex-shrink:0;';
var POE_UI_SAIR_ONCLICK= "localStorage.removeItem('poe_sessao_v2');sessionStorage.removeItem('poe_sessao_v2');localStorage.removeItem('poe_sessao');window.location.href='index.html'";

/* ── Tema escuro/claro (botão central no cabeçalho) ───────────────── */
function poeTemaAtual(){
  try{ var s=localStorage.getItem('poe_theme'); if(s) return s; }catch(e){}
  return document.documentElement.getAttribute('data-theme') || 'dark';
}
function poeSyncTemaBtn(){
  var b=document.getElementById('poe-tema'); if(!b) return;
  var claro = poeTemaAtual()==='light';
  b.textContent = claro ? '🌙' : '☀️';                                  // mostra o tema para o qual vai mudar
  b.title = claro ? 'Mudar para o tema escuro' : 'Mudar para o tema claro';
  b.setAttribute('aria-label', b.title);
}
function poeToggleTema(){
  var novo = poeTemaAtual()==='light' ? 'dark' : 'light';
  try{ localStorage.setItem('poe_theme', novo); }catch(e){}
  document.documentElement.setAttribute('data-theme', novo);
  poeSyncTemaBtn();
  try{ window.dispatchEvent(new CustomEvent('poe-theme', { detail:{ theme:novo } })); }catch(e){}
}
/* Foto do próprio usuário no avatar do cabeçalho (todas as telas).
   Cada um sempre pode ver a própria foto (carometro_foto). Cache na sessão
   para não repetir a chamada a cada página. */
function poeAplicarAvatarFoto(av, src){
  if(!av) return;
  if(src){
    src=String(src).replace(/\s/g,'');   // defesa: data URI base64 com \n (encode do PG) faz o CSS url() virar "none" e o avatar some
    av.textContent='';
    av.style.backgroundImage='url("'+src+'")';
    av.style.backgroundSize='cover';
    av.style.backgroundPosition='center 22%';
    av.style.color='transparent';
  }
}
function poeAtualizarAvatares(src){
  var avs=document.querySelectorAll('#user-avatar, #md-av');   // inclui o avatar grande do "Meu Dia"
  for(var i=0;i<avs.length;i++){ poeAplicarAvatarFoto(avs[i], src); }
}
function poeCarregarAvatar(s){
  if(!s || !s.token || !s.matricula) return;
  var ck='poe_avatar_'+String(s.matricula).replace(/\D/g,'');
  try{
    var cached=sessionStorage.getItem(ck);
    if(cached!==null){ if(cached) poeAtualizarAvatares(cached); return; }   // já resolvido nesta sessão
  }catch(e){}
  if(typeof SB_AUTH_URL==='undefined') return;
  fetch(SB_AUTH_URL+'/rest/v1/rpc/carometro_foto', {
    method:'POST',
    headers:{'apikey':SB_AUTH_KEY,'Authorization':'Bearer '+SB_AUTH_KEY,'Content-Type':'application/json'},
    body: JSON.stringify({ p_token:s.token, p_matricula:s.matricula })
  }).then(function(r){ return r.ok ? r.json() : null; }).then(function(d){
    var src = (d && d.imagem_b64) ? ('data:'+(d.imagem_mime||'image/jpeg')+';base64,'+String(d.imagem_b64).replace(/\s/g,''))   // tira \n do base64 (encode() do PG quebra a cada 76 chars); CSS url() rejeita quebra de linha → avatar ficava vazio
            : ((d && d.drive_id) ? ('https://lh3.googleusercontent.com/d/'+d.drive_id+'=w200') : '');
    try{ sessionStorage.setItem(ck, src); }catch(e){}
    if(src) poeAtualizarAvatares(src);
  }).catch(function(){});
}
function poeInvalidarAvatar(matricula){
  var mc=String(matricula||'').replace(/\D/g,'');
  try{ sessionStorage.removeItem('poe_avatar_'+mc); }catch(e){}
  try{ var s=JSON.parse(sessionStorage.getItem('poe_sessao_v2')||'null');
    if(s && String(s.matricula||'').replace(/\D/g,'')===mc) poeCarregarAvatar(s);   // era o próprio usuário → recarrega
  }catch(e){}
}
function poeRenderUserInfo(){
  var s=null;
  try{ s=JSON.parse(sessionStorage.getItem('poe_sessao_v2')||'null'); }catch(e){}
  if(!s) return;
  var nome = s.nome || s.matricula || '';
  var initials = (s.nome||'U').split(' ').filter(Boolean).map(function(w){return w[0];}).slice(0,2).join('').toUpperCase();
  var mapa={
    admin_geral:['ADMIN GERAL','rgba(155,138,92,.2)','var(--gold)','var(--gold-border)'],
    admin:['ADMIN','rgba(155,138,92,.2)','var(--gold)','var(--gold-border)'],
    admin_pelotao:['ADMIN PELOTÃO','rgba(255,152,0,.15)','#ffa726','rgba(255,152,0,.4)'],
    admin_gp:['ADMIN GP','rgba(255,152,0,.15)','#ffa726','rgba(255,152,0,.4)']
  };
  var bi = mapa[s.nivel_acesso] || ['OPERACIONAL','rgba(66,165,245,.15)','var(--info)','rgba(66,165,245,.3)'];
  var BADGE_STYLE='font-size:10px;padding:1px 6px;border-radius:3px;font-weight:700;background:'+bi[1]+';color:'+bi[2]+';border:1px solid '+bi[3]+';';

  var info = document.getElementById('user-info');
  if(!info){
    var hr = document.querySelector('.header-right');
    if(!hr) return;                                   // tela sem cabeçalho padrão
    var who = hr.querySelector('#who'); if(who) who.style.display='none';   // esconde o "who" antigo (não remove: o script da tela ainda o referencia)
    info = document.createElement('div');
    info.id='user-info';
    info.title='Meu Perfil';
    info.setAttribute('onclick',"window.location.href='perfil.html'");
    hr.insertBefore(info, hr.firstChild);
    if(!hr.querySelector('button.btn-outline')){       // garante o botão Sair
      var sair=document.createElement('button');
      sair.className='btn-outline';
      sair.textContent='Sair';
      sair.setAttribute('onclick', POE_UI_SAIR_ONCLICK);
      hr.appendChild(sair);
    }
  }
  info.style.cssText = POE_UI_STYLE_PILL;

  var av = info.querySelector('#user-avatar');
  if(!av){ av=document.createElement('span'); av.id='user-avatar'; info.insertBefore(av, info.firstChild); }
  av.style.cssText = POE_UI_STYLE_AV;
  av.textContent = initials;
  poeCarregarAvatar(s);   // troca as iniciais pela foto do usuário (se houver)

  // nome: id padrão é "user-nome"; o admin usa "user-nome-hdr" — atualiza o que existir
  var nm = info.querySelector('#user-nome') || info.querySelector('#user-nome-hdr');
  if(!nm){ nm=document.createElement('span'); nm.id='user-nome';
    if(av.nextSibling) info.insertBefore(nm, av.nextSibling); else info.appendChild(nm); }
  nm.textContent = nome;

  var bg = info.querySelector('#user-badge');
  if(!bg){ bg=document.createElement('span'); bg.id='user-badge'; info.appendChild(bg); }
  bg.style.cssText = BADGE_STYLE;
  bg.textContent = bi[0];

  // botão de tema (escuro/claro) — antes do "Sair", em todas as telas com cabeçalho
  var hr2 = document.querySelector('.header-right');
  if(hr2 && !document.getElementById('poe-tema')){
    var bt=document.createElement('button');
    bt.id='poe-tema'; bt.type='button'; bt.className='btn-outline';
    bt.style.cssText='padding:6px 10px;font-size:15px;line-height:1;';
    bt.setAttribute('onclick','poeToggleTema()');
    var sb = hr2.querySelector('button.btn-outline');
    if(sb) hr2.insertBefore(bt, sb); else hr2.appendChild(bt);
  }
  poeSyncTemaBtn();
}
document.addEventListener('DOMContentLoaded', function(){ poeRenderUserInfo(); setTimeout(poeRenderUserInfo, 800); });
if(document.readyState!=='loading'){ poeRenderUserInfo(); setTimeout(poeRenderUserInfo, 800); }
