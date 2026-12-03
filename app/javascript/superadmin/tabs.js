export const initializeTabs = () => {
  document.querySelectorAll('[role="tablist"]').forEach(list => {
    const tabs = [...list.querySelectorAll('[data-tab]')];
    const showTab = tab => {
      tabs.forEach(other => {
        const selected = other === tab;
        other.setAttribute('aria-selected', String(selected));
        other.tabIndex = selected ? 0 : -1;
        document.getElementById(other.getAttribute('aria-controls')).hidden =
          !selected;
      });
      const value = encodeURIComponent(
        `${window.location.pathname}#${tab.dataset.tab}`
      );
      document.cookie = `super_admin_tab=${value}; path=/super_admin; SameSite=Lax`;
    };

    tabs.forEach(tab => {
      tab.addEventListener('click', () => showTab(tab));
      tab.addEventListener('keydown', event => {
        const index = tabs.indexOf(tab);
        const rtl = getComputedStyle(list).direction === 'rtl';
        const next = {
          ArrowRight: (index + (rtl ? -1 : 1) + tabs.length) % tabs.length,
          ArrowLeft: (index + (rtl ? 1 : -1) + tabs.length) % tabs.length,
          Home: 0,
          End: tabs.length - 1,
        }[event.key];
        if (next === undefined) return;
        event.preventDefault();
        showTab(tabs[next]);
        tabs[next].focus();
      });
    });

    // Native validation must reveal the first invalid control before focusing it.
    list.closest('form')?.addEventListener(
      'invalid',
      event => {
        const control = event.target;
        const firstInvalid = [...control.form.elements].find(
          element => element.willValidate && !element.validity.valid
        );
        if (control !== firstInvalid) return;
        const panel = control.closest('[data-tab-panel]');
        const tab = tabs.find(
          other => other.dataset.tab === panel?.dataset.tabPanel
        );
        if (tab) showTab(tab);
      },
      true
    );
  });
};
