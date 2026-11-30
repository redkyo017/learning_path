# FACTS - frozen for Phase 1 (read on 2026-11-30 unless stated)

Writers cite ids and may not add facts. Missing fact = ask the controller. `check` rows become the live-run list.
Status: C = confirmed on the page read, I = inferred (reason given), K = check, B = blog or knowledge-centre only.
Sources: DG = https://docs.aws.amazon.com/msk/latest/developerguide/ , KC = https://kafka.apache.org/39/ ,
PR = https://pricing.us-east-1.amazonaws.com/offers/v1.0/aws/AmazonMSK/current/ap-southeast-1/index.json (published 2026-11-26),
SK = AWS Knowledge MCP skill `managing-amazon-msk` (reference file named in the row).

| id | claim | source | status | day |
|---|---|---|---|---|
| V1 | MSK versions: 3.6.0 support ended 2026-06-01, 3.7.x ended 2026-09-01; 3.8.x, 3.9.x (Recommended), 4.0.x, 4.1.x, 4.2.x have no end date listed | DG supported-kafka-versions.html | C | 0,7 |
| V2 | 3.9 is the last version with both ZooKeeper and KRaft; MSK supports it for at least two years from release (MSK release 2025-04-21) | DG supported-kafka-versions.html | C | 7,8 |
| V3 | All Kafka 4.x on MSK is KRaft; Apache Kafka 4.0 removed ZooKeeper mode | https://aws.amazon.com/blogs/big-data/announcing-in-place-zookeeper-to-kraft-cluster-upgrades-for-amazon-msk/ ; https://kafka.apache.org/40/getting-started/upgrade/ | C | 1,8 |
| V4 | Version upgrade is a rolling restart; downgrades are not supported; server upgrades do not update clients | DG version-upgrades.html | C | 7 |
| V5 | Docker images `apache/kafka:3.9.2` (2026-02-21) and `4.2.2` (2026-09-28) exist for amd64 and arm64 | https://hub.docker.com/v2/repositories/apache/kafka/tags | C | 0,1,7 |
| Z1 | In-place ZK to KRaft uses `update-cluster-kafka-version` with target `3.9.x.kraft`; source must be 3.9.x in ZooKeeper mode, state ACTIVE | DG zk-to-kraft-migration.html | C | 8 |
| Z2 | Standard brokers: 3 AZs needed and ZooKeeper access disabled first (`ZookeeperAccess.Enabled=false`); disabling is reversible before the upgrade | DG zk-to-kraft-migration.html ; launch blog (V3) | C | 8 |
| Z3 | Not supported: `kafka.t3.small`; Public Access and Open Monitoring both on; dynamic `advertised.listeners` | DG zk-to-kraft-migration.html | C | 8 |
| Z4 | Cannot be reversed once migrated. If it fails midway MSK returns the cluster to the pre-migration state automatically | DG zk-to-kraft-migration.html ; launch blog (V3) | C | 8 |
| Z5 | Can take several hours; state UPDATING; produce and consume continue; MSK admin APIs unavailable meanwhile | DG zk-to-kraft-migration.html ; launch blog (V3) | C | 8 |
| Z6 | Client library 3.0+ minimum, 3.9+ recommended; clients must use bootstrap servers only | launch blog (V3) | B | 8 |
| Z7 | After it: ZooKeeper metrics such as `ZookeeperRequestLatencyMsMean`, `ZookeeperSessionState` are gone; controller JMX is not available through open monitoring on a migrated cluster | launch blog (V3) ; DG zk-to-kraft-migration.html | C | 8 |
| Z8 | No under-replicated partitions, within per-broker partition limits, spare capacity for rolling restarts | launch blog (V3) | B | 8 |
| Z9 | Does an MSK Connect connector on Connect 2.7.1 keep running through the migration? No page found says so either way (Z6 says clients 3.0+) | not found | K | 8 |
| M1 | MSK Connect runs Kafka Connect 2.7.1, 3.7.x or 3.9.x | DG msk-connect.html | C | 2,3 |
| M2 | `UpdateConnector` takes capacity, connectorConfiguration, plugins, workerConfiguration, useDefaultWorkerConfiguration, skipHealthValidation, currentVersion. It has no kafkaConnectVersion, so changing the Connect version means create a new connector | https://docs.aws.amazon.com/MSKC/latest/mskc/API_UpdateConnector.html | I (request body read) | 3,7 |
| M3 | `connector.class` cannot be changed by UpdateConnector; change configuration and worker settings in separate requests; state must be RUNNING or PAUSED for worker settings | DG mkc-update-connector.html | C | 3,6 |
| M4 | Plugin / worker config update on existing connectors: launched 2026-10. Offsets kept. Old and new workers coexist, one IP per worker, so subnets need free IPs. Failed health checks roll back unless skipped | https://aws.amazon.com/about-aws/whats-new/2026/10/amazon-msk-connect-update-plugin-worker-configurations/ ; DG mkc-update-connector.html | C | 3,6 |
| M5 | Restart (all or only failed tasks): launched 2026-08; extended to existing connectors 2026-11 | https://aws.amazon.com/about-aws/whats-new/2026/08/amazon-msk-connect-restart/ ; https://aws.amazon.com/about-aws/whats-new/2026/11/amazon-msk-connect-restart-existing-connectors/ | C | 2,4 |
| M6 | Pause / resume: launched 2026-10. Paused connectors are still billed; records past topic retention while paused are lost to the sink | https://aws.amazon.com/about-aws/whats-new/2026/10/amazon-msk-connect-pause-resume/ ; DG mkc-pause-resume-connector.html | C | 2,4 |
| M7 | Internal topics: config 1 partition (fixed), offset 25, status 5; names `__amazon_msk_connect_<offsets\|status\|configs>_<connector>_<id>`; not removed when a connector is deleted | DG msk-connect-manage-connector-offsets.html | C | 2,3 |
| M8 | Reusing source offsets: set `offset.storage.topic` in the worker configuration and give the new connector the same name | DG msk-connect-manage-connector-offsets.html | C | 3,7 |
| M9 | Default worker config: StringConverter for key and value | DG msk-connect-workers.html | C | 2,3 |
| M10 | Quotas: 100 plugins, 100 worker configs, 60 workers per account, 10 per connector | DG limits.html | C | 3 |
| M11 | Free metrics under dimension `ConnectorName`: ErroredTaskCount, RunningTaskCount, PausedTaskCount, WorkerCount, CpuUtilization, MemoryUtilization, RebalanceCompletedTotal, RebalanceTimeAvg/Max/SinceLast, SinkRecordReadRate, SinkRecordSendRate, SourceRecordPollRate, SourceRecordWriteRate, TaskStartupAttemptsTotal, TaskStartupSuccessPercentage | DG mkc-monitoring-overview.html | C | 3,5 |
| M12 | Logs go to CloudWatch Logs, S3 or Firehose and are rate limited: lines can be dropped. Plugin settings not typed PASSWORD can print secrets | DG msk-connect-logging.html | C | 3,5 |
| M13 | Service execution role: trust `kafkaconnect.amazonaws.com` with SourceAccount/SourceArn conditions; needs topic and group ARNs (`__amazon_msk_connect_*`, `connect-*`) | DG msk-connect-service-execution-role.html | C | 3,6 |
| M14 | Autoscaled capacity overrides `tasks.max`; a sink cannot use more tasks than partitions; on 2.7.x the default RangeAssignor limits active sink tasks to the largest single topic's partition count | DG msk-connect-troubleshooting.html | C | 2,4 |
| M15 | Config providers make MSK Connect restart connectors often by default; `config.action.reload=none` stops that | DG msk-connect-config-provider.html | C | 3,6 |
| M16 | Connector in private subnets needs NAT for public internet | DG msk-connect-internet-access.html | C | 3,6 |
| I1 | IAM data-plane ARNs: cluster/, topic/, group/, transactional-id/ each with name and uuid | DG kafka-actions.html | C | 3,6 |
| I2 | Public access cannot be turned on at cluster creation | DG public-access.html | C | 0 |
| K1 | Connect internal topics: config single partition, offset many partitions, all replicated and compacted; create them by hand rather than auto-create | KC kafka-connect/user-guide/ | C | 2 |
| K2 | `group.id` of Connect workers must not clash with consumer group ids; default `connect-cluster` | KC kafka-connect/user-guide/ | C | 2 |
| K3 | REST: GET /connectors/{n}/status; POST /connectors/{n}/restart?includeTasks=&onlyFailed= (both default false); PUT pause, resume, stop; GET/PATCH/DELETE /connectors/{n}/offsets, PATCH and DELETE need the stopped state | KC kafka-connect/user-guide/ | C | 2 |
| K4 | Plain `POST /connectors/{n}/restart` does not restart tasks (includeTasks defaults false) | KC kafka-connect/user-guide/ | C | 2 |
| K5 | Defaults: errors.tolerance=none, errors.retry.timeout=0, errors.log.enable=false, errors.deadletterqueue.topic.name empty | KC kafka-connect/user-guide/ | C | 2,4 |
| K6 | DLQ settings are sink connector settings; topic.replication.factor default 3; context.headers.enable default false; errors.retry.delay.max.ms 60000; tasks.max 1; worker scheduled.rebalance.max.delay.ms 300000; connector.client.config.override.policy All | KC configuration/kafka-connect-configs/ | C (model-extracted except the last) | 2,4 |
| K7 | Sink connector consumer group is `connect-<connector name>`. Apache page not found; AWS role policy uses group `connect-*` (M13) | M13 | I | 2,4 |
| K8 | `connect-file-<version>.jar` is not on plugin.path by default; add its absolute path | KC kafka-connect/user-guide/ ; KC getting-started/quickstart/ | C | 2 |
| K9 | `kafka-metadata-quorum.sh --bootstrap-server H:P describe --status` shows leader, voters, lag | KC operations/kraft/ | C | 1 |
| K10 | Scripts at /opt/kafka/bin, jars at /opt/kafka/libs in the image; `doctor.sh` tests both | not documented on pages read | K | 0 |
| K11 | Env to property: prefix KAFKA_, dots to `_`, `_` to `__`, `-` to `___` | https://github.com/apache/kafka/blob/3.9/docker/examples/README.md | C | 1 |
| O1 | Rolling restart: brief leader moves; AWS guidance RF 3, min.insync.replicas 2, acks=all, delivery.timeout.ms >= 60000, session.timeout.ms 45000-60000; RF=1 topics go unavailable while their broker restarts | SK maintenance-operations.md | C | 1,7 |
| O2 | During maintenance: do not reboot more brokers, do not reassign while URP > 0, do not lower min.insync.replicas | SK maintenance-operations.md | C | 1,7 |
| O3 | Cluster alarms: OfflinePartitionsCount Sum > 0; UnderMinIsrPartitionCount avg >= 1; UnderReplicatedPartitions Sum > 0 for 15 min; ActiveControllerCount Max < 1 for 5 min; KafkaDataLogsDiskUsed > 85; CpuUser+CpuSystem > 60 | SK monitor-and-alarm.md | C | 5 |
| O4 | Lag metrics at DEFAULT level: EstimatedMaxTimeLag, MaxOffsetLag, SumOffsetLag; use Maximum; dimensions Cluster Name, Consumer Group, Topic | SK monitor-and-alarm.md | C | 5 |
| O5 | Adding Standard brokers does not move partitions; reassign at most 10 partitions per call | SK maintenance-operations.md | C | 9 |
| E1 | Express: 3 AZ only, RF 3 / min ISR 2 fixed, versions 3.6, 3.8, 3.9, 4.2; in-place Standard to Express upgrade launched 2026-11 for 3.9 KRaft across 3 AZs | DG msk-broker-types-express.html ; https://aws.amazon.com/about-aws/whats-new/2026/11/amazon-msk-standard-brokers-to-express-brokers-in-place-upgrade/ | C | 9 |
| T1 | CreateTopic / UpdateTopic / DeleteTopic APIs: Provisioned, 3.6+, not Serverless (2026-02) | https://aws.amazon.com/about-aws/whats-new/2026/02/amazon-msk-kafka-topics-public-apis/ | C | 9 |
| P1 | USD/h: kafka.t3.small 0.0578, kafka.m7g.large 0.255, express.m8g.large 0.4335, MSK Connect MCU 0.138, Replicator 0.36 + 0.10/GB, Serverless cluster 0.9375; EBS 0.12/GB-month | PR | C | 0,6,9 |

