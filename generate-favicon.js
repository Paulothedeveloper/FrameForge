#!/usr/bin/env node
// Monta um .ico com varios tamanhos a partir de PNGs ja renderizados (cada PNG
// vira uma entrada, guardado como PNG dentro do ICO, formato aceito desde o
// Windows Vista). Sem dependencias.
//   node generate-favicon.js saida.ico 16.png 32.png 48.png 256.png
// A tabela de cada entrada leva a largura e a altura lidas do proprio PNG.
const fs = require('fs');

function pngSize(buf) {
    if (buf.length < 24 || buf.toString('latin1', 1, 4) !== 'PNG') throw new Error('nao e um PNG');
    return { w: buf.readUInt32BE(16), h: buf.readUInt32BE(20) };
}

function buildIco(pngs) {
    const head = Buffer.alloc(6 + 16 * pngs.length);
    head.writeUInt16LE(1, 2);            // tipo: icone
    head.writeUInt16LE(pngs.length, 4);
    let offset = head.length;
    pngs.forEach((png, i) => {
        const { w, h } = pngSize(png);
        if (w > 256 || h > 256) throw new Error('ICO aceita ate 256 px');
        const at = 6 + 16 * i;
        head.writeUInt8(w === 256 ? 0 : w, at);
        head.writeUInt8(h === 256 ? 0 : h, at + 1);
        head.writeUInt16LE(1, at + 4);   // planos
        head.writeUInt16LE(32, at + 6);  // bits por pixel
        head.writeUInt32LE(png.length, at + 8);
        head.writeUInt32LE(offset, at + 12);
        offset += png.length;
    });
    return Buffer.concat([head, ...pngs]);
}

if (require.main === module) {
    const [out, ...inputs] = process.argv.slice(2);
    if (!out || inputs.length === 0) { console.error('uso: node generate-favicon.js saida.ico 16.png 32.png ...'); process.exit(1); }
    fs.writeFileSync(out, buildIco(inputs.map(f => fs.readFileSync(f))));
    console.log(out + ': ' + inputs.length + ' tamanho(s)');
}

module.exports = { buildIco, pngSize };
