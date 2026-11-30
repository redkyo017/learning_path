# Brief 01 - Identity, accounts, Terraform baseline (feeds Day 0 and Day 1)

Retrieved 2026-11-29 through the AWS Knowledge MCP, WebFetch and a local `terraform init` + `terraform providers schema -json` against `hashicorp/aws 6.74.0` (Terraform CLI 1.16.1, darwin_arm64). Only text a page returned is recorded. "check" = no page read settled it. Account IDs are placeholders: A = `111111111111`, B = `222222222222`.

Skills retrieved: `aws-iam` (SKILL.md, `references/aws-iam-role-management.md`, `references/common-pitfalls.md`). Skill text has no public URL; rows that rest only on it say "(skill)" or "page not read" next to the URL of the AWS page the skill cites.

## 1. Recommendations

| # | Recommendation | Why (what the page says) | URL |
|---|---|---|---|
| R1 | Day 0 doctor stops the learner before creating B if A is on the Free plan, and says the plan flips to paid. | "Free account plans will automatically upgrade to paid plan if you join AWS Organizations ..." Free plan also "ends after six months or when your credits are fully used" and then the account closes. | https://docs.aws.amazon.com/awsaccountbilling/latest/aboutv2/free-tier-plans.html |
| R2 | Create B from A with `CreateAccount` so the `OrganizationAccountAccessRole` exists; do not invite an existing account unless the learner builds the role. | Role is created automatically by console/CLI/`CreateAccount`; "doesn't automatically create this role in invited member accounts". | https://docs.aws.amazon.com/organizations/latest/userguide/orgs_manage_accounts_access-cross-account-role.html |
| R3 | Give the learner's A-side principal an explicit `sts:AssumeRole` allow on the exact B role ARN; do not rely on the B trust policy alone. | Both sides are required: source identity policy grants `sts:AssumeRole` on the role ARN, and the role trust policy names the source account or identity. | https://repost.aws/knowledge-center/iam-assume-role-error |
| R4 | Day 1 trust policy names a specific principal ARN, not `:root`, for the diagnosis role. | "If you reference :root ... you might allow more principals ... than you intended"; `:root` means principals in the account, not the root user. | https://aws.amazon.com/blogs/security/how-to-use-trust-policies-with-iam-roles/ |
| R5 | Do not use ExternalId in the same-learner A to B role; teach it as the third-party pattern only. | ExternalId is for roles used by a third party for several customers; console Switch Role cannot pass it. | https://docs.aws.amazon.com/IAM/latest/UserGuide/id_roles_common-scenarios_third-party.html |
| R6 | Profiles per role in `~/.aws/config` with `role_arn` + `source_profile`; no keys in files. | `role_arn` needs `source_profile` or `credential_source`; role config only in the config file. | https://docs.aws.amazon.com/sdkref/latest/guide/access-assume-role.html |
| R7 | `allowed_account_ids` on every Terraform provider block. | "List of allowed AWS account IDs to prevent you from mistakenly using an incorrect one"; conflicts with `forbidden_account_ids`. | https://raw.githubusercontent.com/hashicorp/terraform-provider-aws/v6.74.0/website/docs/index.html.markdown |
| R8 | Inventory script is read-only; do NOT call `resource-explorer-2 create-index` from it. | Resource Explorer needs an index per Region (and an aggregator index for cross-Region); creating it mutates the account. Use describe/list per service for the "map". | https://docs.aws.amazon.com/cli/latest/reference/resource-explorer-2/index.html |
| R9 | Say plainly: A as Organizations management account is a lab shortcut. | "Avoid deploying workloads to the organization's management account"; SCPs do not apply to it. | https://docs.aws.amazon.com/organizations/latest/userguide/orgs_best-practices_mgmt-acct.html |
| R10 | Diagnose a denied assume-role from CloudTrail `AssumeRole` events (acting account) before editing policies. | Event record carries `userIdentity`, `requestParameters.roleArn`, `roleSessionName`; Event history covers 90 days. | https://docs.aws.amazon.com/IAM/latest/UserGuide/cloudtrail-integration.html |
| R11 | Never put `iam:PassRole` on `Resource: "*"` in any lab policy (ECS task roles in Days 2+). | `PassRole` `*` plus create/update on a compute service (incl. ECS `RegisterTaskDefinition`) is privilege escalation. | https://docs.aws.amazon.com/IAM/latest/UserGuide/id_roles_use_passrole.html |

## 2. Real use cases

