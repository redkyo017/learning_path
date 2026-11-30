# Roadmap map: the 22 recommended DevOps topics

Syllabus: your `devops.pdf` from [roadmap.sh/devops](https://roadmap.sh/devops) (generated 2025-09-06).

**What I could not read:** the live roadmap page's topic tree. I used the PDF only, so I do not know what has
changed on the site since 2025-09-06.

**How I counted 22.** In the PDF the 22 yellow boxes are the main-topic boxes. In order down the page: Learn a
Programming Language, Operating System, Terminal Knowledge, Version Control Systems, VCS Hosting, Containers,
What is and how to setup X?, Networking & Protocols, Cloud Providers, Serverless, Configuration Management,
Provisioning, CI/CD Tools, Logs Management, Infrastructure Monitoring, Secret Management, Artifact Management,
GitOps, Container Orchestration, Application Monitoring, Service Mesh, Cloud Design Patterns. The smaller boxes
(Python, Nginx, Istio, Splunk and so on) are the options inside those topics; the PDF's own legend marks some
with a purple "personal recommendation" tick, which I did not treat as separate topics.

**Status words.** *Core day*: taught in this track with a lab. *Lite*: touched briefly, no deep lab.
*Existing path*: already taught elsewhere in this repo; linked, not repeated. *Skipped*: not taught, with the reason.

Links to this track's day files are `content/dayNN.md`.
Links outside this folder exist today.

| # | Roadmap topic | Status | Where / why |
|---|---|---|---|
| 1 | Learn a Programming Language | Existing path | You already work in Go. Deeper Go: [`golang_mastery`](../../golang_mastery/README.md). This track ships a small Go test app (`app/`) but teaches no language |
| 2 | Operating System | Existing path | [`linux_ops_mastery`](../../linux_ops_mastery/README.md) and its foundations track. Windows and BSD options skipped: nothing in your stack runs on them (**Judgment**, from your profile) |
| 3 | Terminal Knowledge (scripting, editors, process and network tools) | Existing path | [`linux_ops_mastery`](../../linux_ops_mastery/README.md) for bash, process monitoring, text tools and Neovim; [`../CLI-MASTERY.md`](../CLI-MASTERY.md) for the AWS CLI. This track's scripts are plain bash you read and run |
| 4 | Version Control Systems | Skipped | Git is daily work for a senior engineer (**Judgment**; your profile does not list it explicitly) |
| 5 | VCS Hosting (GitHub, GitLab, Bitbucket) | Lite | Bitbucket is your team's host; you read a Bitbucket-to-CodePipeline definition on [Day 11](content/day11.md) (optional). The existing delivery track shows the CodeConnections handshake with GitHub, not Bitbucket: [`../content/day02.md`](../content/day02.md) |
| 6 | Containers | Existing path | [`k8s_docker_mastery`](../../k8s_docker_mastery/README.md). Here you build and push one image to ECR ([Day 2](content/day02.md)) and nothing more |
| 7 | What is and how to setup X? (proxies, caching, firewalls, load balancers) | Core day | Load balancer: ALB, [Day 2](content/day02.md). Reverse proxy and caching: CloudFront, [Day 4](content/day04.md). Firewall: security groups ([Day 1](content/day01.md)-[2](content/day02.md)) and WAF, [Day 5](content/day05.md). Forward proxy skipped: not used in this stack |
| 8 | Networking & Protocols | Core day | HTTP, TLS, DNS: [Day 2](content/day02.md), [Day 4](content/day04.md). Routing and cross-account links: [Day 7](content/day07.md), [Day 8](content/day08.md). Protocol depth from first principles: [`network_engineering_mastery`](../../network_engineering_mastery/README.md); TLS and certificates: [`network_certificates_and_more`](../../network_certificates_and_more/README.md). Email protocols and FTP skipped: not part of the job list |
| 9 | Cloud Providers | Core day | AWS only, throughout. Azure, Google Cloud, Digital Ocean and the rest skipped: non-goal in the spec |
| 10 | Serverless | Skipped | Not in the job list; Lambda appears only as an optional ECS deployment hook that you read about. For the choice between Lambda, ECS Fargate and EKS, see the decision model in [`k8s_docker_mastery` Day 7](../../k8s_docker_mastery/content/day07.md). Reason is scope, not value |
| 11 | Configuration Management | Lite | Ansible idempotence against a container on [Day 11](content/day11.md) (optional). Chef and Puppet skipped: not your stack |
| 12 | Provisioning | Core day | Terraform on every day (plan reading and import on [Day 1](content/day01.md)). CDK compared with Terraform on [Day 11](content/day11.md) (optional); Pulumi and raw CloudFormation skipped |
| 13 | CI/CD Tools | Lite | Pipelines belong to another team at your work; literacy only. Delivery-track Days 1-3: [`../content/day01.md`](../content/day01.md), [`day02`](../content/day02.md), [`day03`](../content/day03.md); [Day 11](content/day11.md) annotates a pipeline definition. Jenkins, TeamCity, Circle CI and others skipped |
| 14 | Logs Management | Core day | ALB access logs and CloudWatch Logs Insights ([Day 2](content/day02.md), [Day 9](content/capstone.md)); WAF logs ([Day 5](content/day05.md)). Splunk, Loki, Elastic, Graylog skipped |
| 15 | Infrastructure Monitoring | Core day | CloudWatch alarms and metrics, [Day 2](content/day02.md), [Day 3](content/day03.md). Prometheus and Grafana: lite, [Day 10](content/day10.md) (optional). Datadog investigation: [`datadog_mastery`](../../datadog_mastery/README.md). Zabbix skipped |
| 16 | Secret Management | Existing path | [`aws_security_components` Day 5](../../aws_security_components/content/day05-secrets-and-certs.md) covers Secrets Manager, Parameter Store and ACM (per its [README](../../aws_security_components/README.md) day table). In this track: no keys in files, named profiles, role assumption ([Day 1](content/day01.md)). Vault and Sealed Secrets skipped |
| 17 | Artifact Management | Lite | One ECR repository in the `base` layer, image pushed on [Day 2](content/day02.md). Artifact custody in depth: [`../content/day01.md`](../content/day01.md). Artifactory, Nexus, Cloud Smith skipped |
| 18 | GitOps | Lite | Argo CD sync and drift repair on a local cluster, [Day 10](content/day10.md) (optional); links to [`k8s_docker_mastery`](../../k8s_docker_mastery/README.md) rather than re-teaching. FluxCD skipped |
| 19 | Container Orchestration | Core day | ECS on Fargate: [Day 2](content/day02.md) and [Day 3](content/day03.md). Kubernetes: [`k8s_docker_mastery`](../../k8s_docker_mastery/README.md). EKS skipped (non-goal; cost). Docker Swarm skipped |
| 20 | Application Monitoring | Lite | Request-level evidence (access logs, `/echo`, status endpoints) across [Days 2-6](content/day02.md); metrics and alerts for the same app on [Day 10](content/day10.md). Datadog: [`datadog_mastery`](../../datadog_mastery/README.md). Jaeger, New Relic skipped; OpenTelemetry is not taught here |
| 21 | Service Mesh | Existing path | [`k8s_docker_mastery` Day 7](../../k8s_docker_mastery/content/day07.md), section 3, teaches what a mesh does (Istio, Linkerd). Not taught again here. The nearest AWS thing, VPC Lattice, is in [Day 8](content/day08.md) as a cross-account connection choice, not as a mesh |
| 22 | Cloud Design Patterns | Core day | Choosing a connection by direction, overlap, protocol, ownership, scale and cost ([Day 8](content/day08.md), decision record) and the [capstone](content/capstone.md) design defence. General design practice: [`system_architect_design`](../../system_architect_design/README.md) |

Count: 22 rows. By status: Core day 8 (rows 7, 8, 9, 12, 14, 15, 19, 22), Existing path 6 (1, 2, 3, 6, 16, 21),
Lite 6 (5, 11, 13, 17, 18, 20), Skipped 2 (4, 10).

Options inside the PDF's topics that I did not teach, for the same reason (not part of your job list): Windows, FreeBSD/OpenBSD/NetBSD,
PowerShell, email protocols (SMTP, IMAP, DMARC, SPF), FTP/SFTP, Caddy, Tomcat, IIS, forward proxy.
