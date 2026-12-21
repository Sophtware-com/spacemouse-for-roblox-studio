import {Lua} from '@luau-rs/luau'; import fs from 'fs';
const src=fs.readFileSync('mock.luau','utf8').replace('--PLUGIN--',()=>fs.readFileSync('../SpaceMouse.lua','utf8'));
const lua=await Lua.create({});
let p; try{p=lua.createFunction((s)=>{console.log(s)},{args:[String]});lua.globals.set('print',p);lua.execute(src)}catch(e){console.log('ERR',e.message)}
