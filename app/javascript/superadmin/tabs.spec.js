import { initializeTabs } from './tabs';

describe('Super Admin form tabs', () => {
  beforeEach(() => {
    document.body.innerHTML = `
      <form>
        <div role="tablist">
          <button type="button" role="tab" data-tab="general" aria-controls="general" aria-selected="true">General</button>
          <button type="button" role="tab" data-tab="limits" aria-controls="limits" aria-selected="false" tabindex="-1">Limits</button>
        </div>
        <div id="general" data-tab-panel="general"><input name="name" value="Acme"></div>
        <div id="limits" data-tab-panel="limits" hidden><input name="limit" required></div>
      </form>`;
    initializeTabs();
  });

  it('supports arrows, Home and End with a single tab stop and preserves entered values', () => {
    const tabs = [...document.querySelectorAll('[role=tab]')];
    const input = document.querySelector('[name=name]');
    input.value = 'Edited account';
    tabs[0].focus();
    tabs[0].dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowRight' }));
    expect(document.activeElement).toBe(tabs[1]);
    expect(tabs.map(tab => tab.tabIndex)).toEqual([-1, 0]);
    expect(document.getElementById('general').hidden).toBe(true);
    tabs[1].dispatchEvent(new KeyboardEvent('keydown', { key: 'Home' }));
    expect(document.activeElement).toBe(tabs[0]);
    expect(input.value).toBe('Edited account');
    tabs[0].dispatchEvent(new KeyboardEvent('keydown', { key: 'End' }));
    expect(document.activeElement).toBe(tabs[1]);
    expect(new FormData(document.querySelector('form')).get('name')).toBe(
      'Edited account'
    );
  });

  it('reveals invalid fields in hidden panels for browser validation', () => {
    expect(document.querySelector('form').checkValidity()).toBe(false);
    expect(document.getElementById('limits').hidden).toBe(false);
    expect(
      document.querySelector('[data-tab=limits]').getAttribute('aria-selected')
    ).toBe('true');
  });
});
