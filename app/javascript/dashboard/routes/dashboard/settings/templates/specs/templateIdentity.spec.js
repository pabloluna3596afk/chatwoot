import { consolidateTemplateRows } from '../templateDrafts';

const inboxes = [
  { id: 1, name: 'First', provider_config: { business_account_id: 'waba-1' } },
  { id: 2, name: 'Second', provider_config: { business_account_id: 'waba-2' } },
];
const source = {
  id: 10,
  name: 'cita_confirmacion',
  language: 'es',
  definition: {},
  lock_version: 0,
};
const submission = {
  revision: 0,
  status: 'submitted',
  waba_id: 'waba-1',
  name: source.name,
  language: 'es',
  remote_id: 'remote-1',
  remote_status: 'PENDING',
};
const copy = {
  ...source,
  id: 13,
  source_draft_id: 10,
  waba_id: 'waba-1',
  submissions: [submission],
};
const mirror = {
  id: 'remote-1',
  name: source.name,
  language: 'es',
  status: 'PENDING',
  inboxes: [inboxes[0]],
};

it('keeps the source distinct and consolidates only the same WABA/name/language destination', () => {
  const otherWaba = { ...mirror, id: 'remote-2', inboxes: [inboxes[1]] };
  const otherLanguage = { ...mirror, id: 'remote-en', language: 'en' };
  const rows = consolidateTemplateRows(
    [source, copy],
    [mirror, otherWaba, otherLanguage],
    inboxes
  );
  expect(rows).toHaveLength(4);
  expect(rows[0]).toMatchObject({ id: 10, isLocalDraft: true });
  expect(rows[1]).toMatchObject({
    id: 13,
    source_draft_id: 10,
    remoteStatus: 'PENDING',
  });
  expect(rows).toContain(otherWaba);
  expect(rows).toContain(otherLanguage);
});

it('uses the synced approval status without losing the editable local copy', () => {
  const rows = consolidateTemplateRows(
    [copy],
    [{ ...mirror, status: 'APPROVED' }],
    inboxes
  );
  expect(rows).toHaveLength(1);
  expect(rows[0]).toMatchObject({
    id: 13,
    isLocalDraft: true,
    remoteStatus: 'APPROVED',
  });
});

it.each([
  { ...copy, submissions: [] },
  { ...copy, lock_version: 1 },
  { ...copy, submissions: [{ ...submission, remote_id: 'different' }] },
  { ...copy, submissions: [{ ...submission, waba_id: 'waba-2' }] },
  { ...copy, submissions: [{ ...submission, language: 'en' }] },
])(
  'does not attribute an installed approval to an unproven draft revision: %j',
  draft => {
    const installed = { ...mirror, status: 'APPROVED' };
    const rows = consolidateTemplateRows([draft], [installed], inboxes);
    expect(rows).toHaveLength(2);
    expect(rows[0].remoteTemplate).toBeUndefined();
    expect(rows[0].remoteStatus).not.toBe('APPROVED');
    expect(rows[1]).toBe(installed);
  }
);
