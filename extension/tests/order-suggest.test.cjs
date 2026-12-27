// Bài đã đăng › Gợi ý lên đơn: bài chưa lên đơn trước, 7 ngày gần đây trước, ít tương tác trước, cùng thì bài mới trước.
const assert=require('assert'),fs=require('fs'),vm=require('vm');
const App={tab(){}};
vm.runInNewContext(fs.readFileSync(__dirname+'/../../js/posts.js','utf8'),{App,console});
const now=Date.parse('2026-12-27T12:00:00Z'),d=n=>now-n*864e5-3600e3;
const p=(id,likes,days)=>({id,likes,comments:0,shares:0,at:d(days)});
const out=App.orderSuggest([p('a',1,1),p('b',50,1),p('c',3,2),p('d',0,10),p('e',3,0),p('f',3,3)],x=>x.id==='a'?1:0,now);
assert.deepEqual(out.map(x=>x.id),['e','c','f','b','d','a']);
console.log('order-suggest ok');
