/**
 * Anexos do SRAI → Google Drive (conta painel3cia@gmail.com)
 * ──────────────────────────────────────────────────────────────────────────
 * Web App DEDICADO (projeto só dele — não misturar com AutomaçãoCastro).
 * Recebe o arquivo em base64, grava na pasta "Anexos SRAI", compartilha como
 * "qualquer pessoa com o link (leitor)" e devolve os links para baixar/abrir.
 *
 * COMO PUBLICAR (na conta painel3cia@gmail.com):
 *   1) script.google.com → Novo projeto → cole este código.
 *   2) (recomendado) Serviços  +  →  "Drive API" (serviço avançado) → Adicionar.
 *   3) Implantar → Nova implantação → Tipo: App da Web
 *        • Executar como: Eu (painel3cia@gmail.com)
 *        • Quem tem acesso: Qualquer pessoa
 *   4) Copie a URL que termina em /exec e cole em SRAI_ANEXO_URL (src/srai.html).
 *
 * Teste rápido: abra a URL /exec no navegador → deve responder {ok:true,ping:...}.
 */

var PASTA_NOME = 'Anexos SRAI';
var SEGREDO = ''; // opcional: defina um texto aqui e em SRAI_ANEXO_SECRET (front) para restringir

function _pasta_() {
  var it = DriveApp.getFoldersByName(PASTA_NOME);
  return it.hasNext() ? it.next() : DriveApp.createFolder(PASTA_NOME);
}

function _compartilhar_(file) {
  // 1) serviço avançado Drive (mais confiável — setSharing às vezes falha)
  try {
    if (typeof Drive !== 'undefined' && Drive.Permissions && Drive.Permissions.create) {
      Drive.Permissions.create({ role: 'reader', type: 'anyone' }, file.getId(), { supportsAllDrives: true });
      return;
    }
  } catch (e) {}
  // 2) fallback
  try { file.setSharing(DriveApp.Access.ANYONE_WITH_LINK, DriveApp.Permission.VIEW); } catch (e) {}
}

function _json_(obj) {
  return ContentService.createTextOutput(JSON.stringify(obj)).setMimeType(ContentService.MimeType.JSON);
}

function doGet() { return _json_({ ok: true, ping: 'anexo-srai-drive', pasta: PASTA_NOME }); }

function doPost(e) {
  try {
    var p = JSON.parse((e && e.postData && e.postData.contents) || '{}');
    if (SEGREDO && p.secret !== SEGREDO) return _json_({ ok: false, erro: 'nao autorizado' });
    if (p.action !== 'upload')          return _json_({ ok: false, erro: 'acao invalida' });
    var nome = String(p.name || 'anexo');
    var mime = String(p.mime || 'application/octet-stream');
    var b64  = String(p.dataBase64 || '');
    if (!b64) return _json_({ ok: false, erro: 'arquivo vazio' });

    var blob = Utilities.newBlob(Utilities.base64Decode(b64), mime, nome);
    var file = _pasta_().createFile(blob);
    _compartilhar_(file);
    var id = file.getId();
    return _json_({
      ok: true, id: id, nome: file.getName(),
      web_view_link: 'https://drive.google.com/file/d/' + id + '/view',
      download_link: 'https://drive.google.com/uc?export=download&id=' + id
    });
  } catch (err) {
    return _json_({ ok: false, erro: String((err && err.message) || err) });
  }
}
