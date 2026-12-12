import { qrcode } from './vendor/qrcode.mjs';

export const connectionHeaders = {
    'Content-Type': 'text/html; charset=utf-8',
    'Referrer-Policy': 'no-referrer',
    'Content-Security-Policy': "default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'",
};

function escapeHTML(text) {
    const entities = { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' };
    return text.replace(/[&<>"']/g, character => entities[character]);
}

export function connectionPage(api, name) {
    const link = new URL('friendalbum://connect');
    link.searchParams.set('server', api);
    const code = qrcode(0, 'M');
    code.addData(api + '/connect');
    code.make();
    return `<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>连接 拾贰</title>
<style>
body { font: 17px/1.5 system-ui, sans-serif; text-align: center; margin: 0; color: #17251e; background: white }
main { max-width: 26rem; margin: 8vh auto; padding: 1rem }
svg { display: block; width: min(100%, 18rem); height: auto; margin: 1rem auto }
a { display: inline-block; padding: .7rem 1.25rem; background: #214e40; color: white; border-radius: .8rem; text-decoration: none }
small { display: block; overflow-wrap: anywhere; margin: 1rem; color: #48594e }
</style>
</head>
<body><main>
<h1>${escapeHTML(name)}</h1>
<p>打开 拾贰，选择「扫码连接」，对准下方二维码。</p>
${code.createSvgTag({ cellSize: 6, margin: 24, alt: '相册服务连接码' })}
<a href="${escapeHTML(link.href)}">在此 iPhone 上连接</a>
<small>${escapeHTML(api)}</small>
</main></body>
</html>`;
}
