// Browser transport simulation: verifies real settings event wiring, not Apple provider authorization.
import assert from 'node:assert/strict'
import { chromium, webkit, devices } from 'playwright'
import { createServer } from 'vite'
import { dismissStartupDisclaimer } from '../tests/helpers/open-editor-template.mjs'

const server = await createServer({ logLevel: 'error', server: { host: '127.0.0.1', port: 41939, strictPort: false, hmr: false } })
await server.listen()
try {
  for (const engine of [chromium, webkit]) {
    const browser = await engine.launch()
    try {
      const page = await browser.newPage({ ...devices['iPhone 13'], reducedMotion: 'reduce' })
      const errors = []
      page.on('pageerror', error => errors.push(error.message))
      await page.goto(`http://127.0.0.1:${server.httpServer.address().port}/`)
      await dismissStartupDisclaimer(page)
      await page.evaluate(async () => {
        const { mockIPC } = await import('/node_modules/@tauri-apps/api/mocks.js')
        window.fileCalls = []
        window.folderResult = '/provider/KeySkin'
        window.deferFolder = true
        window.restoredFolder = '/provider/Restored'
        mockIPC((command, args) => {
          window.fileCalls.push({ command, args })
          if (command === 'pick_ios_source_directory') {
            if (window.folderError) throw new Error(window.folderError)
            if (window.deferFolder) return new Promise(resolve => { window.completeFolder = () => resolve(window.folderResult) })
            return window.folderResult
          }
          if (command === 'restore_ios_source_directory') return window.restoredFolder
          if (command === 'prepare_source_directory') return args.path
          if (command === 'export_ios_file') return window.cancelExport ? '' : '/provider/导出.bdi'
          if (command === 'suspend_ios_source_directory' || command === 'clear_ios_source_directory') return null
        })
        const { initializeSourceDirectory } = await import('/src/app/source-workspace.ts')
        document.querySelector('#settings-storage-section').hidden = false
        await initializeSourceDirectory()
      })
      await page.locator('#mobile-navigation [data-settings-entry="settings"]').click()
      await page.locator('#settings-workspace:not([hidden])').waitFor()
      // The host was upgraded to a mock native transport after startup; use the existing route
      // because browser-only startup omits the mobile Files link.
      await page.locator('#settings-tab-files').evaluate(button => button.click())
      const toggle = page.locator('#source-directory-enabled')
      const folder = page.locator('#choose-source-directory')
      const path = page.locator('#source-directory')
      assert.equal(await toggle.isChecked(), false)
      assert.equal(await folder.isDisabled(), true)
      await toggle.check()
      let question = page.locator('dialog[open][aria-label="选择皮肤源码文件夹"]')
      await question.getByRole('button', { name: '选择文件夹', exact: true }).click()
      await page.waitForFunction(() => window.completeFolder)
      assert.equal(await folder.getAttribute('aria-busy'), 'true')
      assert.equal(await toggle.isDisabled(), true)
      assert.match(await page.locator('#source-directory-status').textContent(), /系统“文件”窗口/)
      await page.evaluate(() => { window.deferFolder = false; window.completeFolder() })
      await page.waitForFunction(() => document.querySelector('#source-directory').value === 'KeySkin')
      assert.equal(await path.getAttribute('readonly'), '')
      assert.equal(await folder.isEnabled(), true)
      assert.equal(await page.evaluate(() => localStorage.getItem('source-directory')), '/provider/KeySkin')
      assert.match(await page.locator('#source-directory-status').textContent(), /“文件”App/)

      const original = await path.inputValue()
      await folder.click()
      question = page.locator('dialog[open][aria-label="选择皮肤源码文件夹"]')
      await question.getByRole('button', { name: '取消', exact: true }).click()
      assert.equal(await path.inputValue(), original)

      await page.evaluate(() => { window.folderError = 'provider unavailable' })
      await folder.click()
      await page.locator('dialog[open][aria-label="选择皮肤源码文件夹"]').getByRole('button', { name: '选择文件夹', exact: true }).click()
      await page.waitForFunction(() => document.querySelector('#event-log')?.textContent.includes('provider unavailable'))
      assert.equal(await path.inputValue(), original)
      const failure = page.locator('dialog[open][aria-label="选择源码文件夹失败"]')
      await failure.getByRole('button', { name: '关闭', exact: true }).first().click()
      await failure.waitFor({ state: 'hidden' })
      await page.evaluate(() => { window.folderError = '' })

      await page.locator('#reset-source-directory').click()
      await page.waitForFunction(() => !document.querySelector('#source-directory-enabled').checked)
      assert.equal(await path.inputValue(), '')
      assert.equal(await page.evaluate(() => localStorage.getItem('source-directory')), null)

      await page.evaluate(async () => {
        localStorage.setItem('source-directory', '/stale/Previous')
        localStorage.setItem('source-directory-enabled', 'true')
        const { initializeSourceDirectory } = await import('/src/app/source-workspace.ts')
        await initializeSourceDirectory()
      })
      assert.equal(await path.inputValue(), 'Restored')
      await page.evaluate(async () => {
        window.restoredFolder = ''
        await (await import('/src/app/source-workspace.ts')).initializeSourceDirectory()
      })
      assert.equal(await toggle.isChecked(), false)
      assert.equal(await page.evaluate(() => localStorage.getItem('source-directory-enabled')), null)
      assert.match(await page.locator('#source-directory-status').textContent(), /授权已失效/)

      const exported = await page.evaluate(async () => {
        const { writeToChosenFile } = await import('/src/app/archive-io.ts')
        const path = await writeToChosenFile('测试.bdi', new Uint8Array([80, 75, 3, 4]))
        window.cancelExport = true
        const cancelled = await writeToChosenFile('测试.bdi', new Uint8Array([80, 75, 3, 4]))
        return { path, cancelled, calls: window.fileCalls }
      })
      assert.equal(exported.path, '/provider/导出.bdi')
      assert.equal(exported.cancelled, undefined)
      const saveCalls = exported.calls.filter(call => call.command === 'export_ios_file')
      assert.equal(saveCalls.length, 2)
      assert.equal(saveCalls[0].args.data, 'UEsDBA==')
      assert.ok(!exported.calls.some(call => call.command === 'plugin:dialog|save' || call.command === 'write_binary_file'))
      assert.deepEqual(errors, [])
      console.log(`${engine.name()}: simulated iOS Files settings, folder button, cancel/error, bookmark restore, revoke and completed-file export passed (not UIKit validation)`)
    } finally { await browser.close() }
  }
} finally { await server.close() }