| Use case | Mechanism | URL |
|---|---|---|
| Central ops team reads a workload account without long-lived keys | Role in workload account trusting the ops account; assumed with temporary credentials | https://docs.aws.amazon.com/IAM/latest/UserGuide/tutorial_cross-account-with-roles.html |
| Incident "who changed this" | Look up `AssumeRole` + resource events in CloudTrail Event history by user name / role session name | https://repost.aws/knowledge-center/view-iam-history |
| Break-glass admin into a member account | `OrganizationAccountAccessRole`, full admin, trusts the management account | https://docs.aws.amazon.com/organizations/latest/userguide/orgs_manage_accounts_access-cross-account-role.html |
| Budget guardrail per training account | AWS Budgets alerts on actual or forecast, up to 10 emails and one SNS topic per alert | https://docs.aws.amazon.com/cost-management/latest/userguide/budgets-best-practices.html |
| Adopt hand-built resources into IaC | `import` block + `terraform plan -generate-config-out` | https://developer.hashicorp.com/terraform/language/import/generating-configuration |

## 3. Mechanics and defaults

| Topic | Fact (as the page states) | URL |
|---|---|---|
| CLI install, macOS | Installer script is "recommended"; installs for current user to `$HOME/.local/share/aws-cli` with a symlink in `$HOME/.local/bin`; `--system` goes to `/usr/local/aws-cli`; macOS 11+ supported for 2.21.0 onward. | https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html |
| CLI on Apple silicon | From v2.30.0 the macOS installers are universal binaries, run natively on Apple silicon and Intel, no Rosetta; "upgrade to the latest version to install native binaries". | https://aws.amazon.com/blogs/devops/introducing-universal-installers-for-aws-cli-v2-on-macos/ |
| Detecting an x86_64 `aws` on this Mac | No page read gives a detection command. check (candidate to verify locally: `uname -m`, `file "$(command -v aws)"`). Not AWS-sourced. | https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html |
| Who am I | `aws sts get-caller-identity` returns `UserId`, `Account`, `Arn` (example shows an IAM user ARN). Root ARN shape: check (not shown on the page read). | https://docs.aws.amazon.com/cli/latest/reference/sts/get-caller-identity.html |
| Profile keys | `role_arn`, `source_profile` XOR `credential_source`, optional `external_id`, `mfa_serial`, `role_session_name`, `duration_seconds`; role config lives only in the config file. | https://docs.aws.amazon.com/cli/v1/topic/config-vars.html |
| Role chaining | `source_profile` may itself be an assume-role profile; if static creds exist in a profile they take precedence. Chaining max session 1 hour (aws-iam skill). | https://docs.aws.amazon.com/sdkref/latest/guide/access-assume-role.html |
| `CreateAccount` | Async: returns `CreateAccountStatus` `State: IN_PROGRESS` and an Id (`car-...`). Default role name `OrganizationAccountAccessRole`, `IamUserAccessToBilling` default `ALLOW`. Polling command name: check. | https://docs.aws.amazon.com/organizations/latest/APIReference/API_CreateAccount.html |
| Console use of the role | Management-account user needs `sts:AssumeRole` on `arn:aws:iam::<member>:role/OrganizationAccountAccessRole`; optional MFA / source IP conditions. | https://docs.aws.amazon.com/organizations/latest/userguide/orgs_manage_accounts_access-cross-account-role.html |
| Trust principal forms | Account `:root`, a user ARN or a role ARN. Account principal lets any identity in that account assume IF it also has AssumeRole permission. | https://repost.aws/knowledge-center/iam-switch-role |
| Same-account vs cross-account | Same account: identity + resource policies are a union. Cross-account: allowed only if both the trusting and trusted account evaluations allow. | https://docs.aws.amazon.com/IAM/latest/UserGuide/reference_policies_evaluation-logic-cross-account.html |
| Role names | Role names are case sensitive when assuming. | https://docs.aws.amazon.com/IAM/latest/UserGuide/troubleshoot_roles.html |
| Session limits | Role chaining: max 1-hour session. Cross-account AssumeRole to an opt-in Region needs the TARGET account to enable the Region. | https://docs.aws.amazon.com/IAM/latest/UserGuide/best-practices.html (via `aws-iam` skill; page itself not read) |
| Root cannot switch roles | "You cannot switch to a role when you sign in as the AWS account root user." | https://docs.aws.amazon.com/IAM/latest/UserGuide/tutorial_cross-account-with-roles.html |
| Console role switching + ExternalId | Switch Role in the console cannot supply ExternalId; CLI/SDK can. | https://docs.aws.amazon.com/IAM/latest/UserGuide/tutorial_cross-account-with-roles.html |
| Service role trust | Trust principal must be the service that calls `sts:AssumeRole` at runtime; add `aws:SourceAccount` + `aws:SourceArn` when the service supports them. | https://docs.aws.amazon.com/IAM/latest/UserGuide/confused-deputy.html (cited by `aws-iam` role-management reference; page not read) |
| CloudTrail AssumeRole | `eventSource sts.amazonaws.com`, `eventName AssumeRole`, `requestParameters.roleArn`, `roleSessionName`; session actions show `arn:aws:sts::<acct>:assumed-role/<role>/<session>`. | https://docs.aws.amazon.com/IAM/latest/UserGuide/id_credentials_temp_control-access_monitor.html |
| CloudTrail handshake | `AcceptHandshake`/`DeclineHandshake` are logged in the ACTING account only, not the management account (aws-iam skill). | https://docs.aws.amazon.com/organizations/latest/userguide/orgs_manage_accounts_access.html (context only; claim from skill) |
| Budgets alerts | Actual alert fires once per period when threshold first reached; forecast alert can fire more than once; "approximately 5 weeks of usage data" needed before a forecast alert can trigger. | https://docs.aws.amazon.com/cost-management/latest/userguide/budgets-best-practices.html |
| Budget alert recipients | Up to 10 emails and one SNS topic per alert; SNS recipients must confirm the subscription email. | https://docs.aws.amazon.com/cost-management/latest/userguide/budgets-action-configure.html |
| Resource Explorer | Index per Region; designate one aggregator index to search all Regions; views in the aggregator Region cover all indexed Regions. | https://docs.aws.amazon.com/cli/latest/reference/resource-explorer-2/index.html |
| Tag Editor | Moved to Resource Explorer (blog 2026-11-02); search syntax `resourcetype:ec2:instance -tag.key:costcenter`; select up to 400 resources to tag. | https://aws.amazon.com/blogs/mt/tag-editor-moves-to-aws-resource-explorer-bulk-tag-resources-across-regions/ |

