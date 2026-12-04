# Terraform + GitHub Actions CI Visibility to AWS CloudTrail Policy Correlation

This repository demonstrates how a failed Terraform `apply` in GitHub Actions correlates directly to the AWS CloudTrail `UnauthorizedOperation` audit event and explicit-deny IAM guardrail inside Datadog.

## How CI-to-Cloud Correlation Works

1. **GitHub Actions OIDC authentication (main branch only)** assumes `GitHubActions-Terraform-Demo-Role` with a deterministic session name:
   ```yaml
   role-session-name: gha-run-${{ github.run_id }}
   ```
   EC2 mutation permissions (`ec2:TerminateInstances`, `ec2:DeleteTags`, `ec2:ModifyInstanceMetadataOptions`, `ec2:StopInstances`) are scoped by `aws:ResourceTag/Repository = jon94/terraform-aws-ci-demo`.
2. **Terraform executes `ec2:RunInstances`** against AWS under that assumed role session.
3. **AWS IAM explicit-deny policies** reject non-compliant provisioning requests with `UnauthorizedOperation`, returning both the assumed-role session (`gha-run-<run_id>`) and the AWS `RequestID` in Terraform's error output.
4. **Datadog ingests both telemetry streams out of the box (OOTB)**:
   - **GitHub Actions → Datadog CI Visibility** (pipelines, jobs, steps, `source:github` job logs, and working **Open in GitHub** links).
   - **AWS CloudTrail → Datadog Logs** (`source:cloudtrail`, including `@evt.name:RunInstances`, `@errorCode:Client.UnauthorizedOperation`, `@errorMessage`, `@awsRegion`, `@requestParameters`, `@userIdentity.arn` / `@userIdentity.session_name`, and `@requestID`).
5. **Custom Correlation Dashboard** joins both streams side by side using `gha-run-<run_id>` and AWS `RequestID`, letting engineers jump from a red CI job straight to the exact CloudTrail denial event.

## AWS Policy Guardrails & Real CloudTrail Policy Attribution

Three explicit-deny identity-based IAM policies in [`aws-setup/policies/`](aws-setup/policies/) guard `ec2:RunInstances`:

| Guardrail Policy | File | Condition Enforced | Blocked Scenario & Request Parameter Clue |
|---|---|---|---|
| Approved EC2 instance types | [`deny-unapproved-instance-types.json`](aws-setup/policies/deny-unapproved-instance-types.json) | Only `t3.micro`, `t3.small`, `t3.medium`, `m6i.large` allowed | `deny-gpu-instance` — CloudTrail `requestParameters` shows `instanceType: p3.2xlarge` on `arn:aws:ec2:ap-southeast-1:*:instance/*` |
| APAC region restriction | [`deny-non-apac-regions.json`](aws-setup/policies/deny-non-apac-regions.json) | Only `ap-southeast-1` allowed | `deny-region` — CloudTrail shows `awsRegion: us-east-1` |
| Mandatory EBS encryption | [`require-ebs-encryption.json`](aws-setup/policies/require-ebs-encryption.json) | Root EBS volume must have `encrypted = true` | `deny-unencrypted-ebs` — CloudTrail shows `blockDeviceMapping` without `encrypted: true` on `arn:aws:ec2:ap-southeast-1:*:volume/*` |

### What AWS CloudTrail Shows Natively vs. Policy Name Mapping

- **Shown natively in CloudTrail & Datadog:** `eventName: RunInstances`, `errorCode: Client.UnauthorizedOperation`, `errorMessage: ... is not authorized to perform: ec2:RunInstances on resource: arn:aws:ec2:... with an explicit deny in an identity-based policy`, `awsRegion`, `requestParameters` (`instancesSet` / `instanceType` / `blockDeviceMapping`), `userIdentity.arn` (with `gha-run-<run_id>`), and `requestID`.
- **Important AWS nuance:** Standard identity-based IAM explicit denies confirm `explicit deny in an identity-based policy` and emit an encoded authorization failure message, but do **not** print the policy filename/name verbatim inside `errorMessage` (unlike enhanced AWS Organizations SCP denials, which may include an SCP ARN depending on the service). Engineers map the denied resource ARN and `requestParameters` directly to the matching guardrail file in [`aws-setup/policies/`](aws-setup/policies/) (or decode the encoded message with `sts:DecodeAuthorizationMessage`, or enrich via Datadog Lookup Processors / Cloud SIEM rules in production).

## Repository Structure

```text
.
├── .github/workflows/
│   └── terraform-vm-provision.yml      # GitHub Actions workflow (approved + 3 policy-denial scenarios)
├── infra/ec2-vm/
│   ├── providers.tf                    # AWS provider + default tags (Repository, GitHubRunId, optional extra_tags)
│   ├── variables.tf                    # Region, instance type, EBS encryption, VM name, run ID, extra_tags
│   ├── main.tf                         # Amazon Linux 2023 EC2 instance + default VPC lookup
│   └── outputs.tf                      # Provisioned instance ID, type, and region
└── aws-setup/
    ├── setup_aws_oidc_role.sh          # Idempotent main-only OIDC + tag-scoped IAM role + policy setup
    └── policies/
        ├── deny-unapproved-instance-types.json
        ├── deny-non-apac-regions.json
        └── require-ebs-encryption.json
```

## Datadog OOTB vs. Custom Correlation

| Capability | Datadog OOTB | Custom Layer |
|---|---|---|
| GitHub Actions pipeline & job traces | GitHub App → CI Visibility (native) | — |
| CI job logs & **Open in GitHub** links | GitHub App log collection (`source:github`) | — |
| AWS CloudTrail `UnauthorizedOperation` logs | AWS integration / CloudTrail log pipeline (`source:cloudtrail`) | — |
| Linking CI run ↔ CloudTrail event | Separate explorers by default | Deterministic `role-session-name: gha-run-<run_id>` + Correlation Dashboard |
| Mapping explicit deny to exact policy name | `errorMessage` confirms `explicit deny in an identity-based policy` + `requestParameters` / denied resource ARN | Map parameters/ARN to `aws-setup/policies/` (or enrich via AWS Orgs Lookup Processor / Cloud SIEM in production) |

## Setup & Running Scenarios

1. Configure the AWS GitHub OIDC provider, tag-scoped IAM role, and explicit-deny policies:
   ```bash
   AWS_PROFILE=ese-sandbox TS_CREATOR="you@company.com" TS_TEAM="platform" ./aws-setup/setup_aws_oidc_role.sh
   ```
2. Store the printed role ARN as the GitHub Actions repository secret `AWS_TERRAFORM_ROLE_ARN` (and optional `TF_EXTRA_TAGS_JSON` for compliance tags).
3. Trigger the workflow from `main` via **Actions → Terraform AWS VM Provision → Run workflow** and select a scenario:
   - `approved-vm` — Provisions `t3.micro` in `ap-southeast-1` with encrypted EBS, then immediately runs `terraform destroy` so zero instances stay running.
   - `deny-gpu-instance` — Attempts `p3.2xlarge` in `ap-southeast-1`; blocked by `deny-unapproved-instance-types.json`.
   - `deny-region` — Attempts `t3.micro` in `us-east-1`; blocked by `deny-non-apac-regions.json`.
   - `deny-unencrypted-ebs` — Attempts unencrypted EBS root volume in `ap-southeast-1`; blocked by `require-ebs-encryption.json`.