## Phase 2 additions (read on 2026-11-30; frozen)

TF = https://github.com/hashicorp/terraform-provider-aws/blob/v6.74.0/internal/service/kafkaconnect/connector.go (provider 6.74.0, published 2026-11-23).

| id | claim | source | status | day |
|---|---|---|---|---|
| R1 | Restart on Connect 3.7+ covers connector and tasks; on **2.7.1 it restarts only the connector instance, not its tasks**, and `--only-failed-tasks` is rejected with a 400. No per-task restart on MSK Connect | DG mkc-restart-connector.html | C | 2,4 |
| R2 | RESTART_COMPLETE does not mean healthy: a task may fail again. Check RunningTaskCount, ErroredTaskCount, TaskStartupSuccessPercentage, SinkRecordReadRate or SourceRecordPollRate | DG mkc-restart-connector.html | C | 4 |
| R3 | Restart needs state RUNNING per the restart page; the pause page says a PAUSED connector can be restarted too. The two pages disagree | DG mkc-restart-connector.html ; DG mkc-pause-resume-connector.html | K | 4 |
| R4 | Pause needs RUNNING, resume needs PAUSED; FAILED tasks stay failed through both; a paused provisioned connector bills at full capacity | DG mkc-pause-resume-connector.html | C | 4 |
| R5 | Lifecycle operations are asynchronous; follow with DescribeConnectorOperation (`errorInfo`) and ListConnectorOperations; only one lifecycle operation at a time | DG mkc-restart-connector.html ; mkc-update-connector.html | C | 4 |
| R6 | Update fails and rolls back if tasks fail that did not fail before, or fewer tasks run than before; `skipHealthValidation` disables that | DG mkc-update-connector.html | C | 4,6 |
| R7 | errorInfo codes: KafkaConnect.ConnectorNotReachedTargetState, NotFound (for example internal topics deleted; update the configuration to recreate), BrokerAuthenticationFailure, BrokerUnreachable, BrokerNamesUnresolvable, InvalidInput.InsufficientFreeAddressesInSubnet | DG msk-connect-troubleshooting.html | C | 4 |
| R8 | A connector that stays UPDATING with no final operation state needs AWS Support | DG msk-connect-troubleshooting.html | C | 4 |
| W1 | Custom worker configuration may not set, among others: bootstrap.servers, group.id, config.storage.topic, status.storage.topic, plugin.path, connector.client.config.override.policy, **scheduled.rebalance.max.delay.ms**, nor rest. admin. sasl. ssl. security. client. metrics. prefixes; key.converter and value.converter are required; log4j settings have no effect. consumer.partition.assignment.strategy, consumer.max.poll.records, producer.acks are allowed | DG msk-connect-supported-worker-config-properties.html | C | 2,6 |
| C1 | 1 MCU = 1 vCPU and 4 GiB of total worker memory. Autoscaled: min/max workers, CPU scale-in/out percent, optional maxAutoscalingTaskCount | DG msk-connect-capacity.html | C | 3,6 |
| D1 | DescribeConnector returns connectorConfiguration (plain map), connectorState (RUNNING, CREATING, UPDATING, DELETING, FAILED, PAUSED, RESTARTING, PAUSING, RESUMING), currentVersion, kafkaConnectVersion, capacity, kafkaCluster, kafkaClusterClientAuthentication, kafkaClusterEncryptionInTransit, logDelivery, plugins, serviceExecutionRoleArn, workerConfiguration, stateDescription | https://docs.aws.amazon.com/MSKC/latest/mskc/API_DescribeConnector.html | C | 3 |
| T2 | Terraform `aws_mskconnect_connector` (6.74.0): only `capacity`, `connector_configuration` and tags update in place. The other schema arguments read are ForceNew (name, kafkaconnect_version, plugin, worker_configuration, log_delivery, service_execution_role_arn, kafka_cluster, client authentication, encryption, description): changing them destroys and recreates the connector, although the AWS API can now update plugin and worker configuration in place (M4) | TF | C (code read) | 6 |
| T3 | Terraform `aws_mskconnect_worker_configuration`: name, properties_file_content, description force a new resource. `aws_mskconnect_custom_plugin`: name, content_type, location, description force a new resource | https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/mskconnect_worker_configuration ; .../mskconnect_custom_plugin | C | 6 |
| T4 | Safe route for a plugin or worker config change today: create the new plugin/worker config with Terraform, call `aws kafkaconnect update-connector`, then bring state in line (edit arguments and plan; expect no replacement only if state was refreshed) | inference from M4 and T2 | K | 6 |
| N1 | MSK Connect metric namespace `AWS/KafkaConnect`: not stated on any page read | not found | K | 5 |
| L1 | Lag pattern: all groups and partitions -> brokers; some partitions -> skew or hot key; one group -> its client; spiked then falling -> maintenance. More partitions do not fix a hot key | SK troubleshoot-consumer-lag.md | C | 4 |
| L2 | A hanging transaction can hold a read_committed consumer: `kafka-transactions.sh find-hanging` | SK troubleshoot-consumer-lag.md | C | 4 |
| L3 | Custom namespace route for JMX metrics exists as a plugin approach (AWS blog); no built-in DLQ-rate metric is listed in M11. A DLQ topic's own message rate needs topic-level cluster metrics (paid level PER_TOPIC_PER_BROKER) or a consumer group on the DLQ, whose lag is a free DEFAULT metric (O4) | M11, O4, SK monitor-and-alarm.md | I (last part) | 5 |
