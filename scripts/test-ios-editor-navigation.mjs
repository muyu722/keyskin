// Real editor + simulated Tauri transport. This does NOT execute UIKit or validate an IPA.
import assert from 'node:assert/strict'
import { chromium, devices } from 'playwright'
import { createServer } from 'vite'
import { dismissStartupDisclaimer } from '../tests/helpers/open-editor-template.mjs'
import { mobilePenFixture } from '../tests/helpers/mobile-pen-fixture.mjs'

const server = await createServer({ logLevel: 'error', server: { host: '127.0.0.1', port: 0, hmr: false } })
await server.listen()
const browser = await chromium.launch()
try {
  const page = await browser.newPage({ ...devices['iPhone 13'], reducedMotion: 'reduce' })
  const errors = []
  page.on('pageerror', error => errors.push(error.message))
  await page.addInitScript(() => {
    localStorage.setItem('onboarding-tour-v1', 'done')
    localStorage.setItem('source-directory-enabled', 'false')
    let callbackId = 0
    const callbacks = new Map()
    window.__TAURI_INTERNALS__ = {
      metadata: { currentWindow: { label: 'main' }, currentWebview: { label: 'main' } },
      transformCallback: callback => { callbacks.set(++callbackId, callback); return callbackId },
      unregisterCallback: id => callbacks.delete(id),
      invoke: async (command, args) => {
        if (command === 'sync_ios_chrome') {
          if (window.bridgeFailure) throw Error('test bridge unavailable')
          window.snapshot = args.snapshot
          if (args.events) window.chromeEvents = args.events
          return true
        }
        if (command === 'take_opened_files' || command === 'model_oauth_accounts') return []
        if (command === 'load_model_configuration') return { path: 'test.json', configurations: [] }
        if (command === 'plugin:window|scale_factor') return 1
        return null
      },
    }
    window.webkit = { messageHandlers: { keyskinDismissChrome: { postMessage() {} } } }
  })
  await page.goto(`http://127.0.0.1:${server.httpServer.address().port}/`)
  await dismissStartupDisclaimer(page)
  await page.locator('#browser-open').setInputFiles({ name: 'NativeEditor.bds', mimeType: 'application/octet-stream', buffer: Buffer.from(mobilePenFixture()) })
  await page.waitForFunction(() => !document.querySelector('#open').disabled && !document.querySelector('#save').disabled)
  const close = page.locator('#file-operation-dialog[open] #file-operation-close')
  if (await close.count()) await close.click()
  // DOM action is driven directly because the real native button is not drawn by this test.
  await page.locator('.mobile-preview-return').evaluate(el => el.click())
  await page.waitForFunction(() => window.snapshot?.editor && document.documentElement.hasAttribute('data-ios-native-editor'))
  const send = event => page.evaluate(event => window.chromeEvents.onmessage(event), event)
  await send({ kind: 'layout', id: 'editor', y: 103 })
  assert.equal(await page.locator('.titlebar').evaluate(el => el.getBoundingClientRect().height), 103)
  const exportEnabled = await page.evaluate(() => window.snapshot.editor.rows.find(row => row.item.title.includes('分享与导出'))?.item.enabled)
  assert.equal(exportEnabled, true, 'menu availability is updated without opening Web details')
  for (let i = 0; i < 3; i++) {
    await send({ kind: 'command', id: 'project' })
    await page.waitForFunction(() => window.snapshot.project?.rows.length > 0)
    assert.equal(await page.locator('#mobile-project-dialog').evaluate(el => el.matches(':modal')), false)
    assert.equal(await page.evaluate(() => window.snapshot.showTabs), true)
    await send({ kind: 'project', id: 'close', dismissed: true })
    await page.waitForFunction(() => !window.snapshot.project)
    assert.equal(await page.locator('#mobile-project-dialog').evaluate(el => el.open), false)
    assert.equal(await page.locator('.sidebar').evaluate(el => el.closest('dialog') === null), true)
  }
  await send({ kind: 'command', id: 'project' })
  await page.waitForFunction(() => window.snapshot.project?.rows.length > 0)
  await send({ kind: 'segment', id: '1' })
  await page.waitForFunction(() => window.snapshot.project?.segment === 1)
  await send({ kind: 'project', id: 'source-file-search-toggle' })
  await page.waitForFunction(() => window.snapshot.project?.search !== undefined)
  await send({ kind: 'search', id: 'py_26' })
  await page.waitForFunction(() => window.snapshot.project?.search === 'py_26')
  await send({ kind: 'project', id: 'close', dismissed: true })
  await page.waitForFunction(() => !window.snapshot.project)
  const menuId = await page.evaluate(() => window.snapshot.editor.rows.find(row => row.item.title.includes('分享与导出')).item.id)
  await send({ kind: 'more', id: menuId })
  await page.waitForFunction(() => document.querySelector('#share-dialog').open && window.snapshot.otherModal)
  assert.equal(await page.locator('#mobile-app-more').evaluate(el => el.open), false)
  await page.locator('#share-dialog').evaluate(el => el.close())
  await page.waitForFunction(() => !window.snapshot.otherModal)
  await send({ kind: 'command', id: 'project' })
  await page.waitForFunction(() => window.snapshot.project)
  await page.evaluate(() => { window.bridgeFailure = true; window.dispatchEvent(new Event('resize')) })
  // Trigger an actual state change rather than relying on an unchanged snapshot being sent again.
  await send({ kind: 'segment', id: '0' })
  await page.waitForFunction(() => !document.documentElement.hasAttribute('data-ios-native-chrome'))
  assert.equal(await page.locator('#mobile-project-dialog').evaluate(el => el.matches(':modal')), true)
  assert.equal(await page.locator('.sidebar').evaluate(el => el.closest('dialog')?.id), 'mobile-project-dialog')
  await page.evaluate(() => { window.bridgeFailure = false; window.dispatchEvent(new Event('resize')) })
  await page.waitForFunction(() => document.documentElement.hasAttribute('data-ios-native-chrome'))
  assert.equal(await page.locator('#mobile-project-dialog').evaluate(el => el.matches(':modal')), false)
  await send({ kind: 'project', id: 'missing-old-row', dismissed: true })
  await page.waitForFunction(() => !document.querySelector('#mobile-project-dialog').open)
  assert.deepEqual(errors, [])
  console.log('Real editor with simulated iOS transport: semantic menu, safe-area reservation, project/search lifecycle, sharing and bridge recovery passed (UIKit not executed)')
} finally {
  await browser.close()
  await server.close()
}
