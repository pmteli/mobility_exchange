(() => {
  if (window.freeDmeAnalyticsLoaded) return;
  window.freeDmeAnalyticsLoaded = true;
  let enabled = false, page = null, active = 0, last = Date.now(), focused = document.hasFocus(), interaction = Date.now();
  const csrf = () => document.querySelector('meta[name="csrf-token"]')?.content;
  const pageName = () => {
    const p = location.pathname;
    const exact = {'/':'home','/equipment':'equipment','/donate':'donate','/activity':'activity','/how-it-works':'how_it_works','/resources':'resources','/sign-in':'sign_in','/register':'register','/my-account':'my_account'};
    return exact[p] || (/^\/equipment\/[^/]+\/request$/.test(p) ? 'request' : /^\/equipment\/[^/]+$/.test(p) ? 'equipment_details' : /^\/identity-documents\/[^/]+$/.test(p) ? 'identity_review' : /^\/transactions\/[^/]+$/.test(p) ? 'transaction' : /^\/listings\/[^/]+\/edit$/.test(p) ? 'edit_equipment' : null);
  };
  const send = (name, seconds = 0) => {
    if (!enabled || !page || !csrf()) return;
    fetch('/analytics/events', {method:'POST', credentials:'same-origin', keepalive:true,
      headers:{'Content-Type':'application/json','X-CSRF-Token':csrf()},
      body:JSON.stringify({name,page,seconds,key:crypto.randomUUID()})}).catch(() => {});
  };
  const flush = () => { if (active > 0) send('engagement', Math.min(30, Math.floor(active))); active = 0; };
  let generation = 0;
  const load = async () => {
    const mine = ++generation;
    enabled = false; active = 0; page = pageName(); last = Date.now();
    if (!page || navigator.doNotTrack === '1' || navigator.globalPrivacyControl) return;
    try { const r = await fetch('/analytics/context', {credentials:'same-origin',cache:'no-store'}); const data = await r.json(); if (mine !== generation) return; enabled = data.enabled === true; send('page_view'); } catch (_) {}
  };
  document.addEventListener('turbo:before-visit', () => { flush(); enabled = false; generation++; });
  document.addEventListener('turbo:load', load);
  if (!window.Turbo) { if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', load, {once:true}); else load(); }
  ['pointerdown','keydown','touchstart','scroll'].forEach(type => document.addEventListener(type, () => { interaction = Date.now(); }, {passive:true}));
  window.addEventListener('focus', () => { focused = true; last = Date.now(); });
  window.addEventListener('blur', () => { focused = false; flush(); });
  document.addEventListener('visibilitychange', () => { if (document.hidden) flush(); last = Date.now(); });
  window.addEventListener('pagehide', flush);
  setInterval(() => { const now = Date.now(); if (enabled && focused && !document.hidden && now - interaction < 30000) active += Math.min(5, (now-last)/1000); last=now; if(active>=30) flush(); }, 5000);
  document.addEventListener('change', e => {
    if (!e.target.files?.length) return;
    if (e.target.matches('[data-equipment-camera]')) send('equipment_camera_selected');
    else if (e.target.matches('[data-identity-camera]')) send('identity_camera_selected');
    else if (e.target.matches('input[type="file"]') && ['donate','edit_equipment'].includes(page)) send('equipment_file_selected');
    else if (e.target.matches('input[type="file"]') && page === 'request') send('identity_file_selected');
  });
})();
