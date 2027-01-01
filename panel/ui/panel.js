(function(){
'use strict';
var src=document.currentScript?document.currentScript.src:'';
var BASE=src.indexOf('/asset?')>=0?src.slice(0,src.indexOf('/asset?')):'';
var token='',current='nodes',timer=null,poll=null;
function $(id){return document.getElementById(id)}
function esc(s){return String(s==null?'':s).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]})}
function arr(v){return Array.isArray(v)?v:[]}
function show(msg,type){var m=$('msg');m.className='msg show '+(type||'info');m.textContent=msg}
function hide(){ $('msg').className='msg' }
function get(kind){return fetch(BASE+'/read?kind='+encodeURIComponent(kind),{cache:'no-store'}).then(function(r){if(!r.ok)throw Error('HTTP '+r.status);var ct=r.headers.get('content-type')||'';return ct.indexOf('json')>=0?r.json():r.text()})}
function post(action,data){
 var body=new URLSearchParams();
 body.set('payload',JSON.stringify(Object.assign({action:action},data||{})));
 return fetch(BASE+'/control',{method:'POST',cache:'no-store',
  headers:{'Content-Type':'application/x-www-form-urlencoded','X-SC-CSRF':token},body:body.toString()})
  .then(function(r){return r.json().then(function(j){if(!r.ok||j.error)throw Error(j.error||('HTTP '+r.status));return j})})
}
function reportHeight(){
 try{if(window.parent&&window.parent!==window)window.parent.postMessage({type:'shellcrash-height',height:Math.ceil(document.documentElement.scrollHeight)},location.origin)}catch(e){}
}
function busyWait(){return new Promise(function(resolve,reject){var tries=0;function check(){get('state').then(function(s){if(!s.busy)return resolve(s);if(++tries>90)return reject(Error('操作超时，请查看日志'));setTimeout(check,1000)}).catch(reject)}setTimeout(check,300)})}
function action(name,data,okMsg){hide();post(name,data).then(function(){show('已提交：'+(okMsg||name),'info');return busyWait()}).then(function(){show(okMsg||'操作完成','ok');return loadAll()}).catch(function(e){show('操作失败：'+e.message,'err');loadAll()})}
function fmtUptime(sec){if(!sec||sec<0)return '—';sec=Math.floor(sec);var d=Math.floor(sec/86400),h=Math.floor(sec%86400/3600),m=Math.floor(sec%3600/60);return (d?d+'天 ':'')+(h?h+'小时 ':'')+m+'分'}
function fmtKB(kb){kb=Number(kb)||0;return kb>=1024?(kb/1024).toFixed(1)+' MB':kb+' KB'}

function renderState(s){
 $('layout').textContent=s.layout==='adapted'?'已适配 ShellCrash':'官方 ShellCrash';
 $('headline').textContent=(s.running?'运行中':'已停止')+' · '+(s.core||'—')+' '+(s.core_version||'')+' · PID '+(s.pid||'—')+(s.api_ok?' · 接口正常':' · 接口不可用');
 $('btn-stop').disabled=!s.running;$('btn-start').disabled=s.running;$('btn-restart').disabled=s.busy;
 $('core-current').textContent=s.core||'—';$('core-ver').textContent=s.core_version||'未知版本';
 var kind=s.core||'singbox',sel=$('core-kind');
 if(!Array.prototype.some.call(sel.options,function(o){return o.value===kind})){
  var extra=document.createElement('option');extra.value=kind;extra.textContent=kind+'（当前内核）';sel.appendChild(extra);
 }
 sel.value=kind;
 var rows=[['运行状态',s.running?'运行中':'已停止'],['进程 PID',s.pid||'—'],['运行时间',fmtUptime(s.uptime_sec)],
  ['内核类型',s.core||'—'],['内核版本',s.core_version||'—'],['控制接口',s.api_ok?'正常 ('+s.api_port+')':'不可用 ('+s.api_port+')'],
  ['内存占用 (RSS)',fmtKB(s.rss_kb)],['系统可用内存',fmtKB(s.mem_available_kb)],['总内存',fmtKB(s.mem_total_kb)],
  ['工具脚本版本',s.tool_version||'—'],['安装形态',s.layout==='adapted'?'AX6S 适配版':'官方原版'],['最近操作',s.last_action&&s.last_action.message? s.last_action.message:'—']];
 $('stat-cards').innerHTML=[['状态',s.running?'运行中':'已停止'],['内核',s.core||'—'],['版本',s.core_version||'—'],['内存',fmtKB(s.rss_kb)]].map(function(x){return '<div><b>'+esc(x[1])+'</b><span>'+esc(x[0])+'</span></div>'}).join('');
 $('status-rows').innerHTML=rows.map(function(r){return '<tr><th>'+esc(r[0])+'</th><td>'+esc(r[1])+'</td></tr>'}).join('');
}
function renderNodes(d){
 var el=$('nodes-content');
 if(!d.ok){el.innerHTML='<div class="muted">内核控制接口不可用，请确认 ShellCrash 正在运行。</div>';return}
 var groups=arr(d.groups);
 if(!groups.length){el.innerHTML='<div class="muted">未发现可切换的策略组。请先在 ShellCrash 中导入订阅。</div>';return}
 el.innerHTML=groups.map(function(g){
  var opts=arr(g.options).map(function(o){return '<option value="'+esc(o)+'"'+(o===g.now?' selected':'')+'>'+esc(o)+'</option>'}).join('');
  return '<div class="field"><label>'+esc(g.name)+'（'+esc(g.type)+'） · 当前：'+esc(g.now||'—')+'</label><div class="row"><select data-group="'+esc(g.name)+'">'+opts+'</select><button class="sec" data-switch="'+esc(g.name)+'">应用</button></div></div>'
 }).join('');
 el.querySelectorAll('[data-switch]').forEach(function(btn){btn.addEventListener('click',function(){
  var g=btn.getAttribute('data-switch'),sel=null;
  el.querySelectorAll('select[data-group]').forEach(function(s){if(s.getAttribute('data-group')===g)sel=s});
  if(!sel)return;action('select_proxy',{group:g,name:sel.value},'已切换到 '+sel.value);
 })});
}
function renderSub(d){
 var rows=arr(d.rows).slice();if(!rows.length)rows.push({name:'',url:''});
 $('sub-rows').innerHTML=rows.map(function(r){return '<div class="sub-row"><input class="sname" placeholder="订阅名称" value="'+esc(r.name)+'"><input class="surl" placeholder="https://..." value="'+esc(r.url)+'"><button class="danger" data-del>删除</button></div>'}).join('');
 $('sub-rows').querySelectorAll('[data-del]').forEach(function(b){b.addEventListener('click',function(){b.parentNode.removeChild(b.parentNode)})});
}
function readSubRows(){var out=[];$('sub-rows').querySelectorAll('.sub-row').forEach(function(row){
 var name=row.querySelector('.sname').value.trim(),url=row.querySelector('.surl').value.trim();if(name||url)out.push({name:name,url:url})});return out}
