# WhatsApp quick setup

Quick setup opens Meta signup directly, without an access request. It requires
a configured WhatsApp app ID and, on Cloud, the account flag
`whatsapp_embedded_signup_inbox_creation`. Accounts without eligibility see guided
manual setup. The installation restriction on Meta inbox creation still applies.
Self-hosted installations keep their existing eligibility rules.

The flag is enabled by default in `config/features.yml` and is a base flag in
`Plans::AccountFeatureSync`, independent of the assigned plan. Its existing bit
position is unchanged. No migration is required.

For an existing installation, run the data task after deploying the code. It also
updates only this flag in `ACCOUNT_LEVEL_FEATURE_DEFAULTS`, since normal config
reconciliation preserves previously stored defaults. Other defaults, flags and
account metadata are preserved.

```sh
# Preview: default dry run, no writes
bundle exec rake whatsapp:enable_quick_setup
# Explicit preview (the task reports affected accounts)
DRY_RUN=true bundle exec rake whatsapp:enable_quick_setup
# Apply after reviewing the preview; repeatable
DRY_RUN=false bundle exec rake whatsapp:enable_quick_setup
```

Run these commands inside the Rails container for Docker deployments, for example
`docker exec <rails-container> bundle exec rake whatsapp:enable_quick_setup`.
To apply, add `-e DRY_RUN=false` before the container name.
Only the exact value `DRY_RUN=false` enables writes. Rake's native `--dry-run`
skips task execution entirely; omit it to see the account preview.

Legacy Cloud/Shopify billing without `plan_id` retains its existing plan rules;
its reconciliation can disable this flag again. The supported ChatHub plan path
uses `Plans::AccountFeatureSync` and keeps it enabled across plan changes.

To review the screen, open Settings → Inboxes → Add inbox → WhatsApp. With a
configured app and an eligible account, select WhatsApp Cloud to see **Connect
with WhatsApp Business** and the manual setup link. On Cloud with the account
flag off, the card describes manual setup and opens the guided manual flow.
Neither screen offers **Request access**.
