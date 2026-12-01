export const hardwareActions = ["dial-left", "dial-right", "dial-click", "up", "left", "down", "right", "cancel"] as const;
export type HardwareAction = typeof hardwareActions[number];

export function isHardwareAction(value: unknown): value is HardwareAction {
  return hardwareActions.some((action) => action === value);
}
