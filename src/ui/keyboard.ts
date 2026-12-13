// iOS 15 keyboard handling: the visual viewport shrinks when the keyboard
// opens, but WKWebView also tries to scroll the page up and keeps the
// home-indicator safe-area inset, leaving a 34pt gap above the keyboard.
// We pin the app height to the visual viewport, expose it as --vvh, flag
// body.kb so the composer can drop its safe-area padding, and hold scroll at 0.
export function installKeyboard(root: HTMLElement): void {
  const vv = window.visualViewport;
  const sync = () => {
    const height = Math.round(vv ? vv.height : window.innerHeight);
    const top = Math.round(vv ? vv.offsetTop : 0);
    root.style.height = `${height}px`;
    root.style.top = `${top}px`;
    document.documentElement.style.setProperty('--vvh', `${height}px`);
    const keyboard = window.innerHeight - height - top > 80;
    document.body.classList.toggle('kb', keyboard);
    if (window.scrollY !== 0 || window.scrollX !== 0) window.scrollTo(0, 0);
  };
  if (vv) {
    vv.addEventListener('resize', sync);
    vv.addEventListener('scroll', sync);
  }
  window.addEventListener('resize', sync);
  sync();
}
