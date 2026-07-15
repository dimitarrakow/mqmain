let data={queues:[],channels:[]};
const esc=s=>String(s??"").replace(/[&<>"']/g,c=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]));
const cls=s=>String(s??"").toLowerCase();
function table(cols,rows){return `<div class="scroll"><table><thead><tr>${cols.map(c=>`<th>${esc(c[0])}</th>`).join("")}</tr></thead><tbody>${rows.map(r=>`<tr>${cols.map(c=>`<td>${c[2]?c[2](r):esc(r[c[1]])}</td>`).join("")}</tr>`).join("")}</tbody></table></div>`}
function status(v){return `<span class="${cls(v)} badge">${esc(v)}</span>`}
function renderQueues(){let f=document.querySelector("#qfilter").value.toLowerCase();let rows=data.queues.filter(x=>(x.queue_manager+" "+x.queue_name).toLowerCase().includes(f));
 document.querySelector("#queues").innerHTML=table([["QM","queue_manager"],["Queue","queue_name"],["Depth","current_depth"],["Max","maximum_depth"],["Usage %","usage_percent"],["IP","input_processes"],["OP","output_processes"],["Trend","trend"],["Status","status",r=>status(r.status)],["Reason","reason"]],rows)}
function renderChannels(){let f=document.querySelector("#cfilter").value.toLowerCase();let rows=data.channels.filter(x=>(x.queue_manager+" "+x.channel_name).toLowerCase().includes(f));
 document.querySelector("#channels").innerHTML=table([["QM","queue_manager"],["Channel","channel_name"],["Type","channel_type"],["Status","status",r=>status(r.status)],["Substate","substate"],["Remote QM","remote_qm"],["XMITQ","xmit_queue"],["Last msg date","last_message_date"],["Last msg time","last_message_time"],["Health","health",r=>status(r.health)],["Reason","reason"]],rows)}
async function load(){try{let r=await fetch("/api/overview",{cache:"no-store"});data=await r.json();let crit=data.alerts.filter(x=>x.severity==="CRITICAL").length;
 document.querySelector("#last").textContent=`Last collection: ${data.lastCollection?.collected_at??"n/a"} | success: ${data.lastCollection?.success??"n/a"}`;
 document.querySelector("#cards").innerHTML=[["Queue managers",data.qmgrs.length],["Queues",data.queues.length],["Channels",data.channels.length],["Active alerts",data.alerts.length],["Critical",crit]].map(x=>`<div class="card"><span>${x[0]}</span><strong>${x[1]}</strong></div>`).join("");
 document.querySelector("#alerts").innerHTML=table([["Severity","severity",r=>status(r.severity)],["QM","queue_manager"],["Type","object_type"],["Object","object_name"],["Code","code"],["Message","message"],["First seen","first_seen"],["Last seen","last_seen"]],data.alerts);
 document.querySelector("#qmgrs").innerHTML=table([["QM","queue_manager"],["Status","status"],["Health","health",r=>status(r.health)],["Reason","reason"]],data.qmgrs);
 document.querySelector("#links").innerHTML=table([["Link","link_name"],["Local","local_qm"],["Remote","remote_qm"],["Sender","sender_channel"],["Status","sender_status",r=>status(r.sender_status)],["XMITQ","xmit_queue"],["Depth","xmit_depth"],["TCP","tcp_reachable"],["Health","health",r=>status(r.health)],["Reason","reason"]],data.links);
 renderQueues();renderChannels();setTimeout(load,(data.refreshSeconds||30)*1000)}catch(e){document.querySelector("#last").textContent="Dashboard error: "+e}}
load();
