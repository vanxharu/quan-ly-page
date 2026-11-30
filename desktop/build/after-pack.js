// Bỏ dxcompiler.dll (~25MB, ~7MB nén): Chromium chỉ dùng cho WebGPU trên D3D12; app (Facebook, Zalo, Business Suite) không cần WebGPU.
const fs = require('fs'), path = require('path');
exports.default = async ctx => { for (const f of ['dxcompiler.dll', 'dxil.dll']) fs.rmSync(path.join(ctx.appOutDir, f), { force: true }); };