## 4. Quotas and limits

| Limit | Value | URL |
|---|---|---|
| Max accounts per organization (default) | 10; new accounts/organizations may start below 10; an invitation counts; a closed account counts until permanently closed. Only the management account can request an increase. | https://docs.aws.amazon.com/organizations/latest/userguide/orgs_reference_limits.html |
| Concurrent account creation / closure | 5 creates, 3 closes at once | https://docs.aws.amazon.com/general/latest/gr/ao.html |
| Accounts closable per 30 days | 250 (or 20 percent of members for larger orgs, up to 1000) | https://docs.aws.amazon.com/general/latest/gr/ao.html |
| Minimum age before removing a CREATED account | 4 days | https://docs.aws.amazon.com/organizations/latest/userguide/orgs_reference_limits.html |
| Invitation acceptance expiry / handshake expiry | 15 days / 30 days | https://docs.aws.amazon.com/general/latest/gr/ao.html |
| Closed account visibility | `CLOSED` label for up to 90 days, then permanently closed | https://docs.aws.amazon.com/organizations/latest/userguide/orgs_manage_accounts_close.html |
| Organizations API home Region | `us-east-1` for quotas via Service Quotas/CLI/SDK | https://docs.aws.amazon.com/organizations/latest/userguide/orgs_reference_limits.html |
| Managed policy versions | 5 (aws-iam skill) | https://docs.aws.amazon.com/IAM/latest/UserGuide/reference_iam-quotas.html (claim from skill; page not read) |
| CloudTrail Event history | past 90 days | https://repost.aws/knowledge-center/view-iam-history |
| PutMetricAlarm TPS (not Day 0/1) | see brief 09 | n/a |

## 5. Failure modes -> evidence -> fix

