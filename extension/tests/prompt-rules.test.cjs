// Mọi lệnh viết bài / tạo ảnh đều kèm quy định nội dung, kể cả lệnh tự sửa; bản máy tính và Android giống hệt nhau.
const fs=require('fs'),assert=require('assert/strict'),P=require('../chatgpt-connector/protocol.js');
const read=f=>fs.readFileSync(__dirname+'/../../'+f,'utf8'),dart=read('mobile/lib/gpt.dart');
const rule=n=>[...dart.match(new RegExp('const '+n+' =\\n([\\s\\S]*?);\\n\\n'))[1].matchAll(/'(.*)'/g)].map(m=>m[1]).join('').replace(/\\n/g,'\n');
assert.equal(rule('safePostRules'),P.SAFE_POST);assert.equal(rule('safeImageRules'),P.SAFE_IMAGE);
for(const settings of [undefined,{postPrompt:'Lệnh riêng',imagePrompt:'Ảnh riêng',reddit:false}]){
  const input=P.validate({items:[{key:'a',pageId:'1'}],settings});
  assert.ok(P.prompt(input).includes(P.SAFE_POST));assert.ok(P.imagePrompt({pageName:'A',text:'Bài'},settings).includes(P.SAFE_IMAGE));
}
assert.ok(read('js/auto.js').includes('MetaAIProtocol.SAFE_POST'));assert.ok(!read('js/auto.js').includes('(dịch vụ tăng tương tác mạng xã hội)'));
// Ảnh Cloudflare: lệnh tả cảnh cũng kèm quy định, và giống nhau giữa máy tính và Android.
const C=require('../chatgpt-connector/cloud-image.js'),cdart=read('mobile/lib/cloudimage.dart');
assert.ok(C.sceneMessages('Bài','Ảnh riêng')[0].content.endsWith(P.SAFE_IMAGE));assert.ok(cdart.includes("'$cfSceneRules$safeImageRules'"));
const joined=[...cdart.match(/const cfSceneRules =\n([\s\S]*?);\n\n/)[1].matchAll(/'(.*)'/g)].map(m=>m[1]).join('').replace(/\\n/g,'\n');
assert.equal(joined,C.SCENE_RULES);assert.equal([...cdart.match(/const cfWholeRules =\n([\s\S]*?);\n\n/)[1].matchAll(/'(.*)'/g)].map(m=>m[1]).join('').replace(/\\n/g,'\n'),C.WHOLE_RULES);assert.ok(cdart.includes(`'${C.WHOLE_STYLE.replace('\n','\\n')}'`));
assert.ok(C.wholePost('Bài mẫu',P.IMAGE_PROMPT).endsWith(P.SAFE_IMAGE)&&!C.wholePost('Bài mẫu',P.IMAGE_PROMPT).includes('0899779488')&&C.wholePost('Bài mẫu','Màu nước').includes('Màu nước'));assert.equal(rule('imageMatchRules'),P.IMAGE_MATCH);assert.ok(P.imagePrompt({text:'Bài'},{}).includes(P.IMAGE_MATCH));
assert.equal(C.sceneOf('IDEA: a\nDETAILS: b\nSCENE: A stall.'),'A stall.');assert.equal(C.sceneOf('A stall.'),'A stall.');
for(const x of [C.TEXT_MODEL,C.NEGATIVE,C.DIRECT.replace('\n','\\n'),...C.STYLES,C.NO_TEXT,C.WRITE_MODEL,C.NO_WEB.replace('\n','\\n')])assert.ok(cdart.includes(`'${x}'`));
for(const m of C.IMAGE_MODELS)assert.ok(cdart.includes(`('${m[0]}', '${m[1]}', '${m[2]}', ${m[3]}, ${m[4]}, ${m[5]}),`));
console.log('prompt-rules ok');
