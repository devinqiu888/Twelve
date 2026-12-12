const headers = {'Cache-Control':'private, no-store','Referrer-Policy':'no-referrer',
    'X-Content-Type-Options':'nosniff','X-Robots-Tag':'noindex, nofollow',
    'Content-Security-Policy':"default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; frame-ancestors 'none'; base-uri 'none'"};
const respond = (body, status=200, extra={}) => new Response(body,{status,headers:{...headers,...extra}});
const stylesheet = `
:root{--ink:#172f2a;--muted:#536b65;--brand:#155c4f;--line:#d3dfd9;--paper:#fff;--ground:#f4f6f2;color-scheme:light}
*{box-sizing:border-box}body{margin:0;color:var(--ink);background:var(--ground);font:15px/1.6 system-ui,-apple-system,sans-serif}
header{background:#163a33;color:white;padding:.9rem clamp(1rem,3vw,3rem);display:flex;align-items:center;gap:1rem}
header strong{font-size:1.45rem;letter-spacing:-.05em}header span{padding-left:1rem;border-left:1px solid #66867e;color:#deebe4;font-size:.92rem}
.shell{display:grid;grid-template-columns:13.5rem minmax(0,1fr);min-height:calc(100vh - 4rem);max-width:110rem;margin:auto}
aside{padding:2rem 1rem;background:#e9efea;border-right:1px solid var(--line)}
aside nav{display:grid;gap:.25rem}aside a{display:block;color:#2c4d42;padding:.65rem .9rem;text-decoration:none;border-radius:.4rem}
aside a:hover,aside a[aria-current]{background:#d6e6dc;color:#103e2e}aside a[aria-current]{font-weight:700;box-shadow:inset 3px 0 #276247}
aside form{margin:2rem .9rem 0}aside button{background:transparent;color:var(--muted);border:1px solid #b7c8bd}
main{min-width:0;width:100%;max-width:85rem;margin:0 auto;padding:clamp(1.25rem,3vw,3rem)}
main.solo{max-width:38rem;margin:10vh auto;background:white;border:1px solid var(--line);border-radius:1rem}
h1,h2,h3{line-height:1.28;text-wrap:balance}h1{font-size:clamp(1.9rem,3.2vw,2.7rem);letter-spacing:-.045em;margin:0 0 1.4rem}
h2{font-size:1.22rem;margin:0 0 .65rem}h3{font-size:1.05rem;margin:.9rem 0 .3rem}p{margin:.6rem 0 1rem}
section,article,.scroll,main>form,.workspace>article{background:var(--paper);border:1px solid var(--line);border-radius:.6rem}
section,article,main>form{padding:clamp(.85rem,1.7vw,1.4rem);margin:0 0 1rem}section section,article article{border:0;border-top:1px solid var(--line);padding:.8rem 0}
.workspace,.overview{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:1rem}.overview section,.workspace article,.workspace section{min-width:0}
a{color:var(--brand);text-underline-offset:.2em}button{border:1px solid transparent;border-radius:.35rem;background:var(--brand);color:white;font:inherit;font-weight:600;padding:.5rem .9rem;cursor:pointer}button:hover{filter:brightness(.88)}
input,select{font:inherit;color:inherit;max-width:100%;padding:.48rem .7rem;border:1px solid #a7bcb0;border-radius:.35rem;background:white}
label{display:inline-grid;gap:.25rem;margin:.25rem .65rem .35rem 0;color:var(--muted);font-size:.93rem}
form:has(>label){display:flex;align-items:end;flex-wrap:wrap;gap:.5rem .8rem}form>label{margin:0}summary{cursor:pointer}
input[type=number]{width:7rem}form{margin:.55rem 0}button,input,select{min-height:2.65rem}
.scroll{overflow:auto}table{border-collapse:collapse;width:100%;font-variant-numeric:tabular-nums;background:white}
td,th{text-align:left;padding:.65rem .8rem;border-bottom:1px solid var(--line);vertical-align:middle}th{color:var(--muted);white-space:nowrap}thead{background:#edf3ee}
td form,td form button{margin:0}td button{white-space:nowrap}tbody tr:hover{background:#f8faf7}
code{display:block;width:fit-content;max-width:100%;overflow-wrap:anywhere;background:#e5efe7;padding:.7rem 1rem;letter-spacing:.12em;font:600 1.5rem ui-monospace,monospace;user-select:all}
meter{display:block;width:100%;accent-color:var(--brand)}li{margin:.45rem 0}:focus-visible{outline:3px solid #a9701d;outline-offset:2px}
@media(max-width:54rem){.shell{display:block}aside{padding:.45rem 1rem;display:flex;align-items:center;gap:.7rem;border-bottom:1px solid var(--line);border-right:0}aside nav{display:flex;overflow:auto;flex:1}aside a{white-space:nowrap}aside form{margin:0}aside button{font-size:.8rem}.workspace,.overview{grid-template-columns:1fr}}
@media(max-width:36rem){main.solo{margin:2rem auto}header{padding:.6rem 1rem}td,th{padding:.45rem}.overview{gap:0}}
`;
const logoutControl='<form method="post" action="/logout"><button>退出登录</button></form>';
export function page(body,status=200,heading='设备邀请',service='自建服务后台') {
    let nav='';
    if(body.startsWith('<nav')){
        const end=body.indexOf('</nav>')+6;
        nav=body.slice(0,end).replace(/ · /g,'').replace('>'+heading+'</a>',' aria-current="page">'+heading+'</a>');
        body=body.slice(end);
    }
    const content=nav ? `<div class="shell"><aside>${nav}${logoutControl}</aside><main><h1>${heading}</h1>${body}</main></div>` :
        `<main class="solo"><h1>${heading}</h1>${body}</main>`;
    return respond(`<!doctype html><html lang="zh-CN"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
        <title>拾贰 · ${heading}</title><style>${stylesheet}</style></head><body><header><strong>拾贰</strong><span>${service}</span></header>${content}</body></html>`,
        status,{'Content-Type':'text/html; charset=utf-8'});
}
