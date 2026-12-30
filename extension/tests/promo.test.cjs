// Mẫu bài khuyến mãi: dịp, lời lệnh giống bản Android; ưu đãi chép đúng, bài và ảnh gắn với dịp; bài thường ngày không đổi.
const fs=require('fs'),vm=require('vm'),assert=require('assert/strict'),base=__dirname+'/../chatgpt-connector/';
const P=require(base+'protocol.js'),C=require(base+'cloud-image.js'),dart=fs.readFileSync(__dirname+'/../../mobile/lib/promo.dart','utf8');
const rows=n=>[...dart.match(new RegExp('const '+n+' = \\[\\n([\\s\\S]*?)\\n\\];'))[1].matchAll(/^ {2}\((.*)\),$/gm)].map(m=>vm.runInNewContext('['+m[1]+']').slice());
for(const [name,js] of [['promoOccasions',P.PROMO_OCCASIONS],['promoMoons',P.PROMO_MOONS],['promoKinds',P.PROMO_KINDS]])assert.equal(JSON.stringify(rows(name)),JSON.stringify(js));
const text=n=>dart.match(new RegExp(`const ${n} =\\n    '(.*)';`))[1].replace(/\\n/g,'\n');
for(const [n,js] of [['promoPostRules',P.PROMO_POST],['promoDayRules',P.PROMO_DAY],['promoAnyDay',P.PROMO_ANYDAY],['promoImageRules',P.PROMO_IMAGE],['promoImageDayRules',P.PROMO_IMAGE_DAY],['everydayRule',P.EVERYDAY]])assert.equal(text(n),js);
const now=(y,m,d)=>P.promoNow(new Date(y,m-1,d,8)).map(x=>x.name);
assert.deepEqual(now(2026,12,30),['Tết Dương lịch','Cuối tháng lãnh lương']);assert.deepEqual(now(2027,1,1),['Tết Dương lịch']);assert.deepEqual(now(2027,1,10),[]);
assert.deepEqual(now(2027,1,22),['Tết Nguyên đán']);assert.deepEqual(now(2027,2,5),['Tết Nguyên đán']);assert.deepEqual(now(2027,2,6),[]);
assert.deepEqual(now(2027,2,25),['Cuối tháng lãnh lương']);assert.deepEqual(now(2027,9,15),['Trung thu']);assert.deepEqual(now(2027,11,26),['Black Friday']);assert.deepEqual(now(2026,11,27),['Black Friday','Cuối tháng lãnh lương']);
const promo={kind:'dip',occasion:'Tết Dương lịch',percent:'20',until:'đến hết ngày 1/1'},items=[{key:'a',pageId:'1'}];
const input=P.validate({items,promo}),ask=P.prompt(input),offer=input.settings.promo;
for(const x of ['giảm 20% dịch vụ','Thời hạn: đến hết ngày 1/1.','dịp Tết Dương lịch','kế hoạch và khởi đầu năm mới',P.SAFE_POST])assert.ok(ask.includes(x),x);
assert.ok(!/\{(dịp|giảm|kiểu|gợi ý|thời hạn)\}/.test(ask)&&!ask.includes('Cách viết riêng')&&!ask.includes('reddit_unavailable')&&input.workflow!==P.WORKFLOW);
const draw=P.imagePrompt({text:'Bài'},input.settings);assert.ok(draw.includes('nguyên văn: "Tết Dương lịch giảm 20%"')&&draw.includes('tờ lịch sang trang')&&draw.includes(P.SAFE_IMAGE));
assert.ok(C.wholePost('Bài',P.IMAGE_PROMPT,offer).includes('tờ lịch sang trang')&&!C.wholePost('Bài',P.IMAGE_PROMPT).includes('khuyến mãi'));
assert.ok(P.promoPost({...offer,kind:'combo',until:''}).includes('không nhắc tới hạn chót')&&!P.promoPost({...offer,kind:'combo'}).includes('Tết'));
for(const bad of [{...promo,percent:''},{...promo,percent:120},{...promo,occasion:' '}])assert.throws(()=>P.validate({items,promo:bad}));
const plain=P.validate({items});assert.ok(!('promo' in plain.settings)&&P.prompt(plain).includes(P.EVERYDAY)&&P.prompt(plain).includes('Cách viết riêng'));
(async()=>{
  // configureInput thật của bộ nền phải giữ ưu đãi khi lấy lại cài đặt đã lưu.
  const src=fs.readFileSync(base+'background.js','utf8').split('\n').find(l=>l.startsWith('const configureInput')),ctx=vm.createContext({P,CloudImage:{ready:()=>true},cloudConfig:async()=>({}),StudioStorage:{local:{get:async()=>({studioSettings:{postPrompt:'Riêng',reddit:true}})}}});
  const run=vm.runInContext(src+';configureInput',ctx),kept=await run(input),none=await run(P.validate({items}));
  assert.equal(kept.settings.promo.percent,20);assert.equal(kept.settings.reddit,false);assert.equal(none.settings.reddit,true);assert.equal(none.settings.postPrompt,'Riêng');
  console.log('promo ok');
})().catch(e=>{console.error(e);process.exit(1);});
