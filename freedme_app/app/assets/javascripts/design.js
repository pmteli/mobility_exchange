// Presentation behavior only. No prototype localStorage, authentication or API mutations.
(() => {
  const preview = document.body.dataset.viewPreview === 'true';
  const dialog = document.getElementById('dialog');
  const modal = document.getElementById('modal');
  let opener, equipmentTitle;
  const sampleTitles = {1:'Folding walker',2:'Adjustable walking cane',3:'Manual wheelchair',4:'Shower chair with back',5:'Bedside commode',6:'Adjustable crutches',7:'Walker awaiting review'};
  function message(text) { const box = document.getElementById('toast'); box.textContent = text; box.hidden = false; box.classList.add('is-visible'); setTimeout(() => box.classList.remove('is-visible'), 5000); }
  function show(name) { const template = document.getElementById(name); if (!template) return; opener = document.activeElement; modal.replaceChildren(template.content.cloneNode(true));
    if (equipmentTitle && ['request_dialog','identity_dialog','question_dialog'].includes(name)) {
      const walker = document.createTreeWalker(modal, NodeFilter.SHOW_TEXT);
      while(walker.nextNode()) walker.currentNode.textContent = walker.currentNode.textContent.replaceAll('Adjustable walking cane', equipmentTitle);
    }
    dialog.showModal(); }
  function close() { dialog.close(); opener?.focus(); }
  function tabs(tab, focus = true, updateUrl = true) {
    const list = tab.closest('[role=tablist]');
    list.querySelectorAll('[role=tab]').forEach(other => { const selected = other === tab; other.setAttribute('aria-selected', selected); other.tabIndex = selected ? 0 : -1; document.getElementById(other.getAttribute('aria-controls')).hidden = !selected; });
    if (list.dataset.tabMemory) {
      try { sessionStorage.setItem(list.dataset.tabMemory, tab.id); } catch (_) { /* Storage may be disabled. */ }
      if (updateUrl) history.replaceState(null, '', `${location.pathname}${location.search}#${tab.getAttribute('aria-controls')}`);
    }
    if (focus) tab.focus();
  }
  // Restore only presentation state, scoped to the signed-in account and browser tab.
  document.querySelectorAll('[data-tab-memory]').forEach(rememberedTabs => {
    const choices = [...rememberedTabs.querySelectorAll('[role=tab]')];
    let saved;
    try { saved = sessionStorage.getItem(rememberedTabs.dataset.tabMemory); } catch (_) { /* Use URL or default tab. */ }
    const hashTarget = () => document.getElementById(location.hash.slice(1));
    const tabForHash = () => {
      const target = hashTarget();
      return choices.find(tab => {
        const panel = document.getElementById(tab.getAttribute('aria-controls'));
        return target && panel && (panel === target || panel.contains(target));
      });
    };
    const restoreHash = () => {
      const tab = tabForHash();
      if (!tab) return false;
      tabs(tab, false, false);
      requestAnimationFrame(() => hashTarget()?.scrollIntoView({block: 'start'}));
      return true;
    };
    if (!restoreHash()) {
      const selected = choices.find(tab => tab.id === saved) || choices[0];
      if (selected) tabs(selected, false, !location.hash);
    }
    window.addEventListener('hashchange', restoreHash);
  });
  function photo(gallery, index) {
    const buttons = [...gallery.querySelectorAll('.gallery-thumb')]; if (!buttons.length) return;
    index = (index + buttons.length) % buttons.length;
    const thumb = buttons[index].querySelector('img'); const image = gallery.querySelector('.detail-image,.gallery-main');
    image.src = thumb.src; image.alt = buttons[index].getAttribute('aria-label');
    gallery.dataset.view = index;
    buttons.forEach((b, n) => b.setAttribute('aria-pressed', n === index));
    const status = gallery.querySelector('.rotator-status'); if (status) status.textContent = `${index + 1} / ${buttons.length} · ${buttons[index].textContent.trim()}`;
  }
  const toggle = document.querySelector('.mobile-menu-toggle'); const header = toggle.closest('header');
  const closeMenu = () => { toggle.setAttribute('aria-expanded','false'); header.classList.remove('mobile-menu-open'); };
  toggle.addEventListener('click', () => { const open = toggle.getAttribute('aria-expanded') !== 'true'; toggle.setAttribute('aria-expanded', String(open)); header.classList.toggle('mobile-menu-open', open); });
  document.addEventListener('click', ev => {
    if (!header.contains(ev.target) || ev.target.closest('header nav a')) closeMenu();
    const button = ev.target.closest('[data-action]'); if (!button) return;
    ev.preventDefault(); const {action, id} = button.dataset;
    const routes = {browse: '/equipment', donate: preview ? '/design-preview/donate' : '/donor/dashboard', detail: '/design-preview/item?item=' + encodeURIComponent(id), edit:'/design-preview/edit', 'cancel-edit':'/design-preview/donor'};
    if (routes[action]) { location.assign(routes[action]); return; }
    if (action === 'close') { close(); return; }
    if (action.endsWith('-tab')) { tabs(button); return; }
    if (action === 'share-drafts') { show('share_dialog'); return; }
    if (action === 'photo' || action === 'detailphoto') { const gallery = button.closest('[data-gallery],.detail-gallery'); photo(gallery, Number(action === 'photo' ? id.split(':')[1] : id)); return; }
    if (action === 'rotate') { const gallery = button.closest('.detail-gallery'); photo(gallery, Number(gallery.dataset.view || 0) + Number(id)); return; }
    const dialogs = {request:'request_dialog', 'begin-evidence':'identity_dialog', 'ask-question':'question_dialog', 'answer-question':'answer_dialog', offer:'approval_dialog', review:'review_dialog'};
    if (dialogs[action] && preview) { if (action !== 'begin-evidence') equipmentTitle=sampleTitles[id]; show(dialogs[action]); return; }
    if (action === 'share') { navigator.clipboard?.writeText(location.href).then(() => message('Link copied.'), () => message('Copy the URL from your browser to share this page.')); return; }
    if (action === 'category') { document.querySelectorAll('.category-row .chip').forEach(chip => chip.classList.toggle('active',chip===button)); const cats=['Walkers','Canes','Shower chairs','Commodes','Crutches','Manual wheelchairs']; document.querySelectorAll('[data-gallery]').forEach(card => { const number=Number(card.querySelector('.gallery-main').src.match(/\/(\d)\.svg/)?.[1]); card.hidden=id!=='All equipment'&&cats[number]!==id; }); return; }
    message('View preview only. This action is not connected to a backend service.');
  });
  document.addEventListener('keydown', ev => {
    if (ev.key==='Escape') closeMenu();
    const tab=ev.target.closest('[role=tab]');
    if(tab && ['ArrowLeft','ArrowRight','Home','End'].includes(ev.key)){ev.preventDefault();const all=[...tab.closest('[role=tablist]').querySelectorAll('[role=tab]')];let n=all.indexOf(tab);n=ev.key==='Home'?0:ev.key==='End'?all.length-1:(n+(ev.key==='ArrowRight'?1:-1)+all.length)%all.length;tabs(all[n]);}
    const gallery=ev.target.closest('.swipe-area')?.closest('.detail-gallery');if(gallery&&['ArrowLeft','ArrowRight'].includes(ev.key)){ev.preventDefault();photo(gallery,Number(gallery.dataset.view||0)+(ev.key==='ArrowRight'?1:-1));}
  });
  let touch;
  document.addEventListener('pointerdown',ev=>{const area=ev.target.closest('.swipe-area');if(area)touch={x:ev.clientX,y:ev.clientY,area};});
  document.addEventListener('pointerup',ev=>{if(!touch)return;const dx=ev.clientX-touch.x,dy=ev.clientY-touch.y;const gallery=touch.area.closest('.detail-gallery');if(Math.abs(dx)>45&&Math.abs(dx)>Math.abs(dy))photo(gallery,Number(gallery.dataset.view||0)+(dx<0?1:-1));touch=null;});
  document.addEventListener('pointercancel',()=>{touch=null;});
  document.addEventListener('change',ev=>{if(ev.target.matches('[data-loan-toggle]')){const field=ev.target.form.querySelector('[data-loan-field]'),input=field.querySelector('input');field.hidden=ev.target.value!=='loan';input.disabled=field.hidden;input.required=!field.hidden;}if(ev.target.matches('#donate-form :is(select,md-outlined-select)[name=kind]')){const field=document.getElementById('loan-until-field'),input=field.querySelector('input');field.hidden=ev.target.value!=='loan';input.disabled=field.hidden;input.required=!field.hidden;}});
  document.addEventListener('submit',ev=>{if(preview||ev.target.closest('dialog')){ev.preventDefault();message('Preview only. Your entries have not been saved or sent.');}});
  dialog.addEventListener('close',()=>opener?.focus());
})();

