const THEME_STORAGE_KEY = 'super-admin-theme';
const systemDarkQuery = window.matchMedia('(prefers-color-scheme: dark)');

const applyTheme = () => {
  const theme = localStorage.getItem(THEME_STORAGE_KEY) || 'system';
  const isDark =
    theme === 'dark' || (theme !== 'light' && systemDarkQuery.matches);
  document.documentElement.classList.toggle('dark', isDark);
  document.querySelectorAll('[data-theme-value]').forEach(button => {
    button.setAttribute(
      'aria-pressed',
      String(button.dataset.themeValue === theme)
    );
  });
};

applyTheme();

const closeDropdowns = except => {
  document.querySelectorAll('details[data-dropdown][open]').forEach(menu => {
    if (menu !== except) menu.removeAttribute('open');
  });
};

document.addEventListener('click', event => {
  const { target } = event;

  const themeButton = target.closest('[data-theme-value]');
  if (themeButton) {
    localStorage.setItem(THEME_STORAGE_KEY, themeButton.dataset.themeValue);
    applyTheme();
  }

  const dialogOpener = target.closest('[data-dialog-open]');
  if (dialogOpener) {
    closeDropdowns();
    document.getElementById(dialogOpener.dataset.dialogOpen)?.showModal();
    return;
  }

  // A click on a dialog's backdrop lands on the dialog element itself.
  if (target.matches('dialog[data-backdrop-close]')) target.close();

  closeDropdowns(target.closest('details[data-dropdown]'));
});

document.addEventListener('keydown', event => {
  if (event.key !== 'Escape') return;

  const menu = event.target.closest('details[data-dropdown][open]');
  closeDropdowns();
  if (menu) menu.querySelector('summary').focus();
});

const initializeAccountSuspensionForm = () => {
  const form = document.querySelector('[data-account-suspension-form]');
  if (!form) return;

  const status = form.querySelector('[data-account-status-select]');
  const fields = form.querySelector('[data-account-suspension-fields]');
  if (!status || !fields) return;

  const category = fields.querySelector('[data-suspension-category]');
  const reason = fields.querySelector('[data-suspension-reason]');
  const controls = [category, reason];
  const originalStatus = form.dataset.originalStatus;
  const hasHistory = form.dataset.hasSuspensionHistory === 'true';

  const updateFields = () => {
    const isSuspended = status.value === 'suspended';
    const hasEnteredDetails = controls.some(
      control => control.value.trim().length > 0
    );
    const detailsRequired =
      isSuspended &&
      (originalStatus === 'active' || hasHistory || hasEnteredDetails);

    fields.classList.toggle('hidden', !isSuspended);
    controls.forEach(control => {
      control.disabled = !isSuspended;
      control.required = detailsRequired;
    });
  };

  status.addEventListener('change', updateFields);
  controls.forEach(control => control.addEventListener('input', updateFields));
  updateFields();
};

document.addEventListener('DOMContentLoaded', initializeAccountSuspensionForm);

// Administrate 1.0 uses a Stimulus controller for row navigation. Super Admin's
// custom tables handle clicks and keyboard activation here to keep full page loads.
document.addEventListener('click', event => {
  const row = event.target.closest('tr.js-table-row[data-url]');
  if (
    !row ||
    event.defaultPrevented ||
    event.metaKey ||
    event.ctrlKey ||
    event.shiftKey ||
    event.altKey
  )
    return;
  if (
    event.target.closest('a, button, input, select, textarea, label') ||
    window.getSelection()?.toString()
  )
    return;

  window.location.assign(row.dataset.url);
});

document.addEventListener('keydown', event => {
  if (event.key !== 'Enter' && event.key !== ' ') return;
  if (!event.target.matches('tr.js-table-row[data-url]')) return;

  event.preventDefault();
  window.location.assign(event.target.dataset.url);
});
