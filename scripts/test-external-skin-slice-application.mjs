import assert from "node:assert/strict"
import { chromium, webkit } from "playwright"
import { createServer } from "vite"
import { strFromU8, strToU8, unzipSync, zipSync } from "fflate"
import { encodePng } from "../src/ssf/ssf-png.ts"
import { bdsFixture } from "../tests/helpers/baidu-fixture.mjs"
import { dismissStartupDisclaimer } from "../tests/helpers/open-editor-template.mjs"

function coloredAtlas(left, right) {
  const width = 20
  const height = 10
  const data = new Uint8Array(width * height * 4)
  for (let y = 0; y < height; y++) {
    for (let x = 0; x < width; x++) {
      data.set(x < width / 2 ? left : right, (y * width + x) * 4)
    }
  }
  return encodePng({ width, height, data })
}

function importedBdiFixture() {
  const source = unzipSync(bdsFixture())
  const files = {}
  for (const [path, bytes] of Object.entries(source)) {
    files[path === "Info.txt" ? "skin/Info.txt" : `skin/${path.replace(/^light\//, "")}`] = bytes
  }
  const styles = strFromU8(source["light/res/default.css"])
  files["skin/res/default.css"] = strToU8(`${styles}\n[STYLE2002]\nNM_IMG=123key,1\nHL_IMG=123key,2\n`)
  files["skin/res/pop_input_icons.png"] = coloredAtlas([255, 0, 0, 255], [0, 255, 0, 255])
  files["skin/res/pop_input_icons.til"] = strToU8([
    "[GLOBAL]", "TILE_NUM=7",
    "[IMG7]", "SOURCE_RECT=0,0,10,10",
    "[METADATA]", "INFO=external skin keeps nonsequential names",
    "[IMG2]", "SOURCE_RECT=10,0,10,10",
  ].join("\n"))
  files["skin/res/123key.png"] = coloredAtlas([0, 0, 255, 255], [255, 255, 0, 255])
  files["skin/res/123key.til"] = strToU8("[IMG1]\nSOURCE_RECT=0,0,10,10\n[IMG2]\nSOURCE_RECT=10,0,10,10\n")
  const neutral = coloredAtlas([128, 128, 128, 255], [160, 160, 160, 255])
  for (const name of ["btn.png", "bg.png", "list_cell.png"]) files[`skin/res/${name}`] = neutral
  return zipSync(files)
}

async function waitForCanvasColor(page, selector, color) {
  await page.waitForFunction(({ selector, color }) => {
    const canvas = document.querySelector(selector)
    if (!(canvas instanceof HTMLCanvasElement)) return false
    const pixels = canvas.getContext("2d").getImageData(0, 0, canvas.width, canvas.height).data
    for (let offset = 0; offset < pixels.length; offset += 4) {
      const [red, green, blue, alpha] = pixels.subarray(offset, offset + 4)
      if (alpha > 200 && color === "red" && red > 220 && green < 40 && blue < 40) return true
      if (alpha > 200 && color === "yellow" && red > 220 && green > 220 && blue < 40) return true
    }
    return false
  }, { selector, color })
}

async function styleValues(page) {
  return page.evaluate(async () => {
    const { appState } = await import("/src/app/state.ts")
    const { IniDocument } = await import("/src/ini.ts")
    const document = IniDocument.parse(appState.archive.getText("light/skin/res/default.css"))
    return {
      normal: document.get("STYLE2002", "NM_IMG"),
      highlighted: document.get("STYLE2002", "HL_IMG"),
      undo: appState.undoStack.length,
    }
  })
}

async function openPicker(page, property, path) {
  await page.evaluate(async ({ property, path }) => {
    const { appState } = await import("/src/app/state.ts")
    const { IniDocument } = await import("/src/ini.ts")
    const { openImageSlicePicker } = await import("/src/app/image-pickers.ts")
    const stylePath = "light/skin/res/default.css"
    openImageSlicePicker(path, {
      source: "BACK_STYLE",
      property,
      document: IniDocument.parse(appState.archive.getText(stylePath)),
      path: stylePath,
      sections: ["STYLE2002"],
    })
  }, { property, path })
  await page.locator("#picker-dialog[open]").waitFor()
}

