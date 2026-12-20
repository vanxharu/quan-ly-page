// Số liệu nhắn tin cho màn Thông tin chi tiết: người liên hệ, lượt bắt đầu cuộc trò chuyện (sau ≥ 24 giờ im lặng), đã phản hồi trong 24 giờ.
const assert=require('assert/strict');
process.env.SUPABASE_URL='https://db.test';process.env.SUPABASE_SERVICE_ROLE_KEY='service';
const ext=require.extensions['.ts'];require.extensions['.ts']=require.extensions['.js'];
const { msgInsightsOf }=require(__dirname+'/../../server/fb-admin.ts');require.extensions['.ts']=ext;
const start=Date.UTC(2026,11,1),H=36e5,at=h=>new Date(start+h*H).toISOString();
const rows=[
  {psid:'A',from_page:false,created_at:at(-5)},   // trước kỳ: tin lúc 1h sáng ngày 1 không phải cuộc mới
  {psid:'A',from_page:false,created_at:at(1)},
  {psid:'A',from_page:true,created_at:at(2)},     // trả lời cuộc bắt đầu trước kỳ: không tính vào kỳ
  {psid:'B',from_page:false,created_at:at(3)},    // ngày 0: cuộc mới, được trả lời
  {psid:'B',from_page:true,created_at:at(4)},
  {psid:'B',from_page:false,created_at:at(25)},   // ngày 1, chưa đủ 24 giờ từ tin trước: không phải cuộc mới
  {psid:'C',from_page:false,created_at:at(80)},   // ngày 3: cuộc mới, trả lời sau 30 giờ → chưa phản hồi
  {psid:'C',from_page:true,created_at:at(110)},
];
const r=msgInsightsOf(rows,start,4);
assert.deepEqual(r.contacts,[2,1,0,1]);
assert.deepEqual(r.started,[1,0,0,1]);
assert.deepEqual(r.replied,[1,0,0,0]);
assert.equal(r.contactsPrev,2);assert.equal(r.contactsCur,1);
console.log('PASS: message insights count contacts, new conversations after 24h silence, replies within 24h.');
