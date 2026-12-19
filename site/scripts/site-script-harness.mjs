import { readFile } from 'node:fs/promises';
import vm from 'node:vm';

const source = await readFile(new URL('../public/scripts/site.js', import.meta.url), 'utf8');
const surfaceSource = await readFile(new URL('../public/scripts/surface.js', import.meta.url), 'utf8');

function stub(dataset = {}) {
  const classes = new Set();
  return {
    dataset, style: { setProperty() {} }, attributes: {}, listeners: {}, textContent: '',
    classes,
    classList: {
      toggle(name, force) {
        if (force === undefined) {
          if (classes.has(name)) { classes.delete(name); return false; }
          classes.add(name); return true;
        }
        if (force) classes.add(name); else classes.delete(name);
        return Boolean(force);
      },
      contains(name) { return classes.has(name); },
    },
    querySelectorAll: () => [],
    setAttribute(key, value) { this.attributes[key] = value; },
    removeAttribute(key) { delete this.attributes[key]; },
    addEventListener(type, listener) {
      if (!this.listeners[type]) this.listeners[type] = [];
      this.listeners[type].push(listener);
    },
    emit(type, event) {
      for (const listener of this.listeners[type] ?? []) listener.call(this, event);
    },
  };
}

// Runs the shipped site.js against a narrow DOM double; it does not prove browser layout.
export function loadSiteScript({ clipboard, reducedMotion = false, videoOptions, withIntersectionObserver = false } = {}) {
  const elements = new Map();
  const timers = [];
  const element = (id) => {
    if (!elements.has(id)) elements.set(id, stub());
    return elements.get(id);
  };
  const themes = ['one-dark', 'one-light', 'dracula'].map((theme) => stub({ theme }));
  const langs = ['swift', 'ts', 'py'].map((lang) => stub({ lang }));
  themes[0].attributes['aria-pressed'] = 'true';
  element('themes').querySelectorAll = () => themes;
  element('langs').querySelectorAll = () => langs;

  let video = null;
  let videoButton = null;
  if (videoOptions) {
    const rejectPlay = Boolean(videoOptions.rejectPlay);
    video = {
      ...stub(),
      controls: true,
      paused: true,
      playCalls: 0,
      pauseCalls: 0,
      play() {
        this.playCalls += 1;
        // Mirrors HTMLMediaElement.play(): paused becomes false before async decode may reject.
        this.paused = false;
        if (rejectPlay) return Promise.reject(new Error('play rejected'));
        this.emit('play');
        return Promise.resolve();
      },
      pause() {
        this.pauseCalls += 1;
        this.paused = true;
        this.emit('pause');
      },
    };
    videoButton = {
      ...stub({ play: videoOptions.playLabel ?? 'Play video', pause: videoOptions.pauseLabel ?? 'Pause video' }),
      hidden: true,
      previousElementSibling: video,
    };
  }

  const mediaQuery = {
    matches: reducedMotion,
    listeners: [],
    addEventListener(type, listener) { if (type === 'change') this.listeners.push(listener); },
    setMatches(next) {
      this.matches = next;
      for (const listener of this.listeners) listener({ matches: next });
    },
  };

  let observerCallback = null;
  const observed = [];
  const context = {
    document: {
      body: stub(), getElementById: element,
      querySelectorAll: (selector) => (selector === '.video-toggle' && videoButton ? [videoButton] : []),
      querySelector: () => themes.find((chip) => chip.attributes['aria-pressed'] === 'true'),
    },
    matchMedia: () => mediaQuery,
    navigator: { clipboard },
    localStorage: { getItem: () => null, setItem() {} },
    setTimeout: (callback) => timers.push(callback),
    clearTimeout() {},
  };
  if (withIntersectionObserver) {
    context.IntersectionObserver = class {
      constructor(callback) { observerCallback = callback; }
      observe(target) { observed.push(target); }
    };
  }
  vm.runInNewContext(source, context);
  const click = (id, target) => element(id).emit('click', { target: { closest: () => target } });
  const intersect = (isIntersecting) => {
    if (observerCallback && video) observerCallback([{ target: video, isIntersecting }]);
  };
  return { element, themes, langs, timers, click, video, videoButton, mediaQuery, observed, intersect };
}

// Runs the shipped surface.js against the header's Light/Dark and Glass/Solid controls.
export function loadSurfaceScript(storage = {}) {
  const body = stub();
  const light = stub();
  const dark = stub();
  const buttons = [stub()];
  const byId = { 'set-light': light, 'set-dark': dark };
  vm.runInNewContext(surfaceSource, {
    document: {
      body,
      getElementById: (id) => byId[id] ?? null,
      querySelectorAll: () => buttons,
    },
    localStorage: { getItem: (key) => storage[key] ?? null, setItem(key, value) { storage[key] = value; } },
  });
  const pressed = () => buttons.map((button) => button.attributes['aria-pressed']);
  return {
    body,
    light,
    dark,
    buttons,
    pressed,
    pick: (index) => buttons[index].emit('click'),
    pickLight: () => light.emit('click'),
    pickDark: () => dark.emit('click'),
  };
}