| Symptom | Evidence to read | Fix | URL |
|---|---|---|---|
| `AccessDenied` calling `AssumeRole` (A to B) | Source identity policy has no `sts:AssumeRole` on that ARN; or B trust policy lacks the A principal; CloudTrail `AssumeRole` event with error in the acting account | Add the allow statement on the source side AND the principal on the trust policy; name case and ARN exact | https://repost.aws/knowledge-center/iam-assume-role-error |
| Assume works for `:root` trust but fails for a user ARN | Trust `Principal` names a different user/role than the caller (`get-caller-identity` Arn) | Align principal with the actual caller ARN | https://repost.aws/knowledge-center/iam-switch-role |
| Trust condition blocks | `DateLessThan`, ExternalId, IP or tag conditions in trust policy; source identity required | Satisfy or remove condition; pass `--external-id` | https://docs.aws.amazon.com/IAM/latest/UserGuide/troubleshoot_roles.html |
| Role chain fails | Credentials from a previous session reused | Use fresh base credentials; chain max 1h | https://repost.aws/knowledge-center/iam-assume-role-error |
| Assume succeeds but action denied | Role permission policy missing action; cross-account resource also needs resource policy | Fix permission policy; for resources read cross-account evaluation | https://docs.aws.amazon.com/IAM/latest/UserGuide/reference_policies_evaluation-logic-cross-account.html |
| Role "has a policy that allows it" yet access denied | Page has a dedicated section; read it for SCP/boundary/session policy causes. Details: check (section listed in TOC, text not read) | read page | https://docs.aws.amazon.com/IAM/latest/UserGuide/troubleshoot_roles.html |
| `iam:PassRole` denied when creating ECS service/role-bound resource | Error text names `iam:PassRole` on the role ARN | Allow `iam:PassRole` on that specific role ARN; optionally `iam:PassedToService` | https://docs.aws.amazon.com/IAM/latest/UserGuide/id_roles_use_passrole.html |
| Cannot remove member from org | `ConstraintViolationException`: missing payment method / contact info; or account younger than 4 days; or delegated admin | Provide standalone info (support plan, verified contact, payment method), wait 4 days, deregister delegated admin | https://docs.aws.amazon.com/organizations/latest/userguide/orgs_manage_accounts_remove.html |
| Account count at limit | Closed accounts still count ~90 days | Request quota or remove before closing (see Conflicts C1) | https://repost.aws/knowledge-center/control-tower-account-quota-error |
| `OrganizationAccountAccessRole` missing | Account was invited, not created | Create identical role per "Creating OrganizationAccountAccessRole for an invited account" | https://docs.aws.amazon.com/organizations/latest/userguide/orgs_manage_accounts_access.html |
| Role survives after account removal | Removal does not delete IAM access roles created by the management account | Delete role manually | https://docs.aws.amazon.com/organizations/latest/userguide/orgs_manage_accounts_remove.html |
| Forecast budget alert never fires on a new account | Needs ~5 weeks of usage history | Rely on ACTUAL alert at lower threshold in week 1; say so on Day 0 | https://docs.aws.amazon.com/cost-management/latest/userguide/budgets-best-practices.html |
| Terraform `-generate-config-out` errors "Conflicting configuration arguments" | Example: `ipv6_address_count` vs `ipv6_addresses`; file still written | Delete one argument, re-run `plan` | https://developer.hashicorp.com/terraform/language/import/generating-configuration |
| `-generate-config-out` refuses | Output file already exists | Use a new path | https://developer.hashicorp.com/terraform/language/import/generating-configuration |
| Role policy flip-flops in plan | `inline_policy`/`managed_policy_arns` on `aws_iam_role` take exclusive management; mixing with `aws_iam_role_policy*` causes "resource cycling and/or errors" | Use separate policy resources only; both args deprecated | https://raw.githubusercontent.com/hashicorp/terraform-provider-aws/v6.74.0/website/docs/r/iam_role.html.markdown |
| Always-diff on imported org account | Setting `role_name`/`iam_user_access_to_billing` on an imported account | Omit those arguments after import; import ID may need `_ALLOW` suffix | https://raw.githubusercontent.com/hashicorp/terraform-provider-aws/v6.74.0/website/docs/r/organizations_account.html.markdown |
| Destroy "closes" nothing | Default destroy only removes account from org; `close_on_deletion = true` closes it | Decide deliberately; closed account counts ~90 days | https://raw.githubusercontent.com/hashicorp/terraform-provider-aws/v6.74.0/website/docs/r/organizations_account.html.markdown |

## 6. Practice (drills with fit and cost)

| Drill | Fit | Cost | URL |
|---|---|---|---|
| IAM tutorial: delegate access across accounts with roles (Originating/Destination, console + CLI + API) | Day 1 core: run the CLI half with `aws sts assume-role` and a profile; skip console half | $0; IAM is free (check: no price page read) | https://docs.aws.amazon.com/IAM/latest/UserGuide/tutorial_cross-account-with-roles.html |
| Knowledge-centre "AccessDenied assume cross-account role" walkthrough: break trust, break source policy, break case of role name, read CloudTrail | Day 1 fault drill and a Day 1 blind fault | $0 | https://repost.aws/knowledge-center/iam-assume-role-error |
| Switch-role knowledge centre: principal vs account root, wildcard Resource on source side | Day 1 predict-first exercise | $0 | https://repost.aws/knowledge-center/iam-switch-role |
| Well-Architected labs referenced by SEC03-BP02: "IAM permissions boundaries delegating role creation" | Optional stretch for Day 1 (PassRole + boundary); lab URL not read: check | $0 expected, check | https://docs.aws.amazon.com/wellarchitected/latest/security-pillar/sec_permissions_least_privileges.html |
| Terraform import drill: write `import {}` for one existing IAM role, `plan -generate-config-out=generated.tf`, prune defaults | Day 1 "one resource imported" | $0 | https://developer.hashicorp.com/terraform/language/import/generating-configuration |
| Policy simulator / `evalDecisionDetails` read-back for cross-account | Day 1 stretch; simulator page not read: check | $0 | https://docs.aws.amazon.com/sdk-for-kotlin/api/latest/iam/aws.sdk.kotlin.services.iam.model/-evaluation-result/eval-decision-details.html |

