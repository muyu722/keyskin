import { appState } from "./state"
import { deviceShell, mobileMoreActions, mobileModeLabel, mobileSkinThemeLabel, mode, theme } from "./dom"

/** Shared by the Web menu and UIKit's semantic menu snapshot; safe to call without opening either. */
export function syncMobileMenu(): void {
  for (const button of mobileMoreActions) {
    const target = document.getElementById(button.dataset.mobileAction!)
    let disabled = !appState.archive || target instanceof HTMLButtonElement && target.disabled
    if (button.dataset.mobileAction === "canvas-gestures") {
      const checked = String(!appState.previewPanLocked)
      if (button.getAttribute("aria-checked") !== checked) button.setAttribute("aria-checked", checked)
      const detail = button.querySelector("small")!
      const text = appState.previewPanLocked ? "关闭" : "开启"
      if (detail.textContent !== text) detail.textContent = text
      disabled ||= deviceShell.hidden || Boolean(appState.layoutOverview)
    }
    if (button.dataset.mobileAction === "preview-zoom-fit") disabled ||= deviceShell.hidden
    if (button.dataset.mobileAction === "toggle-guides") {
      const pressed = String(appState.guidesVisible)
      if (button.getAttribute("aria-pressed") !== pressed) button.setAttribute("aria-pressed", pressed)
      button.querySelector<HTMLInputElement>("input")!.checked = appState.guidesVisible
    }
    if (button.disabled !== disabled) button.disabled = disabled
  }
  const modeLabel = mode.value === "edit" ? "编辑模式" : "交互预览"
  const themeLabel = theme.value === "dark" ? "深色" : "浅色"
  if (mobileModeLabel.textContent !== modeLabel) mobileModeLabel.textContent = modeLabel
  if (mobileSkinThemeLabel.textContent !== themeLabel) mobileSkinThemeLabel.textContent = themeLabel
}
