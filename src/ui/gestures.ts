// Touch gestures: edge-swipe back, chat-list swipe actions, pull-to-refresh.
// All transform-only; `will-change` is applied for the duration of a gesture.

interface Point { x: number; y: number; t: number }

function velocity(points: Point[]): number {
  if (points.length < 2) return 0;
  const last = points[points.length - 1];
  let first = points[0];
  for (let i = points.length - 1; i >= 0; i--) {
    if (last.t - points[i].t >= 60) { first = points[i]; break; }
    first = points[i];
  }
  const dt = last.t - first.t;
  return dt > 0 ? (last.x - first.x) / dt : 0;
}

export interface EdgeSwipeOptions {
  /** Whether a pop is currently possible from this page. */
  enabled: () => boolean;
  /** The page revealed underneath while dragging. */
  under: () => HTMLElement | null;
  /** Gesture completed: the caller pops its navigation state. */
  onPop: () => void;
}

/** Telegram edge-swipe back: start within 24px of the left edge, follow the
 *  finger, complete past 35% of the width or with a flick (>0.5px/ms). */
export function edgeSwipe(page: HTMLElement, opts: EdgeSwipeOptions): void {
  let start: Point | null = null;
  let points: Point[] = [];
  let locked = false;

  const settle = (complete: boolean, width: number) => {
    const under = opts.under();
    page.classList.add('page-settle');
    if (under) under.classList.add('page-settle');
    page.style.transform = complete ? `translateX(${width}px)` : '';
    if (under) under.style.transform = complete ? 'translateX(0)' : '';
    window.setTimeout(() => {
      page.classList.remove('page-settle', 'page-dragging');
      page.style.transform = '';
      if (under) { under.classList.remove('page-settle', 'page-dragging'); under.style.transform = ''; }
      if (complete) opts.onPop();
    }, 300);
  };

  page.addEventListener('touchstart', (e) => {
    if (!opts.enabled() || e.touches.length !== 1) return;
    const t = e.touches[0];
    if (t.clientX >= 24) return;
    start = { x: t.clientX, y: t.clientY, t: Date.now() };
    points = [start];
    locked = false;
  }, { passive: true });

  page.addEventListener('touchmove', (e) => {
    if (!start || e.touches.length !== 1) return;
    const t = e.touches[0];
    const dx = t.clientX - start.x;
    const dy = t.clientY - start.y;
    if (!locked) {
      if (Math.abs(dx) < 8 && Math.abs(dy) < 8) return;
      if (Math.abs(dy) > Math.abs(dx)) { start = null; return; }
      locked = true;
      page.classList.add('page-dragging');
      const under = opts.under();
      if (under) under.classList.add('page-dragging');
    }
    e.preventDefault();
    points.push({ x: t.clientX, y: t.clientY, t: Date.now() });
    if (points.length > 12) points.shift();
    const width = page.clientWidth || window.innerWidth;
    const clamped = Math.max(0, Math.min(width, dx));
    page.style.transform = `translateX(${clamped}px)`;
    const under = opts.under();
    if (under) under.style.transform = `translateX(${-0.25 * width * (1 - clamped / width)}px)`;
  }, { passive: false });

  const end = () => {
    if (!start) return;
    const wasLocked = locked;
    start = null; locked = false;
    if (!wasLocked) return;
    const width = page.clientWidth || window.innerWidth;
    const dx = points.length ? points[points.length - 1].x - points[0].x : 0;
    settle(dx > width * 0.35 || velocity(points) > 0.5, width);
    points = [];
  };
  page.addEventListener('touchend', end);
  page.addEventListener('touchcancel', end);
}

export interface RowSwipe {
  closeOpen: () => void;
  openRow: () => HTMLElement | null;
  dragging: () => boolean;
}

/** Swipe-left actions on chat-list rows. Direction locks after 8px; only one
 *  row stays open; the row snaps open past half the actions width. */
