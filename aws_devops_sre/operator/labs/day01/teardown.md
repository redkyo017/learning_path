# Day 1 teardown

Order matters: Terraform first (it knows what it created), then the scripts.

```sh
cd aws_devops_sre/operator/labs
./day01/drill-tf.sh lock destroy
./day01/drill-tf.sh lock bucket-delete
./day01/drill-tf.sh import destroy
./day01/role-drill.sh delete
rm -f day01/drill/import/generated.tf day01/drill/import/terraform.tfstate day01/drill/import/terraform.tfstate.backup
```

- `import destroy` deletes the imported role; `role-drill.sh delete` then reports it as not present. Both are safe to rerun.
- `lock bucket-delete` asks first, then empties and deletes the drill bucket (a bucket that is already gone is reported and skipped; `lock destroy` with no bucket says there is nothing to destroy). It must be gone: `verify-teardown.sh` reports S3 buckets that carry the name prefix.
- The `base` layer stays up on purpose (about $0, and Day 2 needs it). It is removed at the end of the track with `./down.sh --all`.

Check:

```sh
./verify-teardown.sh --allow-edge
```

Expect no leftover bucket (the script does not look at IAM roles: trust `role-drill.sh delete` and `inventory.sh`, or `aws iam list-roles`). If you stop here for the day with `base` up, that is the intended state.
If a drill command was interrupted, run the same command again. Every step above is safe to repeat: a missing bucket, an empty state or an absent role is reported and skipped. If you already ran `lock bucket-delete`, skip `lock destroy` (the state went with the bucket).
