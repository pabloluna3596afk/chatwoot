# Payphone tokenization: data and security (PR2)

This change provides internal storage only. It has no enrollment endpoint, UI,
provider request, charge, billing cycle, attempt, scheduler or webhook. Manual
Cajita payments retain their existing flow and `Payphone::TokenCipher`.

## Data and authorization

`PayphoneConsent` records an actor, account, originating payment, purpose,
acceptance date and the SHA-256 digest/version of an externally retained consent
text. `save_card` and `recurring` are separate affirmative decisions; neither
implies the other. The text archive and approved legal wording are prerequisites
for enrollment in a later PR. Do not store personal data in the version or text.

`PayphonePaymentMethod` holds one active credential per account (enforced by a
partial unique index), the storage consent, environment and store. The originating
payment and consenting actor are reached through the consent. Token and holder
name, document, email and phone are non-deterministically encrypted. PAN and CVV
have no storage fields. No historical payment is modified or migrated.

`PayphoneBillingMandate` separately binds recurring consent, account, method,
plan, accepted total in USD and a 30-day interval. It does not schedule anything.
This is an internal authorization record, not evidence that a provider contract
or legal mandate has been approved. A later enrollment flow must supply verified
holder authorization, approved payment/token binding and versioned legal texts.

The shared server entry is `Payphone::TokenizationAccess#payment_methods`.
It checks current account administrator membership (including Enterprise users;
a custom role or Super Admin status alone grants no access), the exact environment
switch `PAYPHONE_TOKENIZATION_ENABLED=true`, all three encryption settings,
enabled and valid manual Payphone configuration, the test account allowlist and
provider eligibility (Shopify and active Stripe subscriptions excluded). It
returns an account-scoped relation. Future callers must use this entry and IDs;
never pass tokens or holder data to jobs, Redis, URLs, traces or browser clients.
Direct model use is trusted server code, not an authorization boundary.

The switch is absent/off by default, has no settings screen and does not alter
manual payments. Do not enable it in production with this PR: provider approval,
token binding, legal wording and the future enrollment implementation are missing.

## Key provisioning and backup

Provision the following as deployment secrets, outside the repository and DB:

1. `ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY`
2. `ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY`
3. `ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT`

Use Rails' encryption key generation tooling in an authorized secure environment.
Do not paste generated values into terminal history, tickets, logs or this file.
Keep a restricted, separately backed-up key inventory with key versions and the
backups they decrypt. Preserve `SECRET_KEY_BASE` and the existing installation
token mechanism. The provider's future holder-protocol key is a different secret.

The application can boot without these settings while the function is off.
New encrypted fields always declare `encrypts`, even without keys; a lazy key
provider rejects encryption/decryption if any setting is absent. There is no
plaintext fallback even when global legacy support is enabled. Wrong keys,
corruption and legacy plaintext raise decryption errors. Do not rescue these as
missing cards, re-encrypt unknown plaintext or log failing attribute values.

Provisioning these global Rails settings also affects existing conditional
encryption and MFA consumers. Operators must inventory those consumers and test
their current data before deployment. PR2 does not change global encryption
configuration or silently generate keys during startup.

## Rotation and restoration

Rails' key provider supports multiple keys: retain old keys for reading and use
the new last key for writing. The current environment loader accepts one primary
key string, not a JSON list. Do not place a JSON array into that environment value.
For a rotation maintenance session, provide a scoped Rails encryption context
with `ActiveRecord::Encryption::DerivedSecretKeyProvider.new([old_key, new_key])`
using secrets supplied through the approved secret store. Keep salt and derivation
settings unchanged. Stop enrollment/writes, re-encrypt each credential with Rails'
`encrypt` in that context and verify a reload with the new key alone before
switching the deployment primary key and restarting all processes. Coordinate
other encrypted consumers; do not remove their old key while they still need it.
No automatic rotation job is included.

Test restoration in an isolated database with matching secret versions before
retiring any key. Load schema, restore ciphertext, verify credentials by comparing
in memory without printing them, and verify revoked rows have NULL credential
columns and revoked mandates. Keep the switch off during restore. A backup from
before withdrawal contains an old usable credential: replay the separately
retained withdrawal ledger before enabling any future enrollment/charge flow.
If the ledger is unavailable, invalidate restored methods and mandates and
require new consent; never silently resurrect credentials from an old backup.
Key loss is not fixed by changing `SECRET_KEY_BASE`: withdraw locally and require
new enrollment. Backups remain sensitive even after live-row deletion.

## Withdrawal and retention

`TokenizationAccess#revoke!(id:)` always requires current account admin membership
and an account-owned ID. It remains available when the feature/provider is off or
keys have been lost. Under the account lock, one transaction revokes active
mandates and their recurrence consents, revokes the storage consent and sets all
credential columns to SQL NULL without decrypting them. Repetition is idempotent;
revoked methods and mandates cannot reactivate through validated updates.
Evidence stays separate and contains IDs, consent purpose/digest/version and
timestamps, not the holder or credential. Financial history stays intact.

This is local withdrawal, not remote provider deletion or a refund. No legal
retention period is invented here. The owner must approve evidence/backups
retention, access and deletion policies before enrollment. Record each withdrawal
in the restricted operational ledger used for restore. There is no enrollment UI
or public withdrawal endpoint in PR2.

## Logs, errors and return URL

Rails filters token variants (including `ctoken`/`cardToken`), PAN/CVV/CVC,
cardholder fields and the new holder fields. Automatic encrypted attribute
inspection also redacts credentials. Internal model serialization has a fixed
allowlist of ID, account ID and timestamps, ignoring `include`, `only` and
`methods` expansion. No new controller renders these records. Do not use raw
`attributes`, query results or exception locals as response/log payloads.

`/payphone/response` does not read, save or trust `ctoken`. It redirects to the
existing clean billing URL, sets `Referrer-Policy: no-referrer` and `no-store`,
including error responses. Only that return uses this policy, preserving Cajita's
origin/referrer behavior elsewhere. Sentry error and transaction hooks strip the
return's request query/body/headers and navigation breadcrumbs, including Rails'
accepted trailing slashes, repeated slashes and format suffixes. Matching uses
the normalized return path; other routes retain their telemetry and PII settings.

Application filters cannot sanitize access logs already written by a proxy/CDN,
browser history or a provider. Before accepting any tokenized return, configure
those systems to omit/redact the return query, Referer and body, disable capture
of response/request bodies and locals for credential operations, and verify with
synthetic markers at every hop. This infrastructure verification is pending;
do not enable enrollment without it. Never log raw provider responses.

## Verification and deployment

Apply additive migration `20261201120000` before the data layer is used. Rollback
of code leaves tables and keys available; migration down is for empty isolated
verification, not deletion of enrolled production data. No backfill is needed.
The schema is generated by Rails from an isolated DB. Use `docs/TESTING.md` and a
dedicated database for tests, never `db:test:prepare` on the real database.

Focal specs exercise ciphertext, nondeterminism, reload/restore, key rotation,
missing/wrong keys, plaintext rejection, membership, provider/config gates,
account isolation, withdrawal without keys and return/telemetry redaction. Run
the existing Payphone suites as the manual payment regression check. No real
provider contract, legal text, proxy deployment, charge or production key was
validated by these tests.
