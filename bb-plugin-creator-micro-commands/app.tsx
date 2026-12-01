import { definePluginApp, experimental_useServers, useBbNavigate, useComposers, useRealtime, useRpc, useSdk, type PluginComposerApi } from "@get-bb/plugin-sdk/app";
import { useEffect, useRef, useState } from "react";
import { toast } from "sonner";
import { pendingApproval } from "./approval";
import { VoiceCapture } from "./voice";
import { Dial } from "./dial";
import { BridgeSettings } from "./bridge-settings";
import { normalizeLanguage, setLanguage, tr, useLanguage } from "./language";
import { isHardwareAction, type HardwareAction } from "./hardware-actions";
import type { rpcContract } from "./server";
import "./app.css";

const functionKeys = new Set(["F13", "F14", "F15", "F16", "F17", "F18"]);

export default definePluginApp((app) => {
  const voice = new VoiceCapture();
  const dial = new Dial();
  const running = new Set<string>();
  const registeredInRussian = tr("en", "ru") === "ru";
  let context: { sdk: ReturnType<typeof useSdk>; navigate: ReturnType<typeof useBbNavigate> } | undefined;
  let testing = false;

  function StickGuide() {
    const [last, setLast] = useState<HardwareAction>();
    const [isTesting, setTesting] = useState(false);
    const desktop = experimental_useServers()?.servers.some((server) => server.kind === "local" && server.active) === true;
    const { preference, ru } = useLanguage();
    const stick = {
      up: ru ? "Plan в черновике" : "Toggle Plan in the draft",
      left: ru ? "Назад по истории" : "Go back in window history",
      right: ru ? "Вперёд по истории" : "Go forward in window history",
      down: ru ? "Показать или скрыть боковую панель" : "Toggle the sidebar",
    };
    const display = { ...stick,
      "dial-left": ru ? "Колёсико влево" : "Dial left",
      "dial-right": ru ? "Колёсико вправо" : "Dial right",
      "dial-click": ru ? "Нажатие колёсика" : "Dial press",
      cancel: ru ? "Отмена" : "Cancel",
    };

    useEffect(() => {
      testing = isTesting;
      return () => { testing = false; };
    }, [isTesting]);

    useRealtime("hardware-controls", (payload) => {
      if (!isTesting || !desktop || !document.hasFocus() || !Array.isArray(payload)) return;
      setLast((current) => payload.filter(isHardwareAction).at(-1) ?? current);
    });

    return <div className="creator-micro-guide">
      <label className="creator-micro-language">
        <span>{ru ? "Язык плагина" : "Plugin language"}</span>
        <select value={preference} onChange={(event) => setLanguage(normalizeLanguage(event.target.value))}>
          <option value="auto">{ru ? "Авто" : "Automatic"}</option>
          <option value="ru">Русский</option>
          <option value="en">English</option>
        </select>
      </label>
      {ru !== registeredInRussian && <p role="status">{ru ? "Названия команд обновятся в новом окне BB." : "Command names update in a new BB window."}</p>}
      <BridgeSettings desktop={desktop} ru={ru} />
      <h4>{ru ? "Проверка стика и колёсика" : "Test the stick and dial"}</h4>
      <p>{ru ? "Отклони стик до упора в одну сторону и дай ему вернуться в центр." : "Tilt the stick fully in one direction, then let it return to the center."}</p>
      <dl>
        {([ ["↑", "up"], ["←", "left"], ["→", "right"], ["↓", "down"] ] as const).map(([arrow, direction]) => (
          <div key={direction}><dt>{arrow}</dt><dd>{stick[direction]}</dd></div>
        ))}
      </dl>
      <p>{ru ? "Для управления нужен второй слой и настольный BB на том же Mac, что и мост." : "Use layer 2 with the BB desktop window on the same Mac as the bridge."}</p>
      {desktop && <>
        <button type="button" aria-pressed={isTesting} onClick={() => { setLast(undefined); setTesting(!isTesting); }}>
          {isTesting ? (ru ? "Остановить проверку" : "Stop input test") : (ru ? "Проверить сигналы" : "Test hardware input")}
        </button>
        {isTesting && <p role="status">{last ? display[last] : (ru ? "Жду сигнал со второго слоя…" : "Waiting for an input on layer 2…")}</p>}
      </>}
    </div>;
  }

  function Context() {
    const sdk = useSdk();
    const navigate = useBbNavigate();
    const composers = useComposers();
    const currentComposers = useRef(composers);
    currentComposers.current = composers;
    const desktop = experimental_useServers()?.servers.some((server) => server.kind === "local" && server.active) === true;
    const rpc = useRpc<typeof rpcContract>();
    const sequence = useRef(Promise.resolve());
    const light = useRef(false);

    function feedback(refresh = false) {
      const on = document.hasFocus() && dial.menuOpen;
      if (on !== light.current || (on && refresh)) {
        light.current = on;
        void rpc.call("cancelLight", on).catch(() => { light.current = false; });
      }
    }

    useRealtime("hardware-controls", (payload) => {
      if (testing || !desktop || !document.hasFocus() || !Array.isArray(payload)) return;
      const actions = payload.filter(isHardwareAction);
      sequence.current = sequence.current.then(async () => {
        for (const action of actions) {
          if (testing || !document.hasFocus()) break;
          await dial.run(action, () => {
            const editors = currentComposers.current.filter((composer) => composer.scope.kind !== "queued-message");
            return editors.length === 1 ? editors[0] : undefined;
          });
        }
        feedback();
      }).catch((error) => {
        toast.error(error instanceof Error ? error.message : tr("BB could not run the Micro command.", "BB не выполнил команду микропада."));
      });
    });

    useEffect(() => {
      if (!desktop) return;
      const sync = window.setInterval(() => feedback(true), 750);
      const onBlur = () => { dial.clear(); feedback(); };
      window.addEventListener("blur", onBlur);
      return () => {
        window.clearInterval(sync);
        window.removeEventListener("blur", onBlur);
        onBlur();
      };
    }, [desktop, rpc]);

    useEffect(() => {
      const next = { sdk, navigate };
      context = next;
      return () => { if (context === next) context = undefined; };
    }, [sdk, navigate]);
    return null;
  }

  async function runOnce(action: string, run: () => Promise<void>) {
    if (running.has(action)) return;
    running.add(action);
    try { await run(); }
    catch (error) { toast.error(error instanceof Error ? error.message : tr("BB could not run the command.", "BB не выполнил команду.")); }
    finally { running.delete(action); }
  }

  app.slots.experimental_appOverlay({ id: "command-context", component: Context });
  app.slots.settingsSection({ id: "stick-guide", title: "Creator Micro 2 Pro", component: StickGuide });
  app.contentScripts.register({
    id: "physical-keys",
    mount({ signal }) {
      window.addEventListener("keydown", (event) => {
        if (event.repeat && functionKeys.has(event.code)) {
          event.preventDefault();
          event.stopImmediatePropagation();
        }
      }, { capture: true, signal });
      document.addEventListener("visibilitychange", () => {
        if (document.hidden) voice.cancel();
      }, { signal });
      window.addEventListener("pagehide", () => voice.cancel(), { signal });
      return () => voice.cancel();
    },
  });

  function composerCommand(id: string, title: string, key: string, run: (composer: PluginComposerApi) => Promise<void>) {
    app.composer.experimental_registerCommand({
      id, title: `Creator Micro: ${title}`, defaultShortcut: { key },
      run: ({ composer }) => runOnce(id, async () => {
        if (composer.scope.kind === "queued-message") return;
        await run(composer);
      }),
    });
  }

  composerCommand("fast", tr("toggle Fast", "переключить Fast"), "F13", async (composer) => {
    if (!composer.selection) return;
    const serviceTier = composer.selection.serviceTier === "fast" ? "default" : "fast";
    const selected = await composer.setSelection({ serviceTier });
    if (serviceTier === "fast" && selected.serviceTier !== "fast") {
      toast.info(tr("Fast is unavailable for the selected model.", "Fast недоступен для выбранной модели."));
    } else {
      toast.success(serviceTier === "fast" ? tr("Fast on", "Fast включён") : tr("Standard speed", "Стандартная скорость"));
    }
  });

  for (const [id, title, key, decision] of [
    ["approve", tr("approve once", "подтвердить один раз"), "F14", "allow_once"],
    ["decline", tr("decline request", "отклонить запрос"), "F15", "deny"],
  ] as const) {
    app.commands.register({
      id, title: `Creator Micro: ${title}`, defaultShortcut: { key },
      isAvailable: ({ threadId }) => threadId !== null,
      run: ({ threadId }) => runOnce("approval", async () => {
        if (!threadId || !context) return;
        const { sdk } = context;
        const request = pendingApproval(await sdk.threads.interactions.list({ threadId }), decision);
        if (!request) {
          toast.info(tr("This key needs one eligible approval in the current chat.", "В этом чате должен быть один запрос, на который можно ответить этой кнопкой."));
          return;
        }
        await sdk.threads.interactions.resolve({ threadId, ...request });
      }),
    });
  }

  app.commands.register({
    id: "fork", title: `Creator Micro: ${tr("fork chat", "сделать форк чата")}`, defaultShortcut: { key: "F16" },
    isAvailable: ({ threadId }) => threadId !== null,
    run: ({ threadId }) => runOnce("fork", async () => {
      if (!threadId || !context) return;
      const { sdk, navigate } = context;
      const fork = await sdk.threads.fork({ sourceThreadId: threadId, visibility: "visible" });
      navigate.toThread(fork.id);
    }),
  });

  composerCommand("microphone", tr("start or stop dictation", "начать или остановить диктовку"), "F17", async (composer) => {
    if (context) await voice.toggle(composer, context.sdk);
  });

  composerCommand("send", tr("send draft", "отправить черновик"), "F18", async (composer) => {
    if (voice.busy) {
      toast.info(tr("Finish dictation first.", "Сначала завершите диктовку."));
      return;
    }
    if (composer.isEmpty || composer.isSubmittingBlocked || composer.isSubmitting) return;
    await composer.submit();
  });
});
