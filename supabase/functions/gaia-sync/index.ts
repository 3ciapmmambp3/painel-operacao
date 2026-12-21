// ══════════════════════════════════════════════════════════════════════
//  Edge Function: gaia-sync
//  Robô do GAIA (3ª Cia): loga no portal Ecossistemas com a credencial do
//  militar (mesma rota /eco-ui/api/auth/login da NUDEN), SOLICITA o Relatório
//  Unificado escopado na 3ª Cia (unidade 221), aguarda concluir e BAIXA o xlsx.
//  Devolve o xlsx (base64) para o painel, que já faz o parse + casamento com o
//  efetivo + gravação (gaia_importar) com o código que já existe lá.
//
//  Credencial: cada militar (SRAI / Aux P3 / Admin) cadastra CPF+senha; a senha
//  é cifrada (AES-GCM, chave GAIA_CRED_KEY só no servidor) e guardada em
//  gaia_credenciais (sem policy de SELECT → ninguém lê). Nunca é devolvida.
//
//  SECRETS: GAIA_CRED_KEY (32 bytes base64), SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY.
//  Opcional: GAIA_UNIDADE (padrão 221), GAIA_HOST.
//  Ações (POST JSON): salvar_cred | status_cred | sincronizar | baixar.
// ══════════════════════════════════════════════════════════════════════

const HOST    = Deno.env.get("GAIA_HOST") ?? "https://ecosistemas.meioambiente.mg.gov.br";
const UNIDADE = Deno.env.get("GAIA_UNIDADE") ?? "221";               // 3ª Cia PM MAmb
const UNIDADE_BPM = Deno.env.get("GAIA_UNIDADE_BPM") ?? "218";       // "PMMG" (topo) = todas as unidades ambientais → 7 Cias do BPM MAmb; o montar7Cias filtra só "N CIA PM MAMB". Escopo "bpm" da GDO. Override por secret se o id mudar.
const SB      = Deno.env.get("SUPABASE_URL")!;
const SRK     = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "content-type, authorization, apikey",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
function json(status: number, body: unknown) {
  return new Response(JSON.stringify(body), { status, headers: { ...CORS, "Content-Type": "application/json" } });
}

// ── Cripto AES-GCM (chave GAIA_CRED_KEY = 32 bytes em base64) ─────────────
async function aesKey(): Promise<CryptoKey> {
  const b64 = Deno.env.get("GAIA_CRED_KEY");
  if (!b64) throw new Error("GAIA_CRED_KEY não configurada no servidor.");
  const raw = Uint8Array.from(atob(b64.trim()), (c) => c.charCodeAt(0));
  if (raw.length !== 32) throw new Error("GAIA_CRED_KEY deve ter 32 bytes (base64).");
  return await crypto.subtle.importKey("raw", raw, { name: "AES-GCM" }, false, ["encrypt", "decrypt"]);
}
async function cifrar(txt: string): Promise<string> {
  const k = await aesKey();
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const ct = new Uint8Array(await crypto.subtle.encrypt({ name: "AES-GCM", iv }, k, new TextEncoder().encode(txt)));
  const out = new Uint8Array(iv.length + ct.length); out.set(iv); out.set(ct, iv.length);
  return btoa(String.fromCharCode(...out));
}
async function decifrar(b64: string): Promise<string> {
  const k = await aesKey();
  const all = Uint8Array.from(atob(b64), (c) => c.charCodeAt(0));
  const pt = await crypto.subtle.decrypt({ name: "AES-GCM", iv: all.slice(0, 12) }, k, all.slice(12));
  return new TextDecoder().decode(pt);
}

