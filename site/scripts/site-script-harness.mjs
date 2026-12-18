import { readFile } from 'node:fs/promises';
import vm from 'node:vm';

const source = await readFile(new URL('../public/scripts/site.js', import.meta.url), 'utf8');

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
export function loadSiteScript({
  clipboard,
  reducedMotion = false,
  videoOptions,
  withIntersectionObserver = false,
  initialStorage = {},
  throwStorage = false,
} = {}) {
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

  const headerLight = element('set-light');
  headerLight.dataset = { scheme: 'light' };

  const headerDark = element('set-dark');
  headerDark.dataset = { scheme: 'dark' };

  const heroLight = stub({ scheme: 'light' });
  const heroDark = stub({ scheme: 'dark' });
  const heroSolid = stub({ surface: 'solid' });
  const heroGlass = stub({ surface: 'glass' });
  const benchSolid = stub({ surface: 'solid' });
  const benchGlass = stub({ surface: 'glass' });

  const schemeButtons = [headerLight, headerDark, heroLight, heroDark];
  const surfaceButtons = [heroSolid, heroGlass, benchSolid, benchGlass];
  const metaScheme = { ...stub(), tagName: 'META', attributes: { name: 'color-scheme', content: '' } };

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

  const storage = new Map(Object.entries(initialStorage));
  const windowListeners = {};
  let observerCallback = null;
  const observed = [];
  const context = {
    document: {
      body: stub(), getElementById: element,
      querySelectorAll: (selector) => {
        if (selector === '.video-toggle') return videoButton ? [videoButton] : [];
        if (selector === '[data-scheme]') return schemeButtons;
        if (selector === '[data-surface]') return surfaceButtons;
        return [];
      },
      querySelector: (selector) => {
        if (selector === 'meta[name="color-scheme"]') return metaScheme;
        return themes.find((chip) => chip.attributes['aria-pressed'] === 'true');
      },
    },
    window: {
      addEventListener(type, listener) {
        if (!windowListeners[type]) windowListeners[type] = [];
        windowListeners[type].push(listener);
      },
    },
    matchMedia: () => mediaQuery,
    navigator: { clipboard },
    setTimeout: (callback) => timers.push(callback),
    clearTimeout() {},
  };
  if (throwStorage) {
    Object.defineProperty(context, 'localStorage', {
      get() { throw new Error('storage blocked'); },
      enumerable: true,
    });
  } else {
    context.localStorage = {
      getItem(key) { return storage.has(key) ? storage.get(key) : null; },
      setItem(key, value) { storage.set(key, String(value)); },
    };
  }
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
  const emitStorage = (key, newValue) => {
    for (const listener of windowListeners.storage ?? []) listener({ key, newValue });
  };
  const emitPageShow = (persisted) => {
    for (const listener of windowListeners.pageshow ?? []) listener({ persisted });
  };
  return {
    element, body: context.document.body, themes, langs, timers, click,
    video, videoButton, mediaQuery, observed, intersect,
    schemeButtons, surfaceButtons, metaScheme, storage, emitStorage, emitPageShow,
  };
}
