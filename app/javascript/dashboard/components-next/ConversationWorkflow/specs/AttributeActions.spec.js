import { mount } from '@vue/test-utils';
import AttributeActions from '../AttributeActions.vue';
import Button from 'dashboard/components-next/button/Button.vue';

it.each(['duplicate', 'edit', 'delete'])(
  'declares %s intent while preserving the existing style and event',
  async action => {
    const attribute = { id: 7, attribute_display_name: 'DEMO' };
    const wrapper = mount(AttributeActions, {
      props: { attribute },
      global: { directives: { tooltip: () => {} } },
    });
    const buttons = wrapper.findAllComponents(Button);
    const index = ['duplicate', 'edit', 'delete'].indexOf(action);
    const button = buttons[index];
    expect(button.props('intent')).toBe(
      action === 'delete' ? 'destructive' : 'secondary'
    );
    const legacy = mount(Button, {
      props: { icon: button.props('icon') },
      attrs: {
        slate: '',
        sm: '',
        ...(action === 'delete'
          ? { class: 'hover:enabled:text-n-ruby-11 hover:enabled:bg-n-ruby-2' }
          : {}),
      },
    });
    expect(button.classes()).toEqual(legacy.classes());
    expect(button.attributes('aria-label')).toBeTruthy();
    await button.trigger('click');
    expect(wrapper.emitted(action)).toEqual([[attribute]]);
    legacy.unmount();
    wrapper.unmount();
  }
);
