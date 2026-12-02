import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'
import { declarations, run } from './helpers/app-source.mjs'

test('native tab bar gives selected and unselected items distinct semantic colors', () => {
  const source = readFileSync(new URL('../src-tauri/native-share/ios/Sources/KeySkinChrome.swift', import.meta.url), 'utf8')
  assert.match(source, /tabController\.tabBar\.tintColor = \.systemBlue/)
  assert.match(source, /tabController\.tabBar\.unselectedItemTintColor = \.secondaryLabel/)
  assert.match(source, /snapshot\.tabs\.firstIndex\(where: \{ \$0\.selected \}\)/)
})

for (const native of [false, true]) {
  test(`project data host uses ${native ? 'nonmodal show for UIKit' : 'Web showModal for other platforms'}`, () => {
    const calls = []
    const root = { hasAttribute: key => native && key === 'data-ios-native-chrome', setAttribute: key => calls.push(key) }
    const dialog = {
      open: false, append: () => calls.push('append'),
      show() { this.open = true; calls.push('show') },
      showModal() { this.open = true; calls.push('showModal') },
    }
    const context = run(declarations('setMobilePane'), {
      source: { commit: () => calls.push('commit') }, mobilePortraitQuery: { matches: true }, archive: {},
      sidebarPane: { inert: true }, mobileProjectDialog: dialog,
      mobileProjectToggle: { setAttribute: (key, value) => calls.push(`${key}=${value}`) },
      document: { documentElement: root },
    })
    context.setMobilePane('layout')
    assert.equal(context.sidebarPane.inert, false)
    assert.ok(calls.includes(native ? 'show' : 'showModal'))
    assert.ok(!calls.includes(native ? 'showModal' : 'show'))
    assert.equal(calls.includes('data-ios-native-project'), native)
    context.setMobilePane('layout')
    assert.equal(calls.filter(value => value === 'append').length, 1)
  })
}
