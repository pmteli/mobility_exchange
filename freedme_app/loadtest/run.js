import http from 'k6/http';
import { check, sleep, fail } from 'k6';
import { Rate, Counter } from 'k6/metrics';
const data = JSON.parse(open('./generated/sessions.json'));
const base = (__ENV.BASE_URL || data.origin).replace(/\/$/, '');
const mode = __ENV.MODE || 'smoke';
const upload = open('./generated/upload.png','b');
if (base !== data.origin || !/^https?:\/\/(web|localhost|127\.0\.0\.1|host\.docker\.internal|loadtest\.freedme\.org)(:\d+)?$/.test(base))
  throw new Error('Only the exact prepared isolated origin is permitted');
if (Date.parse(data.expires_at) < Date.now()) throw new Error('Refresh test sessions first');
const errors = new Rate('server_errors');
const journeys = new Counter('journeys_completed');
const wins = new Counter('contention_winners');
const scenario = mode === 'smoke' ? {executor:'per-vu-iterations', vus:1, iterations:1, exec:'workflow', maxDuration:'2m'} :
  mode === 'submit' ? {executor:'per-vu-iterations', vus:5, iterations:1, exec:'submit', maxDuration:'2m'} :
  mode === 'contention' ? {executor:'per-vu-iterations', vus:10, iterations:1, exec:'contention', maxDuration:'2m'} :
  mode === 'burst' ? {executor:'per-vu-iterations', vus:10, iterations:1, exec:'browse', maxDuration:'2m'} :
  mode === 'load' ? {executor:'ramping-vus', startVUs:1, stages:[{duration:'5m',target:1},{duration:'1m',target:5},{duration:'15m',target:5},{duration:'1m',target:10},{duration:'15m',target:10},{duration:'30m',target:10},{duration:'1m',target:0}], exec:'mixed', gracefulRampDown:'30s'} : null;
if (!scenario) throw new Error('MODE must be smoke, load, burst, submit or contention');
export const options = {scenarios:{test:scenario}, userAgent:'FreeDME-k6-isolated-load-test',
  systemTags:['status','method','name','scenario','expected_response'],
  thresholds:{checks:['rate==1'], server_errors:[{threshold:'rate==0',abortOnFail:true,delayAbortEval:'10s'}],
    'http_req_duration{kind:page}':['p(95)<2000'], ...(mode==='contention' ? {contention_winners:['count==1']} : {})}};
