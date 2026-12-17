// Shared Tailwind (Play CDN) config for every page. Colours match app/Sources/Prune/Theme.swift.
// Without JavaScript none of this runs; css/fallback.css covers that case.
tailwind.config = {
  future: { hoverOnlyWhenSupported: true },
  theme: {
    extend: {
      colors: {
        ground: '#2A1521',
        surface: '#3A2030',
        raised: '#4C2C3F',
        line: '#68445A',
        ink: '#FFF3EA',
        quiet: '#DDBCC6',
        leaf: '#CFE534',
        'leaf-ink': '#222B08',
        pollen: '#F5BE5A',
        petal: '#FF9FB2'
      },
      fontFamily: {
        sans: ['system-ui', '-apple-system', 'BlinkMacSystemFont', '"Segoe UI"', 'Roboto', 'sans-serif'],
        mono: ['ui-monospace', '"SF Mono"', 'Menlo', 'Consolas', 'monospace']
      },
      maxWidth: { prose: '68ch' }
    }
  },
  plugins: [
    function ({ addBase, addComponents }) {
      addBase({
        ':focus-visible': { '@apply outline outline-[3px] outline-offset-[3px] outline-leaf rounded-sm': {} },
        'main:focus': { '@apply outline-none': {} },
        '[id]': { '@apply scroll-mt-6': {} },
        'code': { '@apply rounded-md bg-surface px-1.5 py-0.5 font-mono text-[0.9em] text-ink': {} },
        'pre code': { '@apply bg-transparent p-0 text-[0.95rem]': {} },
        'dl dt': { '@apply text-lg font-bold': {} },
        'dl dd': { '@apply mt-1 text-quiet': {} },
        'kbd': { '@apply mx-px inline-block min-w-[1.6em] rounded-md border border-line bg-surface px-1.5 text-center font-sans text-[0.9em] font-semibold text-ink': {} }
      });
      addComponents({
        '.skip-link': { '@apply sr-only focus:not-sr-only focus:fixed focus:left-3 focus:top-3 focus:z-50 focus:rounded-lg focus:bg-leaf focus:px-4 focus:py-3 focus:font-semibold focus:text-leaf-ink': {} },
        '.nav-link': { '@apply inline-flex min-h-11 items-center rounded-lg px-3 underline-offset-4 hover:text-ink hover:underline': {} },
        '.link': { '@apply text-leaf underline decoration-leaf/50 underline-offset-[0.2em] hover:decoration-leaf': {} },
        '.btn-leaf': { '@apply inline-flex min-h-12 items-center gap-2 rounded-xl border-2 border-transparent bg-leaf px-6 text-base font-semibold text-leaf-ink [touch-action:manipulation] hover:brightness-105 active:brightness-90': {} },
        '.btn-soft': { '@apply inline-flex min-h-12 items-center gap-2 rounded-xl border border-line bg-surface px-6 text-base font-semibold text-ink [touch-action:manipulation] hover:bg-raised active:bg-raised': {} },
        '.section': { '@apply mx-auto max-w-6xl px-5 py-14 sm:px-8': {} },
        '.section-title': { '@apply text-3xl font-extrabold tracking-tight sm:text-4xl': {} },
        '.shot': { '@apply block h-auto w-full max-w-[880px] rounded-xl border border-line/60 bg-surface shadow-2xl shadow-black/40': {} },
        '.meadow-frame': { '@apply relative overflow-hidden rounded-2xl border border-line/60 bg-ground shadow-2xl shadow-black/40': {} },
        '.pixelated': { imageRendering: 'pixelated' },
        '.steps': { counterReset: 'step' },
        '.steps > li': { counterIncrement: 'step', '@apply relative pl-14': {} },
        '.steps > li + li': { '@apply mt-7': {} },
        '.steps > li::before': { content: 'counter(step)', '@apply absolute left-0 top-0 flex size-10 items-center justify-center rounded-full bg-leaf text-lg font-bold text-leaf-ink': {} },
        '.steps h3': { '@apply text-xl font-bold': {} },
        '.steps p': { '@apply mt-1 max-w-prose text-quiet': {} },
        '.card': { '@apply rounded-2xl border border-line/70 bg-surface p-6': {} },
        '.card h3': { '@apply text-lg font-bold': {} },
        '.card p': { '@apply mt-2 text-quiet': {} },
        '.qa h3': { '@apply text-lg font-bold': {} },
        '.qa p': { '@apply mt-2 text-quiet': {} },
        '.table-wrap': { '@apply overflow-x-auto rounded-xl border border-line/70 bg-surface': {} },
        '.table-wrap th, .table-wrap td': { '@apply border-b border-line/60 px-5 py-3.5 align-top': {} },
        '.table-wrap tbody tr:last-child > *': { '@apply border-b-0': {} },
        '.table-wrap thead th': { '@apply text-sm font-semibold uppercase tracking-[0.1em] text-pollen': {} },
        '.table-wrap tbody th': { '@apply font-semibold text-ink': {} },
        '.table-wrap td': { '@apply text-quiet': {} },
        '.code-block': { '@apply relative rounded-xl border border-line bg-surface': {} },
        '.code-block pre': { '@apply overflow-x-auto p-5 pr-5 font-mono leading-7 text-ink': {} },
        '.js .code-block pre': { '@apply pt-14': {} },
        '.prose-page h2': { '@apply mt-10 text-2xl font-bold': {} },
        '.prose-page p, .prose-page ul': { '@apply mt-4 max-w-prose text-quiet': {} },
        '.prose-page ul': { '@apply list-disc space-y-2 pl-6 marker:text-pollen': {} }
      });
    }
  ]
};