## 7. Terraform notes (hashicorp/aws 6.74.0, schema checked locally with `terraform providers schema -json`)

R = required, O = optional, C = computed. Registry URL is the doc home; the page body is JS-rendered, so argument lists below come from the local schema and behaviour text from the GitHub-hosted docs at tag v6.74.0.

| Resource / block | Arguments (schema) | URL |
|---|---|---|
| Provider | `allowed_account_ids`, `forbidden_account_ids`, `profile`, `region`, `shared_config_files`, `shared_credentials_files`, `skip_credentials_validation`, `skip_requesting_account_id`, `sts_region`, `default_tags`, `ignore_tags`; block `assume_role` with `role_arn`, `external_id`, `session_name`, `duration`, `policy`, `policy_arns`, `source_identity`, `tags`, `transitive_tag_keys`. Docs: chaining is supported "by specifying the roles to assume in order". | https://registry.terraform.io/providers/hashicorp/aws/6.74.0/docs |
| Resource-level `region` | Most regional resources accept optional top-level `region` overriding the provider (confirmed in schema for log group, alarm, ECS resources). Alternative to aliasing for `us-east-1` resources; whether the course should use it: decision for the plan (constraint says aliases). | https://raw.githubusercontent.com/hashicorp/terraform-provider-aws/v6.74.0/website/docs/index.html.markdown |
| `aws_iam_role` | `assume_role_policy` R; `name`/`name_prefix`, `path`, `description`, `max_session_duration`, `permissions_boundary`, `force_detach_policies`, `tags` O; `inline_policy` block and `managed_policy_arns` (both deprecated per docs). Import by name; with Terraform >= 1.12 an `identity` block (`name` required, `account_id` optional) is documented. | https://registry.terraform.io/providers/hashicorp/aws/6.74.0/docs/resources/iam_role |
| `aws_iam_role_policy` | `role` R, `policy` R, `name`/`name_prefix` | https://registry.terraform.io/providers/hashicorp/aws/6.74.0/docs/resources/iam_role_policy |
| `aws_iam_role_policy_attachment` | `role` R, `policy_arn` R | https://registry.terraform.io/providers/hashicorp/aws/6.74.0/docs/resources/iam_role_policy_attachment |
| `aws_iam_policy` | `policy` R, `name`/`name_prefix`, `path`, `description`, `tags` | https://registry.terraform.io/providers/hashicorp/aws/6.74.0/docs/resources/iam_policy |
| `data.aws_iam_policy_document` | `statement` blocks; `source_policy_documents`, `override_policy_documents`; outputs `json`, `minified_json` | https://registry.terraform.io/providers/hashicorp/aws/6.74.0/docs/data-sources/iam_policy_document |
| `aws_organizations_account` | `name` R, `email` R, `role_name` O, `iam_user_access_to_billing` O, `parent_id` OC, `close_on_deletion` O, `create_govcloud` O, `tags`, `timeouts`. Docs: default destroy only removes from org; `close_on_deletion = true` closes; email "must not already be associated with another AWS account"; no API to read `role_name` back so no drift detection; import ID e.g. `111111111111_ALLOW` when billing access set. | https://raw.githubusercontent.com/hashicorp/terraform-provider-aws/v6.74.0/website/docs/r/organizations_account.html.markdown |
| `aws_organizations_organization` | `feature_set` O, `aws_service_access_principals` O, `enabled_policy_types` O; computed `master_account_id`, `accounts`, `non_master_accounts`, `roots` | https://registry.terraform.io/providers/hashicorp/aws/6.74.0/docs/resources/organizations_organization |
| `aws_budgets_budget` | `budget_type` R, `time_unit` R, `limit_amount` OC, `limit_unit` OC, `name`/`name_prefix`; blocks `notification` (`comparison_operator` R, `notification_type` R, `threshold` R, `threshold_type` R, `subscriber_email_addresses`, `subscriber_sns_topic_arns`), `cost_types`, `cost_filter`, `filter_expression`. Values: operator `LESS_THAN`/`EQUAL_TO`/`GREATER_THAN`; type `ACTUAL`/`FORECASTED`; threshold type `PERCENTAGE`/`ABSOLUTE_VALUE`; `time_unit` `MONTHLY`/`QUARTERLY`/`ANNUALLY`/`DAILY`; `limit_amount` passed as a string; import `AccountID:BudgetName`. | https://raw.githubusercontent.com/hashicorp/terraform-provider-aws/v6.74.0/website/docs/r/budgets_budget.html.markdown |
| `import` block | `to` + `id`; `terraform plan -generate-config-out=<new file>`; experimental since 1.5; may need a `provider` block and re-`init`. Min Terraform for course is `>= 1.11` (spec); local CLI is 1.16.1. | https://developer.hashicorp.com/terraform/language/import/generating-configuration |