// Each selected image is checked privately before listing submission.
(() => {
 const input = document.querySelector('[data-equipment-upload]'); if (!input) return;
 const previews = document.querySelector('[data-upload-previews]');
 const error = document.getElementById('photo-upload-error');
 const photoErrors = document.querySelector('[data-photo-errors]');
 const endpoint = input.closest('[data-screening-url]').dataset.screeningUrl;
 const form = input.form;
 const submit = form.querySelector('[data-equipment-submit]');
 const progress = form.querySelector('[data-equipment-submit-progress]');
 const submitLabel = submit?.textContent;
 let submitting = false;
 let files = [...input.files], queue = Promise.resolve();
 const checks = new WeakMap();
 // FR005/FR035. Keep the original on the device. Screen and submit the same file.
 const prepared = new WeakMap();
 const MB = 1024 * 1024;
 const validSize = file => file.size > 0 && file.size <= 25 * MB;
 const syncFiles = () => {
  const data = new DataTransfer();
  files.forEach(file => { if (prepared.has(file)) data.items.add(prepared.get(file)); });
  input.files = data.files;
 };
 // Read dimensions before decoding so a tiny compressed file cannot request a huge canvas.
 const dimensions = bytes => {
  if (bytes.getUint32(0) === 0x89504e47 && bytes.getUint32(4) === 0x0d0a1a0a) {
   for (let i=8; i+8 <= bytes.byteLength; i+=12+bytes.getUint32(i)) {
    const type = bytes.getUint32(i+4);
    if (type === 0x6163544c) throw new Error('animated'); // acTL
    if (type === 0x49444154) return [bytes.getUint32(16), bytes.getUint32(20), "image/png"]; // IDAT
   }
  } else if (bytes.getUint16(0) === 0xffd8) {
   let i = 2;
   while (i+9 <= bytes.byteLength && bytes.getUint8(i) === 0xff) {
    while (bytes.getUint8(i) === 0xff) i++;
    const marker = bytes.getUint8(i++);
    if ([0xc0,0xc1,0xc2].includes(marker)) return [bytes.getUint16(i+5), bytes.getUint16(i+3), "image/jpeg"];
    const length = bytes.getUint16(i);
    if (marker === 0xda || length < 2) break;
    i += length;
   }
  }
  throw new Error('format');
 };
 const prepare = async file => {
  const bytes = await file.arrayBuffer();
  const [width,height,type] = dimensions(new DataView(bytes));
  if (!width || !height) throw new Error('format');
  if (width * height > 64000000) throw new Error('large');
  // Use the detected format for previews, resizing and upload. Rails fully decodes the image.
  if (file.type !== type) file = new File([bytes], type === 'image/png' ? 'equipment.png' : 'equipment.jpg', {type});
  if (file.size <= 5 * MB && width * height <= 25000000) return file;
  const image = new Image();
  const canvas = document.createElement('canvas');
  const url = URL.createObjectURL(file);
  try {
   image.src = url;
   await image.decode();
   const scale = Math.min(1, 2400 / Math.max(image.naturalWidth,image.naturalHeight));
   canvas.width = Math.max(1, Math.round(image.naturalWidth * scale));
   canvas.height = Math.max(1, Math.round(image.naturalHeight * scale));
   const context = canvas.getContext('2d');
   context.fillStyle = 'white';
   context.fillRect(0,0,canvas.width,canvas.height);
   context.drawImage(image,0,0,canvas.width,canvas.height);
   for (const quality of [0.9,0.78,0.65]) {
    const blob = await new Promise(resolve => canvas.toBlob(resolve,'image/jpeg',quality));
    if (blob && blob.size && blob.size <= 5 * MB) return new File([blob], 'equipment.jpg', {type:'image/jpeg'});
   }
   throw new Error('large');
  } finally {
   URL.revokeObjectURL(url);
   image.removeAttribute('src');
   canvas.width = canvas.height = 0;
  }
 };
 const check = file => {
  checks.set(file, {state:'checking', message:'Preparing photo…'});
  queue = queue.then(async () => {
   if (!files.includes(file)) return;
   try {
    if (!prepared.has(file)) prepared.set(file, await prepare(file));
   } catch (err) {
    const message = err.message === 'animated' ? 'Choose a still photo instead of an animated image.' :
     err.message === 'large' ? 'This photo is too large. Turn off high-resolution mode or choose a smaller photo.' :
     'We couldn’t open this photo. Retake it in standard photo mode or choose another JPG, JPEG, or PNG.';
    checks.set(file, {state:'invalid', message});
    render(); return;
   }
   if (!files.includes(file)) return;
   checks.set(file, {state:'checking', message:'Checking photo…'});
   render();
   const body = new FormData(); body.append('photo',prepared.get(file));
   const controller = new AbortController(); const timer = setTimeout(()=>controller.abort(),35000);
   try {
    const response = await fetch(endpoint,{method:'POST',credentials:'same-origin',headers:{'X-CSRF-Token':document.querySelector('meta[name=csrf-token]').content,'Accept':'application/json'},body,signal:controller.signal});
    const result = await response.json();
    checks.set(file, ['accepted','needs_review','rejected','unavailable'].includes(result.state) ? result : {state:'unavailable',message:'Unable to check image. Please retry.'});
   } catch (_) { checks.set(file,{state:'unavailable',message:'Image check failed. Check your connection or sign in again, then retry.'}); }
   finally { clearTimeout(timer); render(); }
  });
 };
 const render = () => {
  if (submitting) return; // Screening callbacks must not unlock an in-flight submission.
  previews.replaceChildren(); photoErrors.replaceChildren(); syncFiles();
  const kept = [...document.querySelectorAll('.existing-photo input[type=checkbox]')].filter(c => !c.checked).length;
  const invalid = files.some(f => !validSize(f));
  const blocked = files.some(f=>!['accepted','needs_review'].includes(checks.get(f)?.state));
  const checking = files.some(f => validSize(f) && ['checking', undefined].includes(checks.get(f)?.state));
  const message = files.length + kept === 0 ? 'Add at least one clear photo of the whole equipment.' : invalid ? 'Please replace the photo marked below.' : files.length + kept > 5 ? 'Keep at most five photos. Remove an existing or selected photo.' : checking ? 'Please wait while we prepare and check your photos.' : blocked ? 'Check the message below each photo before submitting.' : '';
  input.setCustomValidity(message); error.textContent = message;
  if (submit) { submit.disabled = !!message; submit.setAttribute('aria-disabled', String(!!message)); }
  files.forEach((file, index) => {
   const box = document.createElement('div'); box.className = 'selected-photo';
   if (prepared.has(file)) {
    const img = document.createElement('img'); img.alt = `Selected photo ${index+1}`;
    const reader = new FileReader(); reader.addEventListener('load', () => { img.src = reader.result; }); reader.readAsDataURL(prepared.get(file)); box.append(img);
   }
   const label = document.createElement('span'); label.textContent = `Image ${kept + index + 1}`; box.append(label);
   const result = checks.get(file);
   const failed = ['rejected','unavailable','invalid'].includes(result?.state) || !validSize(file);
   if (['accepted','rejected'].includes(result?.state)) {
    const accepted = result.state === 'accepted';
    const marker = document.createElement('span'); marker.className = accepted ? 'photo-accepted-marker' : 'photo-rejected-marker';
    marker.setAttribute('role','img'); marker.setAttribute('aria-label', accepted ? 'Accepted image' : 'Rejected image');
    marker.textContent = accepted ? '✓' : '✕'; box.append(marker);
   }
   const status = document.createElement('span'); status.className = 'photo-screening-status'; status.setAttribute('role','status');
   if (['accepted','rejected'].includes(result?.state)) status.classList.add(`photo-status-${result.state}`);
   status.textContent = result?.state === 'accepted' ? 'ACCEPTED' : result?.state === 'rejected' ? 'REJECTED' : failed ? 'Check failed' : result?.message || 'Waiting for check'; box.append(status);
   if (failed) {
    const detail = document.createElement('p'); detail.className = 'error-text';
    detail.textContent = `Image ${kept + index + 1}: ${result?.message || (file.size > 25 * MB ? 'This file is over 25 MB. Choose a smaller photo or turn off high-resolution mode.' : 'Choose a JPG, JPEG, or PNG photo. For HEIC, export a JPEG copy first.')}`;
    box.append(detail);
   }
   if (result?.state==='unavailable') {
    const retry = document.createElement('button'); retry.type='button'; retry.textContent='Retry check';
    retry.addEventListener('click',()=>{check(file);render();}); box.append(retry);
   }
   const remove = document.createElement('button'); remove.type = 'button'; remove.textContent = 'Remove'; remove.setAttribute('aria-label', `Remove selected photo ${index+1}`);
   remove.addEventListener('click', () => { files.splice(index, 1); queueUnchecked(); render(); });
   box.append(remove); previews.append(box);
  });
 };
 const queueUnchecked = () => {
  if (files.length <= 5) files.filter(file => validSize(file) && !checks.has(file)).forEach(check);
 };
 const addFiles = selected => {
  for (const file of selected) {
   if (!files.some(existing => existing.name === file.name && existing.size === file.size && existing.lastModified === file.lastModified)) {files.push(file);}
  }
  queueUnchecked();
  render();
 };
 input.addEventListener('change', () => addFiles([...input.files]));
 const camera = document.querySelector('[data-equipment-camera]');
 const cameraButton = document.querySelector('[data-equipment-camera-button]');
 const cameraActions = document.querySelector('[data-equipment-camera-actions]');
 if (camera && cameraButton && cameraActions) {
  const mobile = window.matchMedia('(max-width: 800px), (pointer: coarse)');
  const showCamera = () => { cameraActions.hidden = !mobile.matches; };
  showCamera(); mobile.addEventListener('change', showCamera);
  cameraButton.addEventListener('click', () => { camera.value = ''; camera.click(); });
  camera.addEventListener('change', () => {
   addFiles([...camera.files]);
   camera.value = ''; // The main input owns the accumulated uploads.
  });
 }
 // FR004: keep a valid submission locked until navigation completes.
 form.addEventListener('submit', event => {
  if (submitting) { event.preventDefault(); return; }
  if (event.defaultPrevented) return;
  render();
  if (input.validationMessage) {
   event.preventDefault(); error.scrollIntoView({block:'center', behavior:'smooth'}); return;
  }
  if (!form.reportValidity()) { event.preventDefault(); return; }
  submitting = true;
  form.setAttribute('aria-busy', 'true');
  if (submit) { submit.disabled = true; submit.setAttribute('aria-disabled', 'true'); submit.textContent = 'Submitting…'; }
  if (progress) progress.hidden = false;
 });
 // Back navigation restores a usable form; server validation errors render a fresh form.
 window.addEventListener('pageshow', () => {
  submitting = false;
  form.removeAttribute('aria-busy');
  if (submit) submit.textContent = submitLabel;
  if (progress) progress.hidden = true;
  render();
 });
 input.addEventListener('cancel', syncFiles);
 document.querySelectorAll('.existing-photo input[type=checkbox]').forEach(c=>c.addEventListener('change',render));
 queueUnchecked();
 render();
})();

