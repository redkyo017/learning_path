# Runbook: <short name of the alert>

Owner: <team or `ask`>   Last reviewed: <date>   Status: <draft | tested locally | tested on test account>

## Symptom
What the page says, in its own words, and the number that fired it (metric, group, topic, threshold).

## Check
Read-only steps, in order. Each line: the command or console view, and what a bad answer looks like.
1.
2.
3.

## Decide
A small table: what you saw -> which cause -> which action. Include "none of these: escalate".

| Saw | Cause | Action |
|---|---|---|

## Act
The smallest reversible action. One step per line. Say who may run it and under which change process.

## Verify
The number that says "fixed" and how long you wait before you believe it (metric, lag per partition, task count, DLQ size).

## Rollback
How to undo Act, or "cannot be undone" and why. Say what is lost if you wait.

## Escalate
Who, when (a time limit or a condition), and what to attach: state, error text, lag per partition, what changed, what you already did.
