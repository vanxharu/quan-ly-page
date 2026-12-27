// Bài đã đăng › bộ lọc: Tất cả giữ nguyên, Chưa lên đơn bỏ bài đã có đơn, Ít tương tác xếp ít trước (cùng thì bài mới trước).
const assert=require('assert'),fs=require('fs'),vm=require('vm');
const App={tab(){}};
vm.runInNewContext(fs.readFileSync(__dirname+'/../../js/posts.js','utf8'),{App,console});
const p=(id,likes,at)=>({id,likes,comments:0,shares:0,at});
const l=[p('a',1,4),p('b',50,3),p('c',3,2),p('d',3,1)],ord=x=>x.id==='a'?1:0,ids=r=>r.map(x=>x.id);
assert.deepEqual(ids(App.filterPosts(l,'all',ord)),['a','b','c','d']);
assert.deepEqual(ids(App.filterPosts(l,'unordered',ord)),['b','c','d']);
assert.deepEqual(ids(App.filterPosts(l,'low',ord)),['a','c','d','b']);
console.log('post filter ok');