function renderDns(d){
 ['dns_mod','dns_protect','hosts_opt','ecs_subnet','ipv6_dns','dns_redir_port','dns_nameserver','dns_fallback','dns_resolver'].forEach(function(k){
  var el=$(k);if(el)el.value=d[k]||(el.tagName==='SELECT'?el.options[0].value:'');
 });
}
function loadAll(){
 return Promise.all([get('state'),get('proxies'),get('subscription'),get('dns')]).then(function(r){
  renderState(r[0]);renderNodes(r[1]);renderSub(r[2]);renderDns(r[3]);
 }).catch(function(e){show('读取状态失败：'+e.message,'err')});
}
function loadLogs(){hide();get('logs').then(function(t){$('log-output').textContent=t||'暂无日志'}).catch(function(e){show('读取日志失败：'+e.message,'err')})}
function switchTab(name){current=name;
 document.querySelectorAll('#tabs button').forEach(function(b){b.classList.toggle('active',b.getAttribute('data-tab')===name)});
 document.querySelectorAll('.tab').forEach(function(s){s.style.display=s.id==='tab-'+name?'':'none'});
 if(name==='logs')loadLogs();else if(name==='nodes')get('proxies').then(renderNodes).catch(function(){});
 else if(name==='sub')get('subscription').then(renderSub).catch(function(){});
 else if(name==='dns')get('dns').then(renderDns).catch(function(){});
 else loadAll();
}
function init(){
 get('auth').then(function(a){token=a.token;return loadAll()}).then(function(){
  reportHeight();
  timer=setInterval(function(){get('state').then(renderState).catch(function(){})},5000);
  poll=setInterval(function(){if(current==='logs')loadLogs();else if(current==='nodes')get('proxies').then(renderNodes).catch(function(){})},15000);
  setInterval(reportHeight,2000);
  if(window.ResizeObserver)new ResizeObserver(reportHeight).observe(document.documentElement);
 }).catch(function(e){show('初始化失败：'+e.message,'err')});
 $('tabs').addEventListener('click',function(e){var b=e.target.closest('button[data-tab]');if(b)switchTab(b.getAttribute('data-tab'))});
 $('refresh').addEventListener('click',function(){loadAll();if(current==='logs')loadLogs()});
 $('btn-start').addEventListener('click',function(){action('service',{op:'start'},'服务已启动')});
 $('btn-stop').addEventListener('click',function(){action('service',{op:'stop'},'服务已停止')});
 $('btn-restart').addEventListener('click',function(){action('service',{op:'restart'},'服务已重启')});
 $('sub-add').addEventListener('click',function(){var d=document.createElement('div');d.className='sub-row';d.innerHTML='<input class="sname" placeholder="订阅名称"><input class="surl" placeholder="https://..."><button class="danger" data-del>删除</button>';d.querySelector('[data-del]').addEventListener('click',function(){d.parentNode.removeChild(d)});$('sub-rows').appendChild(d)});
 $('sub-save').addEventListener('click',function(){action('set_sub',{rows:readSubRows()},'订阅已保存并更新')});
 $('sub-update').addEventListener('click',function(){action('update_sub',{},'订阅已更新')});
 $('core-apply').addEventListener('click',function(){action('switch_core',{core:$('core-kind').value},'内核已切换')});
 $('dns-save').addEventListener('click',function(){var v={};['dns_mod','dns_nameserver','dns_fallback','dns_resolver','dns_protect','hosts_opt','ecs_subnet','ipv6_dns','dns_redir_port'].forEach(function(k){var x=$(k).value.trim();if(x!=='')v[k]=x});action('set_dns',{values:v},'DNS 设置已保存')});
 $('logs-refresh').addEventListener('click',loadLogs);
 $('logs-clear').addEventListener('click',function(){action('clear_logs',{},'面板日志已清空')});
}
init();
})();
