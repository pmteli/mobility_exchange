const fs = require('node:fs');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const source = fs.readFileSync('app/assets/javascripts/design.js','utf8')
  .split('// FR004/006: never submit stale Other fields after a category change.')[1]
  .split('// Keep required-field guidance')[0];
const category = {name:'listing[category_id]',value:'walkers'};
const fields = [{},{}];
const events = {};
const form = {querySelector:()=>category, addEventListener:(name,fn)=>events[name]=fn};
const group = {form, dataset:{otherEquipment:'other'},querySelectorAll:()=>fields};
vm.runInNewContext(source,{document:{querySelector:()=>group},window:form});
function check(active) {
  assert.equal(group.hidden,!active);
  for (const field of fields) {
    assert.equal(field.required,active);
    assert.equal(field.disabled,!active);
  }
}
check(false);
category.value='other';
events.change({target:category});
check(true);
category.value='canes';
events.change({target:category});
check(false);
category.value='other';
events.pageshow();
check(true);
console.log('PASS: Other fields follow category changes and back navigation');
