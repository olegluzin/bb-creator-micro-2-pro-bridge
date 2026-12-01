import type { PluginBrowserBbSdk, PluginComposerApi } from "@get-bb/plugin-sdk/app";
import { toast } from "sonner";
import { tr } from "./language";

interface Recording {
  composer: PluginComposerApi;
  abort: AbortController;
  stream?: MediaStream;
  recorder?: MediaRecorder;
  timer?: number;
}

const voiceToast = "creator-micro-voice";

export class VoiceCapture {
  private current?: Recording;

  get busy() { return this.current !== undefined; }

  async toggle(composer: PluginComposerApi, sdk: PluginBrowserBbSdk) {
    const existing = this.current;
    if (existing) {
      if (existing.composer.key !== composer.key || !existing.recorder) {
        this.cancel();
      } else if (existing.recorder.state === "recording") {
        existing.recorder.stop();
      }
      return;
    }

    const recording: Recording = { composer, abort: new AbortController() };
    this.current = recording;
    try {
      const stream = await navigator.mediaDevices.getUserMedia({ audio: true });
      if (this.current !== recording) {
        stream.getTracks().forEach((track) => track.stop());
        return;
      }
      recording.stream = stream;
      const mimeType = "audio/webm;codecs=opus";
      const recorder = new MediaRecorder(stream, MediaRecorder.isTypeSupported(mimeType) ? { mimeType } : undefined);
      recording.recorder = recorder;
      const chunks: Blob[] = [];
      recorder.addEventListener("dataavailable", ({ data }) => {
        if (data.size > 0) chunks.push(data);
      });
      recorder.addEventListener("stop", () => void this.transcribe(recording, chunks, sdk), { once: true });
      recorder.addEventListener("error", () => {
        if (this.current !== recording) return;
        this.cancel();
        toast.error(tr("Could not record audio.", "Не удалось записать голос."));
      }, { once: true });
      recorder.start();
      recording.timer = window.setTimeout(() => {
        if (recorder.state === "recording") recorder.stop();
      }, 120_000);
      toast.loading(tr("Recording. Press the microphone key again to stop.", "Запись голоса. Нажмите кнопку микрофона ещё раз для остановки."), { id: voiceToast });
    } catch (error) {
      if (this.current !== recording) return;
      this.cancel();
      const denied = error instanceof DOMException && error.name === "NotAllowedError";
      toast.error(denied ? tr("BB needs microphone access.", "BB нужен доступ к микрофону.") : tr("Could not open the microphone.", "Не удалось открыть микрофон."));
    }
  }

  cancel() {
    const recording = this.current;
    this.current = undefined;
    if (!recording) return;
    recording.abort.abort();
    if (recording.recorder?.state === "recording") recording.recorder.stop();
    this.release(recording);
    toast.dismiss(voiceToast);
  }

  private release(recording: Recording) {
    window.clearTimeout(recording.timer);
    recording.stream?.getTracks().forEach((track) => track.stop());
  }

  private async transcribe(recording: Recording, chunks: Blob[], sdk: PluginBrowserBbSdk) {
    this.release(recording);
    if (this.current !== recording) return;
    try {
      if (chunks.length === 0) {
        toast.dismiss(voiceToast);
        return;
      }
      const type = recording.recorder?.mimeType || chunks[0].type || "audio/webm";
      const suffix = type.startsWith("audio/mp4") ? "m4a" : type.includes("ogg") ? "ogg" : "webm";
      const file = new File(chunks, `creator-micro.${suffix}`, { type });
      toast.loading(tr("Transcribing…", "Расшифровываю запись…"), { id: voiceToast });
      const { text } = await sdk.system.transcribeVoice({ file, signal: recording.abort.signal });
      if (this.current !== recording) return;
      const transcript = text.trim();
      if (transcript) {
        recording.composer.insert([transcript], { at: "end", block: true });
        toast.success(tr("Transcript added to the draft.", "Расшифровка добавлена в черновик."), { id: voiceToast });
      } else {
        toast.info(tr("No speech recognized in the recording.", "В записи не удалось распознать речь."), { id: voiceToast });
      }
    } catch {
      if (this.current === recording) toast.error(tr("The BB voice service could not transcribe the recording.", "Голосовой сервис BB не расшифровал запись."), { id: voiceToast });
    } finally {
      if (this.current === recording) this.current = undefined;
    }
  }
}
