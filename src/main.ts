/// <reference types="vite/client" />
import "./legacy-polyfills";
import { invoke } from '@tauri-apps/api/core';
import { listen } from '@tauri-apps/api/event';
import { controller, type Progress } from './controller';
import { mount } from './ui';

const root=document.getElementById('app')!;
const session=controller(invoke, state=>draw(state));
const draw=mount(root,session.api);
function layout(){
  const vv=window.visualViewport;
  root.style.height=`${Math.round(vv?.height ?? window.innerHeight)}px`;
  root.style.top=`${Math.round(vv?.offsetTop ?? 0)}px`;
}
window.visualViewport?.addEventListener('resize',layout);
window.visualViewport?.addEventListener('scroll',layout);
window.addEventListener('resize',layout);
layout();
// A failed progress subscription should not prevent the initial render or final reply.
void listen<Progress>('hark-progress', e=>session.progress(e.payload)).catch(()=>{});
void session.api.reload();
