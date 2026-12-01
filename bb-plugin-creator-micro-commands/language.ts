import { useSyncExternalStore } from "react";

const key = "creator-micro.language";
let temporaryPreference: LanguagePreference = "auto";

export type LanguagePreference = "auto" | "ru" | "en";

export function normalizeLanguage(value: string | null): LanguagePreference {
  return value === "ru" || value === "en" ? value : "auto";
}

function getPreference(): LanguagePreference {
  try { return normalizeLanguage(window.localStorage.getItem(key)); }
  catch { return temporaryPreference; }
}

export function setLanguage(preference: LanguagePreference) {
  temporaryPreference = preference;
  try { window.localStorage.setItem(key, preference); }
  catch { /* Retain the choice for this window when storage is unavailable. */ }
  window.dispatchEvent(new Event(key));
}

function subscribe(listener: () => void) {
  const onStorage = (event: StorageEvent) => {
    if (event.key === key || event.key === null) listener();
  };
  window.addEventListener(key, listener);
  window.addEventListener("storage", onStorage);
  return () => {
    window.removeEventListener(key, listener);
    window.removeEventListener("storage", onStorage);
  };
}

export function isRussian(preference: LanguagePreference, systemLanguage: string) {
  return preference === "ru" || (preference === "auto" && /^ru(?:-|$)/i.test(systemLanguage));
}

export function useLanguage() {
  const preference = useSyncExternalStore(subscribe, getPreference, () => "auto" as const);
  return { preference, ru: isRussian(preference, navigator.language) };
}

export function tr(en: string, ru: string) {
  return isRussian(getPreference(), navigator.language) ? ru : en;
}
