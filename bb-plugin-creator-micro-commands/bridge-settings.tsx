import { useEffect, useState } from "react";
import { useRpc } from "@get-bb/plugin-sdk/app";
import type { BridgeState, Palette, SettingsAction, rpcContract } from "./server";

const defaults: Palette = {
  occupied: { color: 0xf4f4f4, brightness: 0.55 }, active: { color: 0x008cff, brightness: 0.8 },
  awaitingReply: { color: 0xffa000, brightness: 0.85 }, completed: { color: 0x23d160, brightness: 0.8 },
  error: { color: 0xff2244, brightness: 0.7 }, awaitingHost: { color: 0xb070db, brightness: 0.5 },
};

const labels = {
  occupied: ["Pinned chat", "Закреплённый чат"], active: ["Agent working", "Агент работает"],
  awaitingReply: ["Waiting for input", "Ждёт ответа"], completed: ["Unread result", "Новый результат"],
  error: ["Error", "Ошибка"], awaitingHost: ["Waiting for host", "Ждёт компьютер"],
} as const;

const states = Object.keys(labels) as (keyof Palette)[];

export function BridgeSettings({ desktop, ru }: { desktop: boolean; ru: boolean }) {
  const rpc = useRpc<typeof rpcContract>();
  const [bridge, setBridge] = useState<BridgeState | null>();
  const [edits, setEdits] = useState<Palette>();
  const [pending, setPending] = useState<{ id: string; until: number }>();
  const [submitting, setSubmitting] = useState(false);
  const [notice, setNotice] = useState("");
  const chatCount = bridge?.slots ?? 6;
  const t = (en: string, russian: string) => ru ? russian : en;

  useEffect(() => {
    let live = true;
    let timer: number;
    async function read() {
      let latest: BridgeState | null;
      try { latest = await rpc.call("bridgeState"); }
      catch { latest = null; }
      if (!live) return;
      setBridge(latest);
      timer = window.setTimeout(read, 1000);
    }
    void read();
    return () => { live = false; window.clearTimeout(timer); };
  }, [rpc]);

  useEffect(() => {
    if (!pending) return;
    const ack = bridge?.request;
    if (ack?.id === pending.id) {
      setPending(undefined);
      if (ack.result === "saved") {
        setEdits(undefined);
        setNotice(ru ? "Настройки сохранены." : "Settings saved.");
      } else {
        setNotice(ack.result === "ok" ? "" : ack.result);
      }
    } else if (Date.now() >= pending.until) {
      setPending(undefined);
      setNotice(ru ? "Мост не подтвердил действие. Проверь его состояние и повтори." : "The bridge did not confirm the change. Check its status and try again.");
    }
  }, [pending, bridge, ru]);

  async function send(change: SettingsAction) {
    if (!desktop || !bridge || pending || submitting) return;
    setSubmitting(true);
    setNotice("");
    try {
      const id = await rpc.call("changeSetting", change);
      setPending({ id, until: Date.now() + 30_000 });
    } catch (error) {
      setNotice(error instanceof Error ? error.message : String(error));
    } finally { setSubmitting(false); }
  }

  const available = desktop && !!bridge && !pending && !submitting;
  const canWrite = available && bridge.onBBLayer && bridge.connected;
  const controls = edits ?? bridge?.palette ?? defaults;
  function edit(key: keyof Palette, value: Partial<Palette[keyof Palette]>) {
    setEdits({ ...controls, [key]: { ...controls[key], ...value } });
  }

  return <div className="creator-micro-guide creator-micro-settings">
    {!desktop && <p>{t("Change settings in the BB desktop app.", "Настройки можно менять в настольном BB.")}</p>}
    {desktop && <p role="status">{bridge === undefined ? t("Connecting to the bridge…", "Подключаюсь к мосту…")
      : !bridge ? t("Open the companion macOS bridge to change these settings.", "Открой мост для macOS, чтобы изменить настройки.")
      : !bridge.connected ? t("Connect and wake your Micro.", "Подключи и разбуди микропад.")
      : !bridge.onBBLayer ? t("Switch the Micro to layer 2.", "Переключи микропад на слой 2.")
      : t("Micro connected on layer 2.", "Микропад подключён на слое 2.")}</p>}
    <section>
      <h4>{t("Layout", "Раскладка")}</h4>
      <p>{bridge?.configured ? (bridge.commands ? t("6 pinned chats and command keys", "6 чатов и клавиши команд")
        : t("12 pinned chats", "12 чатов")) : t("12 pinned chats or 6 chats with command keys.", "12 чатов или 6 чатов с клавишами команд.")}</p>
      <div className="creator-micro-buttons">
        <button type="button" disabled={!canWrite || bridge.calibrating || (bridge.configured && !bridge.commands)} onClick={() => void send({ action: "chats" })}>{t("12 chats", "12 чатов")}</button>
        <button type="button" disabled={!canWrite || bridge.calibrating || bridge.commands} onClick={() => void send({ action: "commands" })}>{t("6 chats and commands", "6 чатов и команды")}</button>
        <button type="button" aria-pressed={bridge?.extraControls ?? false} disabled={!canWrite || bridge.calibrating || !bridge.commands} onClick={() => void send({ action: bridge?.extraControls ? "extra-off" : "extra-on" })}>
          {bridge?.extraControls ? t("Disable dial and stick", "Выключить колёсико и стик") : t("Enable dial and stick", "Включить колёсико и стик")}
        </button>
      </div>
    </section>
    <section>
      <h4>{t("Key order", "Порядок кнопок")}</h4>
      {bridge?.calibrating && <p role="status">{t(`Press the chat keys in order. ${bridge.captured} of ${chatCount} recorded.`, `Нажимай клавиши чатов по порядку. Считано ${bridge.captured} из ${chatCount}.`)}</p>}
      <div className="creator-micro-buttons">
        {bridge?.calibrating ? <>
          <button type="button" disabled={!canWrite || !bridge.captured} onClick={() => void send({ action: "save-order" })}>{t("Save order", "Сохранить порядок")}</button>
          <button type="button" disabled={!canWrite} onClick={() => void send({ action: "cancel-order" })}>{t("Cancel calibration", "Отменить калибровку")}</button>
        </> : <button type="button" disabled={!canWrite || !bridge.configured} onClick={() => void send({ action: "calibrate" })}>{t("Calibrate chat keys", "Калибровать клавиши чатов")}</button>}
      </div>
    </section>
    <section>
      <h4>{t("Lighting", "Подсветка")}</h4>
      <div className="creator-micro-palette">
        {states.map((key) => {
          const label = labels[key][Number(ru)];
          const style = controls[key];
          const brightness = Math.round(style.brightness * 100);
          return <div key={key}>
            <span>{label}</span>
            <input type="color" aria-label={`${label} · ${t("color", "цвет")}`} disabled={!available} value={`#${style.color.toString(16).padStart(6, "0")}`} onChange={(event) => edit(key, { color: Number.parseInt(event.target.value.slice(1), 16) })} />
            <input type="range" min={0} max={100} aria-label={`${label} · ${t("brightness", "яркость")}`} disabled={!available} value={brightness} onChange={(event) => edit(key, { brightness: event.target.valueAsNumber / 100 })} />
            <output>{brightness}%</output>
          </div>;
        })}
      </div>
      <div className="creator-micro-buttons">
        <button type="button" disabled={!available || !edits} onClick={() => { if (edits) void send({ action: "palette", palette: edits }); }}>{t("Apply lighting", "Применить подсветку")}</button>
        <button type="button" disabled={!available} onClick={() => setEdits(defaults)}>{t("Default colors", "Стандартные цвета")}</button>
        <button type="button" disabled={!canWrite || !bridge.canTest} onClick={() => void send({ action: "test-color" })}>{t("Test first key", "Проверить первую клавишу")}</button>
      </div>
    </section>
    {(pending || submitting || notice) && <p role="status">{pending || submitting ? t("Applying…", "Применяю…") : notice}</p>}
  </div>;
}
