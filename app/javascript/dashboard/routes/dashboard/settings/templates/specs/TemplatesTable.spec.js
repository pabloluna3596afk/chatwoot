import { h } from 'vue';
import { flushPromises, mount } from '@vue/test-utils';
import { createI18n } from 'vue-i18n';
import TemplatesTable from '../TemplatesTable.vue';
import TemplateRowActions from '../TemplateRowActions.vue';
import Button from 'dashboard/components-next/button/Button.vue';
import MenuPopover from 'dashboard/components-next/dropdown-menu/MenuPopover.vue';
import PaginationFooter from 'dashboard/components-next/pagination/PaginationFooter.vue';
import en from 'dashboard/i18n/locale/en/whatsappTemplateMgmt.json';
import es from 'dashboard/i18n/locale/es/whatsappTemplateMgmt.json';

describe('shared templates table', () => {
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

  it('keeps language contained in its column and uses compact rows without a channel column', () => {
    const wrapper = mount(TemplatesTable, {
      props: {
        columns: [
          { key: 'NAME', label: 'Name' },
          { key: 'LANGUAGE', label: 'Language' },
          { key: 'STATUS', label: 'Status' },
        ],
        items: [{ id: 1 }],
        total: 1,
        page: 1,
        pageSize: 10,
      },
    });
    expect(wrapper.findAll('th')).toHaveLength(3);
    expect(wrapper.get('td:nth-child(2)').classes()).toContain('truncate');
    expect(wrapper.get('td:nth-child(2)').classes()).toContain('lg:w-[5rem]');
    expect(wrapper.get('td').classes()).toContain('h-12');
    expect(wrapper.get('td:nth-child(3)').classes()).toContain('text-center');
    expect(wrapper.get('th:nth-child(3)').classes()).toContain('!text-center');
    expect(wrapper.findComponent({ name: 'ChannelIcon' }).exists()).toBe(false);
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
        columns: [{ key: 'NAME', label: 'Name' }],
        items: [{ id: 1, name: 'Draft' }],
        total: 1,
        page: 1,
        pageSize: 10,
      },
      slots: { NAME: ({ item }) => item.name },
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
  it('groups mobile slots into three lines and opens the shared actions without opening the row', async () => {
    const edit = vi.fn();
    const item = { key: 'waba/es/1', name: 'appointment', language: 'es_MX' };
    const keys = [
      'NAME',
      'STATUS',
      'LANGUAGE',
      'CATEGORY',
      'TYPE',
      'INBOX',
      'UPDATED',
      'ACTIONS',
    ];
    const wrapper = mount(TemplatesTable, {
      props: {
        cardsOnMobile: true,
        columns: keys.map(key => ({ key, label: key })),
        items: [item],
        total: 1,
        page: 1,
        pageSize: 10,
      },
      slots: {
        ...Object.fromEntries(
          keys
            .filter(key => key !== 'ACTIONS')
            .map(key => [key, ({ item: row }) => row[key.toLowerCase()] || key])
        ),
        ACTIONS: ({ item: row }) =>
          h(TemplateRowActions, {
            canEdit: true,
            canManage: false,
            labels: { edit: 'Edit', duplicate: 'Duplicate', delete: 'Delete' },
            onEdit: () => edit(row),
          }),
      },
    });
    const cards = wrapper.get('[data-testid="template-cards"]');
    expect(cards.findAll('dl')).toHaveLength(3);
    expect(
      cards
        .findAll('dl')
        .map(line => line.findAll('dt').map(label => label.text()))
    ).toEqual([
      ['NAME', 'STATUS'],
      ['LANGUAGE', 'CATEGORY', 'TYPE', 'INBOX'],
      ['UPDATED', 'ACTIONS'],
    ]);
    expect(cards.text()).toContain('es_MX');
    const menu = cards.getComponent(MenuPopover);
    const trigger = menu.get('button');
    expect(trigger.attributes('aria-label')).toBe('ACTIONS: appointment');
    await trigger.trigger('click');
    expect(wrapper.emitted('open')).toBeUndefined();
    const actions = menu.getComponent(TemplateRowActions);
    expect(
      actions.get('[data-action="duplicate"]').attributes('disabled')
    ).toBeDefined();
    await actions.get('[data-action="edit"]').trigger('click');
    await flushPromises();
    expect(edit).toHaveBeenCalledWith(item);
    expect(menu.findComponent(TemplateRowActions).exists()).toBe(false);
    expect(wrapper.emitted('open')).toBeUndefined();
    await cards.get('article').trigger('click');
    expect(wrapper.emitted('open')[0]).toEqual([item]);
    await wrapper.setProps({ mobileActions: false });
    expect(cards.findComponent(MenuPopover).exists()).toBe(false);
    wrapper.unmount();
  });

  it('keeps the mobile vocabulary aligned in English and Spanish', () => {
    expect(Object.keys(en.WHATSAPP_TEMPLATE_MGMT.MOBILE)).toEqual(
      Object.keys(es.WHATSAPP_TEMPLATE_MGMT.MOBILE)
    );
    Object.entries({ en, es }).forEach(([locale, messages]) => {
      const i18n = createI18n({
        legacy: false,
        locale,
        messages: { [locale]: messages },
      });
      expect(
        i18n.global.t('WHATSAPP_TEMPLATE_MGMT.MOBILE.FILTER_COUNT', { n: 2 })
      ).toContain('(2)');
      expect(
        i18n.global.t('WHATSAPP_TEMPLATE_MGMT.MOBILE.PENDING_COUNT', { n: 1 })
      ).toMatch(/^1 /);
    });
  });
});