## 8. Conflicts and unknowns

| ID | Item | Detail | URL |
|---|---|---|---|
| C1 | Freeing org quota when closing a member | `aws-iam` skill: "Suspended/closed accounts CANNOT be removed until permanently closed (~90 days). Remove FIRST, then close." Knowledge-centre article (Control Tower context): "Closed accounts remain in the organization during the 90-day post-closure period and still count toward your quota ... remove the member account ... before you close it." Remove-account page: removal needs standalone info (payment method etc.) and 4 days age. The pages agree on "remove first" but differ in how hard it is; for created accounts the standalone requirement is the real blocker. All three retrieved 2026-11-29, pages undated. | https://repost.aws/knowledge-center/control-tower-account-quota-error |
| C2 | Closing method | Organizations close page: close from console only in "All features" mode; in consolidated-billing mode sign in to the member as root. CLI `aws organizations close-account` also listed. Whether a learner-created B is "All features": check. | https://docs.aws.amazon.com/organizations/latest/userguide/orgs_manage_accounts_close.html |
| C3 | SCP and AssumeRole | Knowledge-centre page says "Service control policies (SPCs) don't restrict AssumeRole access" then tells the reader to update/delete the SCP. Self-contradictory wording; do not teach either claim: check. | https://repost.aws/knowledge-center/iam-assume-role-error |
| C4 | Free plan wording | Page says credits and plan end "after six months or when credits used"; Day 0 must also state a free-plan account "closes automatically" on expiry. Whether an Organizations-joined (auto-upgraded) account keeps remaining credits: page says remaining credits apply to future bills on upgrade. | https://docs.aws.amazon.com/awsaccountbilling/latest/aboutv2/free-tier-plans.html |
| U1 | Root detection in `doctor.sh` | Superseded by controller ruling R11 (root = caller ARN ends `:root`); the page row is kept only as the source for get-caller-identity output. Fix round 1: not re-verified against a page. | https://docs.aws.amazon.com/cli/latest/reference/sts/get-caller-identity.html |
| U2 | Detect x86_64 `aws` on arm64 Mac | check (see section 3) | https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html |
| U3 | `describe-create-account-status` polling flags | check | https://docs.aws.amazon.com/organizations/latest/APIReference/API_CreateAccount.html |
| U4 | Per-hour or monthly price for Budgets in ap-southeast-1 | check; AWS Budgets pricing page not read | https://docs.aws.amazon.com/cost-management/latest/userguide/budgets-best-practices.html |
| U5 | Whether `aws_iam_role` `identity` import is usable with the course's Terraform floor (>= 1.11) | Docs say Terraform >= 1.12 for `identity`; floor 1.11 therefore cannot use it. Use `id = "<role name>"` (>= 1.5). | https://raw.githubusercontent.com/hashicorp/terraform-provider-aws/v6.74.0/website/docs/r/iam_role.html.markdown |
| U6 | IAM free? EC2 `describe-*` rate limits for inventory | check | n/a |

## 9. Query log

| # | Tool | Query / target | Result used |
|---|---|---|---|
| 1 | search_documentation (agent_skills) | aws-iam skill | skill name `aws-iam` |
| 2 | retrieve_skill | `aws-iam`; files `references/aws-iam-role-management.md`, `references/common-pitfalls.md` | edge cases, PassRole, trust policy rules |
| 3 | search_documentation | Organizations OrganizationAccountAccessRole | org access role pages |
| 4 | search_documentation | CLI `role_arn` `source_profile` | config vars, sdkref page |
| 5 | read_documentation | free-tier-plans; orgs access-cross-account-role; orgs_manage_accounts_remove | full pages |
| 6 | search_documentation + read | CLI v2 macOS arm64; getting-started-install (macOS section) | universal installer blog; install script |
| 7 | read_documentation | IAM troubleshoot_roles; tutorial_cross-account-with-roles | partial pages (9000 and 7000 chars) |
| 8 | search_documentation | cross-account trust, evaluation logic, CloudTrail AssumeRole, ExternalId | KC pages, security blog |
| 9 | read_documentation | KC iam-assume-role-error (full); orgs_manage_accounts_close (full) | quoted |
| 10 | search_documentation | Organizations quotas | limits and `ao.html` |
| 11 | search_documentation | Budgets; Resource Explorer; management account best practice | budgets-best-practices, mgmt-acct page |
| 12 | WebSearch + WebFetch | Terraform import `-generate-config-out` | HashiCorp page |
| 13 | Bash | `terraform init -backend=false` + `terraform providers schema -json` (hashicorp/aws 6.74.0) in scratchpad | Section 7 argument lists |
| 14 | WebFetch | GitHub v6.74.0 docs: iam_role, index, organizations_account, budgets_budget | behaviour text |

