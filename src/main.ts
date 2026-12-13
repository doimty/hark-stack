/// <reference types="vite/client" />
import "./legacy-polyfills";
import { invoke } from '@tauri-apps/api/core';
import { listen } from '@tauri-apps/api/event';
import { controller, type Progress } from './controller';
import { mount } from './ui';
import { installKeyboard } from './ui/keyboard';

const root = document.getElementById('app')!;
const session = controller(invoke, (state) => draw(state));
const draw = mount(root, session.api);
// Pin the shell to the visual viewport so the keyboard never leaves a gap.
installKeyboard(root);
// A failed progress subscription should not prevent the initial render or final reply.
void listen<Progress>('hark-progress', (e) => session.progress(e.payload)).catch(() => {});
void session.api.reload();
