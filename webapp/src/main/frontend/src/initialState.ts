/**
 * What the server already rendered into #root (HelloServlet): the chosen language, the supported languages and the
 * greeting. The app starts from it, so a failed api/greeting call never leaves the page worse than the plain HTML
 * was: the greeting stays visible and every language stays selectable, which is also how the user retries.
 */
export interface InitialState {
  language: string;
  languages: string[];
  /** The server-rendered <h1>, or null if there is none (then the app shows a placeholder until the API answers). */
  greeting: string | null;
}

/** Must run before React renders into `root`: rendering replaces the server's markup. */
export function readInitialState(root: HTMLElement): InitialState {
  const language = root.dataset.lang || 'en';
  const listed = (root.dataset.languages ?? '').split(',').map((code) => code.trim()).filter(Boolean);
  const greeting = root.querySelector('h1')?.textContent?.trim() || null;
  return { language, languages: listed.length > 0 ? listed : [language], greeting };
}
