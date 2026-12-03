import VueDOMPurifyHTML from 'vue-dompurify-html';
import { flushPromises, shallowMount } from '@vue/test-utils';
import EventModal from '../EventModal.vue';
import CalendarAPI from 'dashboard/api/integrations/calendar';
import { INVITATION_TOKENS } from 'dashboard/helper/invitationText';

vi.mock('vue-i18n', () => ({
  useI18n: () => ({ t: key => key, locale: { value: 'es' } }),
}));
vi.mock('dashboard/composables', () => ({ useAlert: vi.fn() }));
vi.mock('dashboard/composables/store', () => ({
  useMapGetter: () => ({ value: { name: 'Pablo' } }),
}));
vi.mock('dashboard/composables/useAccount', () => ({
  useAccount: () => ({ currentAccount: { value: { name: 'Clínica Sol' } } }),
}));
vi.mock('dashboard/api/integrations/calendar', () => ({
  default: {
    lockEvent: vi.fn().mockResolvedValue({}),
    unlockEvent: vi.fn(),
    getCalendars: vi.fn().mockImplementation(async () => ({
      data: { payload: [{ id: 'cal-1' }] },
    })),
    getInvitation: vi.fn(),
    getConfirmationTemplate: vi
      .fn()
      .mockResolvedValue({ data: { template: null } }),
    createEvent: vi.fn(),
    updateEvent: vi.fn(),
  },
}));

const DialogStub = {
  template: '<div><slot /></div>',
  emits: ['confirm', 'close'],
  methods: { open() {}, close() {} },
};

const mountModal = (stubs = {}) =>
  shallowMount(EventModal, {
    props: { connections: [{ id: 1, email: 'a@b.c' }], calendars: [] },
    global: {
      plugins: [VueDOMPurifyHTML],
      mocks: { $t: key => key },
      renderStubDefaultSlot: true,
      stubs: {
        InvitationEditor: false,
        Dialog: DialogStub,
        TabBar: true,
        ...stubs,
      },
    },
  });

const newAppointment = {
  defaults: {
    connectionId: '1',
    calendarId: 'cal-1',
    startIso: '2030-01-15T10:00:00-05:00',
    contactId: 5,
    contactName: 'ana pérez',
    contactEmail: 'ana@example.test',
  },
};

const existing = (extra = {}) => ({
  mode: 'edit',
  event: {
    id: 'e1',
    summary: 'Consulta',
    start: '2030-01-15T10:00:00-05:00',
    end: '2030-01-15T10:30:00-05:00',
    connection_id: 1,
    calendar_id: 'cal-1',
    contact: { id: 5, name: 'ana pérez', email: 'ana@example.test' },
    ...extra,
  },
  defaults: {},
});

const preview = async wrapper => {
  const google = wrapper.findComponent(
    '[data-testid="send-google-invitation"]'
  );
  if (google.exists() && !google.props('modelValue')) {
    google.vm.$emit('update:modelValue', true);
    await flushPromises();
  }
  if (!wrapper.find('[data-testid="invitation-preview"]').exists()) {
    await wrapper
      .get('[data-testid="message-preview-toggle"]')
      .trigger('click');
    await flushPromises();
  }
  return wrapper.get('[data-testid="invitation-preview"]').text();
};
const edit = async wrapper => {
  await preview(wrapper);
  if (
    wrapper
      .get('[data-testid="invitation-expand"]')
      .attributes('aria-expanded') === 'false'
  ) {
    await wrapper.get('[data-testid="invitation-expand"]').trigger('click');
  }
};
const save = async wrapper => {
  wrapper.findComponent(DialogStub).vm.$emit('confirm');
  await flushPromises();
};
const textarea = wrapper =>
  wrapper.findComponent({ name: 'WootMessageEditor' });