## 10. Additions from Task 11 (Day 0 and Day 1 authoring), retrieved 2026-11-29

| # | Fact (as the page states) | Used for | URL |
|---|---|---|---|
| A1 | S3 backend: `use_lockfile` "Defaults to `false`"; lock file is `<key>.tflock`; with it set "`s3:GetObject`, `s3:PutObject`, and `s3:DeleteObject` are required on the lock file"; "DynamoDB-based locking is deprecated and will be removed in a future minor version"; Bucket Versioning "highly recommended" for state recovery; `allowed_account_ids` is a backend argument. The page does not state a minimum Terraform version for `use_lockfile` and does not quote the locked-state error text (check: the first live run records the exact text). | Day 1 lock drill | https://developer.hashicorp.com/terraform/language/backend/s3 |
| A2 | `aws freetier get-account-plan-state` exists: "returns all of the information related to the state of the account plan related to Free Tier". Output fields were NOT read: the scripts print the raw output and tell the learner to read it. Whether the API answers through the profile's Region: check. | Day 0 `org-b.sh status` | https://docs.aws.amazon.com/cli/latest/reference/freetier/get-account-plan-state.html |
| A3 | `aws organizations create-organization [--feature-set]`; default and `ALL` = all features; `CONSOLIDATED_BILLING` = no policy types. The calling account becomes the management account. | Day 0 | https://docs.aws.amazon.com/cli/latest/reference/organizations/create-organization.html |
| A4 | `aws organizations create-account --email --account-name [--role-name] [--iam-user-access-to-billing] [--tags]`; asynchronous; poll with `describe-create-account-status --create-account-request-id car-...`, output `CreateAccountStatus` with `State` (example `SUCCEEDED`), `AccountId`, `Id`. Resolves U3. Also: payment method etc. is NOT collected for accounts created this way; removing such an account later needs that information first; "not recommended to use CreateAccount to create multiple temporary accounts". `FailureReason` as a field name: check (not shown in the example read). | Day 0 | https://docs.aws.amazon.com/cli/latest/reference/organizations/create-account.html and https://docs.aws.amazon.com/cli/latest/reference/organizations/describe-create-account-status.html |
| A5 | `aws budgets create-budget --account-id --budget --notifications-with-subscribers`; budget has `BudgetLimit{Amount,Unit}`, `BudgetName`, `BudgetType COST`, `TimeUnit MONTHLY`; notification has `ComparisonOperator GREATER_THAN`, `NotificationType ACTUAL`, `Threshold`, `ThresholdType PERCENTAGE` (the page example) and subscribers `SubscriptionType EMAIL`, `Address`. `ThresholdType ABSOLUTE_VALUE` for the CLI JSON: from brief section 7 (Terraform values); first live run confirms (check). | Day 0 `create-budget.sh` | https://docs.aws.amazon.com/cli/v1/userguide/cli_budgets_code_examples.html |
| A6 | `aws sts assume-role` takes `--role-arn`, `--role-session-name`, `--external-id`. Same-account: "Add the user as a principal directly in the role's trust policy" and no identity policy is then needed, because the trust policy acts as a resource-based policy; cross-account also needs an identity policy allowing `AssumeRole` on the role ARN. | Day 1 drill | https://docs.aws.amazon.com/cli/latest/reference/sts/assume-role.html |
| A7 | `aws iam create-role` takes `--role-name`, `--assume-role-policy-document`, `--description`, `--tags`; `aws iam update-assume-role-policy --role-name --policy-document` replaces the trust policy. | Day 1 `role-drill.sh` | https://docs.aws.amazon.com/cli/latest/reference/iam/create-role.html and https://docs.aws.amazon.com/cli/latest/reference/iam/update-assume-role-policy.html |
| A8 | `aws cloudtrail lookup-events`: events from the last 90 days in a Region; lookup attributes include `EventName`; limit "two per second, per account, per Region"; paginated, so `--max-items`, not a max-results flag. | Day 1 `role-drill.sh events` | https://docs.aws.amazon.com/cli/latest/reference/cloudtrail/lookup-events.html |
| A9 | Local, not AWS: `terraform validate` accepts `import { to = ...  id = var.role_name }` (Terraform 1.16.1, scratch copy). | Day 1 import drill | n/a (local run) |