async function applySlice(page, property, path, horizontalPosition, expectedIndex) {
  await openPicker(page, property, path)
  const picker = page.frameLocator("#picker-frame")
  const canvas = picker.locator("#picker-canvas:not([hidden])")
  await canvas.waitFor()
  await picker.locator("#picker-slice:not([disabled])").waitFor()
  const bounds = await canvas.boundingBox()
  assert.ok(bounds)
  await canvas.click({ position: { x: bounds.width * horizontalPosition, y: bounds.height / 2 } })
  assert.equal(await picker.locator("#picker-slice").inputValue(), String(expectedIndex), "canvas click selects the expected IMG section")
  await picker.locator("#picker-apply").click()
  await page.locator("#picker-dialog").waitFor({ state: "hidden" })
}

const skin = importedBdiFixture()
const server = await createServer({ logLevel: "error", server: { host: "127.0.0.1", port: 41938, strictPort: false, hmr: false } })
await server.listen()
try {
  for (const engine of [chromium, webkit]) {
    const browser = await engine.launch()
    try {
      const page = await browser.newPage({ viewport: { width: 1440, height: 1000 }, reducedMotion: "reduce" })
      const errors = []
      page.on("pageerror", error => errors.push(error.message))
      await page.goto(`http://127.0.0.1:${server.httpServer.address().port}/`)
      await dismissStartupDisclaimer(page)
      await page.locator("#browser-open").setInputFiles({ name: "external.bdi", mimeType: "application/octet-stream", buffer: Buffer.from(skin) })
      await page.waitForFunction(() => !document.querySelector("#open").disabled && (!document.querySelector("#file-operation-dialog").open || !document.querySelector("#file-operation-close").disabled))
      const operationClose = page.locator("#file-operation-dialog[open] #file-operation-close")
      if (await operationClose.isVisible()) await operationClose.click()
      await page.getByRole("button", { name: "编辑模式", exact: true }).click()
      await page.locator('[data-workspace-page="resources"]').click()
      await page.locator('[data-resource-style-type="image"]').click()
      await page.locator('#resource-gallery .ui-style-card[data-style-id="2002"]').click()
      await page.locator("#style-detail-previews:not([hidden])").waitFor()
      const before = await styleValues(page)
      assert.deepEqual({ normal: before.normal, highlighted: before.highlighted }, { normal: "123key,1", highlighted: "123key,2" })

      await applySlice(page, "NM_IMG", "light/skin/res/pop_input_icons.png", 0.25, 7)
      let values = await styleValues(page)
      assert.equal(values.normal, "pop_input_icons,1", "BDI writes the first IMG section as ordinal 1, not suffix 7")
      assert.equal(values.undo, before.undo + 1)
      await waitForCanvasColor(page, "#style-detail-normal", "red")

      await applySlice(page, "HL_IMG", "light/skin/res/pop_input_icons.png", 0.25, 7)
      values = await styleValues(page)
      assert.deepEqual({ normal: values.normal, highlighted: values.highlighted }, {
        normal: "pop_input_icons,1",
        highlighted: "pop_input_icons,1",
      })
      assert.equal(values.undo, before.undo + 2)
      await waitForCanvasColor(page, "#style-detail-normal", "red")
      await waitForCanvasColor(page, "#style-detail-highlighted", "red")

      await applySlice(page, "NM_IMG", "light/skin/res/123key.png", 0.75, 2)
      values = await styleValues(page)
      assert.equal(values.normal, "123key,2", "switching to a sequential atlas keeps its valid ordinal")
      assert.equal(values.highlighted, "pop_input_icons,1")
      assert.equal(values.undo, before.undo + 3)
      await waitForCanvasColor(page, "#style-detail-normal", "yellow")
      await waitForCanvasColor(page, "#style-detail-highlighted", "red")

      await page.keyboard.press("ControlOrMeta+z")
      await page.waitForFunction(async () => {
        const { appState } = await import("/src/app/state.ts")
        const { IniDocument } = await import("/src/ini.ts")
        return IniDocument.parse(appState.archive.getText("light/skin/res/default.css")).get("STYLE2002", "NM_IMG") === "pop_input_icons,1"
      })
      assert.deepEqual(errors, [])
      console.log(`${engine.name()}: external BDI shuffled slices update CSS, both previews, resource switching and undo`)
    } finally {
      await browser.close()
    }
  }
} finally {
  await server.close()
}
