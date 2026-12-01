import {
  groupTemplateRows,
  appointmentAvailability,
  templateOrigin,
  templateInboxLabel,
} from '../templateGroups';
import { PLATFORMS } from 'dashboard/services/TemplateConstants';

const source = {
  key: 'draft-1',
  id: 1,
  name: 'appointment',
  language: 'es',
  isLocalDraft: true,
};
const copy = {
  ...source,
  key: 'draft-2',
  id: 2,
  source_draft_id: 1,
  waba_id: 'A1',
  lock_version: 0,
  submissions: [
    { revision: 0, remote_id: 'remote-1', waba_id: 'A1', language: 'es' },
  ],
};
const remote = {
  key: 'remote-1',
  id: 'remote-1',
  name: 'appointment',
  language: 'es',
  platform: PLATFORMS.WHATSAPP,
  inboxes: [{ provider_config: { business_account_id: 'A1' } }],
  status: 'APPROVED',
};

describe('template display grouping', () => {
  it('groups name and language while retaining source and exact destination identity', () => {
    const groups = groupTemplateRows([source, copy, remote]);
    expect(groups).toHaveLength(1);
    expect(groups[0].members).toHaveLength(2);
    expect(groups[0].members[1].mirror).toEqual(remote);
    expect([source, copy, remote].map(templateOrigin)).toEqual([
      'SOURCE',
      'COPY',
      'META',
    ]);
  });

  it.each([
    { id: 'different' },
    { language: 'en' },
    { platform: PLATFORMS.TWILIO },
    { inboxes: [{ provider_config: { business_account_id: 'A2' } }] },
  ])('does not merge a homonym with different identity %j', changes => {
    const groups = groupTemplateRows([copy, { ...remote, ...changes }]);
    expect(groups.flatMap(group => group.members)).toHaveLength(2);
    expect(groups[0].members[0].mirror).toBeNull();
  });

  it('does not associate generic duplicates through their source remote id', () => {
    const duplicate = { ...copy, submissions: [], source_remote_id: remote.id };
    expect(groupTemplateRows([duplicate, remote])[0].members).toHaveLength(2);
  });

  it('keeps the historical remote separate when the current revision has no remote identity', () => {
    const revised = {
      ...copy,
      lock_version: 1,
      submissions: [
        ...copy.submissions,
        { revision: 1, status: 'failed', waba_id: 'A1', language: 'es' },
      ],
    };
    const groups = groupTemplateRows([revised, remote]);
    expect(groups[0].members).toHaveLength(2);
    expect(groups[0].members[0].mirror).toBeNull();
  });

  it('keeps ambiguous local associations separate and unnamed drafts addressable', () => {
    const groups = groupTemplateRows([
      copy,
      { ...copy, id: 3, key: 'draft-3' },
      remote,
    ]);
    expect(groups[0].members).toHaveLength(3);
    expect(groups[0].members.every(item => !item.mirror)).toBe(true);
    expect(
      groupTemplateRows([
        source,
        { ...source, key: 'draft-4', name: null },
        { ...source, key: 'draft-5', name: null },
      ])
    ).toHaveLength(3);
  });

  it('uses appointment destination checks, never APPROVED alone, for availability', () => {
    expect(appointmentAvailability(copy, null)).toBeNull();
    const data = {
      effective_language: 'es',
      results: {
        confirmation: {
          destinations: [{ draft_id: 2, waba_id: 'A1', state: 'incompatible' }],
        },
      },
    };
    expect(appointmentAvailability(copy, data)).toBe('NOT_READY');
    data.results.confirmation.destinations[0].state = 'usable';
    expect(appointmentAvailability(copy, data)).toBe('READY');
    expect(
      appointmentAvailability({ ...copy, waba_id: 'A2' }, data)
    ).toBeNull();
    expect(
      appointmentAvailability({ ...copy, language: 'en' }, data)
    ).toBeNull();
  });
});

describe('template inbox display', () => {
  it('shows a number once, retaining its first inbox name and omitting duplicate names', () => {
    expect(
      templateInboxLabel({
        inboxes: [
          { id: 1, name: 'Sales', phone_number: '+100' },
          { id: 2, name: 'Support', phone_number: '+200' },
          { id: 3, name: 'Inbox', phone_number: '+100' },
          { id: 4, name: 'Inbox', phone_number: '+200' },
          { id: 2, name: 'Support', phone_number: '+200' },
        ],
      })
    ).toBe('Sales \u00b7 +100, Support \u00b7 +200');
  });

  it('retains destinations without a phone and the WABA when no inbox is present', () => {
    expect(templateInboxLabel({ inboxes: [{ id: 1, name: 'Sales' }] })).toBe(
      'Sales'
    );
    expect(templateInboxLabel({ inboxes: [], waba_id: 'waba-a' })).toBe(
      'waba-a'
    );
  });
});
