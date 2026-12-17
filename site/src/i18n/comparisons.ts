import type { Locale, SiteMetadata } from '~/i18n/content';

export type ComparisonSlug = 'carbon' | 'freeze' | 'ray-so';

interface LocalizedText {
  en: string;
  es: string;
}

const both = (en: string, es: string): LocalizedText => ({ en, es });

export interface ComparisonRow {
  feature: LocalizedText;
  vitrine: LocalizedText;
  competitor: LocalizedText;
}

export interface ComparisonEntry {
  slug: ComparisonSlug;
  competitorName: string;
  title: LocalizedText;
  description: LocalizedText;
  headline: LocalizedText;
  lead: LocalizedText;
  bestForVitrine: LocalizedText[];
  bestForCompetitor: LocalizedText[];
  rows: ComparisonRow[];
}

export const comparisons: ComparisonEntry[] = [
  {
    slug: 'carbon',
    competitorName: 'Carbon',
    title: both(
      'Vitrine vs Carbon — Native macOS code & terminal snapshots',
      'Vitrine vs Carbon — Capturas nativas de código y terminal en macOS',
    ),
    description: both(
      'Compare Vitrine and Carbon: native Apple silicon macOS app with offline rendering, libghostty-vt terminal emulation, CLI automation, and zero cloud uploads.',
      'Compara Vitrine y Carbon: app nativa de macOS para Apple silicon con renderizado sin conexión, emulación de terminal libghostty-vt, CLI y cero envíos a la nube.',
    ),
    headline: both('Vitrine vs Carbon', 'Vitrine vs Carbon'),
    lead: both(
      'Carbon popularized browser-based code images. Vitrine brings the workflow native to macOS 15+ with menu-bar capture, real terminal emulation, split Git diffs, and a local CLI that never touches the network.',
      'Carbon popularizó las imágenes de código desde el navegador. Vitrine lleva el flujo de forma nativa a macOS 15+ con captura desde la barra de menú, emulación real de terminal, diffs divididos de Git y una CLI local sin red.',
    ),
    bestForVitrine: [
      both(
        'Capturing code, diffs, or full-screen TUIs (htop, lazygit, nvim) in under 5 seconds without opening a browser tab.',
        'Capturar código, diffs o apps TUI en pantalla completa (htop, lazygit, nvim) en menos de 5 segundos sin abrir el navegador.',
      ),
      both(
        'Keeping proprietary snippets, tokens, and internal logs 100% local with zero network code in the rendering core.',
        'Mantener código privado, tokens y logs internos 100% locales sin código de red en el núcleo de renderizado.',
      ),
      both(
        'Automating docs, release notes, and agent workflows via vitrine render, vgrab, and vitrine mcp.',
        'Automatizar documentación, notas de versión y flujos con agentes mediante vitrine render, vgrab y vitrine mcp.',
      ),
    ],
    bestForCompetitor: [
      both(
        'Quick one-off snippets on Linux, Windows, or a Chromebook where installing a macOS app is not an option.',
        'Capturas puntuales en Linux, Windows o Chromebook donde no puedes instalar una app de macOS.',
      ),
      both(
        'Sharing a quick URL-encoded snippet directly from a web browser.',
        'Compartir rápidamente un enlace con el snippet desde el navegador.',
      ),
    ],
    rows: [
      {
        feature: both('Runtime & platform', 'Plataforma y ejecución'),
        vitrine: both('Native Swift 6 / SwiftUI app for macOS 15+ (Apple silicon)', 'App nativa Swift 6 / SwiftUI para macOS 15+ (Apple silicon)'),
        competitor: both('Web app (requires a browser)', 'Aplicación web (requiere navegador)'),
      },
      {
        feature: both('Network & privacy', 'Red y privacidad'),
        vitrine: both('Zero network code in the rendering core; runs offline', 'Cero código de red en el núcleo; funciona sin conexión'),
        competitor: both('Hosted web app; browser session required', 'App web alojada; requiere sesión de navegador'),
      },
      {
        feature: both('Terminal & TUI capture', 'Captura de terminal y TUI'),
        vitrine: both('Native libghostty-vt emulation (vgrab, vpane, Ghostty keybinds, rich RTF paste)', 'Emulación nativa libghostty-vt (vgrab, vpane, atajos Ghostty y pegado RTF)'),
        competitor: both('Plain syntax text only (no VT terminal screen emulator)', 'Solo texto con sintaxis (sin emulador VT de terminal)'),
      },
      {
        feature: both('Git diffs & annotations', 'Diffs de Git y anotaciones'),
        vitrine: both('Direct --git-diff / --git-staged, split diff view, arrows, blur, spotlight, secret redaction', '--git-diff / --git-staged directo, vista dividida, flechas, blur, foco y redacción de secretos'),
        competitor: both('Manual paste only; no annotations or secret scanner', 'Solo pegado manual; sin anotaciones ni escáner de secretos'),
      },
      {
        feature: both('CLI & AI agent MCP', 'CLI y MCP para agentes'),
        vitrine: both('Built-in vitrine CLI, workspace recipes, and vitrine mcp stdio server', 'CLI vitrine integrada, recetas de workspace y servidor stdio vitrine mcp'),
        competitor: both('Third-party headless-browser wrappers (carbon-now-cli)', 'Wrappers de terceros sobre navegador headless (carbon-now-cli)'),
      },
    ],
  },
  {
    slug: 'freeze',
    competitorName: 'Freeze',
    title: both(
      'Vitrine vs Charm Freeze — Native macOS UI + libghostty-vt CLI',
      'Vitrine vs Charm Freeze — UI nativa macOS + CLI con libghostty-vt',
    ),
    description: both(
      'Compare Vitrine and Charm Freeze for terminal and code screenshots: interactive macOS editor, annotations, comparison boards, Ghostty integration, and local CLI.',
      'Compara Vitrine y Charm Freeze para capturas de terminal y código: editor interactivo de macOS, anotaciones, tableros comparativos, integración Ghostty y CLI local.',
    ),
    headline: both('Vitrine vs Charm Freeze', 'Vitrine vs Charm Freeze'),
    lead: both(
      'Charm Freeze is a fast Go CLI for static code and terminal captures. Vitrine pairs a zero-network local CLI and libghostty-vt emulator with a native macOS editor for annotations, secret redaction, social sizing, and interactive polish.',
      'Charm Freeze es una CLI rápida en Go para capturas estáticas de código y terminal. Vitrine combina una CLI local sin red y emulación libghostty-vt con un editor nativo de macOS para anotar, ocultar secretos, adaptar tamaños y pulir en vivo.',
    ),
    bestForVitrine: [
      both(
        'Starting from vgrab -e <cmd> in the terminal and finishing with arrows, callouts, blur boxes, or OpenGraph framing in a native macOS editor.',
        'Empezar con vgrab -e <cmd> en la terminal y rematar con flechas, notas, blur o encuadre OpenGraph en un editor nativo de macOS.',
      ),
      both(
        'One-command full-screen TUI snapshots (htop, lazygit, nvim, k9s, or custom TUIs) via vgrab or vitrine run — no tmux capture-pane step required — plus native Ghostty keybinds.',
        'Capturas de TUIs en pantalla completa en un solo comando (htop, lazygit, nvim, k9s o TUIs propias) con vgrab o vitrine run — sin paso de tmux capture-pane — más atajos nativos de Ghostty.',
      ),
      both(
        'Built-in secret redaction, split Git diff views, comparison boards, and a local vitrine mcp server.',
        'Redacción de secretos integrada, vistas de diff dividido, tableros comparativos y servidor local vitrine mcp.',
      ),
    ],
    bestForCompetitor: [
      both(
        'Cross-platform Linux CI pipelines that need a single Go binary emitting SVG or PNG.',
        'Pipelines CI multiplataforma en Linux que necesitan un único binario en Go con salida SVG o PNG.',
      ),
      both(
        'Headless terminal-only workflows where a GUI editor is never needed.',
        'Flujos 100% sin interfaz gráfica donde nunca se requiere edición visual.',
      ),
    ],
    rows: [
      {
        feature: both('Interactive editor & annotations', 'Editor interactivo y anotaciones'),
        vitrine: both('Native macOS menu-bar & window editor with arrows, callouts, blur, spotlight, magnifier, and history', 'Editor nativo en barra de menú y ventana con flechas, etiquetas, blur, foco, lupa e historial'),
        competitor: both('CLI-only (no interactive GUI or annotation canvas)', 'Solo CLI (sin editor visual ni lienzo de anotaciones)'),
      },
      {
        feature: both('Terminal emulation engine', 'Motor de emulación de terminal'),
        vitrine: both('libghostty-vt C ABI — one-command full-screen TUI capture without tmux (alternate screen, 24-bit color, ITU colon SGR, wide CJK/emoji)', 'ABI en C de libghostty-vt — captura de TUI en pantalla completa en un comando sin tmux (pantalla alterna, truecolor 24-bit, SGR ITU con dos puntos, CJK/emoji)'),
        competitor: both('Go ANSI parser; full-screen TUIs require an extra tmux capture-pane step', 'Parser ANSI en Go; las TUIs a pantalla completa requieren un paso extra de tmux capture-pane'),
      },
      {
        feature: both('Themes & fonts', 'Temas y fuentes'),
        vitrine: both('13 built-in themes + Ghostty, .itermcolors, and VS Code importers + bundled & installed macOS monospace fonts', '13 temas integrados + importador de Ghostty, .itermcolors y VS Code + fuentes integradas e instaladas en macOS'),
        competitor: both('Chroma themes + local font configuration', 'Temas de Chroma + configuración de fuente local'),
      },
      {
        feature: both('Git diffs & redaction', 'Diffs de Git y redacción'),
        vitrine: both('Direct --git-diff / --git-staged, clean split view, hunk picker, automatic secret scanning', '--git-diff / --git-staged, vista dividida limpia, selector de hunks y escaneo automático de secretos'),
        competitor: both('Pipe git diff manually as plain diff text', 'Pasar git diff por tubería como texto plano'),
      },
      {
        feature: both('Platform support', 'Soporte de plataformas'),
        vitrine: both('macOS 15+ (Apple silicon)', 'macOS 15+ (Apple silicon)'),
        competitor: both('macOS, Linux, and Windows', 'macOS, Linux y Windows'),
      },
    ],
  },
  {
    slug: 'ray-so',
    competitorName: 'Ray.so',
    title: both(
      'Vitrine vs Ray.so — Offline macOS app for code, diffs, and terminals',
      'Vitrine vs Ray.so — App offline de macOS para código, diffs y terminal',
    ),
    description: both(
      'Compare Vitrine and Ray.so: local Apple silicon rendering, real VT terminal capture, split diffs, annotations, custom theme imports, and CLI/MCP automation.',
      'Compara Vitrine y Ray.so: renderizado local en Apple silicon, captura VT real de terminal, diffs divididos, anotaciones, importación de temas y automatización CLI/MCP.',
    ),
    headline: both('Vitrine vs Ray.so', 'Vitrine vs Ray.so'),
    lead: both(
      'Ray.so makes clean gradient code cards in the browser. Vitrine delivers the same visual polish natively from your macOS menu bar while adding offline privacy, terminal TUI capture, Git diff views, annotations, and CLI/MCP automation.',
      'Ray.so crea tarjetas de código limpias con degradados en el navegador. Vitrine ofrece el mismo pulido visual de forma nativa desde la barra de menú de macOS añadiendo privacidad offline, captura de terminal TUI, vistas de diff, anotaciones y CLI/MCP.',
    ),
    bestForVitrine: [
      both(
        'Menu-bar quick capture (with an optional global shortcut), live file watching (Living Snapshots), and 1-click Recents history.',
        'Captura rápida desde la barra de menú (con atajo global opcional), seguimiento vivo de archivos (Living Snapshots) e historial con copia en 1 clic.',
      ),
      both(
        'One-command full-screen TUI capture without tmux (vgrab, vitrine run), plus tmux panes (vpane) and Ghostty screens with real VT colors.',
        'Captura de TUIs en pantalla completa en un solo comando sin tmux (vgrab, vitrine run), además de paneles tmux (vpane) y pantallas de Ghostty con colores VT reales.',
      ),
      both(
        'Zero-network core privacy, automatic secret redaction, and reproducible CLI / MCP rendering.',
        'Núcleo sin red, redacción automática de secretos y renderizado reproducible por CLI y MCP.',
      ),
    ],
    bestForCompetitor: [
      both(
        'Generating a quick public code card from any OS without installing an app.',
        'Generar una tarjeta rápida de código público desde cualquier sistema operativo sin instalar nada.',
      ),
      both(
        'Using Raycast browser extensions on non-macOS workflows.',
        'Flujos ligeros centrados en el navegador.',
      ),
    ],
    rows: [
      {
        feature: both('App experience', 'Experiencia de app'),
        vitrine: both('Native macOS menu-bar & multi-window SwiftUI app; 0 idle background wakeups', 'App nativa de barra de menú y multiventana en SwiftUI; 0 despertares en reposo'),
        competitor: both('Browser web app (plus Raycast launch shortcut)', 'App web en navegador (más atajo de apertura en Raycast)'),
      },
      {
        feature: both('Privacy & offline use', 'Privacidad y uso sin conexión'),
        vitrine: both('100% local rendering core; works completely offline with built-in secret redaction', 'Núcleo de renderizado 100% local; funciona sin conexión y con redacción de secretos'),
        competitor: both('Web-hosted app requiring a browser', 'Aplicación web que requiere navegador'),
      },
      {
        feature: both('Terminal & TUI support', 'Soporte de terminal y TUI'),
        vitrine: both('One-command full-screen TUI capture without tmux via libghostty-vt (vgrab, vitrine run), plus tmux panes (vpane), Ghostty screens, and .cast files', 'Captura de TUI en pantalla completa en un comando sin tmux con libghostty-vt (vgrab, vitrine run), además de paneles tmux (vpane), pantallas de Ghostty y archivos .cast'),
        competitor: both('Static code text only (web app, no native terminal capture)', 'Solo texto estático de código (app web, sin captura nativa de terminal)'),
      },
      {
        feature: both('Annotations & comparison boards', 'Anotaciones y tableros comparativos'),
        vitrine: both('Arrows, callouts, blur, spotlight, magnifier, and 2–4 capture Comparison Boards', 'Flechas, etiquetas, blur, foco, lupa y tableros comparativos de 2 a 4 capturas'),
        competitor: both('Line highlights only', 'Solo resaltado de líneas'),
      },
      {
        feature: both('Automation & pricing', 'Automatización y precio'),
        vitrine: both('Free app + free vgrab/vpane/vitrine run; $19.99 perpetual PRO license (+ 1 year of updates) for CLI file automation & Brand Kit', 'App gratis + vgrab/vpane/vitrine run gratis; licencia PRO perpetua de $19.99 (+ 1 año de actualizaciones) para automatización CLI y Brand Kit'),
        competitor: both('Free web app; no native CLI or MCP server', 'App web gratuita; sin CLI nativa ni servidor MCP'),
      },
    ],
  },
];

export function comparisonBySlug(slug: string): ComparisonEntry | undefined {
  return comparisons.find((entry) => entry.slug === slug);
}

export function comparisonMetadata(entry: ComparisonEntry, locale: Locale): SiteMetadata {
  return {
    locale,
    meta: {
      title: entry.title[locale],
      description: entry.description[locale],
      imageAlt:
        locale === 'es'
          ? `Comparativa visual entre Vitrine y ${entry.competitorName} en macOS`
          : `Visual comparison of Vitrine and ${entry.competitorName} on macOS`,
    },
  };
}
