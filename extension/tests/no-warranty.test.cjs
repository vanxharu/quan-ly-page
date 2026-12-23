// Tin tự động không nhắc bảo hành: 3 bản noWarranty giống hệt nhau, câu giá / link giữ nguyên, bot máy chủ và mẫu có sẵn không còn nhắc.
const fs=require('fs'),vm=require('vm'),assert=require('assert/strict'),crypto=require('crypto');
const root=__dirname+'/../../',read=f=>fs.readFileSync(root+f,'utf8');
const core=f=>{const t=read(f),a=t.indexOf('// ── Tin tự động không được nhắc'),b=t.indexOf('// ── hết đoạn chép chung');assert(a>0&&b>a,f);return t.slice(a,b).split('\n').map(l=>l.trim()).join('\n');};
assert.equal(core('server/fb-webhook.ts'),core('js/lib/pure.js'));assert.equal(core('server/fb-admin.ts'),core('js/lib/pure.js'));
const w={URL,MetaAIProtocol:{}};w.window=w;vm.runInNewContext(read('js/lib/pure.js'),w);const {noWarranty:n,noWarrantyTitle}=w.Pure;
const same=[ 'Dạ giá 90.000đ ạ.  Mình gửi link nha','• Like · SL 1.000 · 50.000đ\n   https://fb.com/a','Đơn chạy một phần, shop sẽ chạy bù phần thiếu',''];
for(const t of same)assert.equal(n(t),t);
for(const [t,want] of [
  ['Dạ em chào anh 😊 Bên em có bảo hành 30 ngày ạ. Anh gửi em link nha','Dạ em chào anh 😊 Anh gửi em link nha'],
  ['Dạ gói 1.000 like giá 90.000đ, bảo hành 30 ngày, lên nhanh ạ','Dạ gói 1.000 like giá 90.000đ, lên nhanh ạ'],
  ['👤 Tăng Sub: 999k / 1.000 Subscriber (Sub thật, bảo hành dài hạn)\n👍 Like: 100k','👤 Tăng Sub: 999k / 1.000 Subscriber (Sub thật)\n👍 Like: 100k'],
  ['Giá tốt\n⭐️ Cam kết không tụt - Bảo hành rõ ràng.\n📞 Zalo','Giá tốt\n📞 Zalo'],
  ['💎 Cam kết: Người thật 100% - Bảo hành tụt giảm - Kích hoạt nhanh','💎 Cam kết: Người thật 100% - Kích hoạt nhanh'],
  ['• Like bảo hành 30 ngày · SL 1.000 · 50.000đ','• Like · SL 1.000 · 50.000đ'],
  ['• Follow BH 30 ngày · SL 1.000 · 50.000đ','• Follow · SL 1.000 · 50.000đ'],
  ['Nếu tụt, shop bù miễn phí trong 7 ngày.',''],['Gói này không bảo hành ạ',''],['BẢO HÀNH TRỌN ĐỜI'.normalize('NFD'),''],['Like tụt là shop bù liền nha','']])
  assert.equal(n(t),want);
assert.equal(noWarrantyTitle('🛡️ Bảo hành đơn'),'🛡️ Hỗ trợ đơn');
// Mẫu có sẵn + ảnh cũ không còn trong bộ mẫu.
const tpls=JSON.parse(read('data/default-templates.json')).templates;
for(const t of tpls)assert(!/bảo hành|cam kết không tụt/i.test(t.title+t.content),t.id);
const old=[...read('js/templates.js').matchAll(/'([0-9a-f]{24})': '([\w-]+)'/g)];assert.equal(old.length,2);
for(const [,h,f] of old){assert(read('server/fb-webhook.ts').includes(`'${h}': '${f}'`));assert(fs.existsSync(root+`img/bot/${f}.jpg`));
  assert(!tpls.some(t=>t.imageData&&crypto.createHash('sha256').update(t.imageData).digest('hex').startsWith(h)));}
// Bot máy chủ.
process.env.SUPABASE_URL='https://db.test';process.env.SUPABASE_SERVICE_ROLE_KEY='service';
const ext=require.extensions['.ts'];require.extensions['.ts']=require.extensions['.js'];
const {cleanMessage:c}=require(root+'server/fb-webhook.ts');require.extensions['.ts']=ext;
const m=c({text:'Dạ shop bảo hành ạ',quick_replies:[{content_type:'text',title:'Bảo hành',payload:'TEXT:bảo hành'}]});
assert(!/bảo hành/i.test(m.text+m.quick_replies[0].title)&&m.text);assert.equal(m.quick_replies[0].payload,'TEXT:bảo hành');
const g=c({attachment:{type:'template',payload:{template_type:'generic',elements:[{title:'Facebook',subtitle:'Có bảo hành',buttons:[{type:'postback',title:'🛡️ Bảo hành đơn',payload:'FLOW:1'}]}]}}});
assert(!/bảo hành/i.test(JSON.stringify(g)));assert.equal(g.attachment.payload.elements[0].buttons[0].payload,'FLOW:1');
const img={attachment:{type:'image',payload:{attachment_id:'1'}}};assert.deepEqual(c(img),img);
console.log('PASS: automatic messages never mention warranty; prices, links and button payloads survive.');
