# Terraform + GitHub Actions CI Visibility to AWS CloudTrail Policy Correlation

This repository demonstrates how a failed Terraform `apply` in GitHub Actions correlates directly to the AWS CloudTrail `UnauthorizedOperation` audit event and explicit-deny IAM guardrail policy inside Datadog.

## How CI-to-Cloud Correlation Works

1. **GitHub Actions OIDC authentication** assumes an AWS IAM role with a deterministic session name:
   ```yaml
   role-session-name: gha-run-${{ github.run_id }}
   ```
2. **Terraform executes `ec2:RunInstances`** against AWS under that assumed role session.
3. **AWS IAM explicit-deny policies** reject non-compliant provisioning requests with `UnauthorizedOperation`, returning both the assumed-role session (`gha-run-<run_id>`) and the AWS `RequestID` in Terraform's error output.
4. **Datadog ingests both telemetry streams out of the box (OOTB)**:
   - **GitHub Actions → Datadog CI Visibility** (pipelines, jobs, steps, `source:github` job logs, and working **Open in GitHub** links).
   - **AWS CloudTrail → Datadog Logs** (`source:cloudtrail`, including `userIdentity.arn`, `errorCode:Client.UnauthorizedOperation`, `errorMessage`, `requestParameters`, and `requestID`).
5. **Custom Correlation Dashboard** joins both streams side by side using `gha-run-<run_id>` and AWS `RequestID`, letting engineers jump from a red CI job straight to the exact CloudTrail denial event and offending IAM policy.

## AWS Policy Guardrails

Three explicit-deny IAM policies in [`aws-setup/policies/`](aws-setup/policies/) guard `ec2:RunInstances`:

| Guardrail Policy | File | Condition Enforced | Blocked Scenario |
|---|---|---|---|
| Approved EC2 instance types | [`deny-unapproved-instance-types.json`](aws-setup/policies/deny-unapproved-instance-types.json) | Only `t3.micro`, `t3.small`, `t3.medium`, `m6i.large` allowed | `deny-gpu-instance` (`p3.2xlarge`) |
| APAC region restriction | [`deny-non-apac-regions.json`](aws-setup/policies/deny-non-apac-regions.json) | Only `ap-southeast-1` allowed | `deny-region` (`us-east-1`) |
| Mandatory EBS encryption | [`require-ebs-encryption.json`](aws-setup/policies/require-ebs-encryption.json) | Root EBS volume must have `encrypted = true` | `deny-unencrypted-ebs` (`encrypted = false`) |

## Repository Structure

```text
.
├── .github/workflows/
│   └── terraform-vm-provision.yml      # GitHub Actions workflow (approved + 3 policy-denial scenarios)
├── infra/ec2-vm/
│   ├── providers.tf                    # AWS provider + default tags (including GitHubRunId)
│   ├── variables.tf                    # Region, instance type, EBS encryption, VM name, run ID
│   ├── main.tf                         # Amazon Linux 2023 EC2 instance + default VPC lookup
│   └── outputs.tf                      # Provisioned instance ID, type, and region
└── aws-setup/
    ├── setup_aws_oidc_role.sh          # Idempotent OIDC provider + IAM role + policy setup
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
| Policy attribution in a single view | `errorMessage` + `requestParameters` in CloudTrail | Dashboard widgets pairing failed CI runs with CloudTrail denials & policy reason |

## Setup & Running Scenarios

1. Configure the AWS GitHub OIDC provider, IAM role, and deny policies:
   ```bash
   AWS_PROFILE=ese-sandbox ./aws-setup/setup_aws_oidc_role.sh
   ```
2. Store the printed role ARN as the GitHub Actions repository secret `AWS_TERRAFORM_ROLE_ARN`.
3. Trigger the workflow via **Actions → Terraform AWS VM Provision → Run workflow** and select a scenario:
   - `approved-vm` — Provisions `t3.micro` in `ap-southeast-1` with encrypted EBS, then immediately runs `terraform destroy` so zero instances stay running.
   - `deny-gpu-instance` — Attempts `p3.2xlarge` in `ap-southeast-1`; blocked by `DenyUnapprovedEC2InstanceTypes`.
   - `deny-region` — Attempts `t3.micro` in `us-east-1`; blocked by `DenyNonApacRegions`.
   - `deny-unencrypted-ebs` — Attempts unencrypted EBS root volume in `ap-southeast-1`; blocked by `RequireEncryptedEbsVolumes`.