function params(name, kind='page') {return {redirects:0, tags:{name,kind}, timeout:'20s',headers:{'DNT':'1'}};}
function hit(path, name) {const r=http.get(base+path,params(name)); errors.add(r.status>=500 || r.status===0);return r;}
function requireCheck(ok, label) {if(!check(ok,{[label]: x=>x})) fail(label);}
function login(index) {const jar=http.cookieJar();jar.clear(base);Object.entries(data.sessions[index].cookies).forEach(([k,v])=>jar.set(base,k,encodeURIComponent(v),{path:'/'}));}
function page(path,name) {const r=hit(path,name);requireCheck(r.status===200,`${name} accessible`);return r;}
function csrf(r) {const token=r.html().find('meta[name="csrf-token"]').attr('content');if(!token)fail('Missing CSRF token');return token;}
function post(path,fields,r,name) {const result=http.post(base+path,{...fields,authenticity_token:csrf(r)},params(name,'write'));errors.add(result.status>=500 || result.status===0);return result;}
function transaction(id) {return page(`/transactions/${id}`,'transaction');}
function action(id,event,fields={}) {const r=post(`/transactions/${id}`,{event,...fields},transaction(id),event);requireCheck(r.status===302,`${event} redirect`);const next=transaction(id);requireCheck(next.body.includes('Action saved.'),`${event} succeeded`);return next;}
export function setup() {const r=hit('/loadtest-marker.json','isolation-marker');requireCheck(r.status===200 && r.json('run')===data.run && r.json('isolated')===true,'isolated dataset marker matches');return {start:Date.now()+3000};}
export function browse() {
 login(10+(__VU-1)%10);
 page('/equipment','catalog');page('/equipment?query=Equipment&page=2','search');
 const id=data.listings[10+(__VU+__ITER)%(data.listings.length-11)];
 const detail=page(`/equipment/${id}`,'equipment');
 const photo=detail.html().find('img[src^="/equipment-photos/"]').first().attr('src');
 requireCheck(!!photo,'equipment photo exists');
 if(photo){const r=hit(photo,'equipment-image');requireCheck(r.status===200,'photo loads');}
 page('/activity','activity');journeys.add(1,{journey:'browse'});sleep(1+Math.random()*2);
}
export function workflow() {
 const lane=(__VU-1)%10,id=data.listings[lane];login(10+lane);
 const r=post(`/equipment/${id}/request`,{consent:'1',outcome:'pass'},page(`/equipment/${id}/request`,'request-form'),'request');
 const match=(r.headers.Location||'').match(/\/transactions\/([\w-]+)$/);
 requireCheck(r.status===302 && !!match,'request creates transaction');const exchange=match[1];
 login(lane);action(exchange,'approve',{meeting_at:new Date(Date.now()+172800000).toISOString(),location:'Fictional public library'});
 login(10+lane);const offered=transaction(exchange);
 const proposal=offered.html().find('input[name="proposal_id"]').first().attr('value');requireCheck(!!proposal,'proposal exists');
 const accepted=action(exchange,'accept',{proposal_id:proposal});requireCheck(accepted.body.includes('READY FOR PICKUP'),'pickup ready');
 action(exchange,'cancel');const available=page(`/equipment/${id}`,'released-equipment');
 requireCheck(available.html().find(`a[href="/equipment/${id}/request"]`).size()>0,'equipment available again');
 journeys.add(1,{journey:'request-offer-accept-cancel'});sleep(2);
}
export function submit() {
 login((__VU-1)%10);
 const form=page('/donate','donation-form');
 const category=form.html().find('select[name="listing[category_id]"] option[value]:not([value=""])').first().attr('value');
 requireCheck(!!category,'donation category exists');
 const payload={'authenticity_token':csrf(form),'listing[title]':`Load Test ${data.run} duplicate ${__VU} ${Date.now()}`,
 'listing[description]':'FICTIONAL load test submission', 'listing[public_locality]':'Fremont 94536',
 'listing[category_id]':category,'listing[offer_kind]':'gift','listing[condition_code]':'gently_used',
 'listing[no_missing_parts_affirmed]':'1','listing[fully_functional_affirmed]':'1','listing[truthfulness_affirmed]':'1',
 'listing[photos][]':http.file(upload,'load-test-equipment.png','image/png')};
 const replies=http.batch([{method:'POST',url:base+'/listings',body:payload,params:params('submit','write')},
 {method:'POST',url:base+'/listings',body:payload,params:params('duplicate-submit','write')}]);
 replies.forEach(r=>errors.add(r.status>=500 || r.status===0));
 requireCheck(replies.filter(r=>r.status===302 && /activity/.test(r.headers.Location||'')).length===1,'one donation submitted');
 requireCheck(replies.filter(r=>r.status===422 && /already exists/.test(r.body)).length===1,'duplicate donation rejected');
 journeys.add(1,{journey:'duplicate-submit'});
}
export function mixed() {if(__ITER%5===4)workflow();else browse();}
export function contention(info) {
 login(10+(__VU-1)%10);
 const form=page(`/equipment/${data.contention}/request`,'contention-form');
 sleep(Math.max(0,(info.start-Date.now())/1000));
 const r=post(`/equipment/${data.contention}/request`,{consent:'1',outcome:'pass'},form,'competing-request');
 const winner=r.status===302 && /\/transactions\/[\w-]+$/.test(r.headers.Location||'');
 wins.add(winner?1:0);
 requireCheck(winner || (r.status===302 && /\/activity/.test(r.headers.Location||'')),'winner or controlled unavailable response');
}
export function handleSummary(summary) {return {[`generated/${mode}-summary.json`]:JSON.stringify(summary,null,2),stdout:`${mode} complete. See generated/${mode}-summary.json for thresholds and timings.\n`};}
