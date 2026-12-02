import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'
import { declarations, run } from './helpers/app-source.mjs'

function platformContext({ tauri, userAgent, platform = '', maxTouchPoints = 0, sourceEnabled } = {}) {
  const storage = new Map(sourceEnabled === undefined ? [] : [['source-directory-enabled', sourceEnabled]])
  return run(declarations('isTauri', 'isIOSDevice', 'isIOSTauri', 'isIOSWeb', 'isIOS', 'sourceDirectoryEnabledBySettings'), {
    window: tauri ? { __TAURI_INTERNALS__: {} } : {},
    navigator: { userAgent, platform, maxTouchPoints },
    localStorage: {
      getItem: key => storage.get(key) ?? null,
    },
    isAndroidTauri: () => false,
  })
}

test('native iPhone and iPad clients are detected separately from Safari', () => {
  const native = platformContext({ tauri: true, userAgent: 'KeySkin iPhone' })
  assert.equal(native.isIOSTauri(), true)
  assert.equal(native.isIOSWeb(), false)
  assert.equal(native.isIOS(), true)

  const safari = platformContext({ tauri: false, userAgent: 'Mobile Safari', platform: 'MacIntel', maxTouchPoints: 5 })
  assert.equal(safari.isIOSTauri(), false)
  assert.equal(safari.isIOSWeb(), true)
  assert.equal(safari.isIOS(), true)
})

test('iOS source extraction starts disabled until a Files folder is authorized', () => {
  assert.equal(platformContext({ tauri: true, userAgent: 'KeySkin iPhone' }).sourceDirectoryEnabledBySettings(), false)
  assert.equal(platformContext({ tauri: true, userAgent: 'KeySkin iPhone', sourceEnabled: 'true' }).sourceDirectoryEnabledBySettings(), true)
  assert.equal(platformContext({ tauri: false, userAgent: 'Desktop' }).sourceDirectoryEnabledBySettings(), true)
})

function iosPickerControls() {
  const attributes = new Map()
  return {
    sourceDirectoryEnabled: { disabled: false, checked: true },
    resetSourceDirectory: { disabled: false },
    chooseSourceDirectory: {
      disabled: false,
      getAttribute: key => attributes.get(key) ?? null,
      setAttribute: (key, value) => attributes.set(key, value),
      removeAttribute: key => attributes.delete(key),
    },
    sourceDirectoryStatus: { textContent: '“文件”App 中的文件夹' },
    clientLog: { info() {} },
  }
}

test('iOS source folder choice confirms intent, invokes UIKit and applies the authorized path', async () => {
  const calls = []
  const context = run(declarations('chooseIOSSourceDirectory'), {
    ...iosPickerControls(),
    ask: async () => 'choose',
    flushSourceAutosave: async () => calls.push('flush'),
    invoke: async command => { calls.push(command); return '/private/provider/KeySkin' },
    applySourceDirectory: async path => { calls.push(path); return true },
    showError: () => assert.fail('successful choice must not show an error'),
  })
  assert.equal(await context.chooseIOSSourceDirectory(), true)
  assert.deepEqual(calls, ['flush', 'pick_ios_source_directory', '/private/provider/KeySkin'])
})

test('iOS source folder cancellation and picker errors remain recoverable', async () => {
  const cancelled = run(declarations('chooseIOSSourceDirectory'), {
    ...iosPickerControls(),
    ask: async () => 'cancel',
    invoke: () => assert.fail('cancel must not open the picker'),
    applySourceDirectory: () => assert.fail('cancel must not change the directory'),
    showError: () => assert.fail('cancel is not an error'),
  })
  assert.equal(await cancelled.chooseIOSSourceDirectory(), false)

  const errors = []
  const failed = run(declarations('chooseIOSSourceDirectory'), {
    ...iosPickerControls(),
    ask: async () => 'choose',
    flushSourceAutosave: async () => {},
    invoke: async () => { throw new Error('provider unavailable') },
    applySourceDirectory: () => assert.fail('failed picker must not change the directory'),
    showError: (error, title) => errors.push([error.message, title]),
  })
  assert.equal(await failed.chooseIOSSourceDirectory(), false)
  assert.deepEqual(errors, [['provider unavailable', '选择源码文件夹']])
})

