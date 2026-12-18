import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';
import test from 'node:test';

// Execute the production script, with controlled DOM/network boundaries.
// WebKit keyboard dispatch is covered separately by XCUITest.
const source = fs.readFileSync(new URL('../ios/HarkStack/UI/WebLoginViewController.swift', import.meta.url), 'utf8');
const literal = source.split('    <script>\n')[1]?.split('    </script>')[0];
assert(literal && !literal.includes('\\('), 'Expected the uninterpolated production form script');
const script = literal.replace(/\\([\\"nrt0])/g,
  (_, c) => ({'\\': '\\', '"': '"', n: '\n', r: '\r', t: '\t', '0': '\0'}[c]));
const settle = async () => { for (let i = 0; i < 12; i++) await new Promise(setImmediate); };
const deferred = () => {
  let resolve, reject;
  const promise = new Promise((yes, no) => { resolve = yes; reject = no; });
  return {promise, resolve, reject};
};
const response = (status, body) => ({status, text: () => Promise.resolve(JSON.stringify(body))});

function form({attempts = [], discovery, captcha, token} = {}) {
  const handlers = {}, events = [], posts = [], fields = {};
  for (const id of ['email', 'password', 'go', 'msg', 'cap']) {
    fields[id] = {value: '', disabled: false, textContent: '', style: {},
      addEventListener(type, callback) { handlers[`${id}.${type}`] = callback; }};
  }
  let widget;
  const window = {
    __HARK_CAP: captcha || null,
    webkit: {messageHandlers: {harkLoginEvent: {postMessage(value) { events.push(value); }}}},
    hcaptcha: {
      render(_target, options) { widget = options; return 'test-widget'; },
      reset() {},
      execute() { token.promise.then(value => widget.callback(value), error => widget['error-callback'](error.message)); },
    },
  };
  vm.runInNewContext(script, {
    window,
    document: {
      getElementById(id) { return fields[id]; },
      querySelector() { return null; },
      createElement() { return {}; },
      head: {appendChild(element) { queueMicrotask(() => element.onload()); }},
    },
    fetch(url, options = {}) {
      if (url === '/login') return discovery?.promise || Promise.resolve({text: () => Promise.resolve('')});
      assert.equal(url, '/api/auth/sign-in/email');
      posts.push(options);
      const attempt = attempts.shift();
      assert(attempt, 'Unexpected duplicate login request');
      return attempt;
    },
    Promise, String, JSON, Error, encodeURIComponent,
  }, {timeout: 1000});
  fields.email.value = ' ui@example.invalid ';
  fields.password.value = 'synthetic-password';
  return {fields, events, posts,
    click() { handlers['go.click'](); },
    enter() { handlers['password.keydown']({key: 'Enter', preventDefault() {}}); },
  };
}

test('Repeated Enter and click while the POST is pending send only once', async () => {
  const pending = deferred();
  const f = form({attempts: [pending.promise]});
  await settle();
  f.enter(); await settle();
  for (let i = 0; i < 4; i++) { f.enter(); f.click(); }
  await settle();
  assert.equal(f.posts.length, 1);
  assert.equal(f.fields.go.disabled, true);
  assert.deepEqual(JSON.parse(f.posts[0].body), {email: 'ui@example.invalid', password: 'synthetic-password'});
  pending.resolve(response(200, {ok: true})); await settle();
  f.enter(); f.click(); await settle();
  assert.equal(f.posts.length, 1, 'Success stays locked while native authentication takes over');
  assert.deepEqual(f.events.filter(value => value === 'ok'), ['ok']);
});

test('The lock is acquired before asynchronous CAPTCHA discovery', async () => {
  const discovery = deferred();
  const f = form({discovery, attempts: [Promise.resolve(response(200, {ok: true}))]});
  f.click(); f.enter(); f.click();
  assert.equal(f.fields.go.disabled, true);
  discovery.resolve({text: () => Promise.resolve('')}); await settle();
  assert.equal(f.posts.length, 1);
});

test('The lock includes CAPTCHA execution and response body reading', async () => {
  const token = deferred(), body = deferred();
  const f = form({captcha: {provider: 'hcaptcha', sitekey: 'synthetic'}, token,
    attempts: [Promise.resolve({status: 200, text: () => body.promise})]});
  f.click(); await settle();
  f.enter(); f.click(); await settle();
  assert.equal(f.posts.length, 0);
  token.resolve('synthetic-token'); await settle();
  f.enter(); f.click(); await settle();
  assert.equal(f.posts.length, 1);
  assert.equal(f.posts[0].headers['x-captcha-response'], 'synthetic-token');
  body.resolve('{"ok":true}'); await settle();
  assert.deepEqual(f.events.filter(value => value === 'ok'), ['ok']);
});

for (const failure of ['HTTP', 'network', 'body']) {
  test(`${failure} failure releases the lock, preserves fields and permits one retry`, async () => {
    const first = deferred();
    const f = form({attempts: [first.promise, Promise.resolve(response(200, {ok: true}))]});
    await settle(); f.enter(); await settle();
    if (failure === 'network') first.reject(new Error('Synthetic connection unavailable'));
    else if (failure === 'body') first.resolve({status: 200, text: () => Promise.reject(new Error('Synthetic body failure'))});
    else first.resolve(response(401, {message: '邮箱或密码不正确'}));
    await settle();
    assert.equal(f.fields.go.disabled, false);
    assert.equal(f.fields.email.value, ' ui@example.invalid ');
    assert.equal(f.fields.password.value, 'synthetic-password');
    assert(f.fields.msg.textContent.length > 0);
    f.enter(); f.click(); await settle();
    assert.equal(f.posts.length, 2);
    assert.deepEqual(f.events.filter(value => value === 'ok'), ['ok']);
  });
}

test('Empty fields do not retain the lock', async () => {
  const f = form({attempts: [Promise.resolve(response(200, {ok: true}))]});
  f.fields.password.value = ''; f.click(); await settle();
  assert.equal(f.posts.length, 0);
  assert.equal(f.fields.go.disabled, false);
  f.fields.password.value = 'corrected'; f.enter(); await settle();
  assert.equal(f.posts.length, 1);
});

test('A CAPTCHA failure unlocks retry before any login request', async () => {
  const token = deferred();
  const f = form({captcha: {provider: 'hcaptcha', sitekey: 'synthetic'}, token});
  f.enter(); await settle();
  token.reject(new Error('Synthetic CAPTCHA failure')); await settle();
  assert.equal(f.posts.length, 0);
  assert.equal(f.fields.go.disabled, false);
  assert.equal(f.fields.msg.textContent, '出错：hCaptcha 失败：Synthetic CAPTCHA failure');
});
