/** What GET api/greeting returns (see GreetingApiServlet). */
export interface Greeting {
  language: string;
  greeting: string;
  serverInfo: string;
  languages: string[];
}

/** Native names for the selector; a code the server adds later still shows, as its code. */
export const LANGUAGE_NAMES: Readonly<Record<string, string>> = {
  en: 'English',
  tr: 'Türkçe',
  de: 'Deutsch',
  fr: 'Français',
  es: 'Español',
  ja: '日本語',
};

export function languageName(code: string): string {
  return LANGUAGE_NAMES[code] ?? code;
}

/** Checks the JSON's shape instead of trusting a cast, so a server change fails loudly here, not deep in the UI. */
export function parseGreeting(data: unknown): Greeting {
  const d = data as Partial<Record<keyof Greeting, unknown>> | null;
  if (
    typeof d !== 'object' || d === null ||
    typeof d.language !== 'string' || typeof d.greeting !== 'string' || typeof d.serverInfo !== 'string' ||
    !Array.isArray(d.languages) || !d.languages.every((l) => typeof l === 'string')
  ) {
    throw new Error('unexpected api/greeting response');
  }
  return { language: d.language, greeting: d.greeting, serverInfo: d.serverInfo, languages: d.languages };
}

/** Relative URL: the page is /<context>/world, so this is /<context>/api/greeting under any context path. */
export async function fetchGreeting(language: string, signal?: AbortSignal): Promise<Greeting> {
  const res = await fetch(`api/greeting?lang=${encodeURIComponent(language)}`, {
    headers: { Accept: 'application/json' },
    signal,
  });
  if (!res.ok) {
    throw new Error(`api/greeting: HTTP ${res.status}`);
  }
  return parseGreeting(await res.json());
}
