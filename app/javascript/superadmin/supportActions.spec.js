import { flushPromises } from '@vue/test-utils';

vi.mock('./commandBar', () => ({ initializeCommandBar: vi.fn() }));

describe('Super Admin support forms', () => {
  beforeAll(async () => {
    vi.stubGlobal(
      'matchMedia',
      vi.fn(() => ({ matches: false }))
    );
    await import('../entrypoints/superadmin');
  });

  beforeEach(() => {
    document.body.innerHTML = `
      <form action="/super_admin/users/7/impersonation_link" data-copy-link
        data-copied-label="Copied" data-failed-label="Copy failed">
        <input type="hidden" name="authenticity_token" value="csrf-token">
        <button type="submit">Copy link</button>
      </form>`;
    vi.stubGlobal('fetch', vi.fn());
    Object.defineProperty(navigator, 'clipboard', {
      configurable: true,
      value: { writeText: vi.fn().mockResolvedValue(undefined) },
    });
  });

  afterEach(() => {
    document.body.innerHTML = '';
  });

  it('posts the CSRF form data before copying the generated link', async () => {
    fetch.mockResolvedValue({
      ok: true,
      json: () => Promise.resolve({ url: 'https://example.com/support-link' }),
    });
    const form = document.querySelector('form');
    const event = new Event('submit', { bubbles: true, cancelable: true });

    form.dispatchEvent(event);
    await flushPromises();

    expect(event.defaultPrevented).toBe(true);
    const [url, options] = fetch.mock.calls[0];
    expect(url).toContain('/super_admin/users/7/impersonation_link');
    expect(options.method).toBe('POST');
    expect(options.body.get('authenticity_token')).toBe('csrf-token');
    expect(navigator.clipboard.writeText).toHaveBeenCalledWith(
      'https://example.com/support-link'
    );
    expect(form.querySelector('button').textContent).toBe('Copied');
  });

  it('reports a failed POST without copying an invalid link', async () => {
    fetch.mockResolvedValue({ ok: false, status: 403 });
    const form = document.querySelector('form');

    form.dispatchEvent(
      new Event('submit', { bubbles: true, cancelable: true })
    );
    await flushPromises();

    expect(navigator.clipboard.writeText).not.toHaveBeenCalled();
    expect(form.querySelector('button').textContent).toBe('Copy failed');
  });

  it('marks submitted support actions pending and prevents duplicate submission', async () => {
    document.body.innerHTML = `
      <form><button type="submit" data-pending-label="Checking…">Check</button></form>`;
    const form = document.querySelector('form');
    const button = form.querySelector('button');
    form.dispatchEvent(
      new SubmitEvent('submit', {
        bubbles: true,
        cancelable: true,
        submitter: button,
      })
    );
    await new Promise(resolve => {
      setTimeout(resolve, 0);
    });

    expect(button.disabled).toBe(true);
    expect(button.getAttribute('aria-busy')).toBe('true');
    expect(button.textContent).toBe('Checking…');
  });
});