// FR004/006: never submit stale Other fields after a category change.
(() => {
 const group = document.querySelector('[data-other-equipment]');
 if (!group) return;
 const sync = () => {
  const category = group.form.querySelector('[name="listing[category_id]"]');
  const selected = category?.value === group.dataset.otherEquipment;
  group.hidden = !selected;
  group.querySelectorAll('input').forEach(field => {
   field.disabled = !selected;
   field.required = selected;
  });
 };
 group.form.addEventListener('change', event => {
  if (event.target.name === 'listing[category_id]') sync();
 });
 window.addEventListener('pageshow', sync);
 sync();
})();

// Keep required-field guidance consistent in full-page forms and inserted dialogs.
(() => {
  function refreshRequiredFields() {
    const targets = new Set();
    document.querySelectorAll('form').forEach(form => {
      const controls = [...form.querySelectorAll('input:not([type=hidden]):not([type=submit]), select, md-outlined-select, textarea')];
      if (!controls.length) return; // Action-only forms such as Sign Out.
      if (!form.querySelector(':scope > .required-fields-note')) {
        const note = document.createElement('p');
        note.className = 'required-fields-note';
        note.textContent = 'Fields marked with * are mandatory';
        form.prepend(note);
      }
      controls.forEach(control => {
        if (control.disabled || control.closest('[hidden]')) return;
        if (control.required || control.getAttribute('aria-required') === 'true') {
          [...(control.labels || [])].forEach(label => targets.add(label));
        }
      });
      form.querySelectorAll('[data-required-group] > legend').forEach(legend => targets.add(legend));
    });
    document.querySelectorAll('.required-field-star').forEach(star => {
      if (!targets.has(star.parentElement)) star.remove();
    });
    targets.forEach(label => {
      if (!label.querySelector(':scope > .required-field-star')) {
        const star = document.createElement('span');
        star.className = 'required-field-star';
        star.textContent = ' *';
        star.setAttribute('aria-hidden', 'true');
        const nested = label.querySelector('input:not([type=checkbox]):not([type=radio]), textarea, select, md-outlined-select');
        if (nested && nested.parentElement === label) label.insertBefore(star, nested);
        else label.append(star);
      }
    });
  }
  refreshRequiredFields();
  new MutationObserver(refreshRequiredFields).observe(document.body, {
    childList: true, subtree: true, attributes: true,
    attributeFilter: ['required', 'disabled', 'hidden', 'aria-required']
  });
})();

