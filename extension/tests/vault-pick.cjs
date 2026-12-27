// Test: trả lời đọc user_vault theo select của PostgREST (updated_at, data, tên:data->phần[->con]) từ một kho trong bộ nhớ.
module.exports=(data,url,updated_at=null)=>{const sel=decodeURIComponent((String(url).split('select=')[1]||'').split('&')[0]),row={};
  for(const c of sel.split(',')){if(c==='updated_at')row.updated_at=updated_at;else if(c==='data')row.data=data;else{const m=c.match(/^(\w+):data->(\w+)(?:->(\w+))?$/);if(m){const v=data?.[m[2]];row[m[1]]=(m[3]?v?.[m[3]]:v)??null;}}}
  return JSON.parse(JSON.stringify(row));};
