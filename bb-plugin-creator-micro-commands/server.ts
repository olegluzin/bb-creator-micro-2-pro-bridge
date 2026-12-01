import { watch } from "node:fs";
import { mkdir, readFile, rename, writeFile } from "node:fs/promises";
import { homedir } from "node:os";
import { join } from "node:path";
import { randomUUID } from "node:crypto";
import { defineRpcContract, type BbPluginApi } from "@get-bb/plugin-sdk";
import { z } from "zod";
import { hardwareActions } from "./hardware-actions";

const folder = join(homedir(), "Library", "Application Support", "BB Creator Micro 2 Pro Bridge");
const eventsFile = "control-events.json";
const eventList = z.array(z.object({ id: z.uuid(), action: z.enum(hardwareActions), at: z.number() })).max(48);
const palette = z.record(z.enum(["occupied", "active", "awaitingReply", "completed", "error", "awaitingHost"]), z.object({
  color: z.number().int().min(0).max(0xffffff), brightness: z.number().min(0).max(1),
}));
const response = z.object({ id: z.uuid(), result: z.string() });
const bridgeState = z.object({
  at: z.number(), connected: z.boolean(), onBBLayer: z.boolean(), configured: z.boolean(), commands: z.boolean(),
  extraControls: z.boolean(), calibrating: z.boolean(), captured: z.number(), slots: z.number(), canTest: z.boolean(),
  palette, request: response.optional(),
});
const settingsAction = z.discriminatedUnion("action", [
  z.object({ action: z.enum(["chats", "commands", "extra-on", "extra-off", "calibrate", "save-order", "cancel-order", "test-color"]) }),
  z.object({ action: z.literal("palette"), palette }),
]);

export type BridgeState = z.infer<typeof bridgeState>;
export type SettingsAction = z.infer<typeof settingsAction>;
export type Palette = z.infer<typeof palette>;

export const rpcContract = defineRpcContract({
  cancelLight: {
    input: z.boolean(),
    output: z.null(),
  },
  bridgeState: { input: z.null(), output: bridgeState.nullable() },
  changeSetting: { input: settingsAction, output: z.uuid() },
});

async function readLocal(name: string): Promise<unknown> {
  try { return JSON.parse(await readFile(join(folder, name), "utf8")); }
  catch { return null; }
}

async function writeLocal(name: string, value: unknown) {
  const temp = join(folder, `.${name}-${randomUUID()}`);
  await writeFile(temp, JSON.stringify(value), { mode: 0o600 });
  await rename(temp, join(folder, name));
}

export default function register(bb: BbPluginApi) {
  if (process.platform !== "darwin") return;
  let writing = false;

  bb.rpc.register(rpcContract, {
    async cancelLight(active) {
      await writeLocal("control-feedback.json", { expires: active ? Date.now() + 2000 : 0 });
      return null;
    },
    async bridgeState() {
      const state = bridgeState.safeParse(await readLocal("bridge-state.json"));
      return state.success && Date.now() - state.data.at < 4000 ? state.data : null;
    },
    async changeSetting(change) {
      if (writing) throw new Error("The bridge is applying another setting.");
      writing = true;
      try {
        const state = bridgeState.safeParse(await readLocal("bridge-state.json"));
        if (!state.success || Date.now() - state.data.at > 5000) throw new Error("Open the macOS bridge, then try again.");
        const pending = z.object({ id: z.uuid(), at: z.number() }).safeParse(await readLocal("settings-request.json"));
        if (pending.success && Date.now() - pending.data.at < 10_000 && state.data.request?.id !== pending.data.id) {
          throw new Error("The bridge is applying another setting.");
        }
        const id = randomUUID();
        await writeLocal("settings-request.json", { ...change, id, at: Date.now() });
        return id;
      } finally { writing = false; }
    },
  });

  bb.background.service("hardware-controls", {
    async start(signal) {
      await mkdir(folder, { recursive: true, mode: 0o700 });
      if (signal.aborted) return;
      const seen = new Map<string, number>();
      await new Promise<void>((resolve, reject) => {
        // Swift replaces the output atomically. Watch its directory so the watcher survives replacement.
        const watcher = watch(folder, { signal }, (_event, file) => {
          if (!file || file === eventsFile) void publish();
        });
        watcher.once("close", resolve);
        watcher.once("error", reject);

        async function publish() {
          try {
            const contents = await readFile(join(folder, eventsFile), "utf8");
            const batch = eventList.safeParse(JSON.parse(contents));
            if (signal.aborted || !batch.success) return;
            const now = Date.now();
            for (const [id, at] of seen) if (now - at > 1500) seen.delete(id);
            const actions = [];
            for (const event of batch.data) {
              if (seen.has(event.id) || Math.abs(now - event.at) > 650) continue;
              seen.set(event.id, event.at);
              actions.push(event.action);
            }
            if (actions.length) bb.realtime.publish("hardware-controls", actions);
          } catch {
            // There is no event until the bridge writes the file.
          }
        }
      });
    },
  });
}
