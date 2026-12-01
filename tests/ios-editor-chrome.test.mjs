import assert from 'node:assert/strict'
import test from 'node:test'
import { declarations, run } from './helpers/app-source.mjs'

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
