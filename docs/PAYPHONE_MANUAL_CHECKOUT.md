# Manual Payphone checkout

An order expires exactly 15 minutes after its original `created_at`.
`PayphonePayment::ORDER_TTL` governs reuse, confirmation and expiration jobs;
the API returns the original `expires_at` alongside the payment snapshot.
Reopening checkout reuses that snapshot only before this deadline. It never
changes the order's creation time or grants another 15 minutes. At the deadline
the order cannot be reused or confirmed locally, even if the expiration job has
not run yet.

This local deadline does not restart or extend the provider's form or confirmation
windows. A late return or a locally expired order does not prove that no external
charge occurred. Such cases require provider reconciliation; this change does
not add automatic retries, extend a provider window or weaken Confirm validation.

Receipts and billing notices created by this version persist delivery intent in
the payment's existing `status_history`. The retry job recovers pending delivery
every five minutes; it never calls Confirm or grants another paid period. Old
history entries without delivery intent are not resent automatically. Superseded
billing notices are marked cancelled; receipts remain deliverable after renewal.
Delivery errors propagate instead of being swallowed by the base mailer.

Successful delivery is recorded after the mail transport returns. As with SMTP
generally, a process crash after the transport accepts a message but before the
database commits leaves an ambiguous delivery: retry may duplicate that email.
The database lock prevents concurrent sends and ordinary successful job retries
do not resend. Exactly-once delivery across that crash window requires an
idempotent mail provider, which the current SMTP transport does not supply.

Billing ownership uses existing account internal attributes. New approvals name
the owning payment. Administrative plan changes relinquish that ownership and
append their actor, date and old/new plan IDs. Existing accounts without ownership
metadata are recognized only when their plan and billing anchor match the latest
paid period; no backfill changes an existing plan or balance.
