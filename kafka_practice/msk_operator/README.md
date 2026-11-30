# MSK operator track - take over, monitor and upgrade an inherited MSK estate

10 days x 3 h plus a 45-minute Day 0. Local Docker first; personal AWS is optional (at most $5); company test account read-only.
Source date: 2026-11-30. Syllabus: your roadmap.sh Apache Kafka PDF, cut inside its last section (see the spec).
Design and roadmap map: [spec](docs/superpowers/specs/2026-11-30-msk-operator-design.md). Facts: [FACTS](docs/superpowers/research/FACTS.md).
Build status: [BUILD_STATE](docs/superpowers/BUILD_STATE.md). **Run status:** Days 1, 2 and 4 were run on a local stack and Days 5-6 Terraform was tested with a mock provider on 2026-11-30. Nothing has run against AWS.

| Day | You finish with | File | State |
|---|---|---|---|
| 0 | Tools, access request, first notebook page | [day00](content/day00.md) | built |
| 1 | A durable log, broken and recovered | [day01](content/day01.md) | built |
| 2 | Kafka Connect, inside out | [day02](content/day02.md) | built |
| 3 | Legacy connector inventory and risk register | [day03](content/day03.md) | built |
| 4 | Lag, errors and connector incidents | [day04](content/day04.md) | built |
| 5 | Monitoring as code, no-notes checkpoint 1 | [day05](content/day05.md), [checkpoint1](content/checkpoint1.md) | built |
| 6 | Connector blueprint in Terraform | [day06](content/day06.md) | built |
| 7 | Rolling upgrade under load (local) | | Phase 3 |
| 8 | ZooKeeper to KRaft runbook and game day | | Phase 3 |
| 9 | Cluster operations, Express choice, DR | | Phase 3 |
| 10 | Checkpoint 2 and capstone | | Phase 3 |

What was built, run and found so far: [RECAP](RECAP.md). Spaced recall prompts: [RECALL](RECALL.md). Start: `bash labs/day00/doctor.sh`, then [Day 0](content/day00.md). Background reading: [the 15-day path](../README.md).
