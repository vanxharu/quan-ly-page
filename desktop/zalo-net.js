// fetch qua mạng Chromium (proxy / VPN / chứng chỉ của Windows như trình duyệt) cho zca-js khi fetch của Node không kết nối được.
// Giữ đúng kiểu zca-js cần: chuyển hướng thủ công + đọc Set-Cookie (Chromium ẩn Set-Cookie nên chép từ phiên riêng ra).
module.exports = (net, ses) => async (url, opts = {}) => {
  let body = opts.body, ct = '';
  if (body != null && typeof body !== 'string' && !Buffer.isBuffer(body)) { const t = new Response(body); body = Buffer.from(await t.arrayBuffer()); ct = t.headers.get('content-type') || ''; }
  // Chromium ẩn Set-Cookie khỏi phản hồi (nhất là lúc chuyển hướng): để Chromium tự giữ cookie trong phiên riêng rồi chép ra Set-Cookie cho zca-js.
  const headersOf = async raw => { const h = new Headers();
    for (const [k, v] of Object.entries(raw || {})) if (!/^set-cookie$/i.test(k)) for (const x of [].concat(v)) h.append(k, String(x));
    for (const c of await ses.cookies.get({ url }).catch(() => [])) h.append('set-cookie', `${c.name}=${c.value}; Domain=${c.domain}; Path=${c.path || '/'}${c.secure ? '; Secure' : ''}${c.httpOnly ? '; HttpOnly' : ''}`);
    return h; };
  // Cookie zca-js gửi (vd phiên đã lưu từ lần trước) → nạp vào phiên Chromium trước khi gửi.
  const hd0 = opts.headers instanceof Headers ? Object.fromEntries(opts.headers) : (opts.headers || {}), ck = Object.entries(hd0).find(([k]) => /^cookie$/i.test(k))?.[1];
  for (const p of String(ck || '').split(/;\s*/)) { const i = p.indexOf('='); if (i > 0) await ses.cookies.set({ url, name: p.slice(0, i).trim(), value: p.slice(i + 1) }).catch(() => {}); }
  return new Promise((resolve, reject) => {
    const req = net.request({ url, method: opts.method || 'GET', session: ses, redirect: 'manual', useSessionCookies: true });
    const hd = opts.headers instanceof Headers ? Object.fromEntries(opts.headers) : (opts.headers || {});
    for (const [k, v] of Object.entries(hd)) if (v != null && !/^(cookie|referrer-policy|priority|content-length|host|connection)$/i.test(k)) try { req.setHeader(k, String(v)); } catch {} // Chromium cấm vài header: bỏ qua // cookie: phiên Chromium tự gửi
    if (ct && !Object.keys(hd).some(k => /^content-type$/i.test(k))) req.setHeader('content-type', ct);
    req.on('redirect', async (status, _m, _u, raw) => { req.abort(); resolve(new Response(null, { status, headers: await headersOf(raw) })); });
    req.on('response', res => { const parts = []; res.on('data', c => parts.push(c)); res.on('error', reject);
      res.on('end', async () => resolve(new Response([204, 304].includes(res.statusCode) ? null : Buffer.concat(parts), { status: res.statusCode, headers: await headersOf(res.headers) }))); });
    req.on('error', reject);
    if (body != null) req.write(body); req.end();
  });
};
