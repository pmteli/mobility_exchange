const fs = require('node:fs');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const test = require('node:test');
const source = fs.readFileSync('app/assets/javascripts/analytics.js', 'utf8');

async function visit(type = 'navigate', enabled = true) {
  const sent = [], listeners = {};
  const document = {
    hasFocus: () => true,
    querySelector: selector => selector.startsWith('meta') ? {content:'csrf'} : {dataset:{searchSnapshot:'signed'}},
    addEventListener: (event, callback) => { listeners[event] = callback; }
  };
  vm.runInNewContext(source, {
    document, window: {addEventListener() {}}, setInterval() {}, navigator: {},
    location: {pathname:'/equipment'}, crypto: require('node:crypto'),
    performance: {getEntriesByType: () => [{type}]},
    fetch: async (url, options) => {
      if (url === '/analytics/context') return {json:async () => ({enabled})};
      assert.equal(options.keepalive, true);
      sent.push(JSON.parse(options.body));
    }
  });
  await new Promise(resolve => setImmediate(resolve));
  function click(match, analyticsClick) {
    const el = {dataset:{analyticsClick}, matches: selectors => selectors.split(',').includes(match)};
    listeners.click({target:{closest: () => el}});
  }
  return {sent, click};
}

test('counts the search and immediate clicks, excluding unrelated links', async () => {
  const {sent, click} = await visit();
  click('button[data-action="browse"]');
  click('#main-navigation a[href="/donate"]');
  click('a[href="/equipment"]');
  click(null, 'request');
  assert.deepEqual(sent.map(e => e.name), ['page_view','catalog_search','find_equipment_click','donate_equipment_click','request_equipment_click']);
  assert.equal(sent[1].snapshot, 'signed');
  assert.equal(new Set(sent.map(e => e.key)).size, 5);
});

test('reload and browser history do not repeat searches, declined visits send nothing', async () => {
  for (const type of ['reload','back_forward']) {
    const {sent} = await visit(type);
    assert.deepEqual(sent.map(e => e.name), ['page_view']);
  }
  const {sent, click} = await visit('navigate', false);
  click(null, 'request');
  assert.deepEqual(sent, []);
});

test('public donation links count once per click', async () => {
  const {sent, click} = await visit();
  click('#main-navigation a[href="/donate-equipment"]');
  click('footer a[href="/donate-equipment"]');
  click(null, 'donate');
  assert.equal(sent.filter(e => e.name === 'donate_equipment_click').length, 3);
});