## 11. Additions from Task 11 fix round 1, retrieved 2026-11-29

| # | Fact (as the page states) | Used for | URL |
|---|---|---|---|
| A10 | AWS Free Tier Terms, "Last Updated: July 9, 2025" (scope: the sentence names "an AWS Free Plan account"; the page does not say management or member account, nor what happens to a Paid Plan account's remaining sign-up credits: check; the terms also say an Organization can benefit from Offers of only one account): "If you are using an AWS Free Plan account and enroll in AWS Organizations, your account will be upgraded to a Paid Plan account, and you will no longer be able to use or earn credits offered under the Free Tier." Also: Free Plan accounts expire after six months or when credits are exhausted; upgrade within 90 days after notification or the account is permanently closed. | Day 0 warning, `org-b.sh` prompt, operator README | https://aws.amazon.com/free/terms/ |
| A11 | Plans page (re-read): Free plans "will automatically upgrade to paid plan if you join AWS Organizations ..."; "Any remaining credits from your free account plan are automatically applied to future AWS bills" appears in the paragraph about upgrading after the plan expires. The page "Redeem your AWS Promotional Credits" (general promotional credits) was NOT read: check. Corrects the earlier C4 reading. | Day 0 | https://docs.aws.amazon.com/awsaccountbilling/latest/aboutv2/free-tier-plans.html |
| A12 | `freetier get-account-plan-state` output: `accountPlanType` (FREE or PAID), `accountPlanStatus` (NOT_STARTED, ACTIVE, EXPIRED), `accountPlanRemainingCredits.amount` and `.unit` (USD), `accountPlanExpirationDate`. Replaces A2's "fields not read". | `org-b.sh status` | https://docs.aws.amazon.com/cli/latest/reference/freetier/get-account-plan-state.html |
| A13 | Budget e-mail recipients: only verified addresses receive notifications; the verification mail comes from an `@aws.com` address; the recipient must be signed in to the account that added the address; status Active / Pending / Inactive / Active (legacy) shows on the budget detail page; IAM/SCP must allow `notifications-contacts:CreateEmailContact`, `SendActivationCode`, `ListEmailContacts`, `ActivateEmailContact`, else the address stays Pending. The link-expiry period was not in the part read: check. Budget `CostTypes.IncludeCredit` defaults to true (reviewer, Budgets API), so the script sets it false. | Day 0 budget | https://docs.aws.amazon.com/cost-management/latest/userguide/budgets-email-recipients.html |
| A14 | CLI install: `curl -fsSL https://awscli.amazonaws.com/v2/install.sh | bash` installs for the current user to `$HOME/.local/share/aws-cli` with a symlink in `$HOME/.local/bin`; `--system` needs sudo and uses `/usr/local/aws-cli` and `/usr/local/bin`. | Day 0 step 1 | https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html |
| A15 | CloudTrail "typically delivers management events within 15 minutes of an API operation" (knowledge-centre text about trail delivery to S3). Delay of Event history lookups specifically: check. | Day 1 events step | https://repost.aws/knowledge-center/cloudtrail-logs-iam-user-activity |

## 12. Additions from Task 11 fix round 2, retrieved 2026-11-29

| # | Fact (as the page states) | Used for | URL |
|---|---|---|---|
| A16 | HashiCorp install page, macOS package manager: `brew tap hashicorp/tap` then `brew install hashicorp/tap/terraform`; page showed "1.17.2 (latest)" when read 2026-11-29. (`brew install terraform` from homebrew-core is not used: reported by the controller to fail on a clean Mac.) | Day 0 step 0 | https://developer.hashicorp.com/terraform/install |
| A17 | Homebrew cask page: current cask name is `docker-desktop` (`docker` is a former token); install `brew install --cask docker-desktop`; version shown 4.100.1,247138 when read 2026-11-29. | Day 0 step 0 | https://formulae.brew.sh/cask/docker-desktop |
| A18 | Budget e-mail verification links "expire 12 hours after send"; choose Resend verification for a new link. Cooldown between sends exists. | Day 0 budget | https://docs.aws.amazon.com/cost-management/latest/userguide/budgets-email-recipients.html |
| A19 | Budgets `Notification.ThresholdType` allowed values `PERCENTAGE | ABSOLUTE_VALUE`; for ABSOLUTE_VALUE AWS notifies when you go over your total cost threshold. (CloudFormation reference for the same API field; settles the CLI JSON value used in create-budget.sh. The CLI example page uses PERCENTAGE.) | Day 0 budget | https://docs.aws.amazon.com/AWSCloudFormation/latest/TemplateReference/aws-properties-budgets-budget-notification.html |
