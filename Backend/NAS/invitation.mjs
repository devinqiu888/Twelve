const htmlEntities = { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' };
const escapeHTML = value => value.replace(/[&<>"']/g, char => htmlEntities[char]);

// The caller supplies a validated PUBLIC_ORIGIN and a UUID from the route.
export function invitationPage(origin, invitationID) {
    const invite = origin + '/a/' + invitationID;
    const link = new URL('friendalbum://join');
    link.searchParams.set('url', invite);
    return `<!doctype html>
<html lang="zh-CN">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>拾贰 邀请</title>
<style>
:root { color-scheme: light dark; font: 17px/1.55 system-ui, sans-serif; }
body { margin: 0; }
main { margin: 12vh auto; padding: 0 24px; max-width: 27rem; }
h1 { margin-bottom: 8px; font-size: 1.7rem; }
p { margin: 0 0 1.25rem; }
a { display: inline-block; padding: 11px 18px; border-radius: 12px; font-weight: 600;
    color: Canvas; background: CanvasText; text-decoration: none; }
details { margin-top: 28px; }
dt { font-weight: 600; font-size: .9rem; margin-top: 1rem; }
dd { margin: 2px 0 0; overflow-wrap: anywhere; user-select: all; }
</style>
<main>
<h1>拾贰 邀请</h1>
<p>在 iPhone 上打开邀请，加入好友共享的相册。</p>
<a href="${escapeHTML(link.href)}">在 拾贰 中打开</a>
<dl><dt>相册服务地址</dt><dd>${escapeHTML(origin)}</dd>
<dt>邀请链接</dt><dd>${escapeHTML(invite)}</dd></dl>
<details><summary>手动加入</summary><p>在 拾贰 里选择「连接自己的服务」，粘贴上方服务地址。连接后点首页的加号，选择通过链接加入，再粘贴完整邀请链接。</p></details>
</main></html>`;
}
