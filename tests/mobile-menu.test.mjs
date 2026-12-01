import assert from 'node:assert/strict'
import test from 'node:test'
import { declarations, run } from './helpers/app-source.mjs'

function menu() {
  let writes = 0
  class Button {
    constructor(action) {
      this.dataset = { mobileAction: action }
      this.attrs = new Map()
      this.value = false
      this.detail = { textContent: '' }
      this.input = { checked: false }
    }
    get disabled() { return this.value }
    set disabled(value) { this.value = value; writes++ }
    getAttribute(key) { return this.attrs.get(key) ?? null }
    setAttribute(key, value) { this.attrs.set(key, value); writes++ }
    querySelector(selector) { return selector === 'small' ? this.detail : this.input }
  }
  const buttons = ['canvas-gestures', 'preview-zoom-fit', 'toggle-guides', 'save'].map(id => new Button(id))
  const save = new Button('save')
  const context = run(declarations('syncMobileMenu'), {
    archive: {}, HTMLButtonElement: Button, mobileMoreActions: buttons,
    document: { getElementById: id => id === 'save' ? save : null },
    previewPanLocked: true, layoutOverview: false, guidesVisible: false,
    deviceShell: { hidden: false }, mode: { value: 'edit' }, theme: { value: 'light' },
    mobileModeLabel: { textContent: '' }, mobileSkinThemeLabel: { textContent: '' },
  })
  return { context, buttons, save, writes: () => writes }
}

test('menu state is available without opening the Web details menu', () => {
  const { context, buttons, save } = menu()
  save.disabled = true
  context.syncMobileMenu()
  assert.equal(buttons[3].disabled, true)
  assert.equal(buttons[0].getAttribute('aria-checked'), 'false')
  assert.equal(context.mobileModeLabel.textContent, '编辑模式')
  context.previewPanLocked = false
  context.guidesVisible = true
  context.theme.value = 'dark'
  context.syncMobileMenu()
  assert.equal(buttons[0].getAttribute('aria-checked'), 'true')
  assert.equal(buttons[2].getAttribute('aria-pressed'), 'true')
  assert.equal(buttons[2].input.checked, true)
  assert.equal(context.mobileSkinThemeLabel.textContent, '深色')
})

test('repeated native snapshots do not rewrite attributes and cause observer loops', () => {
  const { context, writes } = menu()
  context.syncMobileMenu()
  const count = writes()
  for (let i = 0; i < 20; i++) context.syncMobileMenu()
  assert.equal(writes(), count)
})

test('missing document and unavailable canvas disable their operations', () => {
  const { context, buttons } = menu()
  context.deviceShell.hidden = true
  context.syncMobileMenu()
  assert.equal(buttons[0].disabled, true)
  assert.equal(buttons[1].disabled, true)
  context.archive = null
  context.syncMobileMenu()
  assert.ok(buttons.every(button => button.disabled))
})
