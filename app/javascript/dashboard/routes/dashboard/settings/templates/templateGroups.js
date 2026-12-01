import { PLATFORMS } from 'dashboard/services/TemplateConstants';
import { currentSubmission } from './templateDrafts';

// Display grouping is not an identity association. Never use names to merge records.
const remoteIdentity = item => {
  if (item.isLocalDraft) {
    const submission = currentSubmission(item);
    if (
      submission?.waba_id !== item.waba_id ||
      submission?.language !== item.language
    )
      return null;
    const remoteId = submission?.remote_id;
    return remoteId && item.waba_id && item.language
      ? JSON.stringify([
          PLATFORMS.WHATSAPP,
          item.waba_id,
          remoteId,
          item.language,
        ])
      : null;
  }
  const waba = item.inboxes?.[0]?.provider_config?.business_account_id;
  return item.id && waba && item.language
    ? JSON.stringify([item.platform, waba, item.id, item.language])
    : null;
};

export const groupTemplateRows = records => {
  const groups = new Map();
  records.forEach(item => {
    // Unnamed drafts remain individually addressable.
    const key = JSON.stringify([item.name || item.key, item.language]);
    if (!groups.has(key)) groups.set(key, { ...item, key, members: [] });
    groups.get(key).members.push(item);
  });
  return [...groups.values()].map(group => {
    const locals = group.members.filter(item => item.isLocalDraft);
    const remotes = group.members.filter(item => !item.isLocalDraft);
    const associated = new Set();
    const members = locals.map(item => {
      const identity = remoteIdentity(item);
      const candidates = identity
        ? remotes.filter(remote => remoteIdentity(remote) === identity)
        : [];
      // An ambiguous local association also remains separate.
      const uniqueLocal =
        identity &&
        locals.filter(local => remoteIdentity(local) === identity).length === 1;
      const mirror =
        uniqueLocal && candidates.length === 1 ? candidates[0] : null;
      if (mirror) associated.add(mirror.key);
      return { ...item, mirror };
    });
    return {
      ...group,
      members: [
        ...members,
        ...remotes.filter(item => !associated.has(item.key)),
      ],
    };
  });
};

export const appointmentAvailability = (item, data) => {
  if (!item.isLocalDraft || !item.waba_id || !data) return null;
  const destinations = Object.values(data.results || {}).flatMap(
    result => result.destinations || []
  );
  const matches = destinations.filter(
    destination =>
      destination.draft_id === item.id &&
      destination.waba_id === item.waba_id &&
      data.effective_language === item.language
  );
  if (!matches.length) return null;
  return matches.every(destination => destination.state === 'usable')
    ? 'READY'
    : 'NOT_READY';
};

export const templateOrigin = item => {
  if (!item.isLocalDraft) return 'META';
  return item.source_draft_id || item.source_remote_id ? 'COPY' : 'SOURCE';
};

export const templateInboxLabel = item => {
  const numbers = new Map();
  (item.inboxes || []).forEach(inbox => {
    const key = inbox.phone_number || inbox.id;
    if (!numbers.has(key)) {
      numbers.set(
        key,
        [inbox.name, inbox.phone_number].filter(Boolean).join(' \u00b7 ')
      );
    }
  });
  return [...new Set(numbers.values())].join(', ') || item.waba_id;
};
