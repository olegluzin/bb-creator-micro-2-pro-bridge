import type { PluginBrowserBbSdk } from "@get-bb/plugin-sdk/app";

type Interaction = Awaited<ReturnType<PluginBrowserBbSdk["threads"]["interactions"]["list"]>>[number];
type Decision = "allow_once" | "deny";

export function pendingApproval(interactions: readonly Interaction[], decision: Decision) {
  const pending = interactions.filter(({ status }) => status === "pending" || status === "resolving");
  const interaction = pending.length === 1 ? pending[0] : undefined;
  if (interaction?.status !== "pending" || interaction.payload.kind !== "approval") return;
  if (!interaction.payload.availableDecisions.includes(decision)) return;
  return {
    interactionId: interaction.id,
    resolution: decision === "allow_once" ? { decision, grantedPermissions: null } : { decision },
  };
}
