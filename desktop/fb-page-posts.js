// Đọc các bài mới nhất trên trang / trang cá nhân Facebook của khách (chỉ đọc, không bấm thích / bình luận gì):
// link bài, giờ đăng (chữ như Facebook hiện), đoạn chữ, ảnh nhỏ, số cảm xúc / bình luận / chia sẻ.
// Facebook bản máy tính chỉ điền link thật của mốc giờ khi rê chuột → giả rê chuột lên các link trong bài trước khi đọc.
'use strict';

// Số kiểu Facebook Việt / Anh: "1.234", "1,2K", "3 N", "2,5 Tr", "12M".
function fbNum(t) {
  const m = String(t || '').replace(/ /g, ' ').match(/(\d+(?:[.,]\d+)*)\s*(K|N|Tr|M|nghìn|triệu)?\b/i);
  if (!m) return null;
  const u = (m[2] || '').toLowerCase();
  if (!u) return Number(m[1].replace(/[.,]/g, ''));
  const v = parseFloat(m[1].replace(',', '.'));
  return Math.round(v * (/^(k|n|nghìn)$/.test(u) ? 1e3 : 1e6));
}

// Chạy trong trang (chuỗi → executeJavaScript). HOVER: rê chuột ảo; SCRAPE: đọc bài.
const ARTS = `[...document.querySelectorAll('div[aria-posinset], [role="article"]')].filter(a => !a.parentElement?.closest('div[aria-posinset], [role="article"]'))`;
const HOVER = `(() => { const arts = ${ARTS};
  for (const a of arts) for (const x of a.querySelectorAll('a[href]')) { x.dispatchEvent(new MouseEvent('mouseover', { bubbles: true })); x.dispatchEvent(new FocusEvent('focusin', { bubbles: true })); }
  return arts.length; })()`;
const SCRAPE = `(() => {
  const POST = /facebook\\.com\\/(?:[^?#]+\\/(?:posts|videos|reel|photos?)\\/|permalink\\.php|story\\.php|photo\\/?\\?|watch\\/?\\?v=|reel\\/|groups\\/[^/]+\\/(?:posts|permalink)\\/)/i;
  const clean = h => { try { const u = new URL(h, location.href); const keep = new URLSearchParams(); for (const k of ['story_fbid', 'fbid', 'id', 'v']) if (u.searchParams.get(k)) keep.set(k, u.searchParams.get(k));
    return u.origin.replace('//m.', '//www.').replace('//web.', '//www.') + u.pathname.replace(/\\/+$/, '') + (keep.toString() ? '?' + keep : ''); } catch { return ''; } };
  const out = [], seen = new Set();
  for (const a of ${ARTS}) {
    const links = [...a.querySelectorAll('a[href]')].filter(x => POST.test(x.href) && !/comment_id=/.test(x.href));
    const ln = links[0], link = ln ? clean(ln.href) : '';
    const key = link || (a.innerText || '').slice(0, 80); if (!key || seen.has(key)) continue; seen.add(key);
    const time = ln ? (ln.getAttribute('aria-label') || ln.innerText || '').trim().slice(0, 40) : '';
    const msg = a.querySelector('[data-ad-preview="message"], [data-ad-comet-preview="message"]') || [...a.querySelectorAll('div[dir="auto"]')].find(d => (d.innerText || '').trim().length > 15);
    const lab = [...a.querySelectorAll('[aria-label]')].map(x => x.getAttribute('aria-label')).find(l => /^(Tất cả cảm xúc|All reactions)/i.test(l || ''));
    const reactEl = [...a.querySelectorAll('span, div')].find(el => el.childElementCount <= 2 && /^(Tất cả cảm xúc|All reactions):?\\s*\\d/i.test((el.innerText || '').trim()));
    const stat = re => ([...a.querySelectorAll('span, div')].map(el => el.childElementCount <= 1 ? (el.innerText || '').trim() : '').find(t => re.test(t)) || '');
    const img = [...a.querySelectorAll('img')].find(i => /scontent|fbcdn/.test(i.src) && i.width >= 120);
    out.push({ link, time, text: (msg?.innerText || '').replace(/\\s+/g, ' ').trim().slice(0, 160),
      reactions: lab || (reactEl?.innerText || '') || stat(/^\\d[\\d.,]*\\s*(K|N|Tr|M)?$/i), comments: stat(/^\\d[\\d.,]*\\s*(K|N|Tr|M)?\\s*(bình luận|comments?)$/i),
      shares: stat(/^\\d[\\d.,]*\\s*(K|N|Tr|M)?\\s*(lượt chia sẻ|chia sẻ|shares?)$/i), img: img?.src || '' });
  }
  return { posts: out, title: (document.title || '').replace(/^\\(\\d+\\)\\s*/, '').replace(/\\s*[|·-]\\s*Facebook\\s*$/i, '').trim().slice(0, 120), url: location.href };
})()`;

const toPost = p => ({ ...p, likes: fbNum(String(p.reactions || '').replace(/^(Tất cả cảm xúc|All reactions):?/i, '')), comments: fbNum(p.comments), shares: fbNum(p.shares) });

// win: BrowserWindow ẩn đã mở trang; count: số bài cần; cuộn tới khi đủ (tối đa ~15 lần).
async function readPosts(wc, count, wait = ms => new Promise(r => setTimeout(r, ms))) {
  let n = 0;
  for (let i = 0; i < 15; i++) {
    n = await wc.executeJavaScript(HOVER).catch(() => 0);
    if (n >= count + 1) break; // +1: bài ghim đầu trang có thể không phải bài mới
    await wc.executeJavaScript('scrollBy(0, innerHeight * 1.6)').catch(() => {}); await wait(1400);
  }
  await wc.executeJavaScript(HOVER).catch(() => {}); await wait(700);
  const r = await wc.executeJavaScript(SCRAPE);
  return { title: r.title, url: r.url, posts: r.posts.map(toPost).slice(0, count) };
}

module.exports = { fbNum, readPosts, toPost, SCRAPE, HOVER };