test('iOS folder selection exposes pending and validation stages and rejects duplicate requests', async () => {
  let selected
  let validated
  const controls = iosPickerControls()
  const context = run(declarations('chooseIOSSourceDirectory'), {
    ...controls,
    ask: async () => 'choose',
    flushSourceAutosave: async () => {},
    invoke: () => new Promise(resolve => { selected = resolve }),
    applySourceDirectory: () => new Promise(resolve => { validated = resolve }),
    showError: () => assert.fail('selection should succeed'),
  })
  const operation = context.chooseIOSSourceDirectory()
  await new Promise(setImmediate)
  assert.equal(controls.chooseSourceDirectory.getAttribute('aria-busy'), 'true')
  assert.equal(controls.sourceDirectoryStatus.textContent, '请在系统“文件”窗口中选择文件夹')
  assert.equal(await context.chooseIOSSourceDirectory(), false)
  selected('/provider/KeySkin')
  await new Promise(setImmediate)
  assert.equal(controls.sourceDirectoryStatus.textContent, '正在验证文件夹访问…')
  validated(true)
  assert.equal(await operation, true)
  assert.equal(controls.chooseSourceDirectory.getAttribute('aria-busy'), null)
  assert.equal(controls.chooseSourceDirectory.disabled, false)
})

test('folder provider I/O is queued off the UI thread after the picker dismisses', () => {
  const swift = readFileSync(new URL('../src-tauri/native-share/ios/Sources/KeySkinDocumentAccess.swift', import.meta.url), 'utf8')
  const rust = readFileSync(new URL('../src-tauri/src/lib.rs', import.meta.url), 'utf8')
  assert.match(swift, /dismiss\(controller\) \{\s*self\.fileQueue\.async/)
  assert.match(swift, /DispatchQueue\.main\.async \{[\s\S]*self\.takePending\(\)/)
  assert.match(swift, /presentationControllerDidDismiss/)
  assert.match(rust, /async fn prepare_source_directory[\s\S]*spawn_blocking\(move \|\| source_root\(&worker_app, path\)\)/)
})

test('switching an iOS source folder detaches and recreates the current workspace', async () => {
  const calls = []
  const storage = new Map([['source-directory', '/provider/Old']])
  const context = run(declarations('applySourceDirectory'), {
    isTauri: () => true,
    isAndroidTauri: () => false,
    isIOSTauri: () => true,
    invoke: async command => { assert.equal(command, 'prepare_source_directory'); return '/provider/New' },
    localStorage: {
      getItem: key => storage.get(key) ?? null,
      setItem: (key, value) => storage.set(key, value),
      removeItem: key => { storage.delete(key); calls.push(['remove', key]) },
    },
    LAST_SOURCE_WORKSPACE_KEY: 'last-source-workspace',
    activateSourceWorkspace: async path => calls.push(['activate', path]),
    setSourceDirectoryState: (path, custom) => calls.push(['state', path, custom]),
    restartIOSSourceWorkspace: async path => calls.push(['restart', path]),
    appState: { sourceWorkspacePath: '/provider/Old/Skin' },
    sourceDirectory: { value: '', dataset: {} },
  })
  assert.equal(await context.applySourceDirectory('/provider/New'), true)
  assert.deepEqual(calls, [
    ['remove', 'last-source-workspace'],
    ['activate', ''],
    ['state', '/provider/New', true],
    ['restart', '/provider/New'],
  ])
})

test('iOS workspace migration sends a concrete retention limit to Rust', async () => {
  const archive = {}
  const calls = []
  const context = run(declarations('restartIOSSourceWorkspace'), {
    archive, currentPath: 'file:///provider/Skin.bdi',
    documentName: { textContent: 'Skin.bdi' },
    sourceFilesPayload: () => [],
    fileRetentionLimit: () => 27,
    pendingSourcePaths: new Set(),
    invoke: async (command, payload) => {
      assert.equal(command, 'create_source_workspace')
      assert.equal(payload.sourceLimit, 27)
      assert.equal(payload.directory, '/provider/New')
      calls.push('create')
      return '/provider/New/Skin'
    },
    activateSourceWorkspace: async path => calls.push(path),
    flushSourceAutosave: async () => calls.push('flush'),
    showStatus: () => {},
    showError: () => assert.fail('migration must not fail'),
  })
  await context.restartIOSSourceWorkspace('/provider/New')
  assert.deepEqual(calls, ['create', '/provider/New/Skin', 'flush'])
})

test('clearing an iOS source folder stops its workspace before revoking access', async () => {
  const calls = []
  const control = () => ({ disabled: false })
  const context = run(declarations('markIOSSourceDirectoryUnavailable', 'resetSourceDirectoryChoice'), {
    isIOSTauri: () => true,
    appState: { sourceWorkspacePendingArchive: {} },
    activateSourceWorkspace: async path => calls.push(['activate', path]),
    invoke: async command => { calls.push(['invoke', command]); throw new Error('bridge unavailable') },
    localStorage: { removeItem: key => calls.push(['remove', key]) },
    LAST_SOURCE_WORKSPACE_KEY: 'last-source-workspace',
    sourceDirectoryEnabled: { checked: true },
    sourceDirectory: { ...control(), value: 'KeySkin', dataset: { path: '/provider/KeySkin' }, closest: () => ({ setAttribute() {} }) },
    chooseSourceDirectory: control(),
    resetSourceDirectory: control(),
    sourceDirectoryStatus: { textContent: '' },
    applySourceDirectory: () => assert.fail('iOS reset must not switch to private app storage'),
  })
  await assert.rejects(context.resetSourceDirectoryChoice(), /bridge unavailable/)
  assert.deepEqual(calls.slice(0, 2), [
    ['activate', ''],
    ['invoke', 'clear_ios_source_directory'],
  ])
  assert.equal(context.sourceDirectoryEnabled.checked, false)
  assert.equal(context.sourceDirectory.value, '')
  assert.equal(context.sourceDirectoryStatus.textContent, '未授权 · 不会写入源码文件')
})

test('iOS save sends complete bytes to the system exporter without a second write', async () => {
  const calls = []
  const path = '/provider/皮肤.bdi'
  const bytes = new Uint8Array([80, 75, 3, 4, 255])
  const context = run(declarations('writeToChosenFile'), {
    isIOSTauri: () => true,
    encodeBase64: data => Buffer.from(data).toString('base64'),
    nativeFileName: value => value.split('/').pop(),
    updateFileOperationProgress: () => {},
    invoke: async (command, args) => {
      assert.equal(command, 'export_ios_file')
      assert.equal(args.name, '皮肤.bdi')
      assert.deepEqual(new Uint8Array(Buffer.from(args.data, 'base64')), bytes)
      calls.push('export')
      return path
    },
    showFileOperationResult: () => calls.push('complete'),
    writeNativePath: () => assert.fail('the system picker exports the completed file itself'),
    save: () => assert.fail('iOS must not export an empty placeholder through the generic dialog'),
  })
  assert.equal(await context.writeToChosenFile('皮肤.bdi', bytes), path)
  assert.deepEqual(calls, ['export', 'complete'])
  context.invoke = async () => ''
  calls.length = 0
  assert.equal(await context.writeToChosenFile('皮肤.bdi', bytes), undefined)
  assert.deepEqual(calls, [], 'cancellation must not report a successful save')
})

test('UIKit exports the prepared file rather than an empty placeholder', () => {
  const code = readFileSync(new URL('../src-tauri/native-share/ios/Sources/KeySkinFileExport.swift', import.meta.url), 'utf8')
  assert.ok(code.indexOf('data.write(to: source') < code.indexOf('forExporting: [source]'))
  assert.match(code, /forExporting: \[source\], asCopy: true/)
  assert.match(code, /documentPickerWasCancelled/)
  assert.match(code, /FileManager\.default\.removeItem\(at: directory\)/)
})

test('UIKit folder access uses a persistent security-scoped bookmark', () => {
  const access = readFileSync(new URL('../src-tauri/native-share/ios/Sources/KeySkinDocumentAccess.swift', import.meta.url), 'utf8')
  const chrome = readFileSync(new URL('../src-tauri/native-share/ios/Sources/KeySkinChrome.swift', import.meta.url), 'utf8')
  const rust = readFileSync(new URL('../src-tauri/native-share/src/lib.rs', import.meta.url), 'utf8')
  const wiring = readFileSync(new URL('../src/app/wiring/files-and-settings.ts', import.meta.url), 'utf8')
  assert.match(access, /forOpeningContentTypes: \[\.folder\], asCopy: false/)
  assert.match(access, /startAccessingSecurityScopedResource\(\)/)
  assert.match(access, /stopAccessingSecurityScopedResource\(\)/)
  assert.match(access, /bookmarkData\([\s\S]*options: \.minimalBookmark/)
  assert.match(access, /resolvingBookmarkData:[\s\S]*bookmarkDataIsStale:/)
  assert.match(chrome, /@objc func pickSourceDirectory/)
  assert.match(chrome, /@objc func restoreSourceDirectory/)
  assert.match(rust, /run_mobile_plugin_async\("pickSourceDirectory"/)
  assert.match(rust, /run_mobile_plugin_async\("restoreSourceDirectory"/)
  assert.match(rust, /run_mobile_plugin_async\("suspendSourceDirectory"/)
  assert.match(wiring, /if \(isIOSTauri\(\)\) \{[\s\S]*await chooseIOSSourceDirectory\(\)/)
  assert.match(wiring, /suspend_ios_source_directory/)
  assert.match(wiring, /resetSourceDirectoryChoice/)
})
