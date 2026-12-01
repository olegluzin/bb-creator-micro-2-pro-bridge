import type { PluginComposerApi } from "@get-bb/plugin-sdk/app";
import type { HardwareAction } from "./hardware-actions";

const promptActions = 'button[aria-label="Prompt actions"]';
const focusable = 'button,[role="menuitem"],[role="menuitemradio"],[role="menuitemcheckbox"],[role="option"],[role="tab"],input:not([type="hidden"])';
const cannotActivate = '[disabled],[aria-disabled="true"],[aria-hidden="true"],[inert]';

function visible<T extends HTMLElement>(root: ParentNode, selector: string): T[] {
  return Array.from(root.querySelectorAll<T>(selector)).filter((node) =>
    node.getClientRects().length > 0 && !node.closest(cannotActivate));
}

function currentForm() {
  const focused = document.activeElement?.closest<HTMLElement>("form[data-promptbox]");
  const forms = visible<HTMLElement>(document, "form[data-promptbox]");
  return focused ?? (forms.length === 1 ? forms[0] : undefined);
}

function pressKey(target: EventTarget, key: string) {
  return !target.dispatchEvent(new KeyboardEvent("keydown", { key, code: key, bubbles: true, cancelable: true }));
}

function openButton(button: HTMLElement) {
  button.focus();
  if (!pressKey(button, "Enter")) button.click();
}

function getMenu(button: HTMLElement) {
  const id = button.getAttribute("aria-controls");
  const menu = id ? document.getElementById(id) : null;
  if (menu?.getClientRects().length && !menu.closest(cannotActivate)) return menu;
  if (button.matches(promptActions)) return visible<HTMLElement>(document, '[role="menu"][aria-label="Prompt actions"]')[0];
}

function nextFrame() {
  return new Promise<void>((resolve) => requestAnimationFrame(() => resolve()));
}

function isPlan(mention: PluginComposerApi["draft"]["mentions"][number]) {
  return mention.kind === "command" && mention.trigger === "/" && mention.name === "plan";
}

export function removePlan(composer: PluginComposerApi) {
  if (!composer.draft.mentions.some(isPlan)) return false;
  composer.replace((draft) => {
    const plan = draft.mentions.find(isPlan);
    if (!plan) return draft;
    const limit = draft.text[plan.to] === " " ? plan.to + 1 : plan.to;
    const text = draft.text.slice(0, plan.from) + draft.text.slice(limit);
    const removed = limit - plan.from;
    const mentions = draft.mentions.filter((mention) => mention !== plan).map((mention) =>
      mention.from >= limit ? { ...mention, from: mention.from - removed, to: mention.to - removed } : mention);
    return { text, mentions };
  });
  return true;
}

const navigation: Partial<Record<HardwareAction, string>> = {
  left: 'button[aria-label="Go back"],button[aria-label^="Go back ("],button[title="Go back"]',
  right: 'button[aria-label="Go forward"],button[aria-label^="Go forward ("],button[title="Go forward"]',
  down: 'button[aria-label^="Toggle sidebar" i]',
};

export class Dial {
  private focused?: HTMLElement;
  private opener?: HTMLElement;

  get menuOpen() {
    return !!this.opener?.isConnected && this.opener.getAttribute("aria-expanded") === "true";
  }

  private focus(control?: HTMLElement) {
    this.focused?.removeAttribute("data-creator-micro-focus");
    this.focused = control;
    control?.setAttribute("data-creator-micro-focus", "");
    control?.focus({ preventScroll: true });
  }

  clear() {
    this.focused?.removeAttribute("data-creator-micro-focus");
    this.focused = undefined;
    this.opener = undefined;
  }

  async run(action: HardwareAction, getComposer: () => PluginComposerApi | undefined) {
    if (action === "cancel") {
      if (!this.menuOpen || !this.opener) return;
      const opener = this.opener;
      const menu = getMenu(opener);
      const active = document.activeElement;
      if (!pressKey(menu && active && menu.contains(active) ? active : menu ?? opener, "Escape") && this.menuOpen) {
        openButton(opener);
      }
      this.opener = undefined;
      this.focus(opener);
      return;
    }
    const target = navigation[action];
    if (target) {
      visible<HTMLElement>(document, target)[0]?.click();
      return;
    }

    const form = currentForm() ?? this.focused?.closest<HTMLElement>("form[data-promptbox]");
    if (action === "up") {
      const composer = getComposer();
      if (!form || !composer || removePlan(composer)) return;
      const prompt = visible<HTMLElement>(form, promptActions)[0];
      if (!prompt || this.menuOpen) return;
      openButton(prompt);
      await nextFrame();
      const menu = getMenu(prompt);
      const plan = menu && visible<HTMLElement>(menu, '[role="menuitem"]').find((item) => item.textContent?.trim() === "Plan");
      if (plan) plan.click();
      else if (menu) pressKey(menu, "Escape");
      return;
    }

    if (this.menuOpen && this.opener) {
      const menu = getMenu(this.opener);
      if (!menu) return;
      const items = visible<HTMLElement>(menu, focusable);
      if (action === "dial-click") {
        const selected = items.find((item) => item === document.activeElement || item === this.focused);
        if (selected && !(selected instanceof HTMLInputElement)) selected.click();
      } else {
        this.advance(items, action === "dial-right" ? 1 : -1);
      }
      return;
    }
    this.opener = undefined;

    if (!form) { this.clear(); return; }
    const controls = visible<HTMLElement>(form, `${promptActions},button[aria-label^="Provider, model and reasoning"]`);
    if (action === "dial-click") {
      const selected = controls.includes(this.focused!) ? this.focused : controls[0];
      if (selected) {
        this.opener = selected;
        openButton(selected);
        await nextFrame();
      }
    } else {
      this.advance(controls, action === "dial-right" ? 1 : -1);
    }
  }

  private advance(controls: HTMLElement[], direction: number) {
    if (!controls.length) return;
    const active = controls.indexOf(document.activeElement as HTMLElement);
    const current = active >= 0 ? active : controls.indexOf(this.focused!);
    const start = current < 0 && direction < 0 ? 0 : current;
    this.focus(controls[(start + direction + controls.length) % controls.length]);
  }
}
