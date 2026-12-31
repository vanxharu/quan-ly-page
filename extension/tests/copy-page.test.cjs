// Trang copy.html: mọi ngân hàng chọn được ở phần Hoá đơn đều có logo trong img/banks và trong danh sách của trang.
const fs=require('fs'),path=require('path'),assert=require('assert/strict'),root=path.join(__dirname,'../..');
const page=fs.readFileSync(path.join(root,'copy.html'),'utf8'),list=k=>new RegExp(`${k} = '([^']+)'\\.split`).exec(page)[1].split(' ');
const names=[...fs.readFileSync(path.join(root,'js/services.js'),'utf8').matchAll(/\['\d{6}', '(\w+)'\]/g)].map(m=>m[1]);
assert.ok(names.length>30);
for(const n of names){const e=list('SVG').includes(n)?'svg':list('PNG').includes(n)?'png':'';assert.ok(e&&fs.existsSync(path.join(root,'img/banks',n+'.'+e)),'thiếu logo '+n);}
console.log('copy-page ok');
