import test from 'node:test';
import assert from 'node:assert/strict';
import {loadEts} from '../helpers/ets-loader.mjs';
const model=loadEts('entry/src/main/ets/core/workspace/WorkbenchModels.ets');
const tree=loadEts('entry/src/main/ets/features/archives/model/ArchiveTree.ets', {'../../../core/workspace/WorkbenchModels': model});
const plain=x=>JSON.parse(JSON.stringify(x));
test('archives derive nonempty machine/project/directory groups solely from session flags',()=>{
 const hosts=[{id:'a',name:'Mac'},{id:'b',name:'Cloud',removed:true}];
 const projects=[{id:'same',name:'App',locations:[]},{id:'empty',name:'Empty',locations:[{hostId:'b',directory:'/old'}]}];
 const make=(id,hostId,projectId,directory,archived)=>({id,hostId,projectId,directory,project:'App',title:id,archived});
 const tasks=[make('one','a','same','/a',true),make('two','b','same','/a',true),make('three','a','same','/b',true),make('active','a','same','/a',false),{...model.newGlobalTask(),archived:true}];
 const groups=tree.archiveTree(hosts,projects,tasks);
 assert.deepEqual(plain(groups.map(g=>[g.id,g.locations.map(l=>l.tasks.map(t=>t.id))])),[['a',[['one'],['three']]],['b',[['two']]]]);
 assert.equal(groups[1].removed,true);assert.equal(new Set(groups.flatMap(g=>g.locations.map(l=>l.key))).size,3);
 assert.equal(tree.archiveTree(hosts,projects,[]).length,0);
});
test('removing the last archived child removes groups; an ordinary session or draft does not create archive rows',()=>{
 const tasks=[{id:'old',archived:true,hostId:'gone',projectId:'p',directory:'/code'},{id:'ordinary',archived:false,projectId:'p'},{...model.newGlobalTask(),draft:'keep'}];
 const groups=tree.archiveTree([],[],tasks);assert.equal(groups[0].removed,true);
 assert.equal(tree.archiveTree([],[],tasks.slice(1)).length,0);
 const key=groups[0].locations[0].key;
 assert.equal(tree.reconcileArchiveSelection(key,[],[],false),'');assert.equal(tree.reconcileArchiveSelection(key,[],[tasks[2]],true),'global');
 assert.equal(tree.reconcileArchiveSelection(key,groups,[],false),key); // Search never mutates the underlying groups.
 assert.equal(tree.archiveMatches({title:'Fix',project:'App',directory:'/src'},' cloud ','Cloud'),true);
 assert.equal(tree.archiveUseSplit(390),false);assert.equal(tree.archiveUseSplit(900),true);assert.ok(tree.archiveNavigationWidth(900)<300);
});
