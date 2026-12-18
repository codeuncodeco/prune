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
        '.site-header': { '@apply relative z-10 mx-auto flex max-w-6xl items-center justify-between gap-6 px-5 pt-[max(0.75rem,env(safe-area-inset-top))] sm:px-8 md:pt-4': {} },
        '.brand': { '@apply -ml-2 flex min-h-11 items-center gap-3 rounded-lg px-2 text-lg font-bold tracking-tight': {} },
        '.section': { '@apply mx-auto max-w-6xl px-5 py-12 sm:px-8 md:py-16': {} },
        '.section-title': { '@apply text-[2rem] font-extrabold leading-tight tracking-tight sm:text-4xl': {} },
        '.pixelated': { imageRendering: 'pixelated' },

        // The meadow is scenery, not a framed picture: it bleeds off the page and fades into the ground.
        '.hero': { '@apply relative xl:flex xl:min-h-[40rem] xl:items-center': {} },
        '.hero-meadow': { '@apply relative h-[min(72vw,26rem)] w-full xl:absolute xl:inset-y-0 xl:right-0 xl:h-auto xl:w-auto': {} },
        '.hero-text': { '@apply relative mx-auto -mt-6 w-full max-w-6xl px-5 pb-6 sm:px-8 xl:mt-0 xl:py-16': {} },
        '.hero-text > *': { '@apply max-w-prose xl:max-w-[32rem]': {} },
        '.cta': { '@apply mt-8 flex flex-wrap items-center gap-3': {} },
        '.cta > .btn-leaf, .cta > .btn-soft, .cta > div > .btn-soft': { '@apply max-sm:w-full max-sm:justify-center': {} },
        '.cta > div': { '@apply max-sm:w-full empty:hidden': {} },
        '.meadow-art': {
          '@apply block h-full w-full object-cover': {}, imageRendering: 'pixelated',
          maskImage: 'linear-gradient(to bottom, #000 62%, transparent)', WebkitMaskImage: 'linear-gradient(to bottom, #000 62%, transparent)'
        },
        '@media (min-width: 1280px)': {
          // Starts where the text column ends, then runs off the right edge of the window.
          '.hero-meadow': { left: 'calc(max(0px, (100% - 72rem) / 2) + 35.5rem)' },
          '.hero-meadow .meadow-art': {
            maskImage: 'linear-gradient(to right, transparent, #000 28%), linear-gradient(to bottom, #000 70%, transparent)', maskComposite: 'intersect',
            WebkitMaskImage: 'linear-gradient(to right, transparent, #000 28%), linear-gradient(to bottom, #000 70%, transparent)', WebkitMaskComposite: 'source-in'
          }
        },
        '.strip-meadow': { '@apply absolute inset-x-0 bottom-0 h-[150px] sm:h-[180px]': {} },
        '.strip-meadow .meadow-art': { maskImage: 'linear-gradient(to bottom, transparent, #000 45%)', WebkitMaskImage: 'linear-gradient(to bottom, transparent, #000 45%)' },
        '.download-band': { '@apply relative': {} },
        '.download-text': { '@apply relative mx-auto max-w-6xl px-5 pb-[170px] pt-12 sm:px-8 sm:pb-[200px] md:pt-16': {} },
        '.download-text > *': { '@apply md:max-w-[52%]': {} },

        // Demo videos: app windows sitting on the page. Edge to edge on phones, like an app's media.
        '.shot': { '@apply -mx-5 block h-auto w-[calc(100%+2.5rem)] max-w-none bg-surface shadow-2xl shadow-black/50 sm:mx-auto sm:w-full sm:max-w-[880px] sm:rounded-xl': {} },
        '.caption': { '@apply mx-auto mt-4 max-w-prose text-center text-[0.95rem] text-quiet': {} },
        '.transcript': { '@apply mx-auto mt-2 max-w-prose text-[0.95rem] text-quiet': {} },
        '.transcript summary': { '@apply mx-auto flex min-h-11 w-fit cursor-pointer items-center rounded-lg px-3 font-semibold text-ink hover:text-leaf': {} },
        '.transcript ol': { '@apply mt-2 list-decimal space-y-1 pl-6 marker:text-pollen': {} },

        '.steps': { counterReset: 'step' },
        '.steps > li': { counterIncrement: 'step', '@apply relative pl-14': {} },
        '.steps > li + li': { '@apply mt-8': {} },
        '.steps > li::before': { content: 'counter(step)', boxShadow: '3px 3px 0 #55701F', '@apply absolute left-0 top-0 flex size-9 items-center justify-center bg-leaf font-mono text-lg font-bold text-leaf-ink': {} },
        '.steps h3': { '@apply text-xl font-bold': {} },
        '.steps p': { '@apply mt-1 max-w-prose text-quiet': {} },

        '.promises': { '@apply mt-10 grid gap-x-10 gap-y-10 sm:grid-cols-2 lg:grid-cols-4': {} },
        '.promises > li': { '@apply grid grid-cols-[auto_1fr] gap-x-4 sm:block': {} },
        '.promises svg': { '@apply row-span-2 mt-0.5 sm:mb-4 sm:mt-0': {} },
        '.promises h3': { '@apply text-lg font-bold leading-snug': {} },
        '.promises p': { '@apply mt-2 text-quiet': {} },

        '.settings-head': { '@apply mt-12 hidden grid-cols-[13rem_1fr_1.5fr] gap-6 pb-3 text-sm font-semibold text-pollen md:grid': {} },
        '.settings > div': { '@apply grid gap-1 border-t border-line/60 py-4 md:grid-cols-[13rem_1fr_1.5fr] md:gap-6': {} },
        '.settings': { '@apply mt-10 md:mt-0': {} },
        '.settings dt': { '@apply text-base font-bold text-ink': {} },
        '.settings dd': { '@apply m-0 text-quiet': {} },
        '.settings dd:first-of-type': { '@apply font-semibold text-leaf': {} },

        '.faq': { '@apply mt-8 max-w-3xl': {} },
        '.faq details': { '@apply border-t border-line/60 last:border-b': {} },
        '.faq summary': { '@apply flex min-h-14 cursor-pointer list-none items-center justify-between gap-4 py-3 text-lg font-bold hover:text-leaf [&::-webkit-details-marker]:hidden': {} },
        '.faq summary::after': { content: '"+"', '@apply font-mono text-2xl font-bold text-leaf': {} },
        '.faq details[open] summary::after': { content: '"−"' },
        '.faq details p': { '@apply max-w-prose pb-5 text-quiet': {} },

        '.code-block': { '@apply relative rounded-xl bg-surface': {} },
        '.code-block pre': { '@apply overflow-x-auto p-5 pr-5 font-mono leading-7 text-ink': {} },
        '.js .code-block pre': { '@apply pt-14': {} },

        '.site-footer': { '@apply mt-10': {} },
        '.grass': { height: '18px', backgroundImage: "url(\"data:image/svg+xml,%3Csvg xmlns=\'http://www.w3.org/2000/svg\' width=\'24\' height=\'6\' shape-rendering=\'crispEdges\'%3E%3Crect y=\'5\' width=\'24\' height=\'1\' fill=\'%2355701F\'/%3E%3Crect x=\'1\' y=\'3\' width=\'1\' height=\'2\' fill=\'%2386A524\'/%3E%3Crect x=\'3\' y=\'1\' width=\'1\' height=\'4\' fill=\'%23B4CF2C\'/%3E%3Crect x=\'4\' y=\'4\' width=\'1\' height=\'1\' fill=\'%235F7D1F\'/%3E%3Crect x=\'7\' y=\'2\' width=\'1\' height=\'3\' fill=\'%2386A524\'/%3E%3Crect x=\'9\' y=\'0\' width=\'1\' height=\'5\' fill=\'%23B4CF2C\'/%3E%3Crect x=\'10\' y=\'3\' width=\'1\' height=\'2\' fill=\'%23E9F77A\'/%3E%3Crect x=\'13\' y=\'4\' width=\'1\' height=\'1\' fill=\'%235F7D1F\'/%3E%3Crect x=\'15\' y=\'1\' width=\'1\' height=\'4\' fill=\'%2386A524\'/%3E%3Crect x=\'16\' y=\'3\' width=\'1\' height=\'2\' fill=\'%23B4CF2C\'/%3E%3Crect x=\'19\' y=\'2\' width=\'1\' height=\'3\' fill=\'%23B4CF2C\'/%3E%3Crect x=\'21\' y=\'4\' width=\'1\' height=\'1\' fill=\'%2386A524\'/%3E%3Crect x=\'22\' y=\'1\' width=\'1\' height=\'4\' fill=\'%235F7D1F\'/%3E%3C/svg%3E\")", backgroundSize: '72px 18px', backgroundRepeat: 'repeat-x', imageRendering: 'pixelated' },

        // Phones get an app-style tab bar along the bottom, clear of the home indicator.
        '.has-tabbar': { '@apply pb-[calc(4.25rem+env(safe-area-inset-bottom))] md:pb-0': {} },
        '.tabbar': { '@apply fixed inset-x-0 bottom-0 z-40 border-t border-line/70 bg-ground/90 pb-[env(safe-area-inset-bottom)] backdrop-blur-md print:hidden': {} },
        '.tabbar ul': { '@apply mx-auto grid max-w-lg grid-cols-5': {} },
        '.tab': { '@apply flex min-h-[4.25rem] flex-col items-center justify-center gap-1 text-xs font-semibold text-quiet [-webkit-tap-highlight-color:transparent] [touch-action:manipulation] active:text-ink': {} },
        '.tab svg': { '@apply motion-safe:transition-transform': {} },
        '.tab:active svg': { '@apply motion-safe:scale-90': {} },
        '.tab[aria-current]': { '@apply text-leaf': {} },
        '.prose-page h2': { '@apply mt-10 text-2xl font-bold': {} },
        '.prose-page p, .prose-page ul': { '@apply mt-4 max-w-prose text-quiet': {} },
        '.prose-page ul': { '@apply list-disc space-y-2 pl-6 marker:text-pollen': {} }
      });
    }
  ]
};
