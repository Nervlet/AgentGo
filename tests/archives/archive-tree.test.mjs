import test from 'node:test';
import assert from 'node:assert/strict';
import {loadEts} from '../helpers/ets-loader.mjs';
const tree=loadEts('entry/src/main/ets/features/archives/model/ArchiveTree.ets');
const model=loadEts('entry/src/main/ets/core/workspace/WorkbenchModels.ets');
const plain=x=>JSON.parse(JSON.stringify(x));
test('archives retain machine, project and directory boundaries including implicit project archives',()=>{
 const hosts=[{id:'a',name:'Mac'},{id:'b',name:'Cloud',removed:true}];
 const projects=[{id:'same',name:'App',locations:[]},{id:'gone',name:'Old',archived:true,locations:[{hostId:'b',directory:'/old'}]}];
 const make=(id,hostId,projectId,directory,archived)=>({id,hostId,projectId,directory,project:'App',title:id,archived});
 const tasks=[make('one','a','same','/a',true),make('two','b','same','/a',true),make('three','a','same','/b',true),make('inherited','b','gone','/old',false),make('active','a','same','/a',false),{...model.newGlobalTask(),archived:true}];
 const groups=tree.archiveTree(hosts,projects,tasks);
 assert.deepEqual(plain(groups.map(g=>[g.id,g.locations.map(l=>l.tasks.map(t=>t.id))])),[['a',[['one'],['three']]],['b',[['inherited'],['two']]]]);
 assert.equal(groups[1].removed,true);assert.equal(groups[1].locations[0].projectArchived,true);
 assert.equal(new Set(groups.flatMap(g=>g.locations.map(l=>l.key))).size,4);
});
test('missing machines and empty archived projects remain recoverable; search keeps context',()=>{
 const groups=tree.archiveTree([],[{id:'p',name:'Lost',archived:true,locations:[{hostId:'missing',directory:'/src'}]}],[]);
 assert.equal(groups[0].removed,true);assert.equal(groups[0].locations[0].tasks.length,0);
 assert.equal(tree.archiveMatches({title:'Fix',project:'App',directory:'/src'},' cloud ','Cloud'),true);
 assert.equal(tree.archiveUseSplit(390),false);assert.equal(tree.archiveUseSplit(900),true);
 assert.ok(tree.archiveNavigationWidth(900)<300);
});
