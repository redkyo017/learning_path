# Notes on team-app-main (example answer: write your own first)

Another team owns this pipeline. These notes are for reading it, not changing it.

- roleArn: the role CodePipeline assumes to run actions that have no role of their own.
- artifactStore: the S3 bucket where each stage passes its output to the next.
- pipelineType: V2 is required for QUEUED and PARALLEL execution modes (https://docs.aws.amazon.com/codepipeline/latest/userguide/concepts-how-it-works.html). Trigger filters are not supported on V1 (https://docs.aws.amazon.com/codepipeline/latest/userguide/pipeline-types-planning.html). How V1 and V2 are priced: check.
- executionMode: QUEUED processes executions one by one in the order they are queued (SUPERSEDED, the default, lets a newer execution overtake an older one).
- ConnectionArn: the link to Bitbucket (an AWS CodeConnections connection). It must be AVAILABLE; one created by CLI or template starts PENDING.
- FullRepositoryId: workspace/repository on Bitbucket Cloud.
- BranchName: the branch used for a manual start; push triggers can override it.
- OutputArtifactFormat: CODE_ZIP hands the next stage a zip of the source.
- DetectChanges: false here because the triggers block decides which pushes start the pipeline; the triggers page shows false for a push-filter trigger (https://docs.aws.amazon.com/codepipeline/latest/userguide/pipelines-triggers.html).
- triggers: push filter on branch main.
- ProjectName: the CodeBuild project that builds the image.
- CustomData: text shown to the approver at the manual approval.
- ClusterName and ServiceName: the ECS service that receives the new task definition.
- FileName: imagedefinitions.json, written by the build, names the image to deploy.
- DeploymentTimeout: minutes the deploy action waits for the service to settle.
