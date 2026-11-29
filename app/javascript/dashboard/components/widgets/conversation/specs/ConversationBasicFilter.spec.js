import en from 'dashboard/i18n/locale/en/chatlist.json';
import es from 'dashboard/i18n/locale/es/chatlist.json';
import wootConstants from 'dashboard/constants/globals';
import { mount } from '@vue/test-utils';
import ConversationBasicFilter from '../ConversationBasicFilter.vue';
import SelectMenu from 'dashboard/components-next/selectmenu/SelectMenu.vue';

const { dispatch, updateUISettings, language } = vi.hoisted(() => ({
  language: { value: 'en' },
  dispatch: vi.fn(),
  updateUISettings: vi.fn(),
}));

vi.mock('dashboard/composables/store.js', () => ({
  useMapGetter: key => ({
    value: {
      getConversationSortOptions: Object.values(wootConstants.SORT_BY_TYPE),
      getChatStatusFilter: 'open',
      getChatSortFilter: 'last_activity_at_desc',
    }[key],
  }),
  useStore: () => ({ dispatch }),
}));

vi.mock('dashboard/composables/useUISettings', () => ({
  useUISettings: () => ({ updateUISettings }),
}));

vi.mock('vue-i18n', () => ({
  useI18n: () => ({
    t: key => {
      const messages = language.value === 'es' ? es : en;
      return (
        key.split('.').reduce((value, part) => value?.[part], messages) || key
      );
    },
  }),
}));

describe('ConversationBasicFilter', () => {
  it('keeps the upstream status and order options in the anchored panel', async () => {
    const wrapper = mount(ConversationBasicFilter, {
      props: { isOnExpandedLayout: true },
      global: { mocks: { $t: key => key } },
    });

    await wrapper.get('button').trigger('click');

    const [statusMenu, orderMenu] = wrapper.findAllComponents(SelectMenu);
    expect(statusMenu.props('options').map(option => option.value)).toEqual([
      'open',
      'resolved',
      'pending',
      'snoozed',
      'all',
    ]);
    expect(orderMenu.props('options').map(option => option.value)).toEqual([
      'last_activity_at_asc',
      'last_activity_at_desc',
      'last_message_at_desc',
      'last_message_at_asc',
      'created_at_desc',
      'created_at_asc',
      'unread',
      'priority_desc',
      'priority_asc',
      'priority_desc_created_at_asc',
      'waiting_since_asc',
      'waiting_since_desc',
    ]);

    orderMenu.vm.$emit('update:modelValue', 'last_message_at_desc');
    expect(dispatch).toHaveBeenCalledWith(
      'setChatSortFilter',
      'last_message_at_desc'
    );
    expect(updateUISettings).toHaveBeenCalledWith({
      conversations_filter_by: {
        status: 'open',
        order_by: 'last_message_at_desc',
      },
    });

    statusMenu.vm.$emit('update:modelValue', 'resolved');
    expect(dispatch).toHaveBeenCalledWith('setChatStatusFilter', 'resolved');
    expect(updateUISettings).toHaveBeenCalledWith({
      conversations_filter_by: {
        status: 'resolved',
        order_by: 'last_activity_at_desc',
      },
    });
  });

  it.each(['en', 'es'])('shows last message sorting in %s', async locale => {
    language.value = locale;
    const wrapper = mount(ConversationBasicFilter, {
      props: { isOnExpandedLayout: true },
      global: { mocks: { $t: key => key } },
    });
    await wrapper.get('button').trigger('click');
    const orderMenu = wrapper.findAllComponents(SelectMenu)[1];
    const lastMessageOptions = orderMenu
      .props('options')
      .filter(option => option.value.startsWith('last_message_at_'));
    expect(lastMessageOptions.map(option => option.label)).toEqual(
      locale === 'es'
        ? [
            '\u00daltimo mensaje: m\u00e1s recientes primero',
            '\u00daltimo mensaje: m\u00e1s antiguos primero',
          ]
        : ['Last message: Newest first', 'Last message: Oldest first']
    );
  });
});