// ── Supabase (service role, direto no PostgREST) ─────────────────────────
const svcH = { apikey: SRK, Authorization: `Bearer ${SRK}`, "Content-Type": "application/json" };
async function whoami(token: string): Promise<{ ok: boolean; matricula?: string; pode?: boolean; erro?: string }> {
  const r = await fetch(`${SB}/rest/v1/rpc/gaia_whoami`, { method: "POST", headers: svcH, body: JSON.stringify({ p_token: token }) });
  const j = await r.json().catch(() => null);
  return j ?? { ok: false, erro: "whoami falhou" };
}
async function credGet(matricula: string): Promise<{ cpf: string; senha_cifrada: string } | null> {
  const r = await fetch(`${SB}/rest/v1/gaia_credenciais?matricula=eq.${encodeURIComponent(matricula)}&select=cpf,senha_cifrada`, { headers: svcH });
  const j = await r.json().catch(() => []);
  return Array.isArray(j) && j[0] ? j[0] : null;
}
async function credUpsert(row: Record<string, unknown>): Promise<void> {
  const r = await fetch(`${SB}/rest/v1/gaia_credenciais`, { method: "POST", headers: { ...svcH, Prefer: "resolution=merge-duplicates,return=minimal" }, body: JSON.stringify(row) });
  if (!r.ok) throw new Error(`gravar credencial HTTP ${r.status}: ${(await r.text()).slice(0, 120)}`);
}

// ── GAIA: login + solicitar + status + download ──────────────────────────
async function gaiaLogin(cpf: string, senha: string): Promise<string | null> {
  const dig = cpf.replace(/\D/g, "");
  const mask = dig.length === 11 ? dig.replace(/(\d{3})(\d{3})(\d{3})(\d{2})/, "$1.$2.$3-$4") : cpf;
  const cands = [{ cpf: mask, password: senha }, { cpf: dig, password: senha }, { cpf: mask, senha }, { login: mask, senha }];
  for (const b of cands) {
    const r = await fetch(`${HOST}/eco-ui/api/auth/login`, { method: "POST", headers: { "Content-Type": "application/json", Accept: "application/json" }, body: JSON.stringify(b) }).catch(() => null);
    if (!r || !r.ok) continue;
    const j: any = await r.json().catch(() => null);
    const tk = j && (j.token ?? j.accessToken ?? j.access_token ?? j.jwt ?? j.data?.token ?? j.data?.accessToken ?? j.data?.access_token);
    if (tk) return tk;
  }
  return null;
}
// Cache best-effort do token do GAIA entre invocações próximas (mesma isolate).
// O GAIA bloqueia logins repetidos; sincronizar+baixar (e o 2º relatório do BPM)
// disparam várias invocações em ~1-2 min — aqui logamos UMA vez e reusamos.
// Keyed por matrícula (sem vazar entre militares); some quando a isolate esfria.
let _tok: { key: string; token: string; exp: number } | null = null;
function _clearTok() { _tok = null; }
async function gaiaLoginCached(matricula: string, cpf: string, senha: string): Promise<string | null> {
  const now = Date.now();
  if (_tok && _tok.key === matricula && _tok.exp > now) return _tok.token;
  let tk = await gaiaLogin(cpf, senha);
  if (!tk) { await new Promise((r) => setTimeout(r, 2500)); tk = await gaiaLogin(cpf, senha); }   // bloqueio momentâneo do GAIA → 1 re-tentativa
  if (tk) _tok = { key: matricula, token: tk, exp: now + 12 * 60 * 1000 };   // ~12 min
  return tk;
}
function gaiaH(token: string) { return { Authorization: `Bearer ${token}`, Accept: "application/json" }; }
const REL = `${HOST}/fisc/atofiscalizacao/relatorio`;
function filtroQS(de: string, ate: string, unidade: string, light: boolean): string {
  // light = só as abas que o comparativo das 7 Cias usa (deixa o relatório muito
  // menor → períodos maiores geram sem o GAIA recusar). As telas da 3ª Cia usam
  // o relatório completo (light=false).
  const abas = light
    ? `&abaAtoFiscalizacao=true&abaTipoDeDemanda=true&abaAtividade=true&abaAutoDeInfracao=true&abaAnexos=true`
      + `&abaAutoNotificacao=false&abaCientificacao=false&abaEquipe=false&abaEnvolvidos=false&abaAutoDeFiscalizacao=false&abaBensApreendidos=false`
    : `&abaAtoFiscalizacao=true&abaAutoNotificacao=true&abaTipoDeDemanda=true&abaCientificacao=true`
      + `&abaEquipe=true&abaEnvolvidos=true&abaAutoDeFiscalizacao=true&abaAtividade=true`
      + `&abaAutoDeInfracao=true&abaBensApreendidos=true&abaAnexos=true`;   // aba Anexo = REDS (NUMERACAO_DOCUMENTO)
  return `idUnidadeResponsavel=${encodeURIComponent(unidade)}`
    + `&agenda=${encodeURIComponent('{"azul":false,"marron":false,"verdeFauna":false,"verdeFlora":false}')}`
    + `&bioma=${encodeURIComponent('{"caatinga":false,"cerrado":false,"mataAtlantica":false}')}`
    + `&dataPeriodoInicial=${de}&dataPeriodoFinal=${ate}`
    + abas;
}
async function solicitar(token: string, de: string, ate: string, unidade: string, light: boolean): Promise<string> {
  const r = await fetch(`${REL}/solicitar?tipo=MULTIABA&${filtroQS(de, ate, unidade, light)}`, { method: "POST", headers: gaiaH(token) });
  const t = await r.text();
  if (r.status !== 202 && !r.ok) { if (r.status === 401 || r.status === 403) _clearTok(); throw new Error(`solicitar HTTP ${r.status}: ${t.slice(0, 120)}`); }
  const m = t.match(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i);
  if (!m) throw new Error(`solicitar: ticket não encontrado na resposta.`);
  return m[0];
}
async function statusTicket(token: string, ticket: string): Promise<{ status: string; prog?: string }> {
  // Preferir a lista de gerados (traz status/progresso/tipo por ticket)
  const r = await fetch(`${REL}/gerados?page=0&size=30`, { headers: gaiaH(token) });
  if (r.status === 401 || r.status === 403) _clearTok();
  const j: any = await r.json().catch(() => null);
  const lista: any[] = (j && j.content) || [];
  const it = lista.find((x) => x.ticket === ticket);
  if (it) return { status: String(it.status || "").toUpperCase(), prog: String(it.progresso ?? "") };
  // fallback: endpoint de status direto
  const r2 = await fetch(`${REL}/${ticket}/status`, { headers: gaiaH(token) });
  const t2 = await r2.text();
  const mm = t2.match(/CONCLUIDO|ERRO|PROCESSANDO|GERANDO|PENDENTE/i);
  return { status: mm ? mm[0].toUpperCase() : "DESCONHECIDO" };
}
async function baixarXlsxBase64(token: string, ticket: string): Promise<string> {
  const r = await fetch(`${REL}/${ticket}/download`, { headers: { Authorization: `Bearer ${token}` } });
  if (!r.ok) { if (r.status === 401 || r.status === 403) _clearTok(); throw new Error(`download HTTP ${r.status}`); }
  const buf = new Uint8Array(await r.arrayBuffer());
  let bin = ""; const CH = 0x8000;
  for (let i = 0; i < buf.length; i += CH) bin += String.fromCharCode(...buf.subarray(i, i + CH));
  return btoa(bin);
}
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

