// Lịch đăng: gõ chữ rồi bấm Duyệt ngay (hai lần sửa chồng nhau) phải giữ cả hai. Danh sách bài nhớ tạm: vừa đăng thì phải đọc lại.
const fs=require('fs'),vm=require('vm'),assert=require('assert/strict'),js=f=>fs.readFileSync(__dirname+'/../../js/'+f,'utf8').replace(/\r/g,'');
(async()=>{
  const wait=()=>new Promise(r=>setTimeout(r,3)),db={q:[{id:'a',text:'cũ',status:'draft'}]};let failOnce=true;
  const ctx=vm.createContext({QUEUE:'q',DB:{get:async()=>{await wait();return structuredClone(db.q);},set:async(k,v)=>{await wait();if(failOnce){failOnce=false;throw Error('đĩa đầy');}db.q=v;}}});
  const s=js('planner.js');vm.runInContext(s.slice(s.indexOf('  let writes ='),s.indexOf('\n  }\n',s.indexOf('  function patch('))+5)+';this.patch=patch;',ctx);
  await assert.rejects(ctx.patch('a',{text:'x'}));
  await Promise.all([ctx.patch('a',{text:'mới'}),ctx.patch('a',{status:'approved'})]);
  assert.deepEqual({...db.q[0]},{id:'a',text:'mới',status:'approved'},'lần ghi lỗi trước không chặn lần sau; hai lần sửa không đè nhau');
  const c=js('core.js'),w=vm.createContext({App:{publish:async()=>{throw Error('Failed to fetch');}},Date,Element:Object,Error});
  vm.runInContext(c.slice(c.indexOf('App.postsChanged ='),c.indexOf('// Link mở đúng chỗ trên Meta:')),w);
  await assert.rejects(w.App.publish());assert.ok(w.App.postsAt,'đăng lỗi giữa chừng cũng phải đọc lại danh sách');
  const lost=(m,x)=>w.App.maybePosted(Object.assign(Error(m),x));
  assert.equal(lost('Failed to fetch'),true);assert.equal(lost('Failed to fetch',{code:100}),false);assert.equal(lost('Thiếu quyền'),false);assert.equal(lost('x',{maybePosted:true}),true);
  console.log('PASS');
})().catch(e=>{console.error(e);process.exitCode=1;});