export function rowSwipe(list: HTMLElement): RowSwipe {
  let open: HTMLElement | null = null;
  let row: HTMLElement | null = null;
  let main: HTMLElement | null = null;
  let start: Point | null = null;
  let points: Point[] = [];
  let base = 0;
  let locked: 'x' | 'y' | null = null;
  let moved = false;

  const actionsWidth = (r: HTMLElement) => {
    const actions = r.querySelector<HTMLElement>('.row-actions');
    return actions ? actions.offsetWidth : 0;
  };
  const setX = (el: HTMLElement, x: number, animate: boolean) => {
    el.classList.toggle('row-settle', animate);
    el.style.transform = x ? `translateX(${x}px)` : '';
  };
  const close = (except?: HTMLElement | null) => {
    if (open && open !== except) {
      const m = open.querySelector<HTMLElement>('.row-main');
      if (m) setX(m, 0, true);
      open.classList.remove('row-open');
      open = null;
    }
  };

  list.addEventListener('touchstart', (e) => {
    if (e.touches.length !== 1) return;
    const target = e.target as HTMLElement;
    const found = target.closest<HTMLElement>('.row');
    if (!found || target.closest('.row-actions')) return;
    row = found;
    main = found.querySelector<HTMLElement>('.row-main');
    const t = e.touches[0];
    start = { x: t.clientX, y: t.clientY, t: Date.now() };
    points = [start];
    base = open === row ? -actionsWidth(row) : 0;
    locked = null;
    moved = false;
  }, { passive: true });

  list.addEventListener('touchmove', (e) => {
    if (!start || !row || !main || e.touches.length !== 1) return;
    const t = e.touches[0];
    const dx = t.clientX - start.x;
    const dy = t.clientY - start.y;
    if (!locked) {
      if (Math.abs(dx) < 8 && Math.abs(dy) < 8) return;
      locked = Math.abs(dx) >= Math.abs(dy) ? 'x' : 'y';
      if (locked === 'y') { start = null; return; }
      close(row);
      main.classList.remove('row-settle');
      main.classList.add('row-dragging');
    }
    e.preventDefault();
    moved = true;
    points.push({ x: t.clientX, y: t.clientY, t: Date.now() });
    if (points.length > 12) points.shift();
    const width = actionsWidth(row);
    let x = base + dx;
    if (x > 0) x = x * 0.3;
    if (x < -width) x = -width + (x + width) * 0.3;
    main.style.transform = `translateX(${x}px)`;
  }, { passive: false });

  const end = () => {
    if (!start || !row || !main) { start = null; return; }
    const currentRow = row;
    const currentMain = main;
    const wasLocked = locked === 'x';
    const dx = points.length ? points[points.length - 1].x - points[0].x : 0;
    const v = velocity(points);
    start = null; row = null; main = null; locked = null; points = [];
    currentMain.classList.remove('row-dragging');
    if (!wasLocked) return;
    const width = actionsWidth(currentRow);
    const shouldOpen = base + dx < -width / 2 || v < -0.5;
    if (shouldOpen && width > 0) {
      setX(currentMain, -width, true);
      currentRow.classList.add('row-open');
      open = currentRow;
    } else {
      setX(currentMain, 0, true);
      currentRow.classList.remove('row-open');
      if (open === currentRow) open = null;
    }
    // Swallow the click that follows a real swipe so it does not open the chat.
    if (moved) {
      const swallow = (ev: Event) => { ev.preventDefault(); ev.stopPropagation(); };
      list.addEventListener('click', swallow, { capture: true, once: true });
      window.setTimeout(() => list.removeEventListener('click', swallow, true), 350);
    }
    moved = false;
  };
  list.addEventListener('touchend', end);
  list.addEventListener('touchcancel', end);

  return {
    closeOpen: () => close(null),
    openRow: () => open,
    dragging: () => locked === 'x',
  };
}

export interface PullRefreshOptions {
  enabled: () => boolean;
  onRefresh: () => Promise<void>;
}

/** Pull-to-refresh at scrollTop 0: 0.45 damping, 70px threshold, 120px max. */
export function pullRefresh(scroll: HTMLElement, content: HTMLElement, indicator: HTMLElement, opts: PullRefreshOptions): void {
  let startY: number | null = null;
  let pull = 0;
  let refreshing = false;

  const paint = (px: number, animate: boolean) => {
    content.classList.toggle('ptr-settle', animate);
    indicator.classList.toggle('ptr-settle', animate);
    content.style.transform = px ? `translateY(${px}px)` : '';
    indicator.style.transform = `translateY(${px - 44}px)`;
    indicator.style.opacity = px > 8 ? '1' : '0';
    indicator.classList.toggle('ptr-ready', px >= 70);
  };

  scroll.addEventListener('touchstart', (e) => {
    if (refreshing || !opts.enabled() || scroll.scrollTop > 0 || e.touches.length !== 1) return;
    startY = e.touches[0].clientY;
    pull = 0;
  }, { passive: true });

  scroll.addEventListener('touchmove', (e) => {
    if (startY === null || refreshing || e.touches.length !== 1) return;
    const dy = e.touches[0].clientY - startY;
    if (dy <= 0 || scroll.scrollTop > 0) {
      if (pull) { pull = 0; paint(0, false); }
      if (dy < -8) startY = null;
      return;
    }
    e.preventDefault();
    pull = Math.min(120, dy * 0.45);
    paint(pull, false);
  }, { passive: false });

  const end = () => {
    if (startY === null) return;
    startY = null;
    if (pull >= 70 && !refreshing) {
      refreshing = true;
      indicator.classList.add('ptr-busy');
      paint(44, true);
      const done = () => {
        refreshing = false;
        indicator.classList.remove('ptr-busy');
        paint(0, true);
      };
      opts.onRefresh().then(done, done);
    } else {
      paint(0, true);
    }
    pull = 0;
  };
  scroll.addEventListener('touchend', end);
  scroll.addEventListener('touchcancel', end);
}
