// Size control: newline-delimited initialize, ping and one greet tool only.
const rl = require('node:readline').createInterface({ input: process.stdin });
rl.on('line', line => {
  let q; try { q = JSON.parse(line); } catch { return; }
  if (!('id' in q)) return;
  let result;
  switch(q.method) {
    case 'initialize': result = {protocolVersion:'2025-11-25',capabilities:{tools:{}},serverInfo:{name:'size-control',version:'1'}}; break;
    case 'ping': result = {}; break;
    case 'tools/list': result = {tools:[{name:'greet',inputSchema:{type:'object'}}]}; break;
    case 'tools/call': result = {content:[{type:'text',text:`Hello, ${q.params?.arguments?.name ?? ''}!`}]}; break;
    default: console.log(JSON.stringify({jsonrpc:'2.0',id:q.id,error:{code:-32601,message:'Method not found'}})); return;
  }
  console.log(JSON.stringify({jsonrpc:'2.0',id:q.id,result}));
});
