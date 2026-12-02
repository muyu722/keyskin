// Exercise WebView ownership and event routing with a controllable UIKit acknowledgement.
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import { chromium, devices, webkit } from "playwright"
import ts from "typescript"

const src = name => readFileSync(new URL(`../src/${name}`, import.meta.url), "utf8")
const compile = name => ts.transpileModule(src(name), {
  compilerOptions: { target: ts.ScriptTarget.ES2022, module: ts.ModuleKind.ESNext },
}).outputText
const modules = new Map([
  ["/app/ios-chrome", compile("app/ios-chrome.ts").replace('"@tauri-apps/api/core"', '"/core"')],
  ["/app/ios-chrome-geometry", compile("app/ios-chrome-geometry.ts")],
  ["/core", `export class Channel { constructor(handler) { this.onmessage = handler; window.channel = this } }
    export async function invoke(_, {snapshot}) {
      window.calls++; window.last = snapshot;
      if (window.block) await new Promise(resolve => window.release = resolve);
      if (window.fail) throw Error("bridge unavailable");
      return window.supported;
    }`],
  ["/icons", 'export const createIcon = () => document.createElementNS("http://www.w3.org/2000/svg", "svg")'],
  ["/app/canvas-interaction", 'export const isTauri = () => true; export const mobilePortraitQuery = matchMedia("(max-width: 760px)")'],
  ["/app/mobile-menu", "export function syncMobileMenu() {}"],
])
const html = `<!doctype html><html data-mobile-mode="edit" data-mobile-page="edit"><meta charset="UTF-8"><meta name="viewport" content="width=device-width,initial-scale=1">
  <style>${["tokens.css", "components.css", "style.css", "inspector.css"].map(src).join("\n")}
  #scrollbox {width:110px;height:66px;overflow:auto} #scrollbox button {width:86px;height:40px}
  #zoom {display:flex;left:140px;right:auto;top:140px;bottom:auto;height:40px}
  #zoom button {width:72px;height:36px} #settings-workspace[hidden]{display:none}
  header.titlebar { height:48px;min-height:48px }
  #inspector button, #skin-state-control, #device-control, #appearance, #orientation, #guides, #mobile-undo, #mobile-redo, #more {width:44px;height:44px}
  #device-control {width:112px} #device-control select {width:100%;height:100%}
  #mobile-undo {pointer-events:auto}
  #skin-state-control select {width:100%;height:100%} #mobile-project-toggle {display:block;width:44px;height:44px}
  section.preview-toolbar {display:flex;height:44px}
  </style>
  <nav id="mobile-navigation" class="ui-mobile-navigation"><button data-mobile-page="home" aria-current="page">Home</button>
    <button data-mobile-page="edit">Edit</button><button data-mobile-page="resources" disabled>Resources</button>
    <button data-mobile-page="ai" hidden>AI</button><button data-settings-entry="settings">Settings</button></nav>
  <nav id="workspace-navigation"></nav><section id="settings-workspace" hidden></section>
  <dialog id="mobile-project-dialog" class="ui-mobile-sidebar"><button id="mobile-files-close">Close project</button><div id="files"><button id="project-row" data-nav-mode="overview"><span class="nav-label">Keyboard</span></button></div></dialog>
  <header class="titlebar"><strong id="document-name">Test skin</strong><span id="dirty" hidden>Unsaved</span><button id="mobile-project-toggle" data-ios-glass-group="project">Project</button>
    <button id="mobile-undo" data-ios-glass-group="history" disabled>Undo</button>
    <button id="mobile-redo" data-ios-glass-group="history">Redo</button>
    <details id="mobile-app-more" class="mobile-app-more toolbar-more"><summary id="more" data-ios-glass-group="history">More</summary>
      <div class="ui-menu" style="position:fixed;top:60px;left:20px;width:225px">
        <div class="ui-pane-header"><h2>More</h2><button class="ui-icon-button">Close</button></div>
        <div class="ui-menu-group-label">Tools</div>
        <button id="menu-action"><span aria-hidden="true"><svg width="14" data-pen-icon="layers"></svg></span><span>Canvas</span><small>On</small><span aria-hidden="true"><svg data-pen-icon="chevron-right"></svg></span></button>
        <div class="ui-menu-group-label">Other</div>
        <button id="menu-disabled" disabled><span>Disabled</span></button>
        <button hidden>Hidden action</button>
      </div>
    </details></header>
  <section class="preview-toolbar">
    <button id="guides" data-ios-glass-group="guides">Guides</button>
    <label id="skin-state-control" data-ios-glass-group="guides"><select aria-label="Skin state"><option>Default</option><option>S1</option></select></label>
    <label id="device-control" data-ios-glass-group="preview"><select aria-label="Device"><option>Phone · 1</option><option>Tablet · 2</option></select></label>
    <button id="appearance" data-ios-glass-group="preview">Mode</button>
    <button id="orientation" data-ios-glass-group="preview">Orientation</button>
  </section>
  <section id="inspector"><button data-ios-glass-group="inspector">Source</button><button data-ios-glass-group="inspector">Close</button></section>
  <div id="scrollbox"><div style="height:45px"></div><nav id="mobile-inspector-groups">
    <button id="rail" aria-pressed="false">布局</button></nav><button id="delete">Delete</button>
    <button id="scroll-action" data-ios-glass-group="scroll-test">Scroll</button><div style="height:100px"></div></div>
  <div id="zoom" class="glass-module preview-zoom-control"><button id="fit" tabindex="3" aria-hidden="false">Fit</button></div>
  <dialog id="picker"><button id="cancel">Cancel</button><iframe style="width:110px;height:64px" srcdoc="<button style='width:90px;height:38px' id='apply'>Apply</button>"></iframe></dialog>
  <script type="module">import {wireIOSChrome} from "/app/ios-chrome"; wireIOSChrome()</script>`

