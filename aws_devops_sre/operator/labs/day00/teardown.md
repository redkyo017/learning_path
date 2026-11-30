# Day 0 teardown

Nothing from Day 0 bills by the hour, so there is nothing to destroy at the end of the day.

## The budget (end of the whole track only)

Keep it while you use the labs. When you finish the track:

```sh
aws budgets delete-budget --account-id YOUR_ACCOUNT_A_ID --budget-name opslab-budget --profile opslab-a
```

If you made a budget in B, delete it the same way with B's account ID and profile. Use your own account ID and profile; this is a learner command, not a lab script. Confirm with `aws budgets describe-budgets --account-id YOUR_ACCOUNT_A_ID --profile opslab-a`.

## Account B (only if you created it)

Do not hurry. Closing a member account is slow, it counts toward your account limit for about 90 days after closing, and the two AWS pages on the right order differ.
Read both before acting:

- [Closing a member account](https://docs.aws.amazon.com/organizations/latest/userguide/orgs_manage_accounts_close.html)
- [Knowledge-centre article: remove first, then close](https://repost.aws/knowledge-center/control-tower-account-quota-error)
- [Removing a member account](https://docs.aws.amazon.com/organizations/latest/userguide/orgs_manage_accounts_remove.html) (4-day minimum age, payment method and contact details needed)

Leaving B in place between sessions is allowed. What an empty account costs on its own: check (no page read); the budget in B (`./day00/create-budget.sh B YOUR_EMAIL`) is your alarm there. No script here closes or removes accounts.
After a track-end `./down.sh --all`, run `./verify-teardown.sh`.
