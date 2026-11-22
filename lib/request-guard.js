// Quem pode falar com o servidor administrativo. Funcao pura (testada em
// tests/server.test.js): recebe so o que importa da requisicao e a porta.
//
// - Host tem de ser exatamente localhost:PORTA ou 127.0.0.1:PORTA. Isso barra
//   DNS rebinding (o navegador manda o nome do site atacante no Host) e
//   qualquer acesso por IP de rede.
// - Origin, quando vem, tem de ser exatamente http://<esse mesmo Host>.
// - Leitura (GET/HEAD) pode vir sem Origin: e a navegacao direta da pagina.
// - Todo o resto (POST etc.) exige Origin valida E o cabecalho X-FrameForge: 1,
//   que so a propria pagina envia. Um formulario ou <img> de outro site nao
//   consegue mandar cabecalho proprio sem preflight, e o preflight e recusado.
function checkRequest(req, port) {
    const deny = (reason) => ({ ok: false, status: 403, reason });
    const host = req.host;
    if (host !== `localhost:${port}` && host !== `127.0.0.1:${port}`) return deny('Host não permitido');

    const origin = req.origin;
    if (origin !== undefined && origin !== `http://${host}`) return deny('Origin não permitida');

    if (req.method === 'GET' || req.method === 'HEAD') return { ok: true };
    if (origin === undefined) return deny('Origin ausente');
    if (req.marker !== '1') return deny('Cabeçalho X-FrameForge ausente');
    return { ok: true };
}

module.exports = { checkRequest };