const engine = process.env.PLAYWRIGHT_BROWSER === "webkit" ? webkit : chromium
const browser = await engine.launch()
try {
  const page = await browser.newPage(devices["iPhone 13"])
  await page.route("https://bridge.test/**", route => {
    const path = new URL(route.request().url()).pathname
    return route.fulfill({ contentType: path === "/" ? "text/html" : "text/javascript", body: path === "/" ? html : modules.get(path) ?? "" })
  })
  await page.addInitScript(() => {
    Object.assign(window, { calls: 0, supported: !location.search.includes("old"), block: true, taps: 0 })
    window.webkit = { messageHandlers: { keyskinDismissChrome: { postMessage() { window.dismissed = true } } } }
    document.addEventListener("click", e => {
      if (e.target.id === "fit") window.taps++
      if (e.target.id === "mobile-project-toggle") {
        document.documentElement.setAttribute("data-ios-native-project", "")
        document.querySelector("#mobile-project-dialog").show()
      }
      if (e.target.id === "mobile-undo") window.undoCount = (window.undoCount ?? 0) + 1
      if (e.target.id === "project-row") window.rowClicked = true
      if (e.target.id === "menu-action") window.menuClicked = true
      if (e.target.id === "menu-disabled") window.disabledClicked = true
      if (e.target.id === "mobile-files-close") document.querySelector("#mobile-project-dialog").close()
      if (e.target.id === "rail") e.target.setAttribute("aria-pressed", "true")
      if (e.target.matches('#mobile-navigation > button')) {
        const settings = e.target.dataset.settingsEntry === 'settings'
        document.querySelector('#settings-workspace').hidden = !settings
        if (!settings) document.documentElement.dataset.mobilePage = e.target.dataset.mobilePage
        document.querySelector('#mobile-navigation [aria-current="page"]')?.removeAttribute('aria-current')
        e.target.setAttribute('aria-current', 'page')
      }
    })
  })
  await page.goto("https://bridge.test/")
  await page.waitForFunction(() => window.release)
  const fit = page.locator("#fit")
  const rect = await fit.boundingBox()
  assert.equal(await fit.getAttribute("data-ios-native-action"), null)
  await page.evaluate(() => { window.block = false; window.release() })
  await page.waitForSelector("#fit[data-ios-native-action]", { state: "attached" })
  assert.deepEqual(await fit.boundingBox(), rect)
  assert.equal(await fit.evaluate(el => getComputedStyle(el).opacity), "0")
  assert.deepEqual(await page.locator("#zoom").evaluate(el => {
    const css = getComputedStyle(el)
    return [css.backgroundColor, css.boxShadow, css.backdropFilter, css.borderTopColor]
  }), ["rgba(0, 0, 0, 0)", "none", "none", "rgba(0, 0, 0, 0)"])
  await fit.click()
  assert.equal(await page.evaluate(() => window.taps), 0)
  const event = value => page.evaluate(value => window.channel.onmessage(value), value)
  await event({ kind: "action", id: "fit", x: rect.x + 10, y: rect.y + 10 })
  assert.equal(await page.evaluate(() => window.taps), 1)
  await event({ kind: "action", id: "fit", x: rect.x - 10, y: rect.y - 10 })
  assert.equal(await page.evaluate(() => window.taps), 1)
  const actions = () => page.evaluate(() => window.last.actions)
  await page.waitForSelector("#device-control[data-ios-native-decoration]", { state: "attached" })
  assert.equal((await actions()).filter(a => ["history", "project"].includes(a.group)).length, 0)
  assert.equal(await page.evaluate(() => window.last.editor.undo.enabled), false)
  assert.equal(await page.evaluate(() => window.last.editor.title), "Test skin")
  assert.equal(await page.locator("header.titlebar").getAttribute("aria-hidden"), "true")
  await event({ kind: "command", id: "undo" })
  assert.equal(await page.evaluate(() => window.undoCount), undefined)
  await page.locator("#mobile-undo").evaluate(el => { el.disabled = false })
  await page.waitForFunction(() => window.last.editor.undo.enabled)
  await event({ kind: "command", id: "undo" })
  assert.equal(await page.evaluate(() => window.undoCount), 1)
  await page.locator("#mobile-undo").evaluate(el => { el.dataset.state = "busy" })
  await event({ kind: "command", id: "undo" })
  assert.equal(await page.evaluate(() => window.undoCount), 1)
  await page.locator("#mobile-undo").evaluate(el => { delete el.dataset.state })
  await page.locator("#dirty").evaluate(el => { el.hidden = false })
  await page.waitForFunction(() => window.last.editor.dirty)
  await event({ kind: "layout", id: "editor", y: 103 })
  assert.equal(await page.evaluate(() => document.documentElement.style.getPropertyValue("--ios-navigation-height")), "103px")
  await event({ kind: "layout", id: "editor", y: -1 })
  assert.equal(await page.evaluate(() => document.documentElement.style.getPropertyValue("--ios-navigation-height")), "103px")
  assert.deepEqual((await actions()).filter(a => a.group === "preview").map(a => a.item.id), ["device-control", "appearance", "orientation"])
  assert.deepEqual((await actions()).filter(a => a.group === "guides").map(a => a.item.id), ["guides", "skin-state-control"])
  const device = page.locator("#device-control")
  assert.equal((await actions()).find(a => a.webInput && a.item.id === "device-control").item.title, "Phone")
  assert.equal(await device.getAttribute("aria-hidden"), null)
  assert.equal(await device.getAttribute("data-ios-native-action"), null)
  assert.ok(await device.evaluate(el => {
    const bounds = el.getBoundingClientRect()
    return document.elementFromPoint(bounds.x + bounds.width / 2, bounds.y + bounds.height / 2) === el.querySelector("select")
  }))
  await device.locator("select").selectOption({ label: "Tablet · 2" })
  await page.locator("#skin-state-control select").selectOption({label: "S1"})
  await page.waitForFunction(() => window.last.actions.find(a => a.item.id === "device-control")?.item.title === "Tablet"
    && window.last.actions.find(a => a.item.id === "skin-state-control")?.item.title === "S1")
  for (const theme of ["dark", "light"]) {
    await page.evaluate(theme => { document.documentElement.dataset.appTheme = theme }, theme)
    await page.waitForFunction(theme => window.last.dark === (theme === "dark"), theme)
    for (const selector of [".titlebar", ".preview-toolbar"]) {
      assert.deepEqual(await page.locator(selector).evaluate(el => {
        const css = getComputedStyle(el)
        return [css.backgroundColor, css.boxShadow, getComputedStyle(el, "::after").content]
      }), ["rgba(0, 0, 0, 0)", "none", "none"])
    }
  }
  assert.equal((await actions()).filter(a => a.group === "inspector").length, 2)
  await page.evaluate(() => document.documentElement.setAttribute("data-mobile-dock-dragging", ""))
  await page.waitForFunction(() => !document.querySelector("#inspector [data-ios-native-action]"))
  await page.evaluate(() => document.documentElement.removeAttribute("data-mobile-dock-dragging"))
  await page.waitForSelector("#inspector [data-ios-native-action]", { state: "attached" })
  await page.locator("#scrollbox").evaluate(el => { el.scrollTop = 35 })
  await page.locator("#rail").click()
  assert.equal(await page.locator("#rail").getAttribute("aria-pressed"), "true")
  assert.ok((await actions()).every(a => !["rail", "delete", "scroll-action"].includes(a.item.id)))
  await event({ kind: "tab", id: "edit" })
  await page.waitForFunction(() => window.last.tabs.find(t => t.id === "edit")?.selected)
  assert.equal(await page.evaluate(() => window.last.tabs.find(t => t.id === "resources").enabled), false)
  assert.equal(await page.evaluate(() => window.last.tabs.some(t => t.id === "ai")), false)
  await event({ kind: "tab", id: "resources" })
  assert.equal(await page.evaluate(() => document.documentElement.dataset.mobilePage), "edit", "disabled tabs cannot change the active route")
  await page.locator('[data-mobile-page="resources"]').evaluate(button => { button.disabled = false })
  await page.waitForFunction(() => window.last.tabs.find(tab => tab.id === "resources")?.enabled)
  for (const id of ["home", "resources", "settings", "edit"]) {
    await event({ kind: "tab", id })
    await page.waitForFunction(id => window.last.tabs.filter(tab => tab.selected).length === 1
      && window.last.tabs.find(tab => tab.id === id)?.selected, id)
  }
  await page.locator('[data-mobile-page="ai"]').evaluate(button => { button.hidden = false })
  await page.waitForFunction(() => window.last.tabs.length === 5)
  await event({ kind: "tab", id: "settings" })
  await page.waitForFunction(() => window.last.tabs.find(tab => tab.id === "settings")?.selected)
  await page.locator('[data-mobile-page="ai"]').evaluate(button => { button.hidden = true })
  await page.waitForFunction(() => window.last.tabs.length === 4 && window.last.tabs.at(-1).selected)
  await event({ kind: "tab", id: "edit" })
  await page.waitForFunction(() => window.last.editor && window.last.tabs.find(tab => tab.id === "edit")?.selected)
  const menu = await page.evaluate(() => window.last.editor.rows)
  assert.deepEqual(menu.map(row => row.item.title), ["Tools", "Canvas", "Other", "Disabled"])
  assert.equal(menu[1].detail, "On")
  assert.ok(menu.every(row => !("box" in row) && !("height" in row)))
  assert.equal(await page.locator("#mobile-app-more").evaluate(el => el.open), false)
  await event({ kind: "more", id: "menu-disabled" })
  assert.equal(await page.evaluate(() => window.disabledClicked), undefined)
  await event({ kind: "more", id: "menu-action" })
  assert.equal(await page.evaluate(() => window.menuClicked), true)
  assert.equal(await page.locator("#mobile-app-more").evaluate(el => el.open), false)
  await event({ kind: "command", id: "project" })
  await page.waitForFunction(() => window.last.project?.rows.length === 1)
  assert.equal(await page.locator("#mobile-project-dialog").evaluate(el => el.matches(":modal")), false)
  assert.equal(await page.evaluate(() => window.last.showTabs), true)
  assert.equal(await page.evaluate(() => window.last.otherModal), false)
  await page.evaluate(() => { document.documentElement.dataset.keyboardOpen = "true" })
  await page.waitForTimeout(50)
  assert.equal(await page.evaluate(() => window.last.showTabs), true, "project search must not hide the background tab bar")
  await page.evaluate(() => { delete document.documentElement.dataset.keyboardOpen })
  assert.equal(await fit.getAttribute("data-ios-native-action"), "")
  await event({ kind: "command", id: "undo" })
  assert.equal(await page.evaluate(() => window.undoCount), 1)
  await event({ kind: "project", id: "close" })
  await page.waitForFunction(() => !window.last.project)
  assert.equal(await page.evaluate(() => window.last.showTabs), true)
  await event({ kind: "command", id: "project" })
  await page.waitForFunction(() => window.last.project?.rows.length === 1)
  await event({ kind: "project", id: "project-row" })
  await page.waitForFunction(() => window.rowClicked && !window.last.project)
  await page.locator("#picker").evaluate(dialog => dialog.showModal())
  await page.waitForFunction(() => !window.last.showTabs && !document.querySelector("#fit[data-ios-native-action]"))
  assert.equal(await fit.getAttribute("data-ios-native-action"), null)
  const apply = page.frameLocator("iframe").locator("#apply")
  await apply.evaluate(el => el.addEventListener("click", () => el.dataset.applied = "true"))
  assert.equal(await apply.getAttribute("data-ios-native-action"), null)
  await apply.click()
  assert.equal(await apply.getAttribute("data-applied"), "true")
  await page.locator("#picker").evaluate(dialog => dialog.close())
  await page.waitForSelector("#fit[data-ios-native-action]", { state: "attached" })
  await page.evaluate(() => { window.fail = true; document.querySelector("#fit").title = "Changed"; document.querySelector("#fit").textContent = "Refit" })
  await page.waitForFunction(() => window.dismissed && !document.querySelector("[data-ios-native-chrome]"))
  assert.equal(await fit.getAttribute("aria-hidden"), "false")
  assert.equal(await fit.getAttribute("tabindex"), "3")
  assert.notEqual(await page.locator("#zoom").evaluate(el => getComputedStyle(el).boxShadow), "none")
  await fit.click()
  assert.equal(await page.evaluate(() => window.taps), 2)
  await page.evaluate(() => { window.fail = false; window.dispatchEvent(new Event("resize")) })
  await page.waitForSelector("#fit[data-ios-native-action]", { state: "attached" })
  await page.setViewportSize({ width: 412, height: 860 })
  await page.waitForFunction(() => Math.round(window.last.width) === 412)
  await page.evaluate(() => {
    window.dismissed = false; window.block = true
    document.querySelector("#fit").setAttribute("aria-pressed", "true")
  })
  await page.waitForFunction(() => window.dismissed)
  assert.equal(await fit.getAttribute("data-ios-native-action"), null)
  await page.evaluate(() => { window.block = false; window.release(); window.dispatchEvent(new Event("resize")) })
  await page.waitForSelector("#fit[data-ios-native-action]", { state: "attached" })
  await event({ kind: "action", id: "fit", x: rect.x + 10, y: rect.y + 10 })
  assert.equal(await page.evaluate(() => window.taps), 3)
  const extraUpdates = await page.evaluate(async () => {
    const settle = () => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)))
    await settle()
    const calls = window.calls
    for (let i = 0; i < 12; i++) document.dispatchEvent(new Event("scroll"))
    await settle()
    return window.calls - calls
  })
  assert.equal(extraUpdates, 0)
  await page.goto("https://bridge.test/?old")
  await page.waitForFunction(() => window.release)
  await page.evaluate(() => { window.block = false; window.release() })
  await page.waitForFunction(() => window.dismissed)
  assert.equal(await fit.getAttribute("data-ios-native-action"), null)
  await fit.click()
  assert.equal(await page.evaluate(() => window.taps), 1)
  console.log("Simulated iOS chrome bridge (not UIKit validation): shared ownership, real select, transparent toolbars, scroll and drag fallback, picker, tabs and recovery passed")
} finally {
  await browser.close()
}
