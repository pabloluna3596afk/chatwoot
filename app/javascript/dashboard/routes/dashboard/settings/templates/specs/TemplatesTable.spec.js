import { mount } from '@vue/test-utils';
import { createI18n } from 'vue-i18n';
import TemplatesTable from '../TemplatesTable.vue';
import TemplateRowActions from '../TemplateRowActions.vue';
import Button from 'dashboard/components-next/button/Button.vue';
import PaginationFooter from 'dashboard/components-next/pagination/PaginationFooter.vue';
import en from 'dashboard/i18n/locale/en/whatsappTemplateMgmt.json';
import es from 'dashboard/i18n/locale/es/whatsappTemplateMgmt.json';

describe('shared templates table', () => {
  it('uses one desktop table with group headers and separate mobile cards', async () => {
    const item = { key: 'draft-1', NAME: 'Local source' };
    const wrapper = mount(TemplatesTable, {
      props: {
        grouped: true,
        columns: [{ key: 'NAME', label: 'Origin' }],
        items: [
          {
            key: 'group-1',
            name: 'appointment',
            language: 'es',
            members: [item],
          },
        ],
        total: 1,
        page: 1,
        pageSize: 10,
      },
      global: {
        plugins: [
          createI18n({ legacy: false, locale: 'en', messages: { en } }),
        ],
      },
    });
    expect(wrapper.findAll('table')).toHaveLength(1);
    expect(wrapper.get('[data-testid="template-groups"]').classes()).toContain(
      'md:block'
    );
    expect(wrapper.get('tbody tr:first-child h3').text()).toContain(
      'appointment'
    );
    expect(wrapper.get('tbody tr:first-child td').attributes('colspan')).toBe(
      '1'
    );
    const row = wrapper.get('[data-testid="template-destination"]');
    expect(row.element.tagName).toBe('TR');
    expect(row.text()).toBe('Local source');
    await row.trigger('keydown.enter');
    expect(wrapper.emitted('open')[0]).toEqual([item]);
    const mobile = wrapper.get('[data-testid="template-groups-mobile"]');
    expect(mobile.classes()).toContain('md:hidden');
    await mobile.get('[data-testid="open-template"]').trigger('click');
    expect(wrapper.emitted('open')[1]).toEqual([item]);
    wrapper.unmount();
  });

  it('offers Edit independently of content management', async () => {
    const wrapper = mount(TemplateRowActions, {
      props: { canManage: false, canEdit: true, labels: { edit: 'Editar' } },
    });
    await wrapper.get('[data-action="edit"]').trigger('click');
    expect(wrapper.emitted('edit')).toHaveLength(1);
    expect(
      wrapper.get('[data-action="duplicate"]').attributes('disabled')
    ).toBeDefined();
    expect(wrapper.find('[data-action="variables"]').exists()).toBe(false);
  });

  it('renders configurable columns and already paginated rows, with a range footer', async () => {
    const wrapper = mount(TemplatesTable, {
      props: {
        columns: [{ key: 'name', label: 'Nombre' }],
        items: [{ id: 11, name: 'Visible' }],
        total: 32,
        page: 2,
        pageSize: 10,
        perPageOptions: [10, 25, 50],
      },
      global: {
        plugins: [
          createI18n({ legacy: false, locale: 'es', messages: { es } }),
        ],
      },
    });
    expect(wrapper.findAll('tbody tr')).toHaveLength(1);
    expect(wrapper.text()).toContain('Nombre');
    expect(wrapper.text()).toContain('Visible');
    expect(wrapper.text()).toContain('11–20 de 32');
    const footer = wrapper.findComponent(PaginationFooter);
    footer.vm.$emit('update:currentPage', 3);
    footer.vm.$emit('update:itemsPerPage', 25);
    expect(wrapper.emitted('update:page')[0]).toEqual([3]);
    expect(wrapper.emitted('update:pageSize')[0]).toEqual([25]);
    expect(footer.props('perPageOptions')).toEqual([10, 25, 50]);
  });

  it('reserves full Meta status width and hides secondary columns below 2xl', async () => {
    const wrapper = mount(TemplatesTable, {
      props: {
        columns: [
          { key: 'NAME', label: 'Name' },
          { key: 'META_STATUS', label: 'Meta status' },
          { key: 'INBOX', label: 'Inbox' },
          { key: 'CATEGORY', label: 'Category' },
          { key: 'LANGUAGE', label: 'Language' },
          { key: 'TYPE', label: 'Type' },
          { key: 'UPDATED', label: 'Updated' },
          { key: 'ACTIONS', label: 'Actions' },
        ],
        items: [{ id: 1, name: 'customer_welcome' }],
        total: 1,
        page: 1,
        pageSize: 10,
      },
    });
    const table = wrapper.get('table');
    expect(table.classes()).toContain('table-fixed');
    const metaStatusHeader = wrapper.get('th:nth-child(3)');
    expect(metaStatusHeader.classes()).toContain('w-[9rem]');
    expect(metaStatusHeader.classes()).toContain('min-w-[9rem]');
    expect(wrapper.get('th:nth-child(4)').classes()).toContain('xl:w-[7rem]');
    [
      'th:nth-child(5)',
      'td:nth-child(5)',
      'th:nth-child(6)',
      'td:nth-child(6)',
      'th:nth-child(7)',
      'td:nth-child(7)',
      'th:nth-child(8)',
      'td:nth-child(8)',
    ].forEach(selector => {
      const cell = wrapper.get(selector);
      expect(cell.classes()).toContain('hidden');
      expect(cell.classes()).toContain('2xl:table-cell');
    });
    ['th:nth-child(4)', 'td:nth-child(4)'].forEach(selector => {
      expect(wrapper.get(selector).classes()).toContain('hidden');
      expect(wrapper.get(selector).classes()).toContain('xl:table-cell');
    });
    expect(wrapper.get('th:last-child').classes()).toContain('sticky');
    expect(wrapper.get('td:last-child').classes()).toContain('sticky');
    wrapper.unmount();
  });

  it('gives all three actions exactly the same Button props and emits distinct actions', async () => {
    const wrapper = mount(TemplateRowActions, {
      props: {
        canManage: true,
        canEdit: true,
        labels: {
          edit: 'Editar',
          duplicate: 'Duplicar',
          delete: 'Eliminar',
          view: 'Ver',
        },
      },
    });
    const buttons = wrapper.findAllComponents(Button);
    expect(buttons.map(button => button.props('icon'))).toEqual([
      'i-lucide-pencil',
      'i-lucide-copy',
      'i-lucide-trash',
    ]);
    await Promise.all(
      buttons.map(async button => {
        expect(button.props()).toMatchObject({
          variant: 'outline',
          color: 'slate',
          size: 'sm',
        });
        await button.trigger('click');
      })
    );
    ['edit', 'duplicate', 'delete'].forEach(action =>
      expect(wrapper.emitted(action)).toHaveLength(1)
    );
    expect(buttons[2].classes()).toContain('hover:enabled:text-n-ruby-11');
    expect(buttons[2].classes()).not.toContain('bg-n-ruby-9');
  });

  it('opens rows on click and Enter, without opening for action clicks', async () => {
    const wrapper = mount(TemplatesTable, {
      props: {
        columns: [{ key: 'name', label: 'Name' }],
        items: [{ id: 1, name: 'Test' }],
        total: 1,
        page: 1,
        pageSize: 10,
      },
      slots: { name: '<button @click.stop>Action</button>' },
    });
    const row = wrapper.get('tbody tr');
    await row.trigger('click');
    await row.trigger('keydown.enter');
    expect(wrapper.emitted('open')).toHaveLength(2);
    await row.get('button').trigger('click');
    expect(wrapper.emitted('open')).toHaveLength(2);
    wrapper.unmount();
  });

  it('keeps Spanish and English additions aligned and uses Bandeja', () => {
    const spanish = es.WHATSAPP_TEMPLATE_MGMT;
    const english = en.WHATSAPP_TEMPLATE_MGMT;
    expect(Object.keys(spanish.TABLE)).toEqual(Object.keys(english.TABLE));
    expect(Object.keys(spanish.FILTERS)).toEqual(Object.keys(english.FILTERS));
    expect(spanish.TABLE.INBOX).toBe('Bandeja');
    expect(spanish.FILTERS.ALL_INBOXES).toBe('Todas las bandejas');
    expect(spanish.DRAFTS.EDIT_TITLE).toBe('Editar borrador');
    expect(spanish.DRAFTS.NEW_VERSION_TITLE).toBe('Nueva versión');
    expect(Object.keys(spanish.DRAFTS)).toEqual(Object.keys(english.DRAFTS));
  });

  it('renders template cards for mobile without changing the shared default for Flows', async () => {
    const wrapper = mount(TemplatesTable, {
      props: {
        columns: [{ key: 'name', label: 'Name' }],
        items: [{ id: 1, name: 'Draft' }],
        total: 1,
        page: 1,
        pageSize: 10,
      },
    });
    expect(wrapper.find('[data-testid="template-cards"]').exists()).toBe(false);
    await wrapper.setProps({ cardsOnMobile: true });
    expect(wrapper.get('[data-table-scroll]').classes()).toContain('hidden');
    expect(wrapper.get('[data-table-scroll]').classes()).toContain('md:block');
    const cards = wrapper.get('[data-testid="template-cards"]');
    expect(cards.classes()).toContain('md:hidden');
    expect(cards.text()).toContain('Draft');
    await cards.get('article').trigger('keydown.enter');
    expect(wrapper.emitted('open')[0]).toEqual([{ id: 1, name: 'Draft' }]);
    wrapper.unmount();
  });
});