// Approximate-location combobox: local suggestions, no geolocation or external calls.
(() => {
  function setupLocations() {
    document.querySelectorAll('input[list="bay-area-locations"]').forEach(input => {
      const source = document.getElementById(input.getAttribute('list'));
      if (!source) return;
      const options = Array.from(source.options, option => ({value: option.value, county: option.label}));
      input.removeAttribute('list');
      const wrapper = document.createElement('div');
      wrapper.className = 'location-combobox';
      input.before(wrapper); wrapper.append(input);
      const menu = document.createElement('div');
      menu.id = `${input.id || input.name}-suggestions`;
      menu.className = 'location-suggestions'; menu.role = 'listbox'; menu.hidden = true;
      wrapper.append(menu);
      input.setAttribute('role', 'combobox'); input.setAttribute('aria-autocomplete', 'list');
      input.setAttribute('aria-controls', menu.id); input.setAttribute('aria-expanded', 'false');
      let active = -1, matches = [];
      const close = () => { menu.hidden = true; input.setAttribute('aria-expanded','false'); input.removeAttribute('aria-activedescendant'); active = -1; };
      const choose = index => { input.value = matches[index].value; close(); input.dispatchEvent(new Event('change', {bubbles:true})); };
      function show() {
        const terms = input.value.toLowerCase().trim().split(/\s+/).filter(Boolean);
        matches = options.filter(option => terms.every(term => `${option.value} ${option.county}`.toLowerCase().includes(term)));
        menu.replaceChildren(); active = -1; input.removeAttribute('aria-activedescendant');
        matches.forEach((option,index) => {
          const row = document.createElement('div'); row.role = 'option'; row.id = `${menu.id}-${index}`;
          row.setAttribute('aria-selected','false');
          const title = document.createElement('span'); title.textContent = option.value;
          const county = document.createElement('small'); county.textContent = option.county;
          row.append(title,county);
          row.addEventListener('mousedown', event => event.preventDefault());
          row.addEventListener('click', () => choose(index)); menu.append(row);
        });
        if (!matches.length) { const empty = document.createElement('div'); empty.className = 'location-empty'; empty.textContent = 'No matching town or ZIP code. Check your spelling or enter your town name.'; menu.append(empty); }
        menu.hidden = false; input.setAttribute('aria-expanded','true');
      }
      input.addEventListener('input', show); input.addEventListener('focus', show); input.addEventListener('click',show);
      input.addEventListener('blur',close);
      input.addEventListener('keydown', event => {
        if (event.key === 'Escape') { close(); return; }
        if (event.key === 'Enter' && !menu.hidden && active >= 0) { event.preventDefault(); choose(active); return; }
        if (!['ArrowDown','ArrowUp'].includes(event.key)) return;
        event.preventDefault(); if (menu.hidden) show(); if (!matches.length) return;
        active = event.key === 'ArrowDown' ? (active + 1) % matches.length : (active <= 0 ? matches.length - 1 : active - 1);
        Array.from(menu.children).forEach((row,index) => row.setAttribute('aria-selected',String(index === active)));
        const row = menu.children[active]; input.setAttribute('aria-activedescendant', row.id); row.scrollIntoView({block:'nearest'});
      });
    });
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded',setupLocations); else setupLocations();
})();

// Native multipart submission keeps the waiting state visible until navigation.
(() => {
  function setupIdentityCamera() {
    document.querySelectorAll('form[data-identity-scan]').forEach(form => {
      const input = form.querySelector('input[name="identity_document"]');
      const camera = form.querySelector('[data-identity-camera]');
      const button = form.querySelector('[data-identity-camera-button]');
      const actions = form.querySelector('[data-identity-camera-actions]');
      if (!input || !camera || !button || !actions || camera.dataset.ready) return;
      camera.dataset.ready = 'true';
      const mobile = window.matchMedia('(max-width: 800px), (pointer: coarse)');
      const showCamera = () => { actions.hidden = !mobile.matches; };
      showCamera(); mobile.addEventListener('change', showCamera);
      button.addEventListener('click', () => { camera.value = ''; camera.click(); });
      camera.addEventListener('change', () => {
        if (!camera.files.length) return; // Cancelling keeps the previous document.
        const transfer = new DataTransfer();
        transfer.items.add(camera.files[0]);
        input.files = transfer.files;
        input.dispatchEvent(new Event('change', {bubbles: true}));
        form.querySelector('[data-identity-camera-status]').textContent = 'Photo selected. Select Upload and scan when you are ready.';
        camera.value = '';
      });
      input.addEventListener('change', () => {
        form.querySelector('[data-identity-camera-status]').textContent = '';
      });
    });
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', setupIdentityCamera); else setupIdentityCamera();
  function resetScanForms() {
    document.querySelectorAll('form[data-identity-scan]').forEach(form => {
      form.removeAttribute('aria-busy');
      form.querySelector('.identity-scan-progress').hidden = true;
      form.querySelectorAll('button[type=submit], input[type=submit]').forEach(button => button.disabled = false);
    });
  }
  document.addEventListener('submit', event => {
    const form = event.target.closest('form[data-identity-scan]');
    if (!form || event.defaultPrevented) return;
    if (form.getAttribute('aria-busy') === 'true') { event.preventDefault(); return; }
    const input = form.querySelector('input[type=file]');
    input.setCustomValidity(input.files[0]?.size > 20 * 1024 * 1024 ? 'Choose a document file up to 20 MB.' : '');
    if (!form.reportValidity()) { event.preventDefault(); return; }
    form.setAttribute('aria-busy', 'true');
    form.querySelector('.identity-scan-progress').hidden = false;
    form.querySelectorAll('button[type=submit], input[type=submit]').forEach(button => button.disabled = true);
  });
  document.addEventListener('change', event => {
    if (event.target.matches('form[data-identity-scan] input[type=file]')) event.target.setCustomValidity('');
  });
  window.addEventListener('pageshow', resetScanForms);
})();