describe('EventModal invitation text', () => {
  it('keeps edits local when opening the editor, scrolling, blurring and opening a second preview dialog', async () => {
    const FormDialog = {
      name: 'Dialog',
      template:
        '<form @submit.prevent="$emit(\'confirm\')"><slot /><slot name="footer" /></form>',
      methods: { open() {}, close() {} },
    };
    const wrapper = mountModal({
      Dialog: FormDialog,
      Button: false,
      VariablePicker: true,
    });
    await wrapper.vm.open(existing());
    await flushPromises();
    CalendarAPI.updateEvent.mockClear();
    CalendarAPI.createEvent.mockClear();
    expect(wrapper.find('[data-testid="invitation-section"]').exists()).toBe(
      false
    );
    await preview(wrapper);
    const expand = wrapper.get('[data-testid="invitation-expand"]');
    expect(expand.attributes('type')).toBe('button');
    expand.element.click();
    await flushPromises();
    expect(
      wrapper
        .getComponent({ name: 'VariablePicker' })
        .props('bindings')
        .map(binding => binding.name)
    ).toEqual(INVITATION_TOKENS);
    await wrapper.get('[data-testid="invitation-section"]').trigger('scroll');
    textarea(wrapper).vm.$emit('update:modelValue', 'Unsaved invitation');
    await wrapper.get('[data-testid="invitation-section"]').trigger('blur');
    await wrapper
      .get('[data-testid="message-preview-toggle"]')
      .trigger('click');
    await flushPromises();
    expect(wrapper.findAllComponents({ name: 'Dialog' })).toHaveLength(3);
    expect(CalendarAPI.updateEvent).not.toHaveBeenCalled();
    expect(CalendarAPI.createEvent).not.toHaveBeenCalled();
    wrapper.unmount();
  });

  beforeEach(() => {
    CalendarAPI.getCalendars.mockResolvedValue({
      data: { payload: [{ id: 'cal-1' }] },
    });
    CalendarAPI.getInvitation.mockReset();
    CalendarAPI.createEvent.mockReset();
    CalendarAPI.updateEvent.mockReset();
    CalendarAPI.getInvitation.mockResolvedValue({
      data: {
        template: null,
        default_template:
          'Hola {{primer_nombre}}, tu cita con {{agente}} es el {{fecha}} a las {{hora}}.\nLugar: {{direccion}}',
        location: '',
      },
    });
    CalendarAPI.createEvent.mockResolvedValue({ data: { payload: {} } });
    CalendarAPI.updateEvent.mockResolvedValue({ data: { payload: {} } });
  });

  it('labels the rich invitation editor group', async () => {
    const wrapper = mountModal();
    await wrapper.vm.open(newAppointment);
    await flushPromises();
    await edit(wrapper);
    const group = wrapper.get(
      '[data-testid="invitation-section"] [role="group"]'
    );
    expect(
      wrapper
        .get('#' + group.attributes('aria-labelledby').replaceAll(':', '\\:'))
        .text()
    ).toBe('CALENDAR_INVITATION.TEXT_LABEL');
    wrapper.unmount();
  });

  it('keeps the editor in a separate dialog opened from preview', async () => {
    const wrapper = mountModal();
    await wrapper.vm.open(newAppointment);
    await flushPromises();
    expect(wrapper.find('[data-testid="invitation-expand"]').exists()).toBe(
      false
    );
    expect(textarea(wrapper).exists()).toBe(false);
    await preview(wrapper);
    expect(textarea(wrapper).exists()).toBe(false);
    await edit(wrapper);
    expect(textarea(wrapper).props()).toMatchObject({
      channelType: 'Context::Default',
      enableSuggestions: false,
      focusOnMount: false,
    });
    textarea(wrapper).vm.$emit('update:modelValue', 'Custom text');
    await flushPromises();
    expect(wrapper.find('[data-testid="invitation-custom"]').exists()).toBe(
      true
    );
    wrapper.findAllComponents(DialogStub).at(-1).vm.$emit('close');
    wrapper.findAllComponents(DialogStub).at(-2).vm.$emit('close');
    await flushPromises();
    expect(textarea(wrapper).exists()).toBe(false);
    expect(wrapper.find('[data-testid="invitation-custom"]').exists()).toBe(
      false
    );
    await wrapper.vm.open(newAppointment);
    await flushPromises();
    expect(wrapper.find('[data-testid="invitation-preview"]').exists()).toBe(
      false
    );
    wrapper.unmount();
  });

  it("shows the account's text with the values of this appointment", async () => {
    const wrapper = mountModal();
    await wrapper.vm.open(newAppointment);
    await flushPromises();

    expect(await preview(wrapper)).toBe(
      'Hola Ana, tu cita con Pablo es el martes 15 de enero a las 10:00.'
    );
  });

  it('follows the time when it changes, and leaves out the address nobody wrote', async () => {
    const wrapper = mountModal();
    await wrapper.vm.open(newAppointment);
    await flushPromises();

    wrapper.vm.$.setupState.time = '11:30';
    wrapper.vm.$.setupState.date = '2030-01-16';
    await flushPromises();

    expect(await preview(wrapper)).toContain(
      'miércoles 16 de enero a las 11:30'
    );
    expect(await preview(wrapper)).not.toContain('Lugar');
  });

  it('sends nothing about the text while the appointment keeps the account text', async () => {
    const wrapper = mountModal();
    await wrapper.vm.open({
      mode: 'edit',
      ...newAppointment,
      defaults: { ...newAppointment.defaults },
    });
    await flushPromises();
    wrapper.vm.$.setupState.summary = 'Consulta';
    await flushPromises();

    await save(wrapper);

    expect(CalendarAPI.createEvent).toHaveBeenCalledTimes(1);
    expect(CalendarAPI.createEvent.mock.calls[0][0]).not.toHaveProperty(
      'description'
    );
  });

  it('sends the text the agent wrote, with its variables, and shows it filled in', async () => {
    const wrapper = mountModal();
    await wrapper.vm.open(newAppointment);
    await flushPromises();
    wrapper.vm.$.setupState.summary = 'Consulta';

    await edit(wrapper);
    textarea(wrapper).vm.$emit(
      'update:modelValue',
      ' Trae tu cédula, {{nombre}} '
    );
    await flushPromises();
    expect(await preview(wrapper)).toBe('Trae tu cédula, ana pérez');

    await save(wrapper);
    expect(CalendarAPI.createEvent.mock.calls[0][0]).toMatchObject({
      description: 'Trae tu cédula, {{nombre}}',
    });
  });

  it('shows the text an appointment already has and keeps sending it', async () => {
    const wrapper = mountModal();
    await wrapper.vm.open(
      existing({ invitation_text: 'Texto propio {{hora}}' })
    );
    await flushPromises();

    await edit(wrapper);
    expect(textarea(wrapper).props('modelValue')).toBe('Texto propio {{hora}}');
    expect(await preview(wrapper)).toBe('Texto propio 10:00');

    await save(wrapper);
    expect(CalendarAPI.updateEvent.mock.calls[0][1]).toMatchObject({
      description: 'Texto propio {{hora}}',
    });
  });

  it("goes back to the account's text and clears the one it had", async () => {
    const wrapper = mountModal();
    await wrapper.vm.open(existing({ invitation_text: 'Texto propio' }));
    await flushPromises();

    await edit(wrapper);
    await wrapper
      .get('[data-testid="invitation-use-account"]')
      .trigger('click');
    expect(await preview(wrapper)).toContain('Hola Ana');

    await save(wrapper);
    expect(CalendarAPI.updateEvent.mock.calls[0][1]).toMatchObject({
      description: '',
    });
  });

  it('does not send the text of an existing appointment that never had its own', async () => {
    const wrapper = mountModal();
    await wrapper.vm.open(existing());
    await flushPromises();

    await save(wrapper);

    expect(CalendarAPI.updateEvent.mock.calls[0][1]).not.toHaveProperty(
      'description'
    );
  });
});