// ── Datas padrão: 01/01 do ano corrente → hoje (BRT) ─────────────────────
function hojeBRT(): string { return new Date(Date.now() - 3 * 3600 * 1000).toISOString().slice(0, 10); }
function validaData(s: unknown, fb: string): string { return (typeof s === "string" && /^\d{4}-\d{2}-\d{2}$/.test(s)) ? s : fb; }

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return json(405, { erro: "Use POST." });
  let body: any; try { body = await req.json(); } catch { return json(400, { erro: "JSON inválido." }); }
  const acao = String(body?.acao || "");
  const token = String(body?.token || "");
  if (!token) return json(401, { erro: "Sessão ausente." });

  try {
    const me = await whoami(token);
    if (!me.ok || !me.matricula) return json(401, { erro: me.erro || "Sessão inválida." });

    // ── Cadastrar/atualizar a própria credencial ──
    if (acao === "salvar_cred") {
      if (!me.pode) return json(403, { erro: "Sem permissão (SRAI / Aux P3 / Admin)." });
      const cpf = String(body?.cpf || "").trim();
      const senha = String(body?.senha || "");
      if (cpf.replace(/\D/g, "").length !== 11) return json(400, { erro: "CPF inválido." });
      if (senha.length < 3) return json(400, { erro: "Senha inválida." });
      // valida a credencial no GAIA antes de guardar (evita salvar senha errada)
      const tk = await gaiaLogin(cpf, senha);
      if (!tk) return json(400, { erro: "CPF ou senha do GAIA não confere (login recusado)." });
      await credUpsert({ matricula: me.matricula, cpf: cpf.replace(/\D/g, ""), senha_cifrada: await cifrar(senha), atualizado_por: me.matricula, atualizado_em: new Date().toISOString() });
      return json(200, { ok: true });
    }

    // ── Tem credencial cadastrada? ──
    if (acao === "status_cred") {
      const c = await credGet(me.matricula);
      return json(200, { ok: true, tem: !!c });
    }

    // ── Sincronizar: login → solicitar → aguardar → baixar o xlsx ──
    if (acao === "sincronizar" || acao === "baixar") {
      if (!me.pode) return json(403, { erro: "Sem permissão (SRAI / Aux P3 / Admin)." });
      const cred = await credGet(me.matricula);
      if (!cred) return json(428, { erro: "Você ainda não cadastrou sua credencial do GAIA.", precisaCadastrar: true });
      const senha = await decifrar(cred.senha_cifrada);
      const tk = await gaiaLoginCached(me.matricula, cred.cpf, senha);
      if (!tk) return json(502, { erro: "Login no GAIA falhou (senha pode ter mudado — recadastre)." });

      // escopo "bpm"  = relatório das 7 Cias (BPM MAmb), abas ENXUTAS → comparativo da GDO;
      // escopo "apoio"= mesmo BPM inteiro (218), porém abas COMPLETAS → autos de
      //                 infração lavrados em municípios da 3ª Cia por militares de
      //                 OUTRAS Cias (apoio em operação), que o 221 não traz.
      // qualquer outro valor mantém o padrão da 3ª Cia (221). Backward-compatible.
      const escopo = String(body?.escopo || "");
      const isBpm = escopo === "bpm" || escopo === "apoio";
      const unidade = isBpm ? UNIDADE_BPM : UNIDADE;
      if (isBpm && !unidade) return json(400, { erro: "GAIA_UNIDADE_BPM não configurada na função (defina o id da unidade BPM MAmb)." });
      const light = escopo === "bpm";   // só o comparativo das 7 Cias é enxuto; apoio precisa das abas completas
      let ticket = String(body?.ticket || "");
      if (acao === "sincronizar" && !ticket) {
        const de = validaData(body?.de, `${hojeBRT().slice(0, 4)}-01-01`);
        const ate = validaData(body?.ate, hojeBRT());
        ticket = await solicitar(tk, de, ate, unidade, light);
      }
      if (!ticket) return json(400, { erro: "ticket ausente." });

      // aguarda só ~20s por chamada (não estoura o gateway); se não ficou pronto,
      // devolve o ticket + progresso e o painel chama 'baixar' de novo.
      const limite = Date.now() + 20_000;
      let st = await statusTicket(tk, ticket);
      while (st.status !== "CONCLUIDO" && st.status !== "ERRO" && Date.now() < limite) {
        await sleep(3000);
        st = await statusTicket(tk, ticket);
      }
      if (st.status === "ERRO") return json(502, { ok: false, erro: "O GAIA retornou ERRO ao gerar o relatório. Tente um período menor." });
      if (st.status !== "CONCLUIDO") return json(200, { ok: true, pronto: false, ticket, status: st.status, prog: st.prog, aviso: "Ainda gerando — chame 'baixar' com este ticket em instantes." });

      const xlsxBase64 = await baixarXlsxBase64(tk, ticket);
      return json(200, { ok: true, pronto: true, ticket, xlsxBase64 });
    }

    return json(400, { erro: `Ação desconhecida: ${acao}` });
  } catch (e) {
    console.error("[gaia-sync] erro:", e);
    return json(500, { erro: String((e as any)?.message ?? e) });
  }
});
