// Hiệu ứng bấm cho mọi nút, thẻ, dòng bấm được (kể cả nút tạo sau): thu nhỏ rồi nảy lại + gợn sóng từ chỗ chạm.
(() => {
  const HIT = 'button,.btn,.chip,.item,summary,[role=button],[role=tab],[role=menuitem],[role=option]';
  const calm = matchMedia('(prefers-reduced-motion: reduce)');
  addEventListener('pointerdown', e => {
    const el = e.button === 0 && !calm.matches && e.target.closest?.(HIT);
    // Ô nhập nằm trong thẻ bấm được: chạm để gõ, không phải bấm thẻ.
    if (!el || el.disabled || e.target.closest('input,textarea,select,[contenteditable=true]')) return;
    const r = el.getBoundingClientRect(), cs = getComputedStyle(el);
    // Nút nhỏ thu rõ, dòng rộng chỉ thu vài px cho khỏi giật.
    const press = el.animate({ scale: [1, Math.max(.92, 1 - 8 / r.width)] }, { duration: 90, easing: 'ease-out', fill: 'forwards' });
    const up = () => {
      removeEventListener('pointerup', up, true); removeEventListener('pointercancel', up, true); removeEventListener('blur', up);
      // Chạm nhanh vẫn thu hết cỡ rồi mới nảy về.
      press.finished.then(() => {
        const from = getComputedStyle(el).scale; press.cancel();
        el.animate({ scale: [from, 1] }, { duration: 260, easing: 'cubic-bezier(.3,2.2,.5,1)' });
      }).catch(() => {});
    };
    addEventListener('pointerup', up, true); addEventListener('pointercancel', up, true); addEventListener('blur', up);

    const box = document.createElement('div'), dot = document.createElement('i'), d = 2 * Math.hypot(r.width, r.height);
    box.className = 'm-ripple'; box.setAttribute('aria-hidden', 'true'); box.append(dot);
    Object.assign(box.style, { left: r.left + 'px', top: r.top + 'px', width: r.width + 'px', height: r.height + 'px', borderRadius: cs.borderRadius, color: cs.color });
    Object.assign(dot.style, { width: d + 'px', height: d + 'px', left: e.clientX - r.left - d / 2 + 'px', top: e.clientY - r.top - d / 2 + 'px' });
    dot.addEventListener('animationend', () => box.remove());
    (el.closest('dialog[open]') || document.body).append(box); // hộp thoại nằm trên cùng, phủ ở body sẽ bị che
  }, true);
  // Mục xổ xuống: chỉ chạy khi người dùng bấm mở, danh sách tự vẽ lại thì không nháy.
  addEventListener('click', e => {
    const d = !calm.matches && e.target.closest?.('summary')?.parentElement;
    if (d) setTimeout(() => { if (d.open) for (const c of d.children) if (c.tagName !== 'SUMMARY') c.animate({ opacity: [0, 1], translate: ['0 -6px', '0 0'] }, { duration: 220, easing: 'ease-out' }); });
  });
})();
