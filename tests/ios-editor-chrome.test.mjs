import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'
import { declarations, run } from './helpers/app-source.mjs'

const nativeChrome = readFileSync(new URL('../src-tauri/native-share/ios/Sources/KeySkinChrome.swift', import.meta.url), 'utf8')

test('native tabs configure selected icon and label colors for every system layout and scroll state', () => {
  for (const layout of ['stackedLayoutAppearance', 'inlineLayoutAppearance', 'compactInlineLayoutAppearance']) {
    assert.ok(nativeChrome.includes(`appearance.${layout}`))
  }
  assert.match(nativeChrome, /layout\.selected\.iconColor = \.systemBlue/)
  assert.match(nativeChrome, /layout\.selected\.titleTextAttributes = \[\.foregroundColor: UIColor\.systemBlue\]/)
  assert.match(nativeChrome, /layout\.normal\.iconColor = \.secondaryLabel/)
  assert.match(nativeChrome, /layout\.disabled\.iconColor = \.tertiaryLabel/)
  assert.match(nativeChrome, /bar\.standardAppearance = appearance/)
  assert.match(nativeChrome, /bar\.scrollEdgeAppearance = appearance/)
  assert.doesNotMatch(nativeChrome, /configureWith(?:Opaque|Transparent|Default)Background/)
})

test('native tabs use template selection images and restore active tint only outside modals', () => {
  assert.match(nativeChrome, /withRenderingMode\(\.alwaysTemplate\)/)
  assert.match(nativeChrome, /image: image, selectedImage: image/)
  assert.match(nativeChrome, /tabBarItem\.tag = index/)
  assert.match(nativeChrome, /selectedViewController = next\[index\]/)
  assert.match(nativeChrome, /tintAdjustmentMode = snapshot\.otherModal \|\| snapshot\.project != nil \? \.automatic : \.normal/)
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
