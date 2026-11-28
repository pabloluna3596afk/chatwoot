import { mount } from '@vue/test-utils';
import { createStore } from 'vuex';
import VueDOMPurifyHTML from 'vue-dompurify-html';
import { domPurifyConfig } from 'shared/helpers/HTMLSanitizer';
import CannedResponse from '../CannedResponse.vue';
import CaretAnchoredPicker from 'dashboard/components-next/preview-picker/CaretAnchoredPicker.vue';

const markup = '<form><input name=field></form><img src=x>';

const fetchResponses = vi.fn();

const mountPicker = ({
  searchKey = '',
  contactName = 'Jane Doe',
  responses,
} = {}) => {
  const store = createStore({
    getters: {
      getCannedResponses: () =>
        responses || [
          {
            id: 1,
            short_code: 'greet',
            content: 'Hello {{contact.name}}, thanks for writing in.',
          },
        ],
      getUIFlags: () => ({ fetchingList: false }),
      'accounts/isRTL': () => false,
    },
    actions: { getCannedResponse: fetchResponses },
  });

  return mount(CannedResponse, {
    props: { searchKey, variables: { 'contact.name': contactName } },
    global: {
      plugins: [store, [VueDOMPurifyHTML, domPurifyConfig]],
      stubs: { teleport: true },
    },
  });
};

const listItem = wrapper => wrapper.find('li');

describe('CannedResponse', () => {
  it.each(['atencion', 'informacion'])(
    'finds accented raw content and shortcuts using %s',
    searchKey => {
      const wrapper = mountPicker({
        searchKey,
        responses: [
          {
            id: 2,
            short_code: 'atenci\u00f3n',
            content: 'Informaci\u00f3n para {{contact.name}}',
          },
        ],
      });

      expect(listItem(wrapper).exists()).toBe(true);
      expect(listItem(wrapper).find('.text-n-blue-text').text()).toMatch(
        /\u00f3n/i
      );
      expect(wrapper.find('.prose').text()).toContain('Jane Doe');
      wrapper.unmount();
    }
  );

  it('loads all usable responses and keeps selection unresolved', async () => {
    const wrapper = mountPicker({ searchKey: 'hello' });
    expect(fetchResponses).toHaveBeenCalledWith(expect.anything(), {
      usable: true,
    });

    await wrapper.setProps({
      searchKey: 'greet',
      variables: { 'contact.name': 'John' },
    });
    expect(wrapper.find('.prose').text()).toContain('Hello John');
    const picker = wrapper.findComponent(CaretAnchoredPicker);
    picker.vm.$emit('select', picker.props('items')[0]);

    expect(wrapper.emitted('replace')[0]).toEqual([
      'Hello {{contact.name}}, thanks for writing in.',
    ]);
    wrapper.unmount();
  });

  it('does not match the contact name filled into a variable', () => {
    expect(listItem(mountPicker({ searchKey: 'jane' })).exists()).toBe(false);
  });

  it('highlights the search term in the title and preview', () => {
    const wrapper = mountPicker({ searchKey: 'hello' });

    const highlights = listItem(wrapper)
      .findAll('.text-n-blue-text')
      .map(node => node.text());
    expect(highlights).toEqual(['Hello']);
    expect(wrapper.text()).toContain('Hello Jane Doe, thanks for writing in.');
  });

  it.each(['', 'hello'])(
    'renders markup in variable values as text (search: "%s")',
    searchKey => {
      const wrapper = mountPicker({ searchKey, contactName: markup });

      const item = wrapper.find('.prose');
      expect(item.find('form').exists()).toBe(false);
      expect(item.find('input').exists()).toBe(false);
      expect(item.find('img').exists()).toBe(false);
      expect(item.text()).toContain(markup);
    }
  );
});
